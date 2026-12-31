import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import '../screens/receipt/my_receipts_screen.dart';
import '../screens/shared/voucher_screen.dart';
import '../services/ereceipt_service.dart';
import '../services/ngam_coins_service.dart';
import '../utils/ngam_surface_tokens.dart';
import 'glass_box.dart';

/// Modern Shopee-style Ngam Coins Wallet Hub.
///
/// Displays live coin balance, RM equivalent value, quick actions (Vouchers,
/// Receipts, How It Works), recent coin ledger activity, and an optional
/// compact NgamPay Coming Soon card when online top-up/wallet is disabled.
class NgamCoinsWalletView extends StatefulWidget {
  final bool showNgamPayComingSoon;
  final EdgeInsetsGeometry padding;

  const NgamCoinsWalletView({
    super.key,
    this.showNgamPayComingSoon = false,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 36),
  });

  @override
  State<NgamCoinsWalletView> createState() => _NgamCoinsWalletViewState();
}

class _NgamCoinsWalletViewState extends State<NgamCoinsWalletView> {
  static const Color _coinGold = Color(0xFFF59E0B);
  static const Color _coinAmberDeep = Color(0xFFD97706);
  static const Color _emerald = Color(0xFF10B981);

  @override
  void initState() {
    super.initState();
    _syncWallet();
  }

  Future<void> _syncWallet() async {
    await NgamCoinsService.init(forceRefresh: true);
    // Sync paid orders & bookings so any newly completed transactions auto-credit coins.
    try {
      await EreceiptService.fetchMergedReceipts();
    } catch (_) {}
  }

  String _formatNumber(int value) {
    return NumberFormat('#,##0').format(value);
  }

  String _formatTxDate(dynamic raw) {
    final dt = DateTime.tryParse((raw ?? '').toString())?.toLocal();
    if (dt == null) return '';
    return DateFormat('dd MMM yyyy, h:mm a').format(dt);
  }

  String _resolveTxTitle(Map<String, dynamic> tx) {
    final raw = (tx['title'] ?? '').toString().trim();
    if (raw.isNotEmpty) return raw;
    final type = (tx['type'] ?? '').toString().toLowerCase();
    switch (type) {
      case 'earn_order':
        return 'coins.tx_earn_order'.tr();
      case 'earn_booking':
        return 'coins.tx_earn_booking'.tr();
      case 'earn_receipt':
        return 'coins.tx_earn_receipt'.tr();
      case 'redeem_checkout':
        return 'coins.tx_redeem_checkout'.tr();
      case 'refund_checkout':
        return 'coins.tx_refund_checkout'.tr();
      case 'bonus':
        return 'coins.tx_bonus'.tr();
      case 'expire':
        return 'coins.tx_expire'.tr();
      default:
        return 'coins.brand_name'.tr();
    }
  }

  void _showHowItWorksSheet(BuildContext context, bool isDark) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final sheetBg = isDark ? const Color(0xFF14181F) : Colors.white;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.of(ctx).padding.bottom + 24,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black12,
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [_coinGold, _coinAmberDeep],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedCoins01,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'coins.how_it_works_title'.tr(),
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                          ),
                          Text(
                            'coins.how_it_works_subtitle'.tr(),
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _buildRuleTile(
                  isDark: isDark,
                  icon: HugeIcons.strokeRoundedSparkles,
                  accent: _emerald,
                  title: 'coins.rule_earn_title'.tr(),
                  subtitle: 'coins.rule_earn_desc'.tr(),
                ),
                const SizedBox(height: 10),
                _buildRuleTile(
                  isDark: isDark,
                  icon: HugeIcons.strokeRoundedCoins02,
                  accent: _coinGold,
                  title: 'coins.rule_rate_title'.tr(),
                  subtitle: 'coins.rule_rate_desc'.tr(),
                ),
                const SizedBox(height: 10),
                _buildRuleTile(
                  isDark: isDark,
                  icon: HugeIcons.strokeRoundedShield01,
                  accent: const Color(0xFF38BDF8),
                  title: 'coins.rule_cap_title'.tr(),
                  subtitle: 'coins.rule_cap_desc'.tr(),
                ),
                const SizedBox(height: 10),
                _buildRuleTile(
                  isDark: isDark,
                  icon: HugeIcons.strokeRoundedClock01,
                  accent: const Color(0xFFA855F7),
                  title: 'coins.rule_expiry_title'.tr(),
                  subtitle: 'coins.rule_expiry_desc'.tr(),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _coinGold,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: Text(
                      'coins.got_it'.tr(),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRuleTile({
    required bool isDark,
    required dynamic icon,
    required Color accent,
    required String title,
    required String subtitle,
  }) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Center(
              child: HugeIcon(icon: icon, color: accent, size: 18),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    height: 1.4,
                    color: textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return RefreshIndicator(
      color: _coinGold,
      onRefresh: _syncWallet,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: widget.padding,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeroCoinsCard(context, isDark),
                const SizedBox(height: 16),
                _buildQuickActionsRow(context, isDark),
                const SizedBox(height: 20),
                _buildActivityHeader(isDark, textPrimary, textSecondary),
                const SizedBox(height: 10),
                _buildTransactionsList(isDark, textPrimary, textSecondary),
                if (widget.showNgamPayComingSoon) ...[
                  const SizedBox(height: 20),
                  _buildNgamPayComingSoonBanner(isDark, textPrimary, textSecondary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCoinsCard(BuildContext context, bool isDark) {
    return ValueListenableBuilder<int>(
      valueListenable: NgamCoinsService.balanceNotifier,
      builder: (context, balance, _) {
        final rmVal = NgamCoinsService.coinsToRm(balance);
        return GlassContainer(
          useOwnLayer: true,
          quality: GlassQuality.standard,
          shape: const LiquidRoundedSuperellipse(borderRadius: 28.0),
          settings: LiquidGlassSettings(
            thickness: 0.1,
            blur: 14,
            refractiveIndex: 1.0,
            glassColor: Colors.transparent,
            lightAngle: 45.0,
            lightIntensity: isDark ? 0.14 : 0.25,
            ambientStrength: 1.0,
            saturation: 1.0,
            chromaticAberration: 0.0,
          ),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        const Color(0xFF231B0E),
                        const Color(0xFF151821),
                      ]
                    : [
                        const Color(0xFFFFFBEB),
                        const Color(0xFFFEF3C7),
                      ],
              ),
              border: Border.all(
                color: _coinGold.withValues(alpha: isDark ? 0.35 : 0.45),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: _coinGold.withValues(alpha: isDark ? 0.12 : 0.18),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [_coinGold, _coinAmberDeep],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(13),
                        boxShadow: [
                          BoxShadow(
                            color: _coinGold.withValues(alpha: 0.35),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedCoins01,
                          color: Colors.white,
                          size: 21,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'coins.brand_name'.tr().toUpperCase(),
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: isDark ? _coinGold : _coinAmberDeep,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'coins.conversion_pill'.tr(),
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF78350F).withValues(alpha: 0.78),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: NgamCoinsService.isLoadingNotifier,
                      builder: (context, loading, _) {
                        return InkWell(
                          onTap: loading ? null : _syncWallet,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Center(
                              child: loading
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: _coinGold,
                                      ),
                                    )
                                  : HugeIcon(
                                      icon: HugeIcons.strokeRoundedRefresh,
                                      size: 17,
                                      color: isDark
                                          ? Colors.white70
                                          : const Color(0xFF78350F),
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatNumber(balance),
                      style: GoogleFonts.outfit(
                        fontSize: 40,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Text(
                        'coins.unit_label'.tr(),
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white70 : const Color(0xFF78350F),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _emerald.withValues(alpha: isDark ? 0.18 : 0.14),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: _emerald.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        'coins.rm_equivalent'.tr(args: [rmVal.toStringAsFixed(2)]),
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: isDark ? const Color(0xFF34D399) : const Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: NgamCoinsService.lifetimeEarnedNotifier,
                        builder: (context, earned, _) {
                          return _buildMiniStatPill(
                            isDark: isDark,
                            label: 'coins.total_earned'.tr(),
                            value: '+${_formatNumber(earned)}',
                            valueColor: isDark
                                ? const Color(0xFF34D399)
                                : const Color(0xFF047857),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: NgamCoinsService.lifetimeSpentNotifier,
                        builder: (context, spent, _) {
                          return _buildMiniStatPill(
                            isDark: isDark,
                            label: 'coins.total_redeemed'.tr(),
                            value: _formatNumber(spent),
                            valueColor: isDark ? _coinGold : _coinAmberDeep,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMiniStatPill({
    required bool isDark,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.white.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : _coinGold.withValues(alpha: 0.22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white54 : const Color(0xFF78350F).withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsRow(BuildContext context, bool isDark) {
    return Row(
      children: [
        Expanded(
          child: _buildActionCard(
            isDark: isDark,
            icon: HugeIcons.strokeRoundedTicket01,
            accent: const Color(0xFF38BDF8),
            label: 'coins.action_vouchers'.tr(),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const VoucherScreen()),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildActionCard(
            isDark: isDark,
            icon: HugeIcons.strokeRoundedInvoice01,
            accent: _emerald,
            label: 'coins.action_receipts'.tr(),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MyReceiptsScreen()),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildActionCard(
            isDark: isDark,
            icon: HugeIcons.strokeRoundedInformationCircle,
            accent: _coinGold,
            label: 'coins.action_guide'.tr(),
            onTap: () => _showHowItWorksSheet(context, isDark),
          ),
        ),
      ],
    );
  }

  Widget _buildActionCard({
    required bool isDark,
    required dynamic icon,
    required Color accent,
    required String label,
    required VoidCallback onTap,
  }) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            color: NgamSurfaceTokens.cardBg(isDark),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: NgamSurfaceTokens.divider(isDark)),
          ),
          child: Column(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: HugeIcon(icon: icon, color: accent, size: 19),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActivityHeader(bool isDark, Color textPrimary, Color textSecondary) {
    return Row(
      children: [
        Text(
          'coins.history_title'.tr(),
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: textPrimary,
          ),
        ),
        const Spacer(),
        Text(
          'coins.checkout_cap_badge'.tr(),
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildTransactionsList(bool isDark, Color textPrimary, Color textSecondary) {
    return ValueListenableBuilder<List<Map<String, dynamic>>>(
      valueListenable: NgamCoinsService.transactionsNotifier,
      builder: (context, transactions, _) {
        if (transactions.isEmpty) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            decoration: BoxDecoration(
              color: NgamSurfaceTokens.cardBg(isDark),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: NgamSurfaceTokens.divider(isDark)),
            ),
            child: Column(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _coinGold.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCoins02,
                      color: _coinGold,
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'coins.empty_title'.tr(),
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'coins.empty_subtitle'.tr(),
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    height: 1.45,
                    color: textSecondary,
                  ),
                ),
              ],
            ),
          );
        }

        return Container(
          decoration: BoxDecoration(
            color: NgamSurfaceTokens.cardBg(isDark),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: NgamSurfaceTokens.divider(isDark)),
          ),
          child: Column(
            children: List.generate(transactions.length, (index) {
              final tx = transactions[index];
              final amount = (tx['amount'] as num?)?.toInt() ?? 0;
              final isPositive = amount >= 0;
              final rmVal = (tx['rm_value'] as num?)?.toDouble() ??
                  NgamCoinsService.coinsToRm(amount.abs());
              final desc = (tx['description'] ?? '').toString().trim();
              final dateLabel = _formatTxDate(tx['created_at']);
              final subtitle = [
                if (desc.isNotEmpty) desc,
                if (dateLabel.isNotEmpty) dateLabel,
              ].join(' • ');

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: (isPositive ? _emerald : _coinGold)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Center(
                            child: HugeIcon(
                              icon: isPositive
                                  ? HugeIcons.strokeRoundedArrowDownLeft01
                                  : HugeIcons.strokeRoundedArrowUpRight01,
                              color: isPositive ? _emerald : _coinGold,
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _resolveTxTitle(tx),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: textPrimary,
                                ),
                              ),
                              if (subtitle.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${isPositive ? '+' : '-'}${_formatNumber(amount.abs())}',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: isPositive
                                    ? (isDark ? const Color(0xFF34D399) : const Color(0xFF047857))
                                    : (isDark ? _coinGold : _coinAmberDeep),
                              ),
                            ),
                            Text(
                              'RM ${rmVal.toStringAsFixed(2)}',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (index < transactions.length - 1)
                    Divider(
                      height: 1,
                      indent: 66,
                      endIndent: 14,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.06)
                          : Colors.black.withValues(alpha: 0.05),
                    ),
                ],
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildNgamPayComingSoonBanner(
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: NgamSurfaceTokens.cardBg(isDark),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: NgamSurfaceTokens.divider(isDark)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF42A5F5).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedWallet01,
                color: Color(0xFF42A5F5),
                size: 21,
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
                    Text(
                      'wallet.ngam_pay'.tr(),
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF42A5F5).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        'coins.coming_soon_badge'.tr(),
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF42A5F5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'coins.ngampay_coming_soon_short'.tr(),
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    height: 1.35,
                    color: textSecondary,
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
