import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tapsense/config/env.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/services/auth_service.dart';
import 'package:tapsense/services/account_service.dart';
import 'package:tapsense/services/ai_consent.dart';
import 'package:tapsense/services/currency_service.dart';
import 'package:tapsense/widgets/rename_wallet_dialog.dart';
import 'package:tapsense/widgets/battery_badge.dart';
import 'package:tapsense/services/payment_apps.dart';
import 'package:tapsense/services/bluetooth_service.dart';

export 'package:tapsense/services/currency_service.dart' show CurrencyOption, kCurrencies;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _nameCtrl     = TextEditingController();
  final _incomeCtrl   = TextEditingController();
  final _budgetCtrl   = TextEditingController();
  final _goalNameCtrl = TextEditingController();
  final _goalAmtCtrl  = TextEditingController();

  String _currency  = 'SGD';
  String _goalMonth = '';
  bool _saving  = false;
  bool _loading = true;
  bool _savingGoal = false;

  // Wallet (for rename)
  Map<String, dynamic>? _wallet;

  // Categories
  List<Map<String, dynamic>> _categories = [];
  final _newCatCtrl = TextEditingController();
  String _newCatColor = '#FF8C42';

  static const _colorOptions = [
    '#FF8C42', '#22C55E', '#3B82F6', '#A78BFA',
    '#F43F5E', '#F59E0B', '#06B6D4', '#EC4899',
    '#14B8A6', '#8B5CF6', '#EF4444', '#64748B',
  ];

  static const _months = [
    '', 'January', 'February', 'March', 'April',
    'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';
    try {
      final profile = await Supabase.instance.client
          .from('profiles').select().eq('id', userId).single();
      final catsRaw = await Supabase.instance.client
          .from('categories').select().eq('user_id', userId);

      List<Map<String, dynamic>> cats = (catsRaw as List)
          .map((c) => {
                'name':   c['name'] as String,
                'color':  c['color'] as String? ?? '#FF8C42',
                'budget': c['budget'] ?? 0,
              })
          .toList();

      if (cats.isEmpty) {
        cats = _defaultCategories();
        await Supabase.instance.client.from('categories').insert(
          cats.map((c) => {
            'user_id': userId,
            'name':    c['name'],
            'color':   c['color'],
            'budget':  0,
          }).toList(),
        );
      }

      // Load wallet for rename feature
      final walletRes = await Supabase.instance.client
          .from('wallets')
          .select()
          .eq('user_id', userId)
          .limit(1)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _nameCtrl.text   = profile['name']   ?? '';
          _incomeCtrl.text = profile['income']?.toString() ?? '';
          _budgetCtrl.text = profile['budget']?.toString() ?? '';
          _currency        = profile['currency'] ?? 'SGD';
          _categories      = cats;
          _wallet          = walletRes as Map<String, dynamic>?;
          _loading         = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _categories = _defaultCategories();
          _loading    = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _defaultCategories() => [
    {'name': 'Food',          'color': '#FF8C42', 'budget': 0},
    {'name': 'Transport',     'color': '#22C55E', 'budget': 0},
    {'name': 'Shopping',      'color': '#A78BFA', 'budget': 0},
    {'name': 'Groceries',     'color': '#3B82F6', 'budget': 0},
    {'name': 'Health',        'color': '#F43F5E', 'budget': 0},
    {'name': 'Bills',         'color': '#F59E0B', 'budget': 0},
    {'name': 'Entertainment', 'color': '#06B6D4', 'budget': 0},
    {'name': 'Other',         'color': '#64748B', 'budget': 0},
  ];

  double get _income => double.tryParse(_incomeCtrl.text) ?? 0;
  String get _symbol =>
      kCurrencies.firstWhere((c) => c.code == _currency,
          orElse: () => kCurrencies.first).symbol;

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty ||
        _incomeCtrl.text.trim().isEmpty ||
        _budgetCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Fill in name, income and budget'),
        backgroundColor: kError,
      ));
      return;
    }

    setState(() => _saving = true);
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';

    try {
      await Supabase.instance.client.from('profiles').update({
        'name':     _nameCtrl.text.trim(),
        'income':   int.tryParse(_incomeCtrl.text) ?? 0,
        'budget':   int.tryParse(_budgetCtrl.text) ?? 0,
        'currency': _currency,
      }).eq('id', userId);
      await Currency.set(_currency);

      await Supabase.instance.client
          .from('categories').delete().eq('user_id', userId);
      if (_categories.isNotEmpty) {
        await Supabase.instance.client.from('categories').insert(
          _categories.map((c) => {
            'user_id': userId,
            'name':    c['name'],
            'color':   c['color'],
            'budget':  c['budget'] ?? 0,
          }).toList(),
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Settings saved ✓'),
          backgroundColor: kAccent,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Save failed: $e'),
          backgroundColor: kError,
        ));
      }
    }

    if (mounted) setState(() => _saving = false);
  }

  // ── Save goal to Supabase goals table ────────────────────────────────────────
  Future<void> _saveGoal() async {
    final name   = _goalNameCtrl.text.trim();
    final target = double.tryParse(_goalAmtCtrl.text);
    if (name.isEmpty || target == null || target <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a goal name and a target amount'),
        backgroundColor: kError,
      ));
      return;
    }

    setState(() => _savingGoal = true);
    final userId = Supabase.instance.client.auth.currentUser?.id ?? '';
    final now    = DateTime.now();
    final month  = '${now.year}-${now.month.toString().padLeft(2, '0')}';

    // Determine deadline from selected month
    DateTime? deadline;
    if (_goalMonth.isNotEmpty) {
      final monthIndex = _months.indexOf(_goalMonth);
      if (monthIndex > 0) {
        final year = monthIndex >= now.month ? now.year : now.year + 1;
        deadline = DateTime(year, monthIndex + 1, 0); // last day of target month
      }
    }

    try {
      await Supabase.instance.client.from('goals').insert({
        'user_id':       userId,
        'name':          name,
        'type':          'savings',
        'target':        target,
        'target_amount': target,
        'current':       0,
        'category':      null,
        'deadline':      deadline?.toIso8601String(),
        'month':         month,
      });

      if (mounted) {
        _goalNameCtrl.clear();
        _goalAmtCtrl.clear();
        setState(() { _goalMonth = ''; _savingGoal = false; });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Goal added ✓ — check Goals screen'),
          backgroundColor: kAccent,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _savingGoal = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Goal save failed: $e'),
          backgroundColor: kError,
        ));
      }
    }
  }

  void _addCategory() {
    final name = _newCatCtrl.text.trim();
    if (name.isEmpty) return;
    if (_categories.any((c) =>
        c['name'].toString().toLowerCase() == name.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Category already exists'),
        backgroundColor: kError,
      ));
      return;
    }
    setState(() {
      _categories.add({'name': name, 'color': _newCatColor, 'budget': 0});
      _newCatCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dark    = Theme.of(context).brightness == Brightness.dark;
    final bg      = dark ? kBg      : kBgLight;
    final surface = dark ? kSurface : kSurfaceLight;
    final border  = dark ? kBorder  : kBorderLight;
    final textP   = dark ? kTextPrimary    : kTextPrimaryLight;
    final textS   = dark ? kTextSecondary  : kTextSecondaryLight;
    final textM   = dark ? kTextMuted      : kTextMutedLight;

    // Fix #3: use kWarning directly but ensure visible in both modes
    // Fix #1: "Clear All" button border — use kError (red) not kWarning
    // kWarning is already used on the button, which is correct in both modes

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        title: Text('Settings', style: TextStyle(color: textP)),
        leading: BackButton(
            color: textP,
            onPressed: () => Navigator.pop(context)),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: kAccent))
                : const Text('Save',
                    style: TextStyle(
                        color: kAccent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: kAccent))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
              children: [

                // ── Profile ─────────────────────────────────────
                _SectionHeader('Profile', textS),
                _Field('Name', _nameCtrl, hint: 'Your name',
                    surface: surface, border: border,
                    textP: textP, textM: textM),
                const SizedBox(height: 12),
                _Field('Monthly Income', _incomeCtrl,
                    hint: '0.00', numeric: true,
                    onChanged: (_) => setState(() {}),
                    surface: surface, border: border,
                    textP: textP, textM: textM),
                const SizedBox(height: 12),
                _Field('Monthly Budget', _budgetCtrl,
                    hint: '0.00', numeric: true,
                    surface: surface, border: border,
                    textP: textP, textM: textM),

                // 50-30-20 tip
                if (_income > 0) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: kAccent.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kAccent.withOpacity(0.2)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('50-30-20 Guide',
                          style: TextStyle(
                            color: kAccent, fontSize: 12,
                            fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _TipTile('Needs 50%',
                                '$_symbol${(_income * 0.5).toStringAsFixed(0)}',
                                textP, textM),
                            _TipTile('Wants 30%',
                                '$_symbol${(_income * 0.3).toStringAsFixed(0)}',
                                textP, textM),
                            _TipTile('Savings 20%',
                                '$_symbol${(_income * 0.2).toStringAsFixed(0)}',
                                textP, textM),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],

                // ── Currency ─────────────────────────────────────
                _SectionHeader('Currency', textS),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _currency,
                      dropdownColor: surface,
                      style: TextStyle(color: textP),
                      isExpanded: true,
                      items: kCurrencies.map((c) => DropdownMenuItem(
                        value: c.code,
                        child: Text('${c.symbol}  ${c.name} (${c.code})',
                          style: TextStyle(
                            color: textP, fontSize: 14)),
                      )).toList(),
                      onChanged: (v) =>
                          setState(() => _currency = v ?? 'SGD'),
                    ),
                  ),
                ),

                // ── Savings Goal ─────────────────────────────────
                _SectionHeader('Savings Goal', textS),
                _Field('Goal Name', _goalNameCtrl,
                    hint: 'e.g. New laptop',
                    surface: surface, border: border,
                    textP: textP, textM: textM),
                const SizedBox(height: 12),
                _Field('Target Amount', _goalAmtCtrl,
                    hint: '0.00', numeric: true,
                    surface: surface, border: border,
                    textP: textP, textM: textM),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _goalMonth,
                      dropdownColor: surface,
                      isExpanded: true,
                      items: _months.map((m) => DropdownMenuItem(
                        value: m,
                        child: Text(
                          m.isEmpty ? 'Target month (optional)' : m,
                          style: TextStyle(
                            color: m.isEmpty ? textM : textP,
                            fontSize: 14)),
                      )).toList(),
                      onChanged: (v) =>
                          setState(() => _goalMonth = v ?? ''),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // ── Add Goal button — now actually saves to goals table ────────
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _savingGoal ? null : _saveGoal,
                    icon: _savingGoal
                        ? const SizedBox(
                            width: 14, height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.add, size: 16),
                    label: Text(_savingGoal ? 'Saving…' : 'Add Goal'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kAccent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),

                // ── Categories ───────────────────────────────────
                _SectionHeader('Categories', textS),

                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _newCatCtrl,
                      style: TextStyle(color: textP),
                      decoration: InputDecoration(
                        hintText: 'New category name',
                        hintStyle: TextStyle(color: textM),
                        filled: true,
                        fillColor: surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _addCategory,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kAccent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 13),
                    ),
                    child: const Text('Add'),
                  ),
                ]),

                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8,
                  children: _colorOptions.map((hex) {
                    final selected = _newCatColor == hex;
                    return GestureDetector(
                      onTap: () => setState(() => _newCatColor = hex),
                      child: Container(
                        width: 28, height: 28,
                        decoration: BoxDecoration(
                          color: Color(
                              int.parse('FF${hex.substring(1)}', radix: 16)),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? Colors.white : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 16),

                ..._categories.asMap().entries.map((entry) {
                  final i = entry.key;
                  final cat = entry.value;
                  final catColor = Color(int.parse(
                      'FF${(cat['color'] as String).substring(1)}',
                      radix: 16));
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: border),
                    ),
                    child: Row(children: [
                      Container(
                        width: 20, height: 20,
                        decoration: BoxDecoration(
                            color: catColor, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(cat['name'],
                        style: TextStyle(
                          color: textP, fontSize: 14))),
                      SizedBox(
                        width: 80,
                        child: TextField(
                          keyboardType: TextInputType.number,
                          style: TextStyle(
                            color: textP, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: 'budget',
                            hintStyle: TextStyle(
                              color: textM, fontSize: 12),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                          controller: TextEditingController(
                              text: cat['budget']?.toString() ?? ''),
                          onChanged: (v) => _categories[i]['budget'] =
                              int.tryParse(v) ?? 0,
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close,
                            color: textM, size: 18),
                        onPressed: () => setState(
                            () => _categories.removeAt(i)),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ]),
                  );
                }),

                // ── Appearance ───────────────────────────────────
                _SectionHeader('Appearance', textS),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<ThemeMode>(
                      value: themeNotifier.mode,
                      dropdownColor: surface,
                      isExpanded: true,
                      style: TextStyle(color: textP),
                      items: [
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Row(children: [
                            Icon(Icons.brightness_auto,
                                color: textS, size: 16),
                            const SizedBox(width: 10),
                            Text('Follow system',
                                style: TextStyle(
                                    color: textP, fontSize: 14)),
                          ]),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Row(children: [
                            Icon(Icons.dark_mode,
                                color: textS, size: 16),
                            const SizedBox(width: 10),
                            Text('Dark',
                                style: TextStyle(
                                    color: textP, fontSize: 14)),
                          ]),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Row(children: [
                            Icon(Icons.light_mode,
                                color: textS, size: 16),
                            const SizedBox(width: 10),
                            Text('Light',
                                style: TextStyle(
                                    color: textP, fontSize: 14)),
                          ]),
                        ),
                      ],
                      onChanged: (v) =>
                          themeNotifier.setMode(v ?? ThemeMode.system),
                    ),
                  ),
                ),

                // ── AI ───────────────────────────────────────────
                _SectionHeader('AI', textS),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: ValueListenableBuilder<bool?>(
                    valueListenable: AiConsent.value,
                    builder: (context, on, _) => SwitchListTile(
                      secondary: Icon(Icons.auto_awesome, color: kAccent),
                      activeThumbColor: kAccent,
                      title: Text('Use AI for voice notes',
                          style: TextStyle(color: textP, fontSize: 14,
                              fontWeight: FontWeight.w500)),
                      subtitle: Text(
                          on == true
                              ? 'Voice notes are read by Google Gemini (free tier)'
                              : 'Off: fill in voice note details yourself. '
                                'Insights still work.',
                          style: TextStyle(color: textM, fontSize: 12)),
                      value: on == true,
                      onChanged: (v) async {
                        if (v) {
                          // Show the full explanation before turning on
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (_) => const AiConsentDialog(),
                          );
                          await AiConsent.set(yes == true);
                        } else {
                          await AiConsent.set(false);
                        }
                      },
                    ),
                  ),
                ),

                // ── Wallet ───────────────────────────────────────
                _SectionHeader('Wallet', textS),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.credit_card_outlined, color: kAccent),
                    title: Text('Rename wallet',
                        style: TextStyle(color: textP, fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    subtitle: Row(children: [
                      Flexible(child: Text(
                        _wallet != null
                            ? _wallet!['wallet_name']?.toString() ?? 'My Wallet'
                            : 'No wallet paired',
                        style: TextStyle(color: textM, fontSize: 12),
                        overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      const BatteryBadge(fontSize: 11),
                    ]),
                    trailing: Icon(Icons.chevron_right, color: textM),
                    onTap: _wallet == null ? null : () async {
                      final newName = await showDialog<String>(
                        context: context,
                        builder: (_) => RenameWalletDialog(
                          currentName:
                              _wallet!['wallet_name']?.toString() ??
                                  'My Wallet',
                          walletId: _wallet!['id'].toString(),
                        ),
                      );
                      if (newName != null && mounted) {
                        setState(() => _wallet!['wallet_name'] = newName);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('Renamed to "$newName"'),
                          backgroundColor: kAccent,
                        ));
                      }
                    },
                  ),
                ),

                // Payment app opened after a QR scan (Android only)
                if (PaymentApps.supported) ...[
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: ValueListenableBuilder<PaymentAppChoice?>(
                      valueListenable: PaymentApps.saved,
                      builder: (context, choice, _) => ListTile(
                        leading: Icon(Icons.account_balance_outlined,
                            color: kAccent),
                        title: Text('Payment app',
                            style: TextStyle(color: textP, fontSize: 14,
                                fontWeight: FontWeight.w500)),
                        subtitle: Text(
                            choice?.label ?? 'Ask every time after a QR scan',
                            style: TextStyle(color: textM, fontSize: 12)),
                        trailing: choice == null
                            ? Icon(Icons.chevron_right, color: textM)
                            : TextButton(
                                onPressed: () => PaymentApps.remember(null),
                                child: const Text('Reset',
                                    style: TextStyle(color: kAccent))),
                        onTap: () async {
                          final pick = await showPaymentAppPicker(context,
                              settingsMode: true);
                          if (pick != null) {
                            await PaymentApps.remember(PaymentAppChoice(
                                pick.app.package, pick.app.label));
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: ValueListenableBuilder<Set<String>>(
                      valueListenable: PaymentApps.favourites,
                      builder: (context, favs, _) => ListTile(
                        leading: Icon(Icons.star_outline_rounded,
                            color: kAccent),
                        title: Text('Payment apps you use',
                            style: TextStyle(color: textP, fontSize: 14,
                                fontWeight: FontWeight.w500)),
                        subtitle: Text(
                            favs.isEmpty
                                ? 'Not set: Pay with… lists all bank apps'
                                : '${favs.length} app${favs.length == 1 ? '' : 's'} '
                                  'shown in Pay with…',
                            style: TextStyle(color: textM, fontSize: 12)),
                        trailing: Icon(Icons.chevron_right, color: textM),
                        onTap: () => showFavouritePaymentAppsPicker(context),
                      ),
                    ),
                  ),
                ],

                // QR payment detection setup (wallet scan pose + payment app)
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.qr_code_scanner_rounded, color: kAccent),
                    title: Text('QR payment detection',
                        style: TextStyle(color: textP, fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    subtitle: Text('Log QR payments made in your bank app',
                        style: TextStyle(color: textM, fontSize: 12)),
                    trailing: Icon(Icons.chevron_right, color: textM),
                    onTap: () => context.push('/qr-detection'),
                  ),
                ),

                // Forget the paired wallet (stops auto-reconnect)
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.link_off, color: textM),
                    title: Text('Forget wallet',
                        style: TextStyle(color: textP, fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    subtitle: Text('Stop reconnecting to this wallet',
                        style: TextStyle(color: textM, fontSize: 12)),
                    onTap: () => _confirmAction(
                      'Forget wallet?',
                      'You will need to pair it again.',
                      () => walletBluetooth.forgetWallet(),
                    ),
                  ),
                ),

                // ── Account ──────────────────────────────────────
                _SectionHeader('Account', textS),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _confirmAction(
                      'Sign out?',
                      'You will need to log in again.',
                      () async {
                        await AuthService.signOut();
                        if (context.mounted) context.go('/login');
                      },
                    ),
                    icon: const Icon(Icons.logout, size: 16),
                    label: const Text('Sign Out',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: surface,
                      foregroundColor: textP,
                      side: BorderSide(color: border),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
                if (!kReleaseMode || Env.debugMenu) ...[
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: ListTile(
                      leading: Icon(Icons.bug_report_outlined, color: kAccent),
                      title: Text('Debug log',
                          style: TextStyle(color: textP, fontSize: 14,
                              fontWeight: FontWeight.w500)),
                      trailing: Icon(Icons.chevron_right, color: textM),
                      onTap: () => context.push('/debug-log'),
                    ),
                  ),
                ],

                // Privacy policy (required by Google Play + App Store)
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.privacy_tip_outlined, color: kAccent),
                    title: Text('Privacy policy',
                        style: TextStyle(color: textP, fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    trailing: Icon(Icons.open_in_new, color: textM, size: 18),
                    onTap: () => launchUrl(
                      Uri.parse('https://simranchikkala.github.io/tapsense-site/privacy.html'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ),

                // ── Danger zone ──────────────────────────────────
                _SectionHeader('Danger Zone', textS),
                // Fix #1: OutlinedButton.icon with explicit foregroundColor+side
                // so it never picks up kWarning tint in dark mode
                OutlinedButton.icon(
                  onPressed: () => _confirmAction(
                    'Delete all transactions?',
                    'This cannot be undone.',
                    () async {
                      final userId = Supabase.instance.client
                          .auth.currentUser?.id ?? '';
                      await Supabase.instance.client
                          .from('transactions')
                          .delete()
                          .eq('user_id', userId);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('All transactions deleted'),
                            backgroundColor: kAccent,
                          ),
                        );
                      }
                    },
                  ),
                  icon: const Icon(Icons.delete_outline, size: 16,
                      color: kError),
                  label: const Text('Clear All Transactions',
                      style: TextStyle(color: kError)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kError,
                    side: const BorderSide(color: kError),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 12),
                // Required by App Store + Google Play
                ElevatedButton.icon(
                  onPressed: _deletingAccount ? null : _confirmDeleteAccount,
                  icon: _deletingAccount
                      ? const SizedBox(width: 16, height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.person_remove_outlined, size: 16),
                  label: Text(
                      _deletingAccount ? 'Deleting…' : 'Delete Account',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kError,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: kError.withValues(alpha: 0.5),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Permanently deletes your account, transactions, goals, '
                  'categories and wallet history. This cannot be undone.',
                  style: TextStyle(color: textM, fontSize: 11),
                ),
              ],
            ),
    );
  }

  // ── Delete account ─────────────────────────────────────────────────────────
  bool _deletingAccount = false;

  Future<void> _confirmDeleteAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountDialog(),
    );
    if (ok != true || !mounted) return;

    // Grab these now — after sign-out the router rebuilds and this screen's
    // context may already be gone.
    final router    = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    FocusManager.instance.primaryFocus?.unfocus();

    setState(() => _deletingAccount = true);
    final error = await AccountService.deleteAccount();
    if (mounted) setState(() => _deletingAccount = false);

    if (error != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(error), backgroundColor: kError),
      );
      return;
    }
    router.go('/login');
    messenger.showSnackBar(
      const SnackBar(content: Text('Your account has been deleted'),
          backgroundColor: kAccent),
    );
  }

  void _confirmAction(String title, String body, VoidCallback onConfirm) {
    final dark    = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? kSurface : kSurfaceLight;
    final textP   = dark ? kTextPrimary   : kTextPrimaryLight;
    final textS   = dark ? kTextSecondary : kTextSecondaryLight;

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title, style: TextStyle(color: textP)),
        content: Text(body, style: TextStyle(color: textS)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: textS)),
          ),
          TextButton(
            onPressed: () { Navigator.pop(context); onConfirm(); },
            child: const Text('Confirm',
                style: TextStyle(color: kError)),
          ),
        ],
      ),
    );
  }
}

// ── Helper widgets ────────────────────────────────────────────────────────────
class _SectionHeader extends StatelessWidget {
  final String title;
  final Color color;
  const _SectionHeader(this.title, this.color);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 12),
    child: Text(title,
      style: TextStyle(
        color: color, fontSize: 11,
        fontWeight: FontWeight.w700, letterSpacing: 1)),
  );
}

class _Field extends StatelessWidget {
  final String label;
  final TextEditingController ctrl;
  final String hint;
  final bool numeric;
  final ValueChanged<String>? onChanged;
  final Color surface;
  final Color border;
  final Color textP;
  final Color textM;

  const _Field(this.label, this.ctrl, {
    this.hint = '', this.numeric = false, this.onChanged,
    required this.surface, required this.border,
    required this.textP, required this.textM,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label,
        style: TextStyle(
          color: textM, fontSize: 11,
          fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      TextField(
        controller: ctrl,
        onChanged: onChanged,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        style: TextStyle(color: textP),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: textM),
          filled: true,
          fillColor: surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: kAccent),
          ),
        ),
      ),
    ],
  );
}

class _TipTile extends StatelessWidget {
  final String label;
  final String value;
  final Color textP;
  final Color textM;
  const _TipTile(this.label, this.value, this.textP, this.textM);

  @override
  Widget build(BuildContext context) => Column(children: [
    Text(value,
      style: TextStyle(
        color: textP, fontWeight: FontWeight.w700,
        fontSize: 14)),
    Text(label,
      style: TextStyle(color: textM, fontSize: 10)),
  ]);
}

/// Owns its own TextEditingController so it is disposed only after the
/// dialog has fully closed (disposing it earlier caused a red-screen flash).
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();
  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark    = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? kSurface : kSurfaceLight;
    final border  = dark ? kBorder  : kBorderLight;
    final textP   = dark ? kTextPrimary   : kTextPrimaryLight;
    final textS   = dark ? kTextSecondary : kTextSecondaryLight;
    final canDelete = _ctrl.text.trim().toUpperCase() == 'DELETE';

    return AlertDialog(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Delete account?', style: TextStyle(color: textP)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This permanently deletes your TapSense account and all '
            'your data. It cannot be undone.\n\nType DELETE to confirm.',
            style: TextStyle(color: textS),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            textCapitalization: TextCapitalization.characters,
            style: TextStyle(color: textP),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'DELETE',
              hintStyle: TextStyle(color: textS),
              enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: border)),
              focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: kError)),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: textS)),
        ),
        TextButton(
          onPressed: canDelete ? () => Navigator.pop(context, true) : null,
          child: const Text('Delete forever',
              style: TextStyle(color: kError, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}