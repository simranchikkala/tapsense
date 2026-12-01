// lib/services/app_notifications.dart
//
// In-app notifications for TapSense.
// Each call:
//   1. saves a row to Supabase `wallet_notifications` (shown in Wallet Activity → Notifications)
//   2. shows the in-app banner at the top of the screen
//   3. bumps [changes] so open screens refresh
//
// Call the helper that matches what happened, e.g.
//   AppNotifications.qrScanned('Hawker Centre');
//   AppNotifications.voiceLogRecorded('S\$6.50 at Hawker Centre');
//   AppNotifications.categoryOverBudget('Food', spent: 120, cap: 100);
// Device taps are recorded automatically by WalletActivity.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'debug_log.dart';
import 'fcm_service.dart';
import 'local_notifications.dart';

class AppNotifications {
  AppNotifications._();

  /// Increments whenever a notification is added (listen to refresh lists/badges).
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// [route]: where tapping the phone notification goes (when the app is in
  /// the background a system notification is shown instead of the banner).
  static Future<void> notify(
    String title, {
    String body = '',
    bool showBanner = true,
    String? route,
  }) async {
    dlog('NOTIF', body.isEmpty ? title : '$title — $body');
    if (LocalNotifications.appInBackground) {
      await LocalNotifications.show(title, body, route: route ?? '/wallet-events');
    } else if (showBanner) {
      // A banner problem must never stop saving the notification / buzzing.
      try {
        FcmService.showBanner(title, body: body);
      } catch (e, st) {
        dlogError('NOTIF', e, st);
      }
    }

    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await Supabase.instance.client.from('wallet_notifications').insert({
        'user_id': uid,
        'title': title,
        'body': body,
        'read': false,
      });
      changes.value++;
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }

  // ── The four TapSense notification types ──────────────────────────────────

  static Future<void> deviceTapped() => notify(
        'Device tapped by card activation',
        body: 'Your TapSense wallet detected a card tap.',
      );

  static Future<void> voiceLogRecorded(String summary) => notify(
        'Voice log recorded',
        body: summary,
        route: '/voice-review',
      );

  /// Wallet scan pose + a payment app open → probably a QR payment.
  static Future<void> qrPaymentDetected(String? appLabel) => notify(
        'QR payment detected',
        body: '${appLabel != null ? 'Paid in $appLabel? ' : ''}'
            'Tap to add details, or hold your wallet button and say the amount.',
        route: '/voice-review',
      );

  /// BudgetService.checkAndNotify already shows its own banner, so this one
  /// only saves the notification unless [showBanner] is true.
  static Future<void> categoryOverBudget(
    String category, {
    required double spent,
    required double cap,
    bool showBanner = false,
  }) =>
      notify(
        'Category over budget',
        body: '$category: S\$${spent.toStringAsFixed(2)} of '
            'S\$${cap.toStringAsFixed(2)} used.',
        showBanner: showBanner,
      );

  static Future<void> walletBatteryLow(int pct) => notify(
        'Wallet battery low',
        body: 'Your TapSense wallet is at $pct%. Charge it with USB-C soon.',
      );

    static Future<void> qrScanned(String merchant, {String? appLabel}) => notify(
        'QR scanned',
        body: '${merchant.isEmpty ? 'Payment QR scanned' : 'Paying $merchant'}'
            '${appLabel != null ? ' in $appLabel' : ''}. '
            'Confirm it in TapSense after paying.',
        route: '/voice-review',
      );
}