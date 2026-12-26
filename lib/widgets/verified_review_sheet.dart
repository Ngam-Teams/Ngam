import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

import '../services/verified_review_service.dart';
import '../utils/ngam_surface_tokens.dart';
import 'glass_toast.dart';

/// Booking.com / Airbnb-style modal sheet for submitting a VERIFIED review
/// linked to a completed Stay booking, Service booking, or Order.
class VerifiedReviewSheet extends StatefulWidget {
  final String businessId;
  final String businessName;
  final List<ReviewableTransaction> eligibleItems;
  final Color accentColor;

  const VerifiedReviewSheet({
    super.key,
    required this.businessId,
    required this.businessName,
    required this.eligibleItems,
    this.accentColor = const Color(0xFF4F46E5),
  });

  /// Convenience launcher. Returns `true` if a review was submitted successfully.
  static Future<bool> show(
    BuildContext context, {
    required String businessId,
    required String businessName,
    required List<ReviewableTransaction> eligibleItems,
    Color accentColor = const Color(0xFF4F46E5),
  }) async {
    if (eligibleItems.isEmpty) return false;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VerifiedReviewSheet(
        businessId: businessId,
        businessName: businessName,
        eligibleItems: eligibleItems,
        accentColor: accentColor,
      ),
    );
    return result == true;
  }

  @override
  State<VerifiedReviewSheet> createState() => _VerifiedReviewSheetState();
}

class _VerifiedReviewSheetState extends State<VerifiedReviewSheet> {
  final TextEditingController _commentCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final List<XFile> _photos = [];

  int _selectedItemIndex = 0;
  int _overallRating = 5;
  int _cleanliness = 5;
  int _location = 5;
  int _accuracy = 5;
  int _value = 5;
  int _service = 5;
  bool _submitting = false;

  ReviewableTransaction get _selectedItem =>
      widget.eligibleItems[_selectedItemIndex.clamp(0, widget.eligibleItems.length - 1)];

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  String _ratingWord(int stars) {
    switch (stars) {
      case 5:
        return 'review.rating_exceptional'.tr();
      case 4:
        return 'review.rating_very_good'.tr();
      case 3:
        return 'review.rating_good'.tr();
      case 2:
        return 'review.rating_fair'.tr();
      default:
        return 'review.rating_poor'.tr();
    }
  }

  Future<void> _pickPhotos() async {
    final remaining = 4 - _photos.length;
    if (remaining <= 0) return;
    try {
      final picked = await _picker.pickMultiImage();
      if (picked.isNotEmpty && mounted) {
        setState(() {
          _photos.addAll(picked.take(remaining));
        });
      }
    } catch (e) {
      debugPrint('[VerifiedReviewSheet] pickPhotos error: $e');
    }
  }

  Future<void> _submit() async {
    final comment = _commentCtrl.text.trim();
    if (comment.isEmpty && _photos.isEmpty) {
      showGlassToast(context, 'review.comment_required'.tr(), isError: true);
      return;
    }

    setState(() => _submitting = true);
    HapticFeedback.mediumImpact();

    final tx = _selectedItem;
    final res = await VerifiedReviewService.submitVerifiedReview(
      businessId: widget.businessId,
      rating: _overallRating,
      comment: comment,
      bookingId: tx.bookingId,
      orderId: tx.orderId,
      photos: _photos,
      ratingCleanliness: tx.isStay ? _cleanliness : null,
      ratingLocation: tx.isStay ? _location : null,
      ratingAccuracy: tx.isStay ? _accuracy : null,
      ratingValue: tx.isStay ? _value : null,
      ratingService: tx.isStay ? _service : null,
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (res.ok) {
      showGlassToast(
        context,
        res.message ?? 'review.thank_you_feedback'.tr(),
        type: GlassToastType.success,
      );
      Navigator.of(context).pop(true);
    } else {
      showGlassToast(
        context,
        res.message ?? 'review.submit_error'.tr(),
        isError: true,
      );
    }
  }

  Widget _buildSubRatingRow({
    required String label,
    required List<List<dynamic>> icon,
    required int value,
    required ValueChanged<int> onChanged,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          HugeIcon(
            icon: icon,
            color: NgamSurfaceTokens.textSecondary(isDark),
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: NgamSurfaceTokens.textPrimary(isDark),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(5, (i) {
              final starNum = i + 1;
              final active = starNum <= value;
              return GestureDetector(
                onTap: _submitting
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onChanged(starNum);
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 2),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedStar,
                    color: active
                        ? const Color(0xFFF59E0B)
                        : NgamSurfaceTokens.textMuted(isDark),
                    size: 19,
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = NgamSurfaceTokens.textPrimary(isDark);
    final textSecondary = NgamSurfaceTokens.textSecondary(isDark);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final tx = _selectedItem;

    return PopScope(
      canPop: !_submitting,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Container(
            margin: const EdgeInsets.only(top: 48),
            decoration: BoxDecoration(
              color: NgamSurfaceTokens.cardBg(isDark),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.16),
                  blurRadius: 28,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 12, 20, bottomInset + 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Drag handle
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: textSecondary.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Header
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tx.isStay
                                    ? 'review.write_stay_review_btn'.tr()
                                    : 'review.write_review_btn'.tr(),
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.businessName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textSecondary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _submitting ? null : () => Navigator.pop(context, false),
                          icon: HugeIcon(
                            icon: HugeIcons.strokeRoundedCancel01,
                            color: textSecondary,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Verified completed stay/order selector pill(s)
                    if (widget.eligibleItems.length > 1) ...[
                      Text(
                        'review.select_completed_visit'.tr(),
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 44,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.eligibleItems.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) {
                            final item = widget.eligibleItems[i];
                            final selected = i == _selectedItemIndex;
                            final dateLabel = item.date != null
                                ? DateFormat('d MMM yyyy').format(item.date!)
                                : '';
                            return ChoiceChip(
                              selected: selected,
                              onSelected: _submitting
                                  ? null
                                  : (_) => setState(() => _selectedItemIndex = i),
                              label: Text(
                                dateLabel.isNotEmpty
                                    ? '${item.title} • $dateLabel'
                                    : item.title,
                                style: TextStyle(
                                  color: selected ? Colors.white : textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              selectedColor: widget.accentColor,
                              backgroundColor: NgamSurfaceTokens.subCardBg(isDark),
                              side: BorderSide.none,
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.10),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                              color: Color(0xFF10B981),
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tx.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    [
                                      tx.isStay
                                          ? 'review.verified_stay_badge'.tr()
                                          : (tx.kind == 'order'
                                              ? 'review.verified_order_badge'.tr()
                                              : 'review.verified_booking_badge'.tr()),
                                      if (tx.date != null)
                                        DateFormat('d MMM yyyy').format(tx.date!),
                                      if (tx.isStay && (tx.nights ?? 0) > 0)
                                        'review.stayed_nights'.tr(args: ['${tx.nights}']),
                                    ].join(' • '),
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Overall 1-5 star selector
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                      decoration: NgamSurfaceTokens.subCardDecoration(
                        isDark: isDark,
                        radius: 18,
                      ),
                      child: Column(
                        children: [
                          Text(
                            'review.experience_question'.tr(),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(5, (i) {
                              final starNum = i + 1;
                              final active = starNum <= _overallRating;
                              return GestureDetector(
                                onTap: _submitting
                                    ? null
                                    : () {
                                        HapticFeedback.selectionClick();
                                        setState(() => _overallRating = starNum);
                                      },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 5),
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedStar,
                                    color: active
                                        ? const Color(0xFFF59E0B)
                                        : NgamSurfaceTokens.textMuted(isDark),
                                    size: 34,
                                  ),
                                ),
                              );
                            }),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$_overallRating.0 • ${_ratingWord(_overallRating)}',
                            style: TextStyle(
                              color: const Color(0xFFF59E0B),
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Booking.com / Airbnb Stay sub-ratings
                    if (tx.isStay) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: NgamSurfaceTokens.subCardDecoration(
                          isDark: isDark,
                          radius: 18,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'review.sub_ratings_title'.tr(),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _buildSubRatingRow(
                              label: 'review.sub_cleanliness'.tr(),
                              icon: HugeIcons.strokeRoundedSparkles,
                              value: _cleanliness,
                              onChanged: (v) => setState(() => _cleanliness = v),
                              isDark: isDark,
                            ),
                            _buildSubRatingRow(
                              label: 'review.sub_location'.tr(),
                              icon: HugeIcons.strokeRoundedLocation01,
                              value: _location,
                              onChanged: (v) => setState(() => _location = v),
                              isDark: isDark,
                            ),
                            _buildSubRatingRow(
                              label: 'review.sub_accuracy'.tr(),
                              icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                              value: _accuracy,
                              onChanged: (v) => setState(() => _accuracy = v),
                              isDark: isDark,
                            ),
                            _buildSubRatingRow(
                              label: 'review.sub_value'.tr(),
                              icon: HugeIcons.strokeRoundedTag01,
                              value: _value,
                              onChanged: (v) => setState(() => _value = v),
                              isDark: isDark,
                            ),
                            _buildSubRatingRow(
                              label: 'review.sub_service'.tr(),
                              icon: HugeIcons.strokeRoundedUserCheck01,
                              value: _service,
                              onChanged: (v) => setState(() => _service = v),
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Comment input
                    TextField(
                      controller: _commentCtrl,
                      enabled: !_submitting,
                      maxLines: 4,
                      maxLength: 1000,
                      style: TextStyle(color: textPrimary, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: tx.isStay
                            ? 'review.comment_placeholder_stay'.tr()
                            : 'review.comment_hint'.tr(),
                        hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                        filled: true,
                        fillColor: NgamSurfaceTokens.subCardBg(isDark),
                        counterStyle: TextStyle(color: textSecondary, fontSize: 11),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.all(14),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Add photo button (Cloudflare R2 upload)
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: (_submitting || _photos.length >= 4) ? null : _pickPhotos,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: widget.accentColor,
                            side: BorderSide(
                              color: widget.accentColor.withValues(alpha: 0.4),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: HugeIcon(
                            icon: HugeIcons.strokeRoundedImageAdd01,
                            color: widget.accentColor,
                            size: 17,
                          ),
                          label: Text(
                            'review.add_photo'.tr(),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${_photos.length}/4 • ${'review.photos_limit_hint'.tr()}',
                          style: TextStyle(color: textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),

                    if (_photos.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _photos.asMap().entries.map((e) {
                          return Chip(
                            backgroundColor: NgamSurfaceTokens.subCardBg(isDark),
                            side: BorderSide.none,
                            avatar: HugeIcon(
                              icon: HugeIcons.strokeRoundedImage01,
                              color: widget.accentColor,
                              size: 15,
                            ),
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 120),
                              child: Text(
                                e.value.name,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textPrimary, fontSize: 11.5),
                              ),
                            ),
                            deleteIcon: HugeIcon(
                              icon: HugeIcons.strokeRoundedCancel01,
                              color: textSecondary,
                              size: 14,
                            ),
                            onDeleted: _submitting
                                ? null
                                : () => setState(() => _photos.removeAt(e.key)),
                          );
                        }).toList(),
                      ),
                    ],

                    const SizedBox(height: 18),

                    // Submit button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _submitting ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: widget.accentColor,
                          disabledBackgroundColor:
                              widget.accentColor.withValues(alpha: 0.45),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                'review.submit_review'.tr(),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
