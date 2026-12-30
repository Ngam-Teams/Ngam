import 'dart:ui' show Color;
import 'package:hugeicons/hugeicons.dart';

/// Unified overnight-stay profile configuration for the customer app (`Ngam`).
/// Mirrors `Ngam_Business/lib/features/settings/models/stay_profile_config.dart`
/// so Home Feed smart cards, Storefront units, and the Booking Engine stay
/// synchronized across `homestay`, `hotel`, `resort`, `chalet`, `roomstay`,
/// `glamping`, and `pet_hotel`.
enum StayKind {
  homestay,
  hotel,
  resort,
  chalet,
  roomstay,
  glamping,
  petHotel,
}

extension StayKindX on StayKind {
  String get id {
    switch (this) {
      case StayKind.homestay:
        return 'homestay';
      case StayKind.hotel:
        return 'hotel';
      case StayKind.resort:
        return 'resort';
      case StayKind.chalet:
        return 'chalet';
      case StayKind.roomstay:
        return 'roomstay';
      case StayKind.glamping:
        return 'glamping';
      case StayKind.petHotel:
        return 'pet_hotel';
    }
  }
}

class StayProfileConfig {
  final StayKind kind;
  final bool isPetHotel;
  final bool prefersWholeUnit;
  final bool showBedroomsAndBathrooms;
  final Color accentColor;
  final Color accentSecondary;
  final Color accentSoft;
  final List<List<dynamic>> primaryIcon;
  final String badgeFallbackKey;
  final List<String> supportedModuleIds;

  const StayProfileConfig({
    required this.kind,
    required this.isPetHotel,
    required this.prefersWholeUnit,
    required this.showBedroomsAndBathrooms,
    required this.accentColor,
    required this.accentSecondary,
    required this.accentSoft,
    required this.primaryIcon,
    required this.badgeFallbackKey,
    required this.supportedModuleIds,
  });

  String get id => kind.id;

  // ── Customer Home Feed L10n Keys ───────────────────────────────────────────
  String get typesCountBadgeKey => isPetHotel
      ? 'customer.pet_cabins_count_badge'
      : 'customer.room_types_count_badge';
  String get capacityBadgeKey => isPetHotel
      ? 'customer.pet_capacity_badge'
      : 'customer.stay_guests_badge';
  String get unitsBadgeKey => 'customer.stay_units_count_badge';

  // ── Business Storefront L10n Keys ──────────────────────────────────────────
  String get storeSectionTitleKey => isPetHotel
      ? 'store.pet_hotel_section_title'
      : (prefersWholeUnit
          ? 'store.stay_homestay_section_title'
          : 'store.stay_rooms_section_title');
  String get storeBookBtnKey =>
      isPetHotel ? 'store.pet_hotel_book_btn' : 'store.stay_book_btn';
  String get storeHeroTitleKey => isPetHotel
      ? 'store.booking_pet_hotel_hero_title'
      : 'store.booking_stay_hero_title';
  String get storeHeroDescKey => isPetHotel
      ? 'store.booking_pet_hotel_hero_desc'
      : 'store.booking_stay_hero_desc';
  String get storeHeroCtaKey => isPetHotel
      ? 'store.booking_pet_hotel_cta_btn'
      : 'store.booking_stay_cta_btn';
  String get storeCapacityPillKey =>
      isPetHotel ? 'store.stay_pets_pill' : 'store.stay_guests_pill';
  String get storeUnitsAvailPillKey =>
      isPetHotel ? 'store.stay_cabins_avail_pill' : 'store.stay_units_avail_pill';

  // ── Booking Wizard L10n Keys ───────────────────────────────────────────────
  String get roomsNotConfiguredTitleKey => isPetHotel
      ? 'booking.pet_cabins_not_configured_title'
      : 'booking.rooms_not_configured_title';
  String get roomsNotConfiguredDescKey => isPetHotel
      ? 'booking.pet_cabins_not_configured_desc'
      : 'booking.rooms_not_configured_desc';
  String get capacityUnitKey =>
      isPetHotel ? 'booking.pets_unit' : 'customer.stay_guests_badge';

  String unitModeTagKey(String? rawMode) {
    final m = (rawMode ?? '').trim().toLowerCase();
    if (isPetHotel) {
      if (m == 'pet_playpen') return 'store.stay_pet_playpen_tag';
      if (m == 'whole_unit' || m == 'pet_suite') {
        return 'store.stay_pet_suite_tag';
      }
      return 'store.stay_pet_cabin_tag';
    }
    final isWholeOrSuite = m == 'whole_unit' || m == 'pet_suite';
    return isWholeOrSuite ? 'store.stay_whole_unit_tag' : 'store.stay_room_tag';
  }

  List<List<dynamic>> unitModeIcon(String? rawMode) {
    final m = (rawMode ?? '').trim().toLowerCase();
    switch (m) {
      case 'whole_unit':
        return HugeIcons.strokeRoundedHome11;
      case 'pet_suite':
        return HugeIcons.strokeRoundedHome01;
      case 'pet_playpen':
        return HugeIcons.strokeRoundedSparkles;
      case 'pet_cabin':
        return HugeIcons.strokeRoundedBedDouble;
      case 'room':
        return HugeIcons.strokeRoundedHotel01;
      default:
        return primaryIcon;
    }
  }

  static bool isWholeOrSuiteMode(String? rawMode) {
    final m = (rawMode ?? '').trim().toLowerCase();
    return m == 'whole_unit' || m == 'pet_suite';
  }

  /// Key pet-hotel amenities exposed as filter pills in the Discovery Hub & Results.
  static const List<String> petHotelFilterAmenities = [
    'pet_cctv',
    'ac',
    'pet_vet_on_call',
    'pet_separate_species_zone',
    'pet_separate_cat_zone',
    'pet_outdoor_run',
    'pet_cage_free',
    'pet_grooming_avail',
    'pet_taxi',
    'pet_medication_support',
  ];

  String amenityLabelKey(String key) =>
      _storeAmenityLabels[key] ?? 'store.stay_amenity_$key';

  static const Map<String, String> _storeAmenityLabels = {
    'wifi': 'store.stay_amenity_wifi',
    'ac': 'store.stay_amenity_ac',
    'water_heater': 'store.stay_amenity_water_heater',
    'tv': 'store.stay_amenity_tv',
    'parking': 'store.stay_amenity_parking',
    'breakfast': 'store.stay_amenity_breakfast',
    'kitchen': 'store.stay_amenity_kitchen',
    'pool': 'store.stay_amenity_pool',
    'bbq': 'store.stay_amenity_bbq',
    'balcony': 'store.stay_amenity_balcony',
    'washer': 'store.stay_amenity_washer',
    'iron': 'store.stay_amenity_iron',
    'workspace': 'store.stay_amenity_workspace',
    'sejadah': 'store.stay_amenity_sejadah',
    'smart_lock': 'store.stay_amenity_smart_lock',
    'ev_charger': 'store.stay_amenity_ev_charger',
    'pet_cctv': 'store.stay_amenity_pet_cctv',
    'pet_litter': 'store.stay_amenity_pet_litter',
    'pet_cat_tree': 'store.stay_amenity_pet_cat_tree',
    'pet_food': 'store.stay_amenity_pet_food',
    'pet_playtime': 'store.stay_amenity_pet_playtime',
    'pet_filtered_water': 'store.stay_amenity_pet_filtered_water',
    'pet_daily_update': 'store.stay_amenity_pet_daily_update',
    'pet_air_purifier': 'store.stay_amenity_pet_air_purifier',
    'pet_vet_on_call': 'store.stay_amenity_pet_vet_on_call',
    'pet_separate_cat_zone': 'store.stay_amenity_pet_separate_cat_zone',
    'pet_separate_species_zone': 'store.stay_amenity_pet_separate_species_zone',
    'pet_outdoor_run': 'store.stay_amenity_pet_outdoor_run',
    'pet_cage_free': 'store.stay_amenity_pet_cage_free',
    'pet_grooming_avail': 'store.stay_amenity_pet_grooming_avail',
    'pet_taxi': 'store.stay_amenity_pet_taxi',
    'pet_medication_support': 'store.stay_amenity_pet_medication_support',
  };

  static const Color _stayPurple = Color(0xFF8B5CF6);
  static const Color _stayPurpleDark = Color(0xFF7C3AED);
  static const Color _stayPurpleSoft = Color(0xFFC4B5FD);
  static const Color _petAmber = Color(0xFFF59E0B);
  static const Color _petAmberDark = Color(0xFFD97706);
  static const Color _petAmberSoft = Color(0xFFFDE68A);

  static const StayProfileConfig homestay = StayProfileConfig(
    kind: StayKind.homestay,
    isPetHotel: false,
    prefersWholeUnit: true,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedHome11,
    badgeFallbackKey: 'customer.badge_homestay',
    supportedModuleIds: [
      'security_deposit',
      'smart_lock_pin',
      'extra_mattress',
      'house_rules',
      'bbq_addon',
    ],
  );

  static const StayProfileConfig chalet = StayProfileConfig(
    kind: StayKind.chalet,
    isPetHotel: false,
    prefersWholeUnit: true,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedHome11,
    badgeFallbackKey: 'customer.badge_chalet',
    supportedModuleIds: [
      'security_deposit',
      'bbq_addon',
      'extra_mattress',
      'house_rules',
    ],
  );

  static const StayProfileConfig glamping = StayProfileConfig(
    kind: StayKind.glamping,
    isPetHotel: false,
    prefersWholeUnit: true,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedSparkles,
    badgeFallbackKey: 'customer.badge_glamping',
    supportedModuleIds: [
      'security_deposit',
      'bbq_addon',
      'camp_activity',
      'breakfast_addon',
    ],
  );

  static const StayProfileConfig hotel = StayProfileConfig(
    kind: StayKind.hotel,
    isPetHotel: false,
    prefersWholeUnit: false,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedHotel01,
    badgeFallbackKey: 'customer.badge_hotel',
    supportedModuleIds: [
      'security_deposit',
      'late_checkout',
      'extra_bed',
      'breakfast_addon',
      'housekeeping_notes',
    ],
  );

  static const StayProfileConfig resort = StayProfileConfig(
    kind: StayKind.resort,
    isPetHotel: false,
    prefersWholeUnit: false,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedHotel01,
    badgeFallbackKey: 'customer.badge_resort',
    supportedModuleIds: [
      'security_deposit',
      'late_checkout',
      'extra_bed',
      'breakfast_addon',
      'resort_pass',
    ],
  );

  static const StayProfileConfig roomstay = StayProfileConfig(
    kind: StayKind.roomstay,
    isPetHotel: false,
    prefersWholeUnit: false,
    showBedroomsAndBathrooms: true,
    accentColor: _stayPurple,
    accentSecondary: _stayPurpleDark,
    accentSoft: _stayPurpleSoft,
    primaryIcon: HugeIcons.strokeRoundedBedDouble,
    badgeFallbackKey: 'customer.badge_roomstay',
    supportedModuleIds: [
      'security_deposit',
      'late_checkout',
      'smart_lock_pin',
    ],
  );

  static const StayProfileConfig petHotel = StayProfileConfig(
    kind: StayKind.petHotel,
    isPetHotel: true,
    prefersWholeUnit: false,
    showBedroomsAndBathrooms: false,
    accentColor: _petAmber,
    accentSecondary: _petAmberDark,
    accentSoft: _petAmberSoft,
    primaryIcon: HugeIcons.strokeRoundedBedDouble,
    badgeFallbackKey: 'customer.badge_pet_hotel',
    supportedModuleIds: [
      'vaccination_check',
      'feeding_schedule',
      'daily_photo_update',
      'medication_notes',
      'multi_pet_discount',
    ],
  );

  static StayProfileConfig? fromKindId(String? id) {
    final normalized = (id ?? '').trim().toLowerCase();
    switch (normalized) {
      case 'homestay':
      case 'stay':
        return homestay;
      case 'hotel':
      case 'hospitality':
        return hotel;
      case 'resort':
        return resort;
      case 'chalet':
        return chalet;
      case 'roomstay':
        return roomstay;
      case 'glamping':
        return glamping;
      case 'pet_hotel':
      case 'cat_hotel':
        return petHotel;
      default:
        return null;
    }
  }

  /// Resolves the matching [StayProfileConfig] for a shop/property, strictly
  /// excluding non-stay pet businesses (`pet_shop`, `pet_grooming`, `pet_clinic`,
  /// `pet_cafe`) and sports venues.
  static StayProfileConfig? resolve({
    String? businessType,
    String? categoryGroup,
    String? bookingMode,
    String? category,
    String? industry,
    bool hasRooms = false,
  }) {
    final bType = (businessType ?? '').trim().toLowerCase();
    final cGroup = (categoryGroup ?? '').trim().toLowerCase();
    final bMode = (bookingMode ?? '').trim().toLowerCase();
    final cat = (category ?? '').trim().toLowerCase();
    final ind = (industry ?? '').trim().toLowerCase();

    const nonStayPetTypes = {
      'pet_shop',
      'pet_grooming',
      'pet_clinic',
      'pet_cafe',
    };
    if (nonStayPetTypes.contains(bType)) return null;

    const sportsTypes = {
      'futsal_court',
      'badminton_court',
      'pickleball_court',
      'sports_complex',
      'fitness_gym',
      'yoga_pilates',
      'swimming_academy',
    };
    if (cGroup == 'sports' || sportsTypes.contains(bType)) return null;

    final direct = fromKindId(bType);
    if (direct != null) return direct;

    final combined = '$cat $ind';
    if (cGroup == 'pets') {
      final isBoardingText = combined.contains('hotel') ||
          combined.contains('boarding') ||
          combined.contains('asrama') ||
          combined.contains('inap');
      if (bMode == 'overnight' || hasRooms || isBoardingText) {
        return petHotel;
      }
      return null;
    }

    if (cGroup == 'stay' || bMode == 'overnight') {
      if (combined.contains('pet') ||
          combined.contains('kucing') ||
          combined.contains('haiwan') ||
          combined.contains('cat hotel')) {
        return petHotel;
      }
      return _inferHumanStayFromText(combined) ?? homestay;
    }

    final looksLikePet = combined.contains('pet') ||
        combined.contains('kucing') ||
        combined.contains('haiwan') ||
        combined.contains('cat');
    if (looksLikePet) {
      final isNonHotelPet = combined.contains('shop') ||
          combined.contains('kedai') ||
          combined.contains('groom') ||
          combined.contains('clinic') ||
          combined.contains('klinik') ||
          combined.contains('vet') ||
          combined.contains('cafe') ||
          combined.contains('kafe');
      final isBoardingPet = combined.contains('hotel') ||
          combined.contains('boarding') ||
          combined.contains('asrama') ||
          combined.contains('inap');
      if (!isNonHotelPet && (isBoardingPet || hasRooms)) {
        return petHotel;
      }
      return null;
    }

    final inferredHuman = _inferHumanStayFromText(combined);
    if (inferredHuman != null) return inferredHuman;

    if (hasRooms) return homestay;
    return null;
  }

  static StayProfileConfig? _inferHumanStayFromText(String combined) {
    if (combined.contains('glamping')) return glamping;
    if (combined.contains('chalet')) return chalet;
    if (combined.contains('resort')) return resort;
    if (combined.contains('roomstay')) return roomstay;
    if (combined.contains('homestay') ||
        combined.contains('villa') ||
        combined.contains('vila')) {
      return homestay;
    }
    if (combined.contains('hotel') || combined.contains('penginapan')) {
      return hotel;
    }
    return null;
  }
}
