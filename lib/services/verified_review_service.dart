import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'r2_storage_service.dart';

/// Represents a verified review returned from `public.reviews`.
class VerifiedReview {
  final String id;
  final String businessId;
  final String? userId;
  final String? bookingId;
  final String? orderId;
  final String reviewType; // 'stay' | 'booking' | 'order' | 'general'
  final int rating;
  final String comment;
  final List<String> images;
  final String serviceName;
  final String variantName;
  final String roomId;
  final String roomName;
  final DateTime? stayCheckIn;
  final int? stayNights;
  final int? ratingCleanliness;
  final int? ratingLocation;
  final int? ratingAccuracy;
  final int? ratingValue;
  final int? ratingService;
  final String reviewerName;
  final String reviewerAvatar;
  final String? merchantReply;
  final DateTime? merchantReplyAt;
  final bool isVerified;
  final DateTime createdAt;

  const VerifiedReview({
    required this.id,
    required this.businessId,
    required this.rating,
    required this.comment,
    required this.createdAt,
    this.userId,
    this.bookingId,
    this.orderId,
    this.reviewType = 'general',
    this.images = const [],
    this.serviceName = '',
    this.variantName = '',
    this.roomId = '',
    this.roomName = '',
    this.stayCheckIn,
    this.stayNights,
    this.ratingCleanliness,
    this.ratingLocation,
    this.ratingAccuracy,
    this.ratingValue,
    this.ratingService,
    this.reviewerName = '',
    this.reviewerAvatar = '',
    this.merchantReply,
    this.merchantReplyAt,
    this.isVerified = true,
  });

  bool get isStay => reviewType == 'stay' || roomName.isNotEmpty;

  String get displayLabel {
    if (roomName.isNotEmpty) return roomName;
    if (serviceName.isNotEmpty) return serviceName;
    return variantName;
  }

  factory VerifiedReview.fromMap(Map<String, dynamic> map) {
    final List<String> imgs = [];
    final rawImgs = map['images'] ?? map['image_urls'];
    if (rawImgs is List) {
      for (final item in rawImgs) {
        final s = item?.toString().trim() ?? '';
        if (s.startsWith('http://') || s.startsWith('https://')) {
          imgs.add(s);
        }
      }
    }

    return VerifiedReview(
      id: (map['id'] ?? '').toString(),
      businessId: (map['business_id'] ?? '').toString(),
      userId: map['user_id']?.toString(),
      bookingId: map['booking_id']?.toString(),
      orderId: map['order_id']?.toString(),
      reviewType: (map['review_type'] ?? 'general').toString().toLowerCase(),
      rating: ((map['rating'] as num?)?.toInt() ?? 5).clamp(1, 5),
      comment: (map['comment'] ?? '').toString().trim(),
      images: imgs,
      serviceName: (map['service_name'] ?? '').toString().trim(),
      variantName: (map['variant_name'] ?? '').toString().trim(),
      roomId: (map['room_id'] ?? '').toString().trim(),
      roomName: (map['room_name'] ?? '').toString().trim(),
      stayCheckIn: map['stay_check_in'] != null
          ? DateTime.tryParse(map['stay_check_in'].toString())
          : null,
      stayNights: (map['stay_nights'] as num?)?.toInt(),
      ratingCleanliness: (map['rating_cleanliness'] as num?)?.toInt(),
      ratingLocation: (map['rating_location'] as num?)?.toInt(),
      ratingAccuracy: (map['rating_accuracy'] as num?)?.toInt(),
      ratingValue: (map['rating_value'] as num?)?.toInt(),
      ratingService: (map['rating_service'] as num?)?.toInt(),
      reviewerName: (map['reviewer_name'] ?? '').toString().trim(),
      reviewerAvatar: (map['reviewer_avatar'] ?? '').toString().trim(),
      merchantReply: map['merchant_reply']?.toString().trim().isNotEmpty == true
          ? map['merchant_reply'].toString().trim()
          : null,
      merchantReplyAt: map['merchant_reply_at'] != null
          ? DateTime.tryParse(map['merchant_reply_at'].toString())
          : null,
      isVerified: map['is_verified'] != false,
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}

/// Booking.com / Airbnb-style aggregate summary for a property / store.
class BusinessReviewSummary {
  final double averageRating;
  final int totalReviews;
  final Map<int, int> starCounts;
  final double? avgCleanliness;
  final double? avgLocation;
  final double? avgAccuracy;
  final double? avgValue;
  final double? avgService;
  final int subRatingCount;

  const BusinessReviewSummary({
    this.averageRating = 0.0,
    this.totalReviews = 0,
    this.starCounts = const {5: 0, 4: 0, 3: 0, 2: 0, 1: 0},
    this.avgCleanliness,
    this.avgLocation,
    this.avgAccuracy,
    this.avgValue,
    this.avgService,
    this.subRatingCount = 0,
  });

  bool get hasSubRatings =>
      subRatingCount > 0 &&
      (avgCleanliness != null ||
          avgLocation != null ||
          avgAccuracy != null ||
          avgValue != null ||
          avgService != null);

  double starFraction(int star) {
    if (totalReviews <= 0) return 0.0;
    return (starCounts[star] ?? 0) / totalReviews;
  }

  /// Booking.com-style rating adjective key.
  String get qualityLabelKey {
    if (averageRating >= 4.7) return 'review.rating_exceptional';
    if (averageRating >= 4.3) return 'review.rating_excellent';
    if (averageRating >= 3.8) return 'review.rating_very_good';
    if (averageRating >= 3.2) return 'review.rating_pleasant';
    return 'review.rating_average';
  }

  factory BusinessReviewSummary.fromMap(Map<String, dynamic> map) {
    return BusinessReviewSummary(
      averageRating: (map['average_rating'] as num?)?.toDouble() ?? 0.0,
      totalReviews: (map['total_reviews'] as num?)?.toInt() ?? 0,
      starCounts: {
        5: (map['star_5'] as num?)?.toInt() ?? 0,
        4: (map['star_4'] as num?)?.toInt() ?? 0,
        3: (map['star_3'] as num?)?.toInt() ?? 0,
        2: (map['star_2'] as num?)?.toInt() ?? 0,
        1: (map['star_1'] as num?)?.toInt() ?? 0,
      },
      avgCleanliness: (map['avg_cleanliness'] as num?)?.toDouble(),
      avgLocation: (map['avg_location'] as num?)?.toDouble(),
      avgAccuracy: (map['avg_accuracy'] as num?)?.toDouble(),
      avgValue: (map['avg_value'] as num?)?.toDouble(),
      avgService: (map['avg_service'] as num?)?.toDouble(),
      subRatingCount: (map['sub_rating_count'] as num?)?.toInt() ?? 0,
    );
  }

  factory BusinessReviewSummary.fromReviewsList(List<VerifiedReview> list) {
    if (list.isEmpty) return const BusinessReviewSummary();
    final counts = {5: 0, 4: 0, 3: 0, 2: 0, 1: 0};
    double sum = 0;
    double cSum = 0, lSum = 0, aSum = 0, vSum = 0, sSum = 0;
    int cN = 0, lN = 0, aN = 0, vN = 0, sN = 0, subN = 0;

    for (final r in list) {
      sum += r.rating;
      counts[r.rating] = (counts[r.rating] ?? 0) + 1;
      bool hasAnySub = false;
      if (r.ratingCleanliness != null) {
        cSum += r.ratingCleanliness!;
        cN++;
        hasAnySub = true;
      }
      if (r.ratingLocation != null) {
        lSum += r.ratingLocation!;
        lN++;
        hasAnySub = true;
      }
      if (r.ratingAccuracy != null) {
        aSum += r.ratingAccuracy!;
        aN++;
        hasAnySub = true;
      }
      if (r.ratingValue != null) {
        vSum += r.ratingValue!;
        vN++;
        hasAnySub = true;
      }
      if (r.ratingService != null) {
        sSum += r.ratingService!;
        sN++;
        hasAnySub = true;
      }
      if (hasAnySub) subN++;
    }

    return BusinessReviewSummary(
      averageRating: sum / list.length,
      totalReviews: list.length,
      starCounts: counts,
      avgCleanliness: cN > 0 ? cSum / cN : null,
      avgLocation: lN > 0 ? lSum / lN : null,
      avgAccuracy: aN > 0 ? aSum / aN : null,
      avgValue: vN > 0 ? vSum / vN : null,
      avgService: sN > 0 ? sSum / sN : null,
      subRatingCount: subN,
    );
  }
}

/// Represents a completed booking or order that the current user is eligible to review.
class ReviewableTransaction {
  final String kind; // 'stay' | 'booking' | 'order'
  final String? bookingId;
  final String? orderId;
  final String title;
  final String roomId;
  final String roomName;
  final DateTime? date;
  final int? nights;
  final String shortRef;

  const ReviewableTransaction({
    required this.kind,
    required this.title,
    this.bookingId,
    this.orderId,
    this.roomId = '',
    this.roomName = '',
    this.date,
    this.nights,
    this.shortRef = '',
  });

  bool get isStay => kind == 'stay';

  factory ReviewableTransaction.fromMap(Map<String, dynamic> map) {
    return ReviewableTransaction(
      kind: (map['kind'] ?? 'booking').toString().toLowerCase(),
      bookingId: map['booking_id']?.toString(),
      orderId: map['order_id']?.toString(),
      title: (map['title'] ?? '').toString().trim(),
      roomId: (map['room_id'] ?? '').toString().trim(),
      roomName: (map['room_name'] ?? '').toString().trim(),
      date: map['date'] != null ? DateTime.tryParse(map['date'].toString()) : null,
      nights: (map['nights'] as num?)?.toInt(),
      shortRef: (map['short_ref'] ?? '').toString().trim(),
    );
  }
}

class BusinessReviewEligibility {
  final bool canReview;
  final bool isOwner;
  final bool hasReviewedBefore;
  final List<ReviewableTransaction> items;

  const BusinessReviewEligibility({
    this.canReview = false,
    this.isOwner = false,
    this.hasReviewedBefore = false,
    this.items = const [],
  });
}

class SubmitReviewResult {
  final bool ok;
  final String? code;
  final String? message;
  final String? reviewId;
  final double? averageRating;
  final int? totalReviews;

  const SubmitReviewResult({
    required this.ok,
    this.code,
    this.message,
    this.reviewId,
    this.averageRating,
    this.totalReviews,
  });
}

/// Centralized, zero-loophole review service backed by PostgreSQL SECURITY DEFINER RPCs.
class VerifiedReviewService {
  VerifiedReviewService._();

  static final SupabaseClient _client = Supabase.instance.client;
  static const Duration _readTimeout = Duration(seconds: 8);

  /// Fetches live Booking.com-style summary for a business/property.
  static Future<BusinessReviewSummary> fetchBusinessSummary(
    String businessId, {
    bool fallbackToReviewsFetch = true,
  }) async {
    final bid = businessId.trim();
    if (bid.isEmpty) return const BusinessReviewSummary();
    try {
      final res = await _client
          .rpc(
            'get_business_review_summary',
            params: {'p_business_id': bid},
          )
          .timeout(_readTimeout);
      if (res is Map) {
        return BusinessReviewSummary.fromMap(Map<String, dynamic>.from(res));
      }
    } catch (e) {
      debugPrint('[VerifiedReviewService] summary RPC fallback: $e');
      if (fallbackToReviewsFetch) {
        final list = await fetchBusinessReviews(bid, limit: 100);
        return BusinessReviewSummary.fromReviewsList(list);
      }
    }
    return const BusinessReviewSummary();
  }

  /// Fetches verified reviews for a business (optionally prioritizing a room).
  static Future<List<VerifiedReview>> fetchBusinessReviews(
    String businessId, {
    String? roomId,
    int limit = 50,
  }) async {
    final bid = businessId.trim();
    if (bid.isEmpty) return const [];
    try {
      final rows = await _client
          .from('reviews')
          .select('*')
          .eq('business_id', bid)
          .order('created_at', ascending: false)
          .limit(limit)
          .timeout(_readTimeout);

      final list = (rows as List)
          .whereType<Map>()
          .map((e) => VerifiedReview.fromMap(Map<String, dynamic>.from(e)))
          .toList();

      if (roomId != null && roomId.trim().isNotEmpty) {
        final target = roomId.trim();
        list.sort((a, b) {
          final aMatch = a.roomId == target ? 0 : 1;
          final bMatch = b.roomId == target ? 0 : 1;
          if (aMatch != bMatch) return aMatch.compareTo(bMatch);
          return b.createdAt.compareTo(a.createdAt);
        });
      }
      return list;
    } catch (e) {
      debugPrint('[VerifiedReviewService] fetchBusinessReviews error: $e');
      return const [];
    }
  }

  /// Checks whether the logged-in user has truly COMPLETED unreviewed stays/orders
  /// for [businessId]. Enforced server-side via `get_reviewable_transactions_for_business`.
  static Future<BusinessReviewEligibility> fetchEligibility(
    String businessId,
  ) async {
    final bid = businessId.trim();
    if (bid.isEmpty || _client.auth.currentUser == null) {
      return const BusinessReviewEligibility();
    }
    try {
      final res = await _client
          .rpc(
            'get_reviewable_transactions_for_business',
            params: {'p_business_id': bid},
          )
          .timeout(_readTimeout);
      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final rawItems = map['items'] is List ? (map['items'] as List) : const [];
        final items = rawItems
            .whereType<Map>()
            .map((e) => ReviewableTransaction.fromMap(Map<String, dynamic>.from(e)))
            .toList();
        return BusinessReviewEligibility(
          canReview: map['can_review'] == true && items.isNotEmpty,
          isOwner: map['is_owner'] == true,
          hasReviewedBefore: map['has_reviewed_before'] == true,
          items: items,
        );
      }
    } catch (e) {
      debugPrint('[VerifiedReviewService] fetchEligibility error: $e');
    }
    return const BusinessReviewEligibility();
  }

  /// Returns sets of booking IDs and order IDs already reviewed by the logged-in user.
  static Future<({Set<String> bookingIds, Set<String> orderIds})>
      fetchMyReviewedIds() async {
    if (_client.auth.currentUser == null) {
      return (bookingIds: <String>{}, orderIds: <String>{});
    }
    try {
      final res =
          await _client.rpc('get_my_reviewed_ids').timeout(_readTimeout);
      if (res is Map) {
        final bIds = (res['booking_ids'] is List)
            ? (res['booking_ids'] as List).map((e) => e.toString()).toSet()
            : <String>{};
        final oIds = (res['order_ids'] is List)
            ? (res['order_ids'] as List).map((e) => e.toString()).toSet()
            : <String>{};
        return (bookingIds: bIds, orderIds: oIds);
      }
    } catch (e) {
      debugPrint('[VerifiedReviewService] fetchMyReviewedIds error: $e');
    }
    return (bookingIds: <String>{}, orderIds: <String>{});
  }

  /// Uploads optional photos to Cloudflare R2 and submits a verified review via
  /// `submit_verified_review` RPC (strictly enforces completed booking/order ownership).
  static Future<SubmitReviewResult> submitVerifiedReview({
    required String businessId,
    required int rating,
    required String comment,
    String? bookingId,
    String? orderId,
    List<XFile> photos = const [],
    List<String> preUploadedImageUrls = const [],
    int? ratingCleanliness,
    int? ratingLocation,
    int? ratingAccuracy,
    int? ratingValue,
    int? ratingService,
    String variantName = '',
  }) async {
    try {
      final List<String> uploadedUrls = [...preUploadedImageUrls];
      for (final photo in photos.take(4)) {
        final bytes = await photo.readAsBytes();
        final url = await R2StorageService().uploadMedia(
          bytes: bytes,
          fileName: photo.name,
          folder: 'reviews',
          mimeType: photo.mimeType ?? 'image/jpeg',
        );
        if (url.isNotEmpty) {
          uploadedUrls.add(url);
        }
      }

      final res = await _client.rpc(
        'submit_verified_review',
        params: {
          'p_business_id': businessId,
          'p_rating': rating.clamp(1, 5),
          'p_comment': comment.trim(),
          'p_booking_id': (bookingId != null && bookingId.trim().isNotEmpty)
              ? bookingId.trim()
              : null,
          'p_order_id': (orderId != null && orderId.trim().isNotEmpty)
              ? orderId.trim()
              : null,
          'p_images': uploadedUrls,
          'p_rating_cleanliness': ratingCleanliness,
          'p_rating_location': ratingLocation,
          'p_rating_accuracy': ratingAccuracy,
          'p_rating_value': ratingValue,
          'p_rating_service': ratingService,
          'p_variant_name': variantName,
        },
      );

      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final ok = map['ok'] == true;
        final code = map['code']?.toString();
        return SubmitReviewResult(
          ok: ok,
          code: code,
          message: ok
              ? 'review.thank_you_feedback'.tr()
              : _localizedErrorForCode(code),
          reviewId: map['review_id']?.toString(),
          averageRating: (map['average_rating'] as num?)?.toDouble(),
          totalReviews: (map['total_reviews'] as num?)?.toInt(),
        );
      }

      return SubmitReviewResult(
        ok: false,
        code: 'unknown',
        message: 'review.submit_error'.tr(),
      );
    } catch (e) {
      debugPrint('[VerifiedReviewService] submitVerifiedReview error: $e');
      return SubmitReviewResult(
        ok: false,
        code: 'exception',
        message: 'review.submit_error'.tr(),
      );
    }
  }

  static String _localizedErrorForCode(String? code) {
    switch (code) {
      case 'not_completed':
        return 'review.err_not_completed'.tr();
      case 'already_reviewed':
        return 'review.err_already_reviewed'.tr();
      case 'self_review_forbidden':
        return 'review.err_self_review'.tr();
      case 'not_owner':
        return 'review.err_not_owner'.tr();
      default:
        return 'review.submit_error'.tr();
    }
  }
}
