import 'package:flutter/material.dart';
import 'package:tapsense/app/theme.dart';

class PasswordRules {
  static const minLength = 8;

  static List<(String, bool)> check(String p) => [
        ('At least $minLength characters', p.length >= minLength),
        ('At least one letter', RegExp(r'[A-Za-z]').hasMatch(p)),
        ('At least one number', RegExp(r'\d').hasMatch(p)),
      ];

  static bool isValid(String p) => check(p).every((r) => r.$2);

  static const summary =
      'Use at least $minLength characters, with a letter and a number.';
}

class PasswordChecklist extends StatelessWidget {
  const PasswordChecklist({super.key, required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ok = dark ? kSuccess : kSuccessLight;
    final muted = dark ? kTextMuted : kTextMutedLight;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: PasswordRules.check(password).map((r) {
          final met = r.$2;
          return Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(children: [
              Icon(met ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 14, color: met ? ok : muted),
              const SizedBox(width: 6),
              Text(r.$1,
                  style: TextStyle(color: met ? ok : muted, fontSize: 12)),
            ]),
          );
        }).toList(),
      ),
    );
  }
}