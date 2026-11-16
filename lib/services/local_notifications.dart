// lib/services/local_notifications.dart
//
// Phone notifications shown BY THE APP ITSELF (no server, no APNs), so they
// work on a free-Apple-ID iPhone too. Used when TapSense is in the background,
// e.g. a QR payment is detected while the bank app is in front.
// Tapping one opens TapSense at the given route (e.g. /voice-review).
//
// Requires: flutter_local_notifications ^19 (+ Android core library
// desugaring, see setup notes). Init once in main():
//   await LocalNotifications.init();
// and after runApp():  LocalNotifications.handleLaunchTap();

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';

import 'debug_log.dart';
import 'fcm_service.dart';

class LocalNotifications {
  LocalNotifications._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static int _nextId = 1000;

  static const _channelId = 'tapsense_alerts';
  static const _channelName = 'TapSense alerts';
  static const _channelDesc =
      'QR payments detected, wallet voice logs and wallet battery.';

  /// True when TapSense isn't the app in front.
  static bool get appInBackground {
    final s = WidgetsBinding.instance.lifecycleState;
    return s != null && s != AppLifecycleState.resumed;
  }

  static Future<void> init() async {
    if (kIsWeb || _ready) return;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // Permission is asked by FcmService/PushService already; don't ask twice.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (r) => _openRoute(r.payload),
      );
      _ready = true;
      dlog('NOTIF', 'local notifications ready');
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }

  /// If the app was started by tapping a notification, go to its route.
  static Future<void> handleLaunchTap() async {
    if (!_ready) return;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true) {
        // Wait for the first frame so the router exists.
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => _openRoute(details!.notificationResponse?.payload));
      }
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }

  /// Ask for notification permission (Android 13+ / iOS) if not yet granted.
  static Future<void> requestPermission() async {
    if (!_ready) return;
    try {
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (Platform.isIOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }

  static Future<void> show(String title, String body, {String? route}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        _nextId++,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDesc,
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
          ),
        ),
        payload: route,
      );
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }

  static void _openRoute(String? route) {
    if (route == null || route.isEmpty) return;
    final ctx = FcmService.navigatorKey.currentContext;
    if (ctx == null) {
      dlog('NOTIF', 'tap: router not ready, could not open $route');
      return;
    }
    try {
      GoRouter.of(ctx).push(route);
    } catch (e, st) {
      dlogError('NOTIF', e, st);
    }
  }
}