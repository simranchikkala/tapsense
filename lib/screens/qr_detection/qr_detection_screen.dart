// lib/screens/qr_detection/qr_detection_screen.dart
//
// Setup for "QR payment detection": the wallet senses the scan pose, and
// TapSense checks whether a bank / payment app is open at the same time.
//   Android: allow Usage Access (with a clear explanation of what it sees).
//   iPhone:  create a Shortcuts automation that runs TapSense's
//            "Payment app opened" action when the bank app opens.
// Also lets the user allow notifications (needed while TapSense is in the
// background).
//
// Route: /qr-detection   (add to lib/app/router.dart)

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/services/local_notifications.dart';
import 'package:tapsense/services/payment_detector.dart';

class QrDetectionScreen extends StatefulWidget {
  const QrDetectionScreen({super.key});

  @override
  State<QrDetectionScreen> createState() => _QrDetectionScreenState();
}

class _QrDetectionScreenState extends State<QrDetectionScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PaymentDetector.instance.refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from Android Settings / the Shortcuts app → re-check.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      PaymentDetector.instance.refreshStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? kBg : kBgLight;
    final surface = dark ? kSurface : kSurfaceLight;
    final border = dark ? kBorder : kBorderLight;
    final textP = dark ? kTextPrimary : kTextPrimaryLight;
    final textS = dark ? kTextSecondary : kTextSecondaryLight;
    final textM = dark ? kTextMuted : kTextMutedLight;
    final ok = dark ? kSuccess : kSuccessLight;
    final bad = dark ? kError : kErrorLight;

    Widget card(List<Widget> children) => Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: children),
        );

    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: kAccent.withOpacity(0.15), shape: BoxShape.circle),
              child: Text('$n',
                  style: const TextStyle(
                      color: kAccent, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text, style: TextStyle(color: textS, fontSize: 13))),
          ]),
        );

    final android = Platform.isAndroid;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: BackButton(color: textP),
        title: Text('QR payment detection',
            style: TextStyle(
                color: textP, fontSize: 20, fontWeight: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          card([
            Text('How it works',
                style: TextStyle(
                    color: textP, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
                'When you raise your phone to scan a QR code, your TapSense wallet '
                'senses it. If a bank or payment app is open within '
                '${PaymentDetector.window.inSeconds} seconds, TapSense adds a '
                '"QR payment" to your review list so you can add the amount — '
                'or just hold the wallet button and say it.',
                style: TextStyle(color: textS, fontSize: 13)),
          ]),

          if (android)
            ValueListenableBuilder<bool>(
              valueListenable: PaymentDetector.instance.usageAccess,
              builder: (_, granted, __) => card([
                Row(children: [
                  Icon(granted ? Icons.check_circle : Icons.error_outline,
                      color: granted ? ok : bad, size: 20),
                  const SizedBox(width: 8),
                  Text(granted ? 'Usage access allowed' : 'Usage access needed',
                      style: TextStyle(
                          color: textP, fontSize: 15, fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 10),
                // Prominent disclosure (Google Play User Data policy)
                Text(
                    'TapSense uses Android\'s Usage Access only to see which app '
                    'was opened around the time your wallet senses a QR scan — '
                    'for example "DBS PayLah!" at 12:41. It never sees what you '
                    'do inside any app, your balances or your payments, and '
                    'this information stays on your phone.',
                    style: TextStyle(color: textS, fontSize: 13)),
                const SizedBox(height: 12),
                if (!granted) ...[
                  step(1, 'Tap the button below.'),
                  step(2, 'Find TapSense in the list and turn on "Permit usage access".'),
                  step(3, 'Come back here — this card turns green.'),
                  const SizedBox(height: 6),
                ],
                SizedBox(
                  width: double.infinity,
                  child: granted
                      ? OutlinedButton(
                          onPressed: PaymentDetector.instance.openUsageAccessSettings,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: textM,
                            side: BorderSide(color: border),
                          ),
                          child: const Text('Turn off in Settings'),
                        )
                      : ElevatedButton(
                          onPressed: PaymentDetector.instance.openUsageAccessSettings,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kAccent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          child: const Text('Allow usage access'),
                        ),
                ),
              ]),
            )
          else
            ValueListenableBuilder<DateTime?>(
              valueListenable: PaymentDetector.instance.lastIosSignal,
              builder: (_, last, __) => card([
                Row(children: [
                  Icon(last != null ? Icons.check_circle : Icons.error_outline,
                      color: last != null ? ok : bad, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        last != null
                            ? 'Shortcut working'
                            : 'Set up a Shortcuts automation',
                        style: TextStyle(
                            color: textP, fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                ]),
                if (last != null) ...[
                  const SizedBox(height: 4),
                  Text('Last signal: ${DateFormat('d MMM, h:mm:ss a').format(last)}',
                      style: TextStyle(color: textM, fontSize: 12)),
                ],
                const SizedBox(height: 10),
                Text(
                    'iPhones don\'t let apps see which other app is open, so a '
                    'Shortcuts automation tells TapSense when you open your bank app.',
                    style: TextStyle(color: textS, fontSize: 13)),
                const SizedBox(height: 12),
                step(1, 'Open the Shortcuts app → Automation tab → + (New Automation).'),
                step(2, 'Choose "App", pick your bank / payment apps, tick "Is Opened" only.'),
                step(3, 'Choose "Run Immediately" (iOS shows a small banner each time — that\'s normal).'),
                step(4, 'Tap "New Blank Automation" → Add Action → search "TapSense" → '
                    '"Payment app opened". Optionally type the app\'s name in it.'),
                step(5, 'Tap Done. Open your bank app once, then come back here — '
                    'this card should say "Shortcut working".'),
              ]),
            ),

          card([
            Text('Notifications',
                style: TextStyle(
                    color: textP, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
                'You\'ll usually be in your bank app when a QR payment is detected, '
                'so TapSense sends a phone notification. Allow notifications to see it.',
                style: TextStyle(color: textS, fontSize: 13)),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: LocalNotifications.requestPermission,
                style: OutlinedButton.styleFrom(
                  foregroundColor: kAccent,
                  side: const BorderSide(color: kAccent),
                ),
                child: const Text('Allow notifications'),
              ),
            ),
          ]),

          card([
            Text('Test it',
                style: TextStyle(
                    color: textP, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
                'With the wallet connected: open your bank app, raise the phone as '
                'if scanning a QR, then come back. A "QR payment" should be waiting '
                'on Home. No wallet yet? Use Wallet Activity → ⚗ → "Simulate payment '
                'app opened", then "Simulate scan pose".',
                style: TextStyle(color: textS, fontSize: 13)),
          ]),
        ],
      ),
    );
  }
}