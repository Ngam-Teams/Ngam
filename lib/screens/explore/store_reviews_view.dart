import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../services/verified_review_service.dart';
import '../../utils/ngam_surface_tokens.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/verified_review_sheet.dart';

// ============================================================
// StoreReviewsView — Verified Guest & Customer Reviews
// Booking.com / Airbnb style with Stay sub-ratings, filters,
// R2 photo lightbox, merchant replies, and strict completion-only
// review submission via VerifiedReviewService.
// ============================================================
class StoreReviewsView extends StatefulWidget {
  final Map<String, dynamic> shop;

  const StoreReviewsView({super.key, required this.shop});

  @override
  State<StoreReviewsView> createState() => _StoreReviewsViewState();
}

class _StoreReviewsViewState extends State<StoreReviewsView> {
  int _selectedFilterIndex = 0;

  BusinessReviewSummary _summary = const BusinessReviewSummary();
  List<VerifiedReview> _reviews = const [];
  BusinessReviewEligibility _eligibility = const BusinessReviewEligibility();
  bool _isLoading = true;

  String get _businessId =>
      (widget.shop['id'] ?? widget.shop['business_id'] ?? '').toString().trim();

  String get _shopName =>
      (widget.shop['business_name'] ??
              widget.shop['trading_name'] ??
              widget.shop['name'] ??
              'review.default_store'.tr())
          .toString()
          .trim();

  @override
  void initState() {
    super.initState();
    _loadReviewsAndEligibility();
  }

  Future<void> _loadReviewsAndEligibility() async {
    final bid = _businessId;
    if (bid.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final results = await Future.wait([
      VerifiedReviewService.fetchBusinessSummary(bid),
      VerifiedReviewService.fetchBusinessReviews(bid, limit: 100),
      VerifiedReviewService.fetchEligibility(bid),
    ]);

    if (!mounted) return;
    setState(() {
      _summary = results[0] as BusinessReviewSummary;
      _reviews = results[1] as List<VerifiedReview>;
      _eligibility = results[2] as BusinessReviewEligibility;
      _isLoading = false;
    });
  }

  List<VerifiedReview> get _filteredReviews {
    switch (_selectedFilterIndex) {
      case 1:
        return _reviews.where((r) => r.images.isNotEmpty).toList();
      case 2:
        return _reviews.where((r) => r.rating == 5).toList();
      case 3:
        return _reviews.where((r) => r.rating == 4).toList();
      case 4:
        return _reviews.where((r) => r.rating <= 3).toList();
      default:
        return _reviews;
    }
  }

  Future<void> _openWriteReview() async {
    if (!_eligibility.canReview || _eligibility.items.isEmpty) return;
    final submitted = await VerifiedReviewSheet.show(
      context,
      businessId: _businessId,
      businessName: _shopName,
      eligibleItems: _eligibility.items,
    );
    if (submitted && mounted) {
      await _loadReviewsAndEligibility();
    }
  }

  void _openPhotoLightbox(String imageUrl) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.pop(ctx),
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(16),
          child: Stack(
            alignment: Alignment.center,
            children: [
              InteractiveViewer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: NgamNetworkImage(
                    imageUrl: imageUrl,
                    fit: BoxFit.contain,
                    cacheWidth: 1080,
                  ),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  onPressed: () => Navigator.pop(ctx),
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStarRow(int star, double frac, bool isDark, Color textSecondary) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            child: Text(
              '$star',
              style: TextStyle(
                color: textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 4),
          const HugeIcon(
            icon: HugeIcons.strokeRoundedStar,
            color: Color(0xFFF59E0B),
            size: 12,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: frac.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.07),
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFF59E0B)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 26,
            child: Text(
              '${_summary.starCounts[star] ?? 0}',
              textAlign: TextAlign.end,
              style: TextStyle(
                color: textSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubRatingBar(
    String label,
    double score,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              score.toStringAsFixed(1),
              style: TextStyle(
                color: textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (score / 5.0).clamp(0.0, 1.0),
            minHeight: 5,
            backgroundColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.07),
            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF4F46E5)),
          ),
        ),
      ],
    );
  }

  Widget _buildReviewCard(
    VerifiedReview review,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    final displayName = review.reviewerName.isNotEmpty
        ? review.reviewerName
        : 'review.verified_guest'.tr();
    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'G';
    final dateStr = DateFormat('d MMM yyyy').format(review.createdAt.toLocal());
    final verifiedBadge = review.isStay
        ? 'review.verified_stay_badge'.tr()
        : (review.reviewType == 'order'
            ? 'review.verified_order_badge'.tr()
            : 'review.verified_booking_badge'.tr());

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: NgamSurfaceTokens.cardDecoration(isDark: isDark, radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipOval(
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: review.reviewerAvatar.isNotEmpty
                      ? NgamNetworkImage(
                          imageUrl: review.reviewerAvatar,
                          cacheWidth: 120,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => _avatarInitial(initial),
                        )
                      : _avatarInitial(initial),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (review.isVerified) ...[
                          const SizedBox(width: 5),
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                            color: Color(0xFF10B981),
                            size: 15,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        verifiedBadge,
                        if (review.displayLabel.isNotEmpty) review.displayLabel,
                        if (review.isStay && (review.stayNights ?? 0) > 0)
                          'review.stayed_nights'.tr(args: ['${review.stayNights}']),
                        dateStr,
                      ].join(' • '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedStar,
                      color: Color(0xFFF59E0B),
                      size: 13,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${review.rating}.0',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (review.comment.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              review.comment,
              style: TextStyle(
                color: textPrimary.withValues(alpha: 0.92),
                fontSize: 13.5,
                height: 1.55,
              ),
            ),
          ],
          if (review.images.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 78,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: review.images.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final url = review.images[idx];
                  return GestureDetector(
                    onTap: () => _openPhotoLightbox(url),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 78,
                        height: 78,
                        child: NgamNetworkImage(
                          imageUrl: url,
                          cacheWidth: 240,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          if (review.merchantReply != null && review.merchantReply!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.12 : 0.07),
                borderRadius: BorderRadius.circular(12),
                border: const Border(
                  left: BorderSide(color: Color(0xFF4F46E5), width: 3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'review.host_reply_label'.tr(),
                    style: const TextStyle(
                      color: Color(0xFF4F46E5),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    review.merchantReply!,
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _avatarInitial(String initial) {
    return Container(
      color: const Color(0xFF4F46E5).withValues(alpha: 0.2),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: Color(0xFF4F46E5),
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textPrimary = NgamSurfaceTokens.textPrimary(isDark);
    final Color textSecondary = NgamSurfaceTokens.textSecondary(isDark);

    final filterLabels = [
      'review.filter_all'.tr(),
      'review.filter_with_photos'.tr(),
      'review.filter_5_stars'.tr(),
      'review.filter_4_stars'.tr(),
      'review.filter_3_below'.tr(),
    ];

    final subEntries = <(String, double)>[
      if (_summary.avgCleanliness != null)
        ('review.sub_cleanliness'.tr(), _summary.avgCleanliness!),
      if (_summary.avgLocation != null)
        ('review.sub_location'.tr(), _summary.avgLocation!),
      if (_summary.avgAccuracy != null)
        ('review.sub_accuracy'.tr(), _summary.avgAccuracy!),
      if (_summary.avgValue != null)
        ('review.sub_value'.tr(), _summary.avgValue!),
      if (_summary.avgService != null)
        ('review.sub_service'.tr(), _summary.avgService!),
    ];

    final filtered = _filteredReviews;
    final hPad = NgamSurfaceTokens.desktopHorizontalPadding(
      context,
      maxWidth: 840,
      minPadding: 20,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: NgamSurfaceTokens.scaffoldBg(isDark),
        body: SafeArea(
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: _loadReviewsAndEligibility,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: EdgeInsets.fromLTRB(hPad, 72, hPad, 100),
                  children: [
                    // 1. Overall Score Hero + Star Distribution
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: NgamSurfaceTokens.cardDecoration(
                        isDark: isDark,
                        radius: 24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Column(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 12,
                                    ),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF4F46E5),
                                      borderRadius: BorderRadius.only(
                                        topLeft: Radius.circular(18),
                                        topRight: Radius.circular(18),
                                        bottomRight: Radius.circular(18),
                                        bottomLeft: Radius.circular(6),
                                      ),
                                    ),
                                    child: Text(
                                      _summary.totalReviews > 0
                                          ? _summary.averageRating.toStringAsFixed(1)
                                          : '—',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 28,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _summary.totalReviews > 0
                                        ? _summary.qualityLabelKey.tr()
                                        : 'review.new_listing_badge'.tr(),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    'review.based_on_reviews'
                                        .tr(args: ['${_summary.totalReviews}']),
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 20),
                              Expanded(
                                child: Column(
                                  children: [
                                    for (int s = 5; s >= 1; s--)
                                      _buildStarRow(
                                        s,
                                        _summary.starFraction(s),
                                        isDark,
                                        textSecondary,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          if (subEntries.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            Divider(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                              height: 1,
                            ),
                            const SizedBox(height: 16),
                            LayoutBuilder(
                              builder: (_, constraints) {
                                final w = constraints.maxWidth >= 340
                                    ? (constraints.maxWidth - 16) / 2
                                    : constraints.maxWidth;
                                return Wrap(
                                  spacing: 16,
                                  runSpacing: 12,
                                  children: subEntries
                                      .map(
                                        (e) => SizedBox(
                                          width: w,
                                          child: _buildSubRatingBar(
                                            e.$1,
                                            e.$2,
                                            isDark,
                                            textPrimary,
                                            textSecondary,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // 2. Eligibility / Write Review Banner
                    if (_eligibility.canReview)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF4F46E5)
                              .withValues(alpha: isDark ? 0.18 : 0.09),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                              color: Color(0xFF10B981),
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'review.completed_ready_banner'.tr(),
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            ElevatedButton(
                              onPressed: _openWriteReview,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF4F46E5),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: Text(
                                'review.write_review_btn'.tr(),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: NgamSurfaceTokens.cardDecoration(
                          isDark: isDark,
                          radius: 16,
                        ),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: _eligibility.hasReviewedBefore
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedShield01,
                              color: _eligibility.hasReviewedBefore
                                  ? const Color(0xFF10B981)
                                  : textSecondary,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _eligibility.hasReviewedBefore
                                    ? 'review.already_reviewed_banner'.tr()
                                    : 'review.verified_only_banner'.tr(),
                                style: TextStyle(
                                  color: textSecondary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(height: 16),

                    // 3. Filter Pills
                    SizedBox(
                      height: 38,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: filterLabels.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final active = idx == _selectedFilterIndex;
                          return ChoiceChip(
                            selected: active,
                            onSelected: (_) =>
                                setState(() => _selectedFilterIndex = idx),
                            label: Text(
                              filterLabels[idx],
                              style: TextStyle(
                                color: active ? Colors.white : textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            selectedColor: const Color(0xFF4F46E5),
                            backgroundColor: NgamSurfaceTokens.cardBg(isDark),
                            side: BorderSide.none,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          );
                        },
                      ),
                    ),

                    const SizedBox(height: 16),

                    // 4. Reviews List
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (filtered.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 36,
                        ),
                        decoration: NgamSurfaceTokens.cardDecoration(
                          isDark: isDark,
                          radius: 22,
                        ),
                        child: Column(
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedComment01,
                              color: textSecondary.withValues(alpha: 0.6),
                              size: 36,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'review.no_reviews_yet'.tr(),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'review.empty_subtitle'.tr(),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ...filtered.map(
                        (r) => _buildReviewCard(
                          r,
                          isDark,
                          textPrimary,
                          textSecondary,
                        ),
                      ),
                  ],
                ),
              ),

              // Floating Glass Header
              Positioned(
                top: 10,
                left: 16,
                right: 16,
                child: Row(
                  children: [
                    GlassNavButton(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      onTap: () =>
                          safeNavBack(context, fallbackRoute: '/customer-home'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'review.guest_reviews_title'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            _shopName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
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
}
