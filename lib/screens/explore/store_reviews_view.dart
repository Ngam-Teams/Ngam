import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ngam/widgets/glass_box.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/glass_nav_button.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/review_video_dialog.dart';

// ============================================================
// StoreReviewsView — Store Reviews, Ratings Breakdown & Feedback
// ============================================================
class StoreReviewsView extends StatefulWidget {
  final Map<String, dynamic> shop;

  const StoreReviewsView({super.key, required this.shop});

  @override
  State<StoreReviewsView> createState() => _StoreReviewsViewState();
}

class _StoreReviewsViewState extends State<StoreReviewsView> {
  int _selectedFilterIndex = 0;
  final List<String> _filters = ['All', 'With Photos', '5 Stars', '4 Stars'];

  List<Map<String, dynamic>> _reviews = [];
  bool _isLoading = true;
  bool _canWriteReview = false;
  bool _hasAlreadyReviewed = false;

  String get _businessId =>
      (widget.shop['id'] ?? widget.shop['business_id'] ?? '').toString().trim();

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
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;

    try {
      final rawRows = await client
          .from('reviews')
          .select('id, user_id, rating, comment, created_at')
          .eq('business_id', bid)
          .order('created_at', ascending: false)
          .limit(100);

      final rows = (rawRows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final userIds = rows
          .map((r) => (r['user_id'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      final Map<String, Map<String, dynamic>> profilesById = {};
      if (userIds.isNotEmpty) {
        try {
          final pRows = await client
              .from('profiles')
              .select('id, full_name, avatar_url')
              .inFilter('id', userIds);
          for (final p in (pRows as List).whereType<Map>()) {
            final pid = (p['id'] ?? '').toString();
            if (pid.isNotEmpty) profilesById[pid] = Map<String, dynamic>.from(p);
          }
        } catch (_) {}
      }

      bool alreadyReviewed = false;
      final List<Map<String, dynamic>> mapped = rows.map((r) {
        final uid = (r['user_id'] ?? '').toString();
        if (user != null && uid == user.id) alreadyReviewed = true;
        final prof = profilesById[uid];
        final createdAt = DateTime.tryParse((r['created_at'] ?? '').toString());
        final dateStr = createdAt != null
            ? DateFormat('d MMM yyyy').format(createdAt.toLocal())
            : '';
        return {
          'id': (r['id'] ?? '').toString(),
          'name': (prof?['full_name'] ?? 'review.verified_guest'.tr()).toString(),
          'avatar': (prof?['avatar_url'] ?? '').toString(),
          'rating': (r['rating'] as num?)?.toInt() ?? 5,
          'date': dateStr,
          'item': 'review.verified_guest'.tr(),
          'comment': (r['comment'] ?? '').toString(),
          'helpful': 0,
          'isHelpful': false,
          'images': <String>[],
          'hasVideo': false,
        };
      }).toList();

      bool hasVerifiedTx = false;
      if (user != null && !alreadyReviewed) {
        try {
          final ordRows = await client
              .from('orders')
              .select('id, status, payment_status')
              .eq('business_id', bid)
              .eq('customer_id', user.id)
              .limit(10);
          hasVerifiedTx = (ordRows as List).whereType<Map>().any((o) {
            final st = (o['status'] ?? '').toString().toLowerCase();
            final ps = (o['payment_status'] ?? '').toString().toLowerCase();
            return ps == 'paid' ||
                st == 'completed' ||
                st == 'delivered' ||
                st == 'picked_up' ||
                st == 'paid';
          });
        } catch (_) {}

        if (!hasVerifiedTx) {
          try {
            final bkRows = await client
                .from('bookings')
                .select('id, status, payment_status')
                .eq('business_id', bid)
                .eq('user_id', user.id)
                .limit(10);
            hasVerifiedTx = (bkRows as List).whereType<Map>().any((b) {
              final st = (b['status'] ?? '').toString().toLowerCase();
              final ps = (b['payment_status'] ?? '').toString().toLowerCase();
              return ps == 'paid' ||
                  st == 'completed' ||
                  st == 'checked_in' ||
                  st == 'confirmed' ||
                  st == 'in_progress';
            });
          } catch (_) {}
        }
      }

      if (mounted) {
        setState(() {
          _reviews = mapped;
          _hasAlreadyReviewed = alreadyReviewed;
          _canWriteReview = hasVerifiedTx && !alreadyReviewed;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  LiquidGlassSettings _glassSettings(bool isDark, {double blur = 2.0}) {
    return LiquidGlassSettings(
      thickness: 0.1,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: isDark ? 0.1 : 0.2,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    );
  }

  Widget _liquidGlassBox({
    required bool isDark,
    required Widget child,
    double radius = 20,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: _glassSettings(isDark),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.4),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.5),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }


  void _openImagePreview(BuildContext context, String imageUrl) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black.withValues(alpha: 0.92),
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            Center(
              child: InteractiveViewer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.network(
                    imageUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Padding(
                      padding: EdgeInsets.all(32),
                      child: HugeIcon(icon: HugeIcons.strokeRoundedImageNotFound01, color: Colors.white54, size: 54),
                    ), cacheWidth: 600, gaplessPlayback: true
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: GestureDetector(
                onTap: () => Navigator.pop(ctx),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, color: Colors.white, size: 22),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openVideoDialog(BuildContext context, String videoUrl, String reviewerName) {
    ReviewVideoDialog.show(
      context,
      videoUrl: videoUrl,
      title: 'Video: $reviewerName',
    );
  }

  void _openWriteReviewModal() {
    int rating = 5;
    final commentCtrl = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ImagePicker picker = ImagePicker();
    final List<XFile> attachedImages = [];
    XFile? attachedVideo;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          padding: EdgeInsets.only(
            left: 24,
            right: 24,
            top: 24,
            bottom: MediaQuery.of(context).viewInsets.bottom + 24,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E2228) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: SingleChildScrollView(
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
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Beri Penilaian & Ulasan',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Kongsi pengalaman anda di ${widget.shop['name'] ?? 'kedai ini'}',
                  style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 18),
                // Star Selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (idx) {
                    final starVal = idx + 1;
                    return IconButton(
                      iconSize: 34,
                      icon: HugeIcon(
                        icon: HugeIcons.strokeRoundedStar,
                        color: starVal <= rating ? Colors.amber : Colors.grey,
                        size: 34,
                      ),
                      onPressed: () => setModalState(() => rating = starVal),
                    );
                  }),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: commentCtrl,
                  maxLines: 4,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Apa yang anda suka atau cadangan anda? Tulis ulasan di sini...',
                    hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38, fontSize: 13.5),
                    filled: true,
                    fillColor: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 14),

                // Butang Tambah Foto & Video
                Row(
                  children: [
                    // Tambah Foto
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.blue,
                          side: BorderSide(color: Colors.blue.withValues(alpha: 0.4)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const HugeIcon(icon: HugeIcons.strokeRoundedImage01, color: Colors.blue, size: 18),
                        label: Text('review.add_photo'.tr(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          try {
                            final List<XFile> picked = await picker.pickMultiImage();
                            if (picked.isNotEmpty) {
                              setModalState(() {
                                attachedImages.addAll(picked);
                              });
                            }
                          } catch (e) {
                            debugPrint('[WriteReview] Pick image error: $e');
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Tambah Video
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.purpleAccent,
                          side: BorderSide(color: Colors.purpleAccent.withValues(alpha: 0.4)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const HugeIcon(icon: HugeIcons.strokeRoundedVideo01, color: Colors.purpleAccent, size: 18),
                        label: Text('review.add_video'.tr(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          try {
                            final XFile? vid = await picker.pickVideo(source: ImageSource.gallery);
                            if (vid != null) {
                              setModalState(() {
                                attachedVideo = vid;
                              });
                            }
                          } catch (e) {
                            debugPrint('[WriteReview] Pick video error: $e');
                          }
                        },
                      ),
                    ),
                  ],
                ),

                // Pratonton Lampiran Media Terpilih
                if (attachedImages.isNotEmpty || attachedVideo != null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ...attachedImages.map((img) => Chip(
                            avatar: const HugeIcon(icon: HugeIcons.strokeRoundedImage01, size: 16, color: Colors.blue),
                            label: Text(img.name, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis),
                            deleteIcon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 14),
                            onDeleted: () => setModalState(() => attachedImages.remove(img)),
                          )),
                      if (attachedVideo != null)
                        Chip(
                          avatar: const HugeIcon(icon: HugeIcons.strokeRoundedVideo01, size: 16, color: Colors.purpleAccent),
                          label: Text(attachedVideo!.name, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis),
                          deleteIcon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 14),
                          onDeleted: () => setModalState(() => attachedVideo = null),
                        ),
                    ],
                  ),
                ],

                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: () async {
                      final text = commentCtrl.text.trim();
                      if (text.isEmpty) {
                        showGlassToast(context, 'Sila masukkan ulasan anda', isError: true);
                        return;
                      }

                      final user = Supabase.instance.client.auth.currentUser;
                      if (user == null || _businessId.isEmpty) return;
                      try {
                        await Supabase.instance.client.from('reviews').insert({
                          'business_id': _businessId,
                          'user_id': user.id,
                          'rating': rating,
                          'comment': text,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          showGlassToast(context, 'review.already_reviewed_hint'.tr());
                          _loadReviewsAndEligibility();
                        }
                      } catch (_) {
                        if (mounted) {
                          showGlassToast(context, 'review.verified_only_hint'.tr(), isError: true);
                        }
                      }
                    },
                    child: Text('review.submit_review'.tr(), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF3A3A3C).withValues(alpha: 0.7);

    final String shopName = (widget.shop['business_name'] ?? widget.shop['trading_name'] ?? widget.shop['name'] ?? 'Store').toString();
    final int reviewCount = _reviews.length;
    final double ratingVal = reviewCount > 0
        ? _reviews.fold<double>(0.0, (sum, r) => sum + ((r['rating'] as num?)?.toDouble() ?? 5.0)) / reviewCount
        : 0.0;
    double starFrac(int star) {
      if (reviewCount == 0) return 0.0;
      final c = _reviews.where((r) => ((r['rating'] as num?)?.toInt() ?? 0) == star).length;
      return c / reviewCount;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
        child: Stack(
          children: [
            // Scrollable list
            ListView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                ((MediaQuery.sizeOf(context).width - 840.0) / 2).clamp(20.0, double.infinity),
                68,
                ((MediaQuery.sizeOf(context).width - 840.0) / 2).clamp(20.0, double.infinity),
                12,
              ),
                children: [
                  // Overall Rating Box
                  _liquidGlassBox(
                    isDark: isDark,
                    radius: 24,
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        // Left Score
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              reviewCount > 0 ? ratingVal.toStringAsFixed(1) : '—',
                              style: TextStyle(
                                fontSize: 44,
                                fontWeight: FontWeight.w900,
                                color: textPrimary,
                                letterSpacing: -1.0,
                              ),
                            ),
                            Row(
                              children: List.generate(
                                5,
                                (i) => HugeIcon(
                                  icon: HugeIcons.strokeRoundedStar,
                                  color: i < ratingVal.round() ? Colors.amber : Colors.grey.withValues(alpha: 0.3),
                                  size: 18,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'review.based_on_reviews'.tr(args: ['$reviewCount']),
                              style: TextStyle(color: textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                        const SizedBox(width: 24),
                        // Right Rating Bars
                        Expanded(
                          child: Column(
                            children: [
                              _ratingBar(5, starFrac(5), textSecondary),
                              _ratingBar(4, starFrac(4), textSecondary),
                              _ratingBar(3, starFrac(3), textSecondary),
                              _ratingBar(2, starFrac(2), textSecondary),
                              _ratingBar(1, starFrac(1), textSecondary),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (!_isLoading && !_canWriteReview) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.05)
                            : Colors.black.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isDark ? Colors.white12 : Colors.black12,
                        ),
                      ),
                      child: Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedShield01,
                            color: Color(0xFF10B981),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _hasAlreadyReviewed
                                  ? 'review.already_reviewed_hint'.tr()
                                  : 'review.verified_only_hint'.tr(),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),

                  // Filters
                  SizedBox(
                    height: 38,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: _filters.length,
                      itemBuilder: (context, idx) {
                        final isSelected = _selectedFilterIndex == idx;
                        return GestureDetector(
                          onTap: () => setState(() => _selectedFilterIndex = idx),
                          child: Container(
                            margin: const EdgeInsets.only(right: 10),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.blue
                                  : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05)),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Center(
                              child: Text(
                                _filters[idx],
                                style: TextStyle(
                                  color: isSelected ? Colors.white : textSecondary,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Reviews List
                  ..._reviews.where((rev) {
                    if (_selectedFilterIndex == 1) {
                      final imgs = rev['images'] as List?;
                      return (imgs != null && imgs.isNotEmpty) || rev['hasVideo'] == true;
                    }
                    if (_selectedFilterIndex == 2) return rev['rating'] == 5;
                    if (_selectedFilterIndex == 3) return rev['rating'] == 4;
                    return true;
                  }).map((rev) => Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _liquidGlassBox(
                          isDark: isDark,
                          radius: 20,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 18,
                                    backgroundColor: Colors.blue.withValues(alpha: 0.15),
                                    backgroundImage: rev['avatar'].toString().isNotEmpty
                                        ? NetworkImage(rev['avatar'])
                                        : null,
                                    child: rev['avatar'].toString().isEmpty
                                        ? const HugeIcon(icon: HugeIcons.strokeRoundedUser, color: Colors.blue, size: 20)
                                        : null,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          rev['name'],
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            Row(
                                              children: List.generate(
                                                rev['rating'] as int,
                                                (i) => const HugeIcon(icon: HugeIcons.strokeRoundedStar, color: Colors.amber, size: 14),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              rev['date'],
                                              style: TextStyle(color: textSecondary, fontSize: 11),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: Colors.green.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text('common.verified'.tr(), style: TextStyle(color: Colors.green, fontSize: 10, fontWeight: FontWeight.bold)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              if (rev['item'] != null && rev['item'].toString().isNotEmpty) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Purchased: ${rev['item']}',
                                    style: TextStyle(color: textSecondary, fontSize: 11, fontStyle: FontStyle.italic),
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              Text(
                                rev['comment'],
                                style: TextStyle(color: textPrimary, fontSize: 13, height: 1.4),
                              ),
                              // Foto Ulasan Pelanggan
                              if (rev['images'] != null && (rev['images'] as List).isNotEmpty) ...[
                                const SizedBox(height: 10),
                                SizedBox(
                                  height: 72,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    physics: const BouncingScrollPhysics(),
                                    itemCount: (rev['images'] as List).length,
                                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                                    itemBuilder: (context, imgIdx) {
                                      final imgUrl = (rev['images'] as List)[imgIdx].toString();
                                      return GestureDetector(
                                        onTap: () => _openImagePreview(context, imgUrl),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(10),
                                          child: Stack(
                                            children: [
                                              Image.network(
                                                imgUrl,
                                                width: 72,
                                                height: 72,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => Container(
                                                  width: 72,
                                                  height: 72,
                                                  color: Colors.white12,
                                                  child: const HugeIcon(icon: HugeIcons.strokeRoundedImageNotFound01, color: Colors.white38, size: 22),
                                                ), cacheWidth: 600, gaplessPlayback: true
                                              ),
                                              Positioned(
                                                bottom: 4,
                                                right: 4,
                                                child: Container(
                                                  padding: const EdgeInsets.all(3),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black.withValues(alpha: 0.60),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: const HugeIcon(icon: HugeIcons.strokeRoundedZoomInArea, color: Colors.white, size: 12),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                              // Video Ulasan Pelanggan
                              if (rev['hasVideo'] == true && rev['videoUrl'] != null) ...[
                                const SizedBox(height: 10),
                                GestureDetector(
                                  onTap: () => _openVideoDialog(context, rev['videoUrl'].toString(), rev['name'].toString()),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      width: 145,
                                      height: 86,
                                      color: Colors.black,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          if (rev['videoThumbnail'] != null && rev['videoThumbnail'].toString().isNotEmpty)
                                            Image.network(
                                              rev['videoThumbnail'].toString(),
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1E1E1E)), cacheWidth: 600, gaplessPlayback: true
                                            )
                                          else
                                            Container(color: const Color(0xFF1E1E1E)),
                                          Container(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Colors.black.withValues(alpha: 0.65),
                                                ],
                                              ),
                                            ),
                                          ),
                                          Center(
                                            child: Container(
                                              padding: const EdgeInsets.all(7),
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: Colors.black.withValues(alpha: 0.55),
                                                border: Border.all(color: Colors.white.withValues(alpha: 0.40)),
                                              ),
                                              child: const HugeIcon(icon: HugeIcons.strokeRoundedPlay, color: Colors.white, size: 22),
                                            ),
                                          ),
                                          Positioned(
                                            bottom: 6,
                                            right: 6,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.75),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const HugeIcon(icon: HugeIcons.strokeRoundedVideo01, color: Colors.white70, size: 10),
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    rev['videoDuration']?.toString() ?? '0:20',
                                                    style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  GestureDetector(
                                    onTap: () {
                                      setState(() {
                                        rev['isHelpful'] = !(rev['isHelpful'] as bool);
                                        rev['helpful'] = (rev['helpful'] as int) + (rev['isHelpful'] ? 1 : -1);
                                      });
                                    },
                                    child: Row(
                                      children: [
                                        HugeIcon(
                                          icon: HugeIcons.strokeRoundedThumbsUp,
                                          size: 15,
                                          color: rev['isHelpful'] ? Colors.blue : textSecondary,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Helpful (${rev['helpful']})',
                                          style: TextStyle(
                                            color: rev['isHelpful'] ? Colors.blue : textSecondary,
                                            fontSize: 12,
                                            fontWeight: rev['isHelpful'] ? FontWeight.bold : FontWeight.normal,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      )),

                  const SizedBox(height: 30),
                ],
              ),
            FloatingTopBar(
              isDark: isDark,
              fallbackRoute: '/customer-home',
              title: 'review.screen_title'.tr(),
              subtitle: shopName,
              actions: [
                if (_canWriteReview)
                  GlassNavButton(
                    icon: HugeIcons.strokeRoundedEdit02,
                    iconColor: Colors.blue,
                    isDark: isDark,
                    size: 42,
                    iconSize: 20,
                    onTap: _openWriteReviewModal,
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _ratingBar(int star, double fraction, Color labelColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text('$star', style: TextStyle(color: labelColor, fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(width: 6),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                backgroundColor: Colors.grey.withValues(alpha: 0.2),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.amber),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
