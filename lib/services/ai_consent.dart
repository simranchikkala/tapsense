// lib/services/ai_consent.dart
//
// Asks once whether the user wants voice notes read by Google Gemini
// (free tier — Google may use the content and people may review it).
//   - null  = not asked yet → treated as "no"
//   - true  = AI on
//   - false = AI off: voice notes still work (fill details by hand),
//             weekly insights still work (built-in summary).
// Changeable any time in Settings → AI.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/services/debug_log.dart';

class AiConsent {
  static const _key = 'ai_consent_v1';
  static const privacyUrl =
      'https://simranchikkala.github.io/tapsense-site/privacy.html';

  /// Listen to this to update switches.
  static final ValueNotifier<bool?> value = ValueNotifier<bool?>(null);

  static bool get granted => value.value == true;

  /// Call once in main.dart before runApp.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      value.value = prefs.getBool(_key);
      dlog('AI', 'consent: ${value.value ?? 'not asked yet'}');
    } catch (e, st) {
      dlogError('AI', e, st);
    }
  }

  static Future<void> set(bool on) async {
    value.value = on;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, on);
    } catch (e, st) {
      dlogError('AI', e, st);
    }
    dlog('AI', 'consent set to $on');
  }

  /// After account deletion / prefs cleared → ask again next time.
  static void reset() => value.value = null;

  static bool _asking = false;

  /// Shows the one-time question if it hasn't been answered yet.
  static Future<void> askIfNeeded(BuildContext context) async {
    if (value.value != null || _asking) return;
    _asking = true;
    try {
      final answer = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AiConsentDialog(),
      );
      await set(answer ?? false);
    } finally {
      _asking = false;
    }
  }
}

class AiConsentDialog extends StatelessWidget {
  const AiConsentDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final dark    = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? kSurface : kSurfaceLight;
    final textP   = dark ? kTextPrimary   : kTextPrimaryLight;
    final textS   = dark ? kTextSecondary : kTextSecondaryLight;

    Widget point(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: kAccent),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text,
                    style: TextStyle(color: textS, fontSize: 13, height: 1.35))),
          ]),
        );

    return AlertDialog(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(children: [
        const Icon(Icons.auto_awesome, color: kAccent),
        const SizedBox(width: 10),
        Expanded(
            child: Text('Use AI for voice notes?',
                style: TextStyle(color: textP, fontSize: 18))),
      ]),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            point(Icons.mic_none,
                'TapSense can send your voice notes to Google Gemini to fill in '
                'the amount, shop and category for you.'),
            point(Icons.visibility_outlined,
                'We use Gemini’s free tier: Google may use this content to improve '
                'its products, and people at Google may review it. Your name and '
                'email are never sent. Avoid saying card numbers or other '
                'sensitive details.'),
            point(Icons.check_circle_outline,
                'Without AI, voice notes and weekly insights still work. '
                'You just fill in the details yourself.'),
            point(Icons.settings_outlined,
                'You can change this any time in Settings → AI.'),
            GestureDetector(
              onTap: () => launchUrl(Uri.parse(AiConsent.privacyUrl),
                  mode: LaunchMode.externalApplication),
              child: const Text('Read the privacy policy',
                  style: TextStyle(
                      color: kAccent,
                      fontSize: 13,
                      decoration: TextDecoration.underline,
                      decorationColor: kAccent)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('No thanks', style: TextStyle(color: textS)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: kAccent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('Use AI'),
        ),
      ],
    );
  }
}