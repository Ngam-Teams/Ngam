import 'dart:math' as math;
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
  final List<Uint8List> _photoBytes = [];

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
      if (picked.isEmpty) return;
      final toAdd = picked.take(remaining).toList();
      final bytesList = <Uint8List>[];
      for (final file in toAdd) {
        bytesList.add(await file.readAsBytes());
      }
      if (mounted) {
        setState(() {
          _photos.addAll(toAdd);
          _photoBytes.addAll(bytesList);
        });
      }
    } catch (e) {
      debugPrint('[VerifiedReviewSheet] pickPhotos error: $e');
    }
  }

  void _removePhotoAt(int index) {
    if (index < 0 || index >= _photos.length) return;
    setState(() {
      _photos.removeAt(index);
      if (index < _photoBytes.length) {
        _photoBytes.removeAt(index);
      }
    });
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

  Widget _buildStarIcon({
    required bool active,
    required double size,
    required bool isDark,
  }) {
    if (active) {
      return _SolidStarIcon(
        size: size,
        color: const Color(0xFFF59E0B),
      );
    }
    return HugeIcon(
      icon: HugeIcons.strokeRoundedStar,
      color: NgamSurfaceTokens.textMuted(isDark),
      size: size,
    );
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
                  child: _buildStarIcon(
                    active: active,
                    size: 19,
                    isDark: isDark,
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
                                  child: _buildStarIcon(
                                    active: active,
                                    size: 34,
                                    isDark: isDark,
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

                    // Square thumbnail preview boxes + dashed Add Photo box (Shopee/Airbnb style)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'review.add_photo'.tr(),
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${_photos.length}/4 • ${'review.photos_limit_hint'.tr()}',
                          style: TextStyle(color: textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (int i = 0; i < _photos.length; i++)
                          SizedBox(
                            width: 82,
                            height: 82,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: NgamSurfaceTokens.subCardBg(isDark),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: NgamSurfaceTokens.divider(isDark),
                                      ),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: i < _photoBytes.length
                                          ? Image.memory(
                                              _photoBytes[i],
                                              width: 82,
                                              height: 82,
                                              cacheWidth: 240,
                                              fit: BoxFit.cover,
                                              gaplessPlayback: true,
                                            )
                                          : Center(
                                              child: HugeIcon(
                                                icon: HugeIcons.strokeRoundedImage01,
                                                color: textSecondary,
                                                size: 24,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                if (!_submitting)
                                  Positioned(
                                    top: -6,
                                    right: -6,
                                    child: GestureDetector(
                                      onTap: () => _removePhotoAt(i),
                                      child: Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(alpha: 0.78),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white.withValues(alpha: 0.85),
                                            width: 1.2,
                                          ),
                                        ),
                                        child: const Center(
                                          child: HugeIcon(
                                            icon: HugeIcons.strokeRoundedCancel01,
                                            color: Colors.white,
                                            size: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (_photos.length < 4)
                          GestureDetector(
                            onTap: _submitting ? null : _pickPhotos,
                            child: CustomPaint(
                              painter: _DashedRRectPainter(
                                color: widget.accentColor.withValues(alpha: isDark ? 0.55 : 0.45),
                                radius: 14,
                              ),
                              child: Container(
                                width: 82,
                                height: 82,
                                decoration: BoxDecoration(
                                  color: widget.accentColor.withValues(alpha: isDark ? 0.08 : 0.05),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    HugeIcon(
                                      icon: HugeIcons.strokeRoundedImageAdd01,
                                      color: widget.accentColor,
                                      size: 22,
                                    ),
                                    const SizedBox(height: 5),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: Text(
                                        'review.add_photo'.tr(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: widget.accentColor,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),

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

/// WASM-safe crisp solid rounded 5-point star icon for active ratings.
class _SolidStarIcon extends StatelessWidget {
  final double size;
  final Color color;

  const _SolidStarIcon({
    required this.size,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SolidStarPainter(color: color),
      ),
    );
  }
}

class _SolidStarPainter extends CustomPainter {
  final Color color;

  const _SolidStarPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + size.height * 0.03;
    final outerR = size.width * 0.46;
    final innerR = outerR * 0.46;
    const points = 5;

    final pts = <Offset>[];
    for (int i = 0; i < points * 2; i++) {
      final r = i.isEven ? outerR : innerR;
      final angle = -math.pi / 2 + (i * math.pi / points);
      pts.add(Offset(cx + r * math.cos(angle), cy + r * math.sin(angle)));
    }

    final path = Path();
    const cornerFraction = 0.22;
    for (int i = 0; i < pts.length; i++) {
      final prev = pts[(i - 1 + pts.length) % pts.length];
      final curr = pts[i];
      final next = pts[(i + 1) % pts.length];

      final start = Offset.lerp(curr, prev, cornerFraction)!;
      final end = Offset.lerp(curr, next, cornerFraction)!;
      if (i == 0) {
        path.moveTo(start.dx, start.dy);
      } else {
        path.lineTo(start.dx, start.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }
    path.close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SolidStarPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedRRectPainter({
    required this.color,
    required this.radius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.65, 0.65, size.width - 1.3, size.height - 1.3),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 5.5;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      double dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
