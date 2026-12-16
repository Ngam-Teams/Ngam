import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mutedText = dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    const green = Color(0xFF10B981);
    const amber = Color(0xFFF59E0B);
    const red = Color(0xFFEF4444);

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

        final passed = rules.where((r) => r.$2).length;
        final bool allOk = passed == rules.length;
        final String strengthText = allOk
            ? 'auth.pw_strength_strong'.tr()
            : (passed >= 2 ? 'auth.pw_strength_medium'.tr() : 'auth.pw_strength_weak'.tr());
        final Color strengthColor = allOk ? green : (passed >= 2 ? amber : red);

        return Padding(
          padding: const EdgeInsets.only(top: 10, left: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row 1: Password strength: weak / medium / strong
              Row(
                children: [
                  HugeIcon(
                    icon: allOk
                        ? HugeIcons.strokeRoundedTick02
                        : HugeIcons.strokeRoundedCancel01,
                    size: 14,
                    color: allOk ? green : mutedText,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${'auth.pw_strength_label'.tr()} ',
                    style: TextStyle(
                      color: mutedText,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    strengthText,
                    style: TextStyle(
                      color: strengthColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              // Vertical list of rules (clean Pic 2 style)
              ...rules.map((r) {
                final ok = r.$2;
                final color = ok ? green : mutedText;
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: ok
                            ? HugeIcons.strokeRoundedTick02
                            : HugeIcons.strokeRoundedCancel01,
                        size: 14,
                        color: ok ? green : red,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          r.$1,
                          style: TextStyle(
                            color: color,
                            fontSize: 12,
                            fontWeight: ok ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      },
    );
  }
}
