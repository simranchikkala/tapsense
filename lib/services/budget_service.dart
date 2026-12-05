// lib/services/budget_service.dart
//
// Budget checks after every saved spend:
//   • Category: a "Category cap" goal, else the category budget typed in
//     Settings → Categories.
//   • Month: a "Monthly limit" goal, else the Monthly Budget in Settings → Profile.
// Near (> 80 %) or over → wallet buzz, coloured in-app banner and a phone
// notification. Each alert is sent once per level per month (near, then over),
// so you aren't notified on every single spend.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/models/category.dart';
import 'package:tapsense/services/app_notifications.dart';
import 'package:tapsense/services/bluetooth_service.dart';
import 'package:tapsense/services/currency_service.dart';
import 'package:tapsense/services/debug_log.dart';
import 'package:tapsense/services/transaction_service.dart';

class BudgetCheckResult {
  final String categoryId;
  final double cap;
  final double spent;
  final double fraction; // spent / cap
  final bool overBudget;
  final bool nearBudget; // fraction > 0.80

  const BudgetCheckResult({
    required this.categoryId,
    required this.cap,
    required this.spent,
    required this.fraction,
    required this.overBudget,
    required this.nearBudget,
  });

  factory BudgetCheckResult.of(String id, double cap, double spent) {
    final fraction = cap <= 0 ? 0.0 : spent / cap;
    return BudgetCheckResult(
      categoryId: id,
      cap: cap,
      spent: spent,
      fraction: fraction,
      overBudget: spent > cap,
      nearBudget: fraction > 0.80 && spent <= cap,
    );
  }
}

class BudgetService {
  BudgetService._();

  /// Id used for the whole-month result.
  static const monthlyId = 'monthly';

  static String get _month {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  static Future<List<Map<String, dynamic>>> _goals(String userId) async {
    final goals = await Supabase.instance.client
        .from('goals')
        .select()
        .eq('user_id', userId)
        .eq('month', _month);
    return List<Map<String, dynamic>>.from(goals as List);
  }

  static double _goalTarget(Map<String, dynamic> g) =>
      (g['target'] as num?)?.toDouble() ??
      (g['target_amount'] as num?)?.toDouble() ??
      0;

  /// Settings → Categories budget for this category id (0 if none).
  /// Settings stores names ("Food"), the app stores ids ("food").
  static Future<double> _settingsCategoryBudget(
      String userId, String categoryId) async {
    final rows = await Supabase.instance.client
        .from('categories')
        .select('name, budget')
        .eq('user_id', userId);
    final cat = kCategories.where((c) => c.id == categoryId).toList();
    final names = <String>{
      categoryId.toLowerCase(),
      if (cat.isNotEmpty) cat.first.name.toLowerCase(),
    };
    for (final r in (rows as List)) {
      final name = (r['name'] as String? ?? '').trim().toLowerCase();
      if (name.isEmpty) continue;
      final match = names.contains(name) ||
          names.any((n) => n.startsWith(name) || name.startsWith(n));
      if (match) return (r['budget'] as num?)?.toDouble() ?? 0;
    }
    return 0;
  }

  // ── Core checks ─────────────────────────────────────────────────────────────

  /// This category's budget this month, or null if it has none.
  /// Falls back to a "Monthly limit" goal (as before) so Home's warning pills
  /// keep working for people who use goals.
  static Future<BudgetCheckResult?> checkCategory({
    required String userId,
    required String categoryId,
  }) async {
    final goals = await _goals(userId);
    final spendMap = await TransactionService.monthTotalByCategory(userId);

    final catGoal = goals.firstWhere(
      (g) =>
          (g['type'] as String?) == 'category' &&
          (g['category'] as String?)?.toLowerCase() == categoryId.toLowerCase(),
      orElse: () => <String, dynamic>{},
    );
    var cap = catGoal.isNotEmpty ? _goalTarget(catGoal) : 0.0;
    if (cap <= 0) cap = await _settingsCategoryBudget(userId, categoryId);
    if (cap > 0) {
      return BudgetCheckResult.of(categoryId, cap, spendMap[categoryId] ?? 0.0);
    }

    final monthGoal = goals.firstWhere(
      (g) => (g['type'] as String?) == 'monthly',
      orElse: () => <String, dynamic>{},
    );
    final monthCap = monthGoal.isNotEmpty ? _goalTarget(monthGoal) : 0.0;
    if (monthCap <= 0) return null;
    final total = spendMap.values.fold(0.0, (s, v) => s + v);
    return BudgetCheckResult.of(categoryId, monthCap, total);
  }

  /// The whole month: a "Monthly limit" goal, else Settings → Monthly Budget.
  static Future<BudgetCheckResult?> checkMonthly({required String userId}) async {
    final goals = await _goals(userId);
    final monthGoal = goals.firstWhere(
      (g) => (g['type'] as String?) == 'monthly',
      orElse: () => <String, dynamic>{},
    );
    var cap = monthGoal.isNotEmpty ? _goalTarget(monthGoal) : 0.0;
    if (cap <= 0) {
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('budget')
          .eq('id', userId)
          .maybeSingle();
      cap = (profile?['budget'] as num?)?.toDouble() ?? 0;
    }
    if (cap <= 0) return null;
    final spendMap = await TransactionService.monthTotalByCategory(userId);
    final total = spendMap.values.fold(0.0, (s, v) => s + v);
    return BudgetCheckResult.of(monthlyId, cap, total);
  }

  // ── Combined check + notify ────────────────────────────────────────────────

  /// Call after a transaction is saved: buzz, banner, phone notification.
  static Future<void> checkAndNotify({
    required BuildContext context,
    required String userId,
    required String categoryId,
  }) async {
    try {
      final results = <BudgetCheckResult>[];
      final cat = await checkCategory(userId: userId, categoryId: categoryId);
      if (cat != null) results.add(cat);
      final month = await checkMonthly(userId: userId);
      if (month != null) results.add(month);

      // Buzz by the most-used budget (normal if none set)
      final worst = results.isEmpty
          ? 0.0
          : results.map((r) => r.fraction).reduce((a, b) => a > b ? a : b);
      if (results.isEmpty) {
        await walletBluetooth.sendBuzzLevel(WalletBluetooth.kBuzzNormal);
      } else {
        await walletBluetooth.sendBuzzForBudget(worst);
      }

      for (final r in results) {
        if (!r.overBudget && !r.nearBudget) continue;
        final level = r.overBudget ? 2 : 1;
        if (!await _firstTimeAtLevel(r.categoryId, level)) continue;

        final name = r.categoryId == monthlyId
            ? 'monthly'
            : _catLabel(r.categoryId);
        final String title;
        final String body;
        if (r.overBudget) {
          title = '⚠ Over your $name budget';
          body = '${Currency.format(r.spent, decimals: 0)} spent of '
              '${Currency.format(r.cap, decimals: 0)} this month';
        } else {
          final pct = (r.fraction * 100).round();
          title = '$pct% of your $name budget used';
          body = '${Currency.format(r.cap - r.spent, decimals: 0)} left this month';
        }
        dlog('BUDGET', '$title — $body');

        if (context.mounted) {
          _showBanner(
            context: context,
            message: '$title — $body',
            color: r.overBudget ? kError : kWarning,
            icon: r.overBudget
                ? Icons.warning_amber_rounded
                : Icons.info_outline,
          );
        }
        await AppNotifications.budgetAlert(title, body);
      }
    } catch (e, st) {
      // Budget check is non-fatal; the transaction is already saved.
      dlogError('BUDGET', e, st);
    }
  }

  /// True the first time this budget reaches [level] (1 near, 2 over) this
  /// month; false if already alerted at that level or higher.
  static Future<bool> _firstTimeAtLevel(String id, int level) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'budget_alert_${_month}_$id';
      if ((prefs.getInt(key) ?? 0) >= level) return false;
      await prefs.setInt(key, level);
    } catch (_) {}
    return true;
  }

  // ── In-app banner ──────────────────────────────────────────────────────────

  static void _showBanner({
    required BuildContext context,
    required String message,
    required Color color,
    required IconData icon,
  }) {
    final overlay = Overlay.of(context);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _BudgetBanner(
        message: message,
        color:   color,
        icon:    icon,
        onDismiss: () => entry.remove(),
      ),
    );
    overlay.insert(entry);
    // Auto-dismiss after 4 s
    Future.delayed(const Duration(seconds: 4), () {
      if (entry.mounted) entry.remove();
    });
  }

  // Exposed publicly so home_screen over-budget sheet can use it
  static String catLabel(String id) => _catLabel(id);
  static String _catLabel(String id) {
    for (final c in kCategories) {
      if (c.id == id) return c.name;
    }
    return id.isEmpty ? id : id[0].toUpperCase() + id.substring(1);
  }
}

// ── Banner widget ──────────────────────────────────────────────────────────────

class _BudgetBanner extends StatefulWidget {
  final String message;
  final Color  color;
  final IconData icon;
  final VoidCallback onDismiss;

  const _BudgetBanner({
    required this.message,
    required this.color,
    required this.icon,
    required this.onDismiss,
  });

  @override
  State<_BudgetBanner> createState() => _BudgetBannerState();
}

class _BudgetBannerState extends State<_BudgetBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));
    _slide = Tween<Offset>(
      begin: const Offset(0, -1),
      end:   Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Positioned(
      top: top + 8,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: _slide,
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: widget.color.withOpacity(0.95),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: widget.color.withOpacity(0.4),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(children: [
              Icon(widget.icon, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              GestureDetector(
                onTap: widget.onDismiss,
                child: const Icon(Icons.close, color: Colors.white70, size: 16),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}