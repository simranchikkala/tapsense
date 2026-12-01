// lib/services/payment_detector.dart
//
// QR payment detection without scanning in TapSense:
//   wallet event 0x05 "scan pose" (IMU: phone raised to scan a QR)
//   + a bank / payment app in front within ±45 s
//   = probably a QR payment → QR draft in the review queue, notification
//     ("tap to add details, or say the amount on your wallet"), budget buzz.
// No payment app in that window → dropped silently (Debug log only).
// Repeat scan poses within 45 s are ignored (the firmware also debounces).
//
// How "a payment app is in front" is known:
//   Android: Usage Access (user allows it once in Settings) → MainActivity
//            channel tapsense/apps.foregroundAppsSince. App names/times only.
//   iOS:     a Shortcuts automation "When <bank app> is opened → Payment app
//            opened (TapSense)" runs the App Intent in AppDelegate.swift, which
//            stores the time in UserDefaults (read here via shared_preferences).
//
// Start once in main():  PaymentDetector.instance.start();

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_notifications.dart';
import 'bluetooth_service.dart';
import 'debug_log.dart';
import 'payment_apps.dart';
import 'transaction_service.dart';
import 'voice_drafts.dart';
import 'wallet_activity.dart';

class _AppHit {
  _AppHit(this.label, this.at, {this.package});
  final String label;
  final DateTime at;
  final String? package;
}

class PaymentDetector {
  PaymentDetector._();
  static final PaymentDetector instance = PaymentDetector._();

  /// How far apart the scan pose and the payment app opening may be.
  static const Duration window = Duration(seconds: 45);

  /// Ignore further scan poses for this long after one is handled.
  static const Duration cooldown = Duration(seconds: 45);

  static const _channel = MethodChannel('tapsense/apps');

  // Written by the iOS App Intent (AppDelegate.swift) as "flutter.<key>".
  static const iosTimeKey = 'tapsense_ios_payapp_opened_ms';
  static const iosNameKey = 'tapsense_ios_payapp_name';

  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Android: Usage Access granted?
  final ValueNotifier<bool> usageAccess = ValueNotifier<bool>(false);

  /// iOS: last time the Shortcuts automation reported a payment app opening.
  final ValueNotifier<DateTime?> lastIosSignal = ValueNotifier<DateTime?>(null);

  StreamSubscription<WalletEvent>? _sub;
  DateTime? _lastPose;
  bool _watching = false;

  // Debug: "Simulate payment app opened".
  DateTime? _debugOpenedAt;
  String? _debugLabel;

  void start() {
    if (!supported) return;
    _sub ??= walletBluetooth.events.listen((e) {
      if (e.type == WalletEventType.scanPose) onScanPose(e.timestamp);
    });
    refreshStatus();
  }

  Future<void> refreshStatus() async {
    try {
      if (Platform.isAndroid) {
        usageAccess.value =
            await _channel.invokeMethod<bool>('hasUsageAccess') ?? false;
      } else if (Platform.isIOS) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final ms = prefs.getInt(iosTimeKey);
        lastIosSignal.value =
            ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
      }
    } catch (e, st) {
      dlogError('QR_DETECT', e, st);
    }
  }

  Future<void> openUsageAccessSettings() async {
    try {
      await _channel.invokeMethod<bool>('openUsageAccessSettings');
    } catch (e, st) {
      dlogError('QR_DETECT', e, st);
    }
  }

  /// Debug menu: pretend a payment app was just opened.
  void debugSimulatePaymentAppOpened([String label = 'Test bank app']) {
    _debugOpenedAt = DateTime.now();
    _debugLabel = label;
    dlog('QR_DETECT', 'SIMULATED payment app opened: $label');
  }

  // ── Scan pose ───────────────────────────────────────────────────────────────

  Future<void> onScanPose(DateTime poseAt) async {
    final last = _lastPose;
    if (last != null && poseAt.difference(last) < cooldown) {
      dlog('QR_DETECT', 'scan pose ignored (repeat within ${cooldown.inSeconds} s)');
      return;
    }
    _lastPose = poseAt;
    if (_watching) return;
    _watching = true;
    dlog('QR_DETECT', 'scan pose — looking for a payment app (±${window.inSeconds} s)');
    try {
      final from = poseAt.subtract(window);
      final deadline = poseAt.add(window);
      while (true) {
        final hit = await _findPaymentApp(from, DateTime.now());
        if (hit != null) {
          await _onMatch(poseAt, hit);
          return;
        }
        if (DateTime.now().isAfter(deadline)) {
          dlog('QR_DETECT', 'no payment app within the window — dropped');
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    } catch (e, st) {
      dlogError('QR_DETECT', e, st);
    } finally {
      _watching = false;
    }
  }

  Future<_AppHit?> _findPaymentApp(DateTime from, DateTime to) async {
    bool inWindow(DateTime t) => !t.isBefore(from) && !t.isAfter(to);

    final dbg = _debugOpenedAt;
    if (dbg != null && inWindow(dbg)) return _AppHit(_debugLabel ?? 'Payment app', dbg);

    if (Platform.isAndroid) {
      if (!usageAccess.value) {
        await refreshStatus();
        if (!usageAccess.value) {
          dlog('QR_DETECT', 'Usage Access not allowed — cannot check for a payment app');
          return null;
        }
      }
      final raw = await _channel.invokeMethod<List<dynamic>>(
              'foregroundAppsSince', {'sinceMs': from.millisecondsSinceEpoch}) ??
          [];
      _AppHit? best;
      final remembered = PaymentApps.saved.value?.package;
      for (final e in raw) {
        final m = Map<String, dynamic>.from(e as Map);
        final pkg = m['package'] as String;
        final label = m['label'] as String? ?? pkg;
        final at = DateTime.fromMillisecondsSinceEpoch((m['timeMs'] as num).toInt());
        if (!inWindow(at)) continue;
        final isPay = pkg == remembered ||
            PaymentApps.looksLikePaymentApp(InstalledApp(package: pkg, label: label));
        if (!isPay) continue;
        if (best == null || at.isAfter(best.at)) best = _AppHit(label, at, package: pkg);
      }
      return best;
    }

    if (Platform.isIOS) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload(); // the App Intent writes from native code
      final ms = prefs.getInt(iosTimeKey);
      if (ms == null) return null;
      final at = DateTime.fromMillisecondsSinceEpoch(ms);
      lastIosSignal.value = at;
      if (!inWindow(at)) return null;
      return _AppHit(prefs.getString(iosNameKey) ?? 'Payment app', at);
    }
    return null;
  }

  // ── Matched ─────────────────────────────────────────────────────────────────

  Future<void> _onMatch(DateTime poseAt, _AppHit hit) async {
    dlog('QR_DETECT', 'QR payment detected: ${hit.label}');
    WalletActivity.instance
        .record(type: 'qrPayment', label: 'QR payment detected (${hit.label})');
        // Already drafted by the in-app scanner? Don't make a duplicate.
    final alreadyDrafted = VoiceDrafts.instance.drafts.value.any((d) =>
        d.isQr &&
        poseAt.difference(d.recordedAt).abs() < const Duration(minutes: 3));
    if (alreadyDrafted) {
      dlog('QR_DETECT', 'draft already exists from in-app scan — skipped');
      await _buzzByBudget();
      return;
    }
    await VoiceDrafts.instance.add(VoiceDraft(
      id: 'qr_${poseAt.millisecondsSinceEpoch}',
      recordedAt: poseAt,
      kind: 'qr',
      paymentMode: 'sgqr',
      appLabel: hit.label,
    ));
    await AppNotifications.qrPaymentDetected(hit.label);
    await _buzzByBudget();
  }

  /// The amount isn't known yet, so buzz by this month's overall budget use
  /// (normal / near limit / over). The category buzz happens on confirm.
  Future<void> _buzzByBudget() async {
    if (!walletBluetooth.isConnected) return;
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('budget')
          .eq('id', uid)
          .maybeSingle();
      final budget = (profile?['budget'] as num?)?.toDouble() ?? 0;
      if (budget <= 0) {
        await walletBluetooth.sendBuzzLevel(WalletBluetooth.kBuzzNormal);
        return;
      }
      final byCat = await TransactionService.monthTotalByCategory(uid);
      final spent = byCat.values.fold<double>(0, (s, v) => s + (v as num).toDouble().abs());
      await walletBluetooth.sendBuzzForBudget(spent / budget);
    } catch (e, st) {
      dlogError('QR_DETECT', e, st);
      await walletBluetooth.sendBuzzLevel(WalletBluetooth.kBuzzNormal);
    }
  }
}