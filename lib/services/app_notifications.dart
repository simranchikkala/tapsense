// lib/services/app_notifications.dart
//
// In-app notifications for TapSense.
// Each call:
//   1. posts a phone notification (shade / lock screen), app open or not
//   2. shows the in-app banner at the top of the screen when the app is open
//   3. saves a row to Supabase `wallet_notifications` (Wallet Activity → Notifications)
//   4. bumps [changes] so open screens refresh
//
// Device taps are recorded automatically by WalletActivity.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'currency_service.dart';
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
    // Always post a phone notification (notification shade / lock screen),
    // whether TapSense is open or not. The in-app banner is extra.
    await LocalNotifications.show(title, body, route: route ?? '/wallet-events');
    if (!LocalNotifications.appInBackground && showBanner) {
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
        body: '$category: ${Currency.format(spent)} of '
            '${Currency.format(cap)} used.',
        showBanner: showBanner,
      );

  /// Near / over a category budget or the monthly budget.
  /// BudgetService shows its own coloured in-app banner, so no banner here.
  static Future<void> budgetAlert(String title, String body) =>
      notify(title, body: body, showBanner: false, route: '/insights');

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