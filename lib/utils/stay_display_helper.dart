/// Shared display & media inheritance helper for Stay/Overnight listings across:
/// - StayDiscoveryHubScreen / StayResultsScreen
/// - BusinessStoreView
/// - StayRoomDetailScreen
/// - BookingsView
class StayDisplayHelper {
  const StayDisplayHelper._();

  /// Returns true when [room] represents a single entire-property stay
  /// (e.g. a 1-house homestay, chalet, or villa) whose unit name should NOT
  /// repeat or display awkward filler names when no custom unit label is set.
  static bool isSingleWholeUnit({
    required Map<String, dynamic> room,
    required int activeRoomTypesCount,
    int? totalUnitsOverride,
  }) {
    final unitMode =
        (room['unit_mode'] ?? 'room').toString().trim().toLowerCase();
    if (unitMode != 'whole_unit') return false;
    final totalUnits = totalUnitsOverride ?? parsedTotalUnits(room);
    return activeRoomTypesCount <= 1 && totalUnits <= 1;
  }

  /// Parses total physical units for [room] (without subtracting bookings).
  static int parsedTotalUnits(Map<String, dynamic> room) {
    final rawList = room['unit_list'];
    if (rawList is List && rawList.isNotEmpty) {
      return rawList.length;
    }
    final raw = room['units_count'];
    final n =
        raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '') ?? 1;
    return n < 1 ? 1 : n;
  }

  /// Returns true if [room] has a genuinely distinct custom unit name
  /// (as opposed to an auto-assigned property name or unmarked single whole-unit).
  static bool hasDistinctCustomUnitName({
    required Map<String, dynamic> room,
    required String businessName,
    required int activeRoomTypesCount,
  }) {
    final rawName = (room['name'] ?? '').toString().trim();
    if (rawName.isEmpty) return false;
    if (room['is_custom_name'] == false) return false;
    final cleanBiz = businessName.trim().toLowerCase();
    if (cleanBiz.isNotEmpty && rawName.toLowerCase() == cleanBiz) return false;

    final singleWhole = isSingleWholeUnit(
      room: room,
      activeRoomTypesCount: activeRoomTypesCount,
    );
    if (singleWhole && room['is_custom_name'] != true) {
      return false;
    }
    return true;
  }

  /// Resolves the best customer-facing title for a stay unit on Store View & Detail Screen.
  /// Avoids repeating awkward filler names or blanks for single whole-unit stays.
  static String resolveUnitDisplayTitle({
    required Map<String, dynamic> room,
    required String businessName,
    required int activeRoomTypesCount,
    required String wholeUnitLabel,
    String? bedroomsLabel,
  }) {
    final rawName = (room['name'] ?? '').toString().trim();
    final singleWhole = isSingleWholeUnit(
      room: room,
      activeRoomTypesCount: activeRoomTypesCount,
    );
    final distinctCustom = hasDistinctCustomUnitName(
      room: room,
      businessName: businessName,
      activeRoomTypesCount: activeRoomTypesCount,
    );
    if (singleWhole && !distinctCustom) {
      if (businessName.trim().isNotEmpty) return businessName.trim();
      if (bedroomsLabel != null && bedroomsLabel.trim().isNotEmpty) {
        return '$wholeUnitLabel • ${bedroomsLabel.trim()}';
      }
      return wholeUnitLabel;
    }
    if (rawName.isNotEmpty) return rawName;
    if (businessName.trim().isNotEmpty) return businessName.trim();
    return wholeUnitLabel;
  }

  /// Resolves the secondary spec/subtitle line on Stay Discovery result cards:
  /// - For single whole-unit stays without a distinct custom label (Airbnb/Booking style):
  ///   `"Whole Unit • 3 Bedrooms • 2 Bathrooms • 8 Guests"`.
  /// - For hotel rooms / multi-unit villas / custom-named units:
  ///   `"Deluxe King • 1 King Bed"` (with optional capacity fallback if bedType empty).
  static String resolveDiscoveryCardSubtitle({
    required Map<String, dynamic> room,
    required String businessName,
    required int activeRoomTypesCount,
    required String unitModeLabel,
    required String capacityLabel,
    String? bedroomsLabel,
    String? bathroomsLabel,
  }) {
    final rawName = (room['name'] ?? '').toString().trim();
    final bedType = (room['bed_type'] ?? '').toString().trim();
    final singleWhole = isSingleWholeUnit(
      room: room,
      activeRoomTypesCount: activeRoomTypesCount,
    );
    final distinctCustom = hasDistinctCustomUnitName(
      room: room,
      businessName: businessName,
      activeRoomTypesCount: activeRoomTypesCount,
    );

    if (singleWhole && !distinctCustom) {
      final parts = <String>[
        if (unitModeLabel.trim().isNotEmpty) unitModeLabel.trim(),
        if (bedroomsLabel != null && bedroomsLabel.trim().isNotEmpty)
          bedroomsLabel.trim(),
        if (bathroomsLabel != null && bathroomsLabel.trim().isNotEmpty)
          bathroomsLabel.trim(),
        if (capacityLabel.trim().isNotEmpty) capacityLabel.trim(),
      ];
      if (parts.isEmpty && bedType.isNotEmpty) return bedType;
      return parts.join(' • ');
    }

    final parts = <String>[
      if (rawName.isNotEmpty) rawName,
      if (bedType.isNotEmpty)
        bedType
      else if (capacityLabel.trim().isNotEmpty)
        capacityLabel.trim(),
    ];
    return parts.join(' • ');
  }

  /// Scarcity urgency ("Only X left") should ONLY appear when a listing actually
  /// has multiple units ([totalUnits] > 1). A 1-house homestay always has 1 unit,
  /// so displaying "Only 1 left" looks misleading/spammy.
  static bool shouldShowScarcityBadge({
    required int totalUnits,
    required int remainingUnits,
    int maxUrgencyThreshold = 2,
  }) {
    return totalUnits > 1 &&
        remainingUnits > 0 &&
        remainingUnits <= maxUrgencyThreshold;
  }

  /// Rejects private R2 S3 API endpoints (`*.r2.cloudflarestorage.com`) which
  /// cannot be fetched publicly (HTTP 400/403) so cards cleanly inherit cover photos.
  static bool isRenderableImageUrl(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return false;
    if (s.toLowerCase().contains('.r2.cloudflarestorage.com')) return false;
    return true;
  }

  /// Resolves the ordered hero image list for a room/unit with unified property fallback:
  /// `room.image_url` -> `room.gallery_urls` -> `shopCoverUrl` -> `propertyGallery[*].url` -> `shopLogoUrl`.
  static List<String> resolveHeroImages({
    required Map<String, dynamic> room,
    String? shopCoverUrl,
    List<Map<String, dynamic>> propertyGallery = const [],
    String? shopLogoUrl,
  }) {
    final out = <String>[];
    void addUnique(String? raw) {
      final s = (raw ?? '').trim();
      if (isRenderableImageUrl(s) && !out.contains(s)) {
        out.add(s);
      }
    }

    addUnique(room['image_url']?.toString());
    if (room['gallery_urls'] is List) {
      for (final item in (room['gallery_urls'] as List)) {
        addUnique(item?.toString());
      }
    }

    if (out.isEmpty) {
      addUnique(shopCoverUrl);
      for (final g in propertyGallery) {
        addUnique(g['url']?.toString());
      }
      if (out.isEmpty) {
        addUnique(shopLogoUrl);
      }
    }

    return out;
  }

  /// Resolves the best single thumbnail URL for a room/unit card.
  static String resolvePrimaryImage({
    required Map<String, dynamic> room,
    String? shopCoverUrl,
    List<Map<String, dynamic>> propertyGallery = const [],
    String? shopLogoUrl,
    bool preferShopCoverFirst = false,
  }) {
    if (preferShopCoverFirst && isRenderableImageUrl(shopCoverUrl)) {
      return shopCoverUrl!.trim();
    }
    final images = resolveHeroImages(
      room: room,
      shopCoverUrl: shopCoverUrl,
      propertyGallery: propertyGallery,
      shopLogoUrl: shopLogoUrl,
    );
    return images.isNotEmpty ? images.first : '';
  }
}
