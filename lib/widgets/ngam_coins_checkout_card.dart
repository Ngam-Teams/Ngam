import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import '../services/ngam_coins_service.dart';
import '../utils/ngam_surface_tokens.dart';

/// Reusable Shopee-style "Use Ngam Coins" checkout toggle card.
///
/// Automatically reads the live [NgamCoinsService.balanceNotifier], computes
/// policy-safe redemption (100 Coins = RM 1.00, max 10% of subtotal, max RM 5.00),
/// and notifies the parent checkout screen when toggled.
class NgamCoinsCheckoutCard extends StatelessWidget {
  final bool isDark;
  final double orderSubtotal;
  final double? payableAfterVoucher;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const NgamCoinsCheckoutCard({
    super.key,
    required this.isDark,
    required this.orderSubtotal,
    this.payableAfterVoucher,
    required this.enabled,
    required this.onChanged,
  });

  static const Color _coinGold = Color(0xFFF59E0B);
  static const Color _coinAmberDeep = Color(0xFFD97706);

  @override
  Widget build(BuildContext context) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return ValueListenableBuilder<int>(
      valueListenable: NgamCoinsService.balanceNotifier,
      builder: (context, availableCoins, _) {
        final calc = NgamCoinsService.calculateCheckoutRedemption(
          availableCoins: availableCoins,
          orderSubtotal: orderSubtotal,
          payableAfterVoucher: payableAfterVoucher,
        );
        final bool canToggle = calc.canRedeem;
        final bool isActive = enabled && canToggle;

        final String subtitle;
        if (availableCoins <= 0) {
          subtitle = 'coins.checkout_no_coins'.tr();
        } else if (!canToggle) {
          subtitle = 'coins.checkout_min_subtotal'.tr();
        } else if (isActive) {
          subtitle = 'coins.checkout_applied_desc'.tr(
            args: [
              '${calc.redeemableCoins}',
              calc.discountRm.toStringAsFixed(2),
            ],
          );
        } else {
          subtitle = 'coins.checkout_redeem_desc'.tr(
            args: [
              '${calc.redeemableCoins}',
              calc.discountRm.toStringAsFixed(2),
            ],
          );
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
          decoration: BoxDecoration(
            color: isActive
                ? _coinGold.withValues(alpha: isDark ? 0.12 : 0.10)
                : NgamSurfaceTokens.cardBg(isDark),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isActive
                  ? _coinGold.withValues(alpha: 0.45)
                  : NgamSurfaceTokens.divider(isDark),
              width: isActive ? 1.15 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: canToggle
                      ? const LinearGradient(
                          colors: [_coinGold, _coinAmberDeep],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : null,
                  color: canToggle
                      ? null
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCoins01,
                    size: 19,
                    color: canToggle
                        ? Colors.white
                        : (isDark ? Colors.white38 : Colors.black38),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'coins.checkout_toggle_title'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: canToggle ? textPrimary : textSecondary,
                            ),
                          ),
                        ),
                        if (availableCoins > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _coinGold.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: Text(
                              'coins.balance_chip'.tr(args: ['$availableCoins']),
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isDark ? _coinGold : _coinAmberDeep,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        height: 1.3,
                        fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                        color: isActive
                            ? (isDark ? const Color(0xFF34D399) : const Color(0xFF047857))
                            : textSecondary,
                      ),
                    ),
                    if (calc.isCappedByPolicy && canToggle) ...[
                      const SizedBox(height: 2),
                      Text(
                        'coins.checkout_cap_note'.tr(),
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          color: textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoSwitch(
                value: isActive,
                activeTrackColor: _coinGold,
                onChanged: canToggle ? onChanged : null,
              ),
            ],
          ),
        );
      },
    );
  }
}
