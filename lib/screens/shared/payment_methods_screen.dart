import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../services/chip_payment_service.dart';
import '../../widgets/glass_nav_button.dart';

/// Clean, zero-dummy Payment Methods info screen displaying live supported
/// checkout channels on Ngam (Counter/Cash + CHIP DuitNow QR, FPX, Card when enabled).
class PaymentMethodsScreen extends StatelessWidget {
  const PaymentMethodsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onlineEnabled = ChipPaymentService.onlinePaymentEnabled;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBg = isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.white.withValues(alpha: 0.92);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        GlassNavButton.safeNavBack(context, fallbackRoute: '/tab/profile');
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    GlassNavButton.back(
                      context: context,
                      isDark: isDark,
                      size: 44,
                      iconSize: 20,
                      fallbackRoute: '/tab/profile',
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'payment_methods.title'.tr(),
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    Text(
                      'payment_methods.subtitle'.tr(),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildChannelCard(
                      icon: HugeIcons.strokeRoundedCash01,
                      accent: const Color(0xFF10B981),
                      title: 'payment_methods.counter_title'.tr(),
                      desc: 'payment_methods.counter_desc'.tr(),
                      statusLabel: 'payment_methods.status_active'.tr(),
                      isActive: true,
                      cardBg: cardBg,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                    const SizedBox(height: 12),
                    _buildChannelCard(
                      icon: HugeIcons.strokeRoundedQrCode,
                      accent: const Color(0xFFED0058),
                      title: 'payment_methods.duitnow_title'.tr(),
                      desc: 'payment_methods.duitnow_desc'.tr(),
                      statusLabel: onlineEnabled
                          ? 'payment_methods.status_active'.tr()
                          : 'payment_methods.status_soon'.tr(),
                      isActive: onlineEnabled,
                      cardBg: cardBg,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                    const SizedBox(height: 12),
                    _buildChannelCard(
                      icon: HugeIcons.strokeRoundedBank,
                      accent: const Color(0xFF0EA5E9),
                      title: 'payment_methods.fpx_title'.tr(),
                      desc: 'payment_methods.fpx_desc'.tr(),
                      statusLabel: onlineEnabled
                          ? 'payment_methods.status_active'.tr()
                          : 'payment_methods.status_soon'.tr(),
                      isActive: onlineEnabled,
                      cardBg: cardBg,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                    const SizedBox(height: 12),
                    _buildChannelCard(
                      icon: HugeIcons.strokeRoundedCreditCard,
                      accent: const Color(0xFF6366F1),
                      title: 'payment_methods.card_title'.tr(),
                      desc: 'payment_methods.card_desc'.tr(),
                      statusLabel: onlineEnabled
                          ? 'payment_methods.status_active'.tr()
                          : 'payment_methods.status_soon'.tr(),
                      isActive: onlineEnabled,
                      cardBg: cardBg,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF10B981).withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedShieldEnergy,
                            color: Color(0xFF10B981),
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'payment_methods.security_note'.tr(),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChannelCard({
    required dynamic icon,
    required Color accent,
    required String title,
    required String desc,
    required String statusLabel,
    required bool isActive,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Center(
              child: HugeIcon(icon: icon, color: accent, size: 22),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (isActive
                                ? const Color(0xFF10B981)
                                : const Color(0xFFF59E0B))
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          color: isActive
                              ? const Color(0xFF10B981)
                              : const Color(0xFFF59E0B),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  desc,
                  style: TextStyle(
                    color: textSecondary,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
