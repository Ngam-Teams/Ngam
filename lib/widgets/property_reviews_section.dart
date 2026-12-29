import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shimmer/shimmer.dart';

import '../screens/explore/store_reviews_view.dart';
import '../services/verified_review_service.dart';
import '../utils/ngam_surface_tokens.dart';
import 'ngam_network_image.dart';
import 'verified_review_sheet.dart';

/// Verified Customer Reviews section with authentic Liquid Glassmorphism
/// matching Explore, Store, and Stay detail views across all business types.
class PropertyReviewsSection extends StatefulWidget {
  final String businessId;
  final String businessName;
  final Map<String, dynamic> shop;
  final String? roomId;
  final Color accentColor;
  final int maxPreviewReviews;
  final bool useGlassStyle;
  final VoidCallback? onReviewSubmitted;

  const PropertyReviewsSection({
    super.key,
    required this.businessId,
    required this.businessName,
    required this.shop,
    this.roomId,
    this.accentColor = const Color(0xFF4F46E5),
    this.maxPreviewReviews = 3,
    this.useGlassStyle = true,
    this.onReviewSubmitted,
  });

  @override
  State<PropertyReviewsSection> createState() => _PropertyReviewsSectionState();
}

class _PropertyReviewsSectionState extends State<PropertyReviewsSection> {
  BusinessReviewSummary _summary = const BusinessReviewSummary();
  List<VerifiedReview> _reviews = const [];
  BusinessReviewEligibility _eligibility = const BusinessReviewEligibility();
  bool _loading = true;

  BoxDecoration _cardDecoration(bool isDark, {double radius = 22}) {
    if (!widget.useGlassStyle) {
      return NgamSurfaceTokens.cardDecoration(isDark: isDark, radius: radius);
    }
    return BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.11),
                Colors.white.withValues(alpha: 0.04),
              ]
            : [
                Colors.white.withValues(alpha: 0.76),
                Colors.white.withValues(alpha: 0.52),
              ],
      ),
      border: Border.all(
        color: isDark
            ? Colors.white.withValues(alpha: 0.20)
            : Colors.white.withValues(alpha: 0.72),
        width: 1.1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  BoxDecoration _subCardDecoration(bool isDark, {double radius = 16}) {
    if (!widget.useGlassStyle) {
      return NgamSurfaceTokens.subCardDecoration(isDark: isDark, radius: radius);
    }
    return BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.07),
                Colors.white.withValues(alpha: 0.03),
              ]
            : [
                Colors.white.withValues(alpha: 0.62),
                Colors.white.withValues(alpha: 0.38),
              ],
      ),
      border: Border.all(
        color: isDark
            ? Colors.white.withValues(alpha: 0.13)
            : Colors.black.withValues(alpha: 0.06),
        width: 0.9,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PropertyReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessId != widget.businessId ||
        oldWidget.roomId != widget.roomId) {
      _load();
    }
  }

  Future<void> _load() async {
    final bid = widget.businessId.trim();
    if (bid.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final results = await Future.wait([
      VerifiedReviewService.fetchBusinessSummary(bid),
      VerifiedReviewService.fetchBusinessReviews(
        bid,
        roomId: widget.roomId,
        limit: widget.maxPreviewReviews + 4,
      ),
      VerifiedReviewService.fetchEligibility(bid),
    ]);

    if (!mounted) return;
    setState(() {
      _summary = results[0] as BusinessReviewSummary;
      _reviews = results[1] as List<VerifiedReview>;
      _eligibility = results[2] as BusinessReviewEligibility;
      _loading = false;
    });
  }

  Future<void> _openWriteReview() async {
    if (!_eligibility.canReview || _eligibility.items.isEmpty) return;
    final submitted = await VerifiedReviewSheet.show(
      context,
      businessId: widget.businessId,
      businessName: widget.businessName,
      eligibleItems: _eligibility.items,
      accentColor: widget.accentColor,
    );
    if (submitted && mounted) {
      await _load();
      widget.onReviewSubmitted?.call();
    }
  }

  void _openAllReviews() {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => StoreReviewsView(
              shop: {
                ...widget.shop,
                'id': widget.businessId,
                'business_name': widget.businessName,
              },
            ),
          ),
        )
        .then((_) {
      if (mounted) _load();
    });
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
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                  ),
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

  Widget _buildSubRatingBar(
    String label,
    double score,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    final frac = (score / 5.0).clamp(0.0, 1.0);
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
            value: frac,
            minHeight: 5,
            backgroundColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.07),
            valueColor: AlwaysStoppedAnimation<Color>(widget.accentColor),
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
    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'C';
    final dateStr = DateFormat('d MMM yyyy').format(review.createdAt.toLocal());

    final String verifiedBadge = review.isStay
        ? 'review.verified_stay_badge'.tr()
        : (review.reviewType == 'order'
            ? 'review.verified_order_badge'.tr()
            : 'review.verified_booking_badge'.tr());

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _subCardDecoration(isDark, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Avatar (WebGL-safe NgamNetworkImage)
              ClipOval(
                child: SizedBox(
                  width: 38,
                  height: 38,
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
              const SizedBox(width: 10),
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
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (review.isVerified) ...[
                          const SizedBox(width: 5),
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                            color: Color(0xFF10B981),
                            size: 14,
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
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Booking.com-style compact rating badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedStar,
                      color: Color(0xFFF59E0B),
                      size: 12,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '${review.rating}.0',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (review.comment.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              review.comment,
              style: TextStyle(
                color: textPrimary.withValues(alpha: 0.92),
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ],
          if (review.images.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 70,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: review.images.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final url = review.images[idx];
                  return GestureDetector(
                    onTap: () => _openPhotoLightbox(url),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 70,
                        height: 70,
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
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(alpha: isDark ? 0.12 : 0.07),
                borderRadius: BorderRadius.circular(12),
                border: Border(
                  left: BorderSide(color: widget.accentColor, width: 3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'review.host_reply_label'.tr(),
                    style: TextStyle(
                      color: widget.accentColor,
                      fontSize: 11,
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
      color: widget.accentColor.withValues(alpha: 0.2),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: widget.accentColor,
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildLoadingSkeleton(bool isDark) {
    final Color baseColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final Color highlightColor = isDark
        ? Colors.white.withValues(alpha: 0.19)
        : Colors.black.withValues(alpha: 0.12);
    final Color boneColor = isDark
        ? Colors.white.withValues(alpha: 0.24)
        : Colors.black.withValues(alpha: 0.14);

    Widget bar(double width, double height, {double radius = 8}) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: boneColor,
            borderRadius: BorderRadius.circular(radius),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _cardDecoration(isDark, radius: 22),
      child: Shimmer.fromColors(
        baseColor: baseColor,
        highlightColor: highlightColor,
        period: const Duration(milliseconds: 1450),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row skeleton (star icon + title)
            Row(
              children: [
                bar(18, 18, radius: 6),
                const SizedBox(width: 8),
                bar(136, 15, radius: 7),
              ],
            ),
            const SizedBox(height: 14),
            // Inner frosted glass card skeleton
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: _subCardDecoration(isDark, radius: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      bar(36, 36, radius: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            bar(112, 12, radius: 6),
                            const SizedBox(height: 6),
                            bar(76, 10, radius: 5),
                          ],
                        ),
                      ),
                      bar(42, 22, radius: 8),
                    ],
                  ),
                  const SizedBox(height: 12),
                  bar(double.infinity, 11, radius: 6),
                  const SizedBox(height: 7),
                  bar(180, 11, radius: 6),
                ],
              ),
            ),
            const SizedBox(height: 14),
            // Footer trust banner skeleton
            Row(
              children: [
                bar(15, 15, radius: 5),
                const SizedBox(width: 8),
                Expanded(child: bar(double.infinity, 10, radius: 5)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = NgamSurfaceTokens.textPrimary(isDark);
    final textSecondary = NgamSurfaceTokens.textSecondary(isDark);

    if (_loading) {
      return _buildLoadingSkeleton(isDark);
    }

    final previewReviews = _reviews.take(widget.maxPreviewReviews).toList();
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

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _cardDecoration(isDark, radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section title + See All button
          Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedStar,
                color: const Color(0xFFF59E0B),
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'review.guest_reviews_title'.tr(),
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (_summary.totalReviews > 0)
                TextButton(
                  onPressed: _openAllReviews,
                  style: TextButton.styleFrom(
                    foregroundColor: widget.accentColor,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'review.see_all_reviews'.tr(),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 3),
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowRight01,
                        color: widget.accentColor,
                        size: 14,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // Booking.com / Airbnb Score Hero
          if (_summary.totalReviews > 0) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: widget.accentColor,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(14),
                      bottomRight: Radius.circular(14),
                      bottomLeft: Radius.circular(4),
                    ),
                  ),
                  child: Text(
                    _summary.averageRating.toStringAsFixed(1),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _summary.qualityLabelKey.tr(),
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'review.based_on_reviews'
                            .tr(args: ['${_summary.totalReviews}']),
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Stay category sub-rating progress bars (2-column layout)
            if (subEntries.isNotEmpty) ...[
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (_, constraints) {
                  final double itemWidth = constraints.maxWidth >= 340
                      ? (constraints.maxWidth - 16) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    children: subEntries
                        .map(
                          (e) => SizedBox(
                            width: itemWidth,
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
          ] else ...[
            // Clean honest empty state (zero fake reviews)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: _subCardDecoration(isDark, radius: 16),
              child: Column(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedComment01,
                    color: textSecondary.withValues(alpha: 0.6),
                    size: 28,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'review.no_reviews_yet'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'review.empty_subtitle'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],

          // Smart Verified-Guest Action / Trust Banner
          const SizedBox(height: 14),
          if (_eligibility.canReview)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(alpha: isDark ? 0.16 : 0.09),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  const HugeIcon(
                    icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                    color: Color(0xFF10B981),
                    size: 20,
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
                      backgroundColor: widget.accentColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'review.write_review_btn'.tr(),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (_eligibility.hasReviewedBefore)
            Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                  color: Color(0xFF10B981),
                  size: 16,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'review.already_reviewed_banner'.tr(),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedShield01,
                  color: textSecondary,
                  size: 15,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'review.verified_only_banner'.tr(),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),

          // Preview of top verified guest reviews
          if (previewReviews.isNotEmpty) ...[
            const SizedBox(height: 14),
            ...previewReviews.map(
              (r) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _buildReviewCard(r, isDark, textPrimary, textSecondary),
              ),
            ),
            if (_summary.totalReviews > previewReviews.length) ...[
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _openAllReviews,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: textPrimary,
                    side: BorderSide(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : Colors.black.withValues(alpha: 0.12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    'review.see_all_count'.tr(args: ['${_summary.totalReviews}']),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
