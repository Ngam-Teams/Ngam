import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Helper + Live UI checklist for Supabase Auth password requirements:
/// - Minimum 8 characters
/// - Lowercase letter (a-z)
/// - Uppercase letter (A-Z)
/// - Digit (0-9)
class PasswordRequirements {
  static bool hasMinLength(String p) => p.length >= 8;
  static bool hasLowercase(String p) => RegExp(r'[a-z]').hasMatch(p);
  static bool hasUppercase(String p) => RegExp(r'[A-Z]').hasMatch(p);
  static bool hasDigit(String p) => RegExp(r'[0-9]').hasMatch(p);

  static bool isValid(String p) =>
      hasMinLength(p) && hasLowercase(p) && hasUppercase(p) && hasDigit(p);
}

class PasswordStrengthChecklist extends StatelessWidget {
  final TextEditingController controller;
  final bool isDark;

  const PasswordStrengthChecklist({
    super.key,
    required this.controller,
    this.isDark = true,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final pw = value.text;
        if (pw.isEmpty) return const SizedBox.shrink();

        final rules = [
          ('auth.pw_rule_min8'.tr(), PasswordRequirements.hasMinLength(pw)),
          ('auth.pw_rule_lower'.tr(), PasswordRequirements.hasLowercase(pw)),
          ('auth.pw_rule_upper'.tr(), PasswordRequirements.hasUppercase(pw)),
          ('auth.pw_rule_digit'.tr(), PasswordRequirements.hasDigit(pw)),
        ];

        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            children: rules.map((r) {
              final ok = r.$2;
              final color = ok ? const Color(0xFF22C55E) : const Color(0xFFEF4444);
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                    size: 15,
                    color: color,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    r.$1,
                    style: TextStyle(
                      color: color,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        );
      },
    );
  }
}
