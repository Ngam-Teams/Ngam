import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../utils/ngam_surface_tokens.dart';
import '../../utils/stay_availability_helper.dart';
import '../../utils/stay_display_helper.dart';
import '../../utils/stay_profile_config.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/property_reviews_section.dart';
import '../../widgets/stay_photo_tour_gallery.dart';

/// Boutique Hospitality Stay Unit Detail Screen.
/// Memaparkan foto hero penuh dengan overlay kaca berfros, kad spesifikasi berwarna,
/// garis masa daftar masuk/keluar, kemudahan berikon khusus, ulasan tetamu disahkan,
/// serta bar tempahan gradien.
class StayRoomDetailScreen extends StatelessWidget {
  final Map<String, dynamic> room;
  final String shopName;
  final StayProfileConfig stayProfile;
  final VoidCallback onBookNow;
  final String? businessId;
  final Map<String, dynamic>? shop;
  final List<Map<String, dynamic>> propertyGallery;
  final Map<String, dynamic>? stayPolicies;
  final Map<String, dynamic>? petPolicies;
  final bool hideBookingBar;
  final DateTime? checkIn;
  final int? nights;
  final int? guests;
  final int? roomsCount;
  final int? remainingUnits;
  final int activeRoomTypesCount;

  const StayRoomDetailScreen({
    super.key,
    required this.room,
    required this.shopName,
    required this.stayProfile,
    required this.onBookNow,
    this.businessId,
    this.shop,
    this.propertyGallery = const [],
    this.stayPolicies,
    this.petPolicies,
    this.hideBookingBar = false,
    this.checkIn,
    this.nights,
    this.guests,
    this.roomsCount,
    this.remainingUnits,
    this.activeRoomTypesCount = 1,
  });

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  (List<List<dynamic>>, Color) _amenityVisual(String key) {
    switch (key.toLowerCase()) {
      case 'wifi':
        return (HugeIcons.strokeRoundedWifi01, const Color(0xFF38BDF8));
      case 'ac':
        return (HugeIcons.strokeRoundedSnow, const Color(0xFF22D3EE));
      case 'water_heater':
        return (HugeIcons.strokeRoundedFire, const Color(0xFFFB923C));
      case 'tv':
        return (HugeIcons.strokeRoundedTv01, const Color(0xFFA78BFA));
      case 'parking':
        return (HugeIcons.strokeRoundedCar01, const Color(0xFF60A5FA));
      case 'breakfast':
        return (HugeIcons.strokeRoundedCoffee02, const Color(0xFFFBBF24));
      case 'kitchen':
        return (HugeIcons.strokeRoundedRestaurant01, const Color(0xFF34D399));
      case 'pool':
        return (HugeIcons.strokeRoundedSwimming, const Color(0xFF2DD4BF));
      case 'bbq':
        return (HugeIcons.strokeRoundedFirePit, const Color(0xFFF97316));
      case 'balcony':
        return (HugeIcons.strokeRoundedSun03, const Color(0xFFC084FC));
      case 'washer':
        return (HugeIcons.strokeRoundedSparkles, const Color(0xFF38BDF8));
      case 'iron':
        return (HugeIcons.strokeRoundedSparkles, const Color(0xFFF472B6));
      case 'workspace':
        return (HugeIcons.strokeRoundedLaptop, const Color(0xFF818CF8));
      case 'sejadah':
        return (HugeIcons.strokeRoundedMosque01, const Color(0xFF10B981));
      case 'smart_lock':
        return (HugeIcons.strokeRoundedKey01, const Color(0xFF34D399));
      case 'ev_charger':
        return (HugeIcons.strokeRoundedFlash, const Color(0xFFFACC15));
      case 'pet_cctv':
        return (HugeIcons.strokeRoundedCamera01, const Color(0xFF38BDF8));
      case 'pet_litter':
        return (HugeIcons.strokeRoundedSparkles, const Color(0xFF34D399));
      case 'pet_cat_tree':
        return (HugeIcons.strokeRoundedHome01, const Color(0xFFFBBF24));
      case 'pet_food':
        return (HugeIcons.strokeRoundedRestaurant01, const Color(0xFFFB923C));
      case 'pet_playtime':
        return (HugeIcons.strokeRoundedFavourite, const Color(0xFFF472B6));
      case 'pet_filtered_water':
        return (HugeIcons.strokeRoundedDroplet, const Color(0xFF22D3EE));
      case 'pet_daily_update':
        return (HugeIcons.strokeRoundedSmartPhone01, const Color(0xFFA78BFA));
      case 'pet_air_purifier':
        return (HugeIcons.strokeRoundedSnow, const Color(0xFF2DD4BF));
      case 'pet_vet_on_call':
        return (HugeIcons.strokeRoundedHospital02, const Color(0xFFEF4444));
      case 'pet_separate_cat_zone':
        return (HugeIcons.strokeRoundedShield01, const Color(0xFFF59E0B));
      case 'pet_separate_species_zone':
        return (HugeIcons.strokeRoundedGridView, const Color(0xFF10B981));
      case 'pet_outdoor_run':
        return (HugeIcons.strokeRoundedSun03, const Color(0xFF22C55E));
      case 'pet_cage_free':
        return (HugeIcons.strokeRoundedHome11, const Color(0xFF38BDF8));
      case 'pet_grooming_avail':
        return (HugeIcons.strokeRoundedScissor, const Color(0xFFC084FC));
      case 'pet_taxi':
        return (HugeIcons.strokeRoundedCar01, const Color(0xFF60A5FA));
      case 'pet_medication_support':
        return (HugeIcons.strokeRoundedFirstAidKit, const Color(0xFFFB7185));
      default:
        return (HugeIcons.strokeRoundedCheckmarkCircle02, stayProfile.accentColor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final double screenW = MediaQuery.sizeOf(context).width;
    final bool isDesktop = screenW >= 900;
    final bg = NgamSurfaceTokens.scaffoldBg(isDark);
    final surface = NgamSurfaceTokens.cardBg(isDark);
    final textPrimary = NgamSurfaceTokens.textPrimary(isDark);
    final textSecondary = NgamSurfaceTokens.textSecondary(isDark);
    final borderColor = NgamSurfaceTokens.divider(isDark);

    final accent = stayProfile.accentColor;
    final accentSecondary = stayProfile.accentSecondary;
    final accentSoft = stayProfile.accentSoft;

    final String bedType = (room['bed_type'] ?? '').toString().trim();
    final String description = (room['description'] ?? '').toString().trim();
    final String dimensions = (room['dimensions'] ?? '').toString().trim();
    final String maxPetSize =
        (room['max_pet_size'] ?? '').toString().trim().toLowerCase();
    final String unitMode = (room['unit_mode'] ?? 'room').toString();
    final double nightRate = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final double weekendRate = (room['weekend_rate'] as num?)?.toDouble() ?? 0.0;
    final int maxGuests = (room['max_guests'] as num?)?.toInt() ?? (hideBookingBar ? 0 : 2);
    final int bedrooms = (room['bedrooms'] as num?)?.toInt() ?? 0;
    final int bathrooms = (room['bathrooms'] as num?)?.toInt() ?? 0;
    final String name = StayDisplayHelper.resolveUnitDisplayTitle(
      room: room,
      businessName: shopName,
      activeRoomTypesCount: activeRoomTypesCount,
      wholeUnitLabel: stayProfile.unitModeTagKey(unitMode).tr(),
      bedroomsLabel: bedrooms > 0
          ? 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms'])
          : null,
    );
    final int effectiveUnits = StayAvailabilityHelper.effectiveUnitsCount(room);
    final int? displayedUnits =
        hideBookingBar ? null : (remainingUnits ?? effectiveUnits);
    final String checkInTime = (room['check_in_time'] ??
            (stayProfile.isPetHotel ? '10:00' : '15:00'))
        .toString()
        .trim();
    final String checkOutTime = (room['check_out_time'] ??
            (stayProfile.isPetHotel ? '18:00' : '12:00'))
        .toString()
        .trim();
    final int safeNights = (nights ?? 1).clamp(1, 30);
    final int safeRooms = (roomsCount ?? 1).clamp(1, 20);
    final bool hasDateContext = !hideBookingBar && checkIn != null;
    final double stayTotal = (hasDateContext && nightRate > 0)
        ? StayAvailabilityHelper.calculateStayTotal(
            room,
            checkIn!,
            safeNights,
            roomsCount: safeRooms,
          )
        : 0.0;
    final double displayNightRate = (hasDateContext && safeNights == 1 && nightRate > 0)
        ? StayAvailabilityHelper.calculateStayTotal(
            room,
            checkIn!,
            1,
            roomsCount: 1,
          )
        : nightRate;
    final double resolvedDeposit =
        StayAvailabilityHelper.resolveSecurityDeposit(room, stayPolicies);
    final String localeStr = context.locale.toString();
    final List<String> heroImages = StayDisplayHelper.resolveHeroImages(
      room: room,
      shopCoverUrl: shop?['business_cover_url']?.toString(),
      propertyGallery: propertyGallery,
      shopLogoUrl: shop?['business_logo_url']?.toString(),
    );
    final List<String> amenities = (room['amenities'] is List)
        ? (room['amenities'] as List).map((e) => e.toString()).toList()
        : const [];
    final modeIcon = stayProfile.unitModeIcon(unitMode);

    final List<Widget> specCards = [];
    if (maxGuests > 0) {
      specCards.add(
        Expanded(
          child: _specCard(
            icon: stayProfile.isPetHotel
                ? HugeIcons.strokeRoundedSparkles
                : HugeIcons.strokeRoundedUserGroup,
            value: stayProfile.storeCapacityPillKey.tr(args: ['$maxGuests']),
            tint: accent,
            surface: surface,
            textPrimary: textPrimary,
            isDark: isDark,
          ),
        ),
      );
    }
    if (stayProfile.isPetHotel && dimensions.isNotEmpty) {
      if (specCards.isNotEmpty) specCards.add(const SizedBox(width: 10));
      specCards.add(
        Expanded(
          child: _specCard(
            icon: HugeIcons.strokeRoundedHome01,
            value: dimensions,
            tint: const Color(0xFF38BDF8),
            surface: surface,
            textPrimary: textPrimary,
            isDark: isDark,
          ),
        ),
      );
    }
    if (stayProfile.isPetHotel && maxPetSize.isNotEmpty) {
      if (specCards.isNotEmpty) specCards.add(const SizedBox(width: 10));
      specCards.add(
        Expanded(
          child: _specCard(
            icon: HugeIcons.strokeRoundedShield01,
            value: 'pet_stay.size_$maxPetSize'.tr(),
            tint: const Color(0xFF10B981),
            surface: surface,
            textPrimary: textPrimary,
            isDark: isDark,
          ),
        ),
      );
    }
    if (stayProfile.showBedroomsAndBathrooms && unitMode == 'whole_unit' && bedrooms > 0) {
      if (specCards.isNotEmpty) specCards.add(const SizedBox(width: 10));
      specCards.add(
        Expanded(
          child: _specCard(
            icon: HugeIcons.strokeRoundedBedDouble,
            value: 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms']),
            tint: const Color(0xFF38BDF8),
            surface: surface,
            textPrimary: textPrimary,
            isDark: isDark,
          ),
        ),
      );
    }
    if (stayProfile.showBedroomsAndBathrooms && bathrooms > 0) {
      if (specCards.isNotEmpty) specCards.add(const SizedBox(width: 10));
      specCards.add(
        Expanded(
          child: _specCard(
            icon: HugeIcons.strokeRoundedDroplet,
            value: 'store.stay_bathrooms_pill'.tr(args: ['$bathrooms']),
            tint: const Color(0xFF2DD4BF),
            surface: surface,
            textPrimary: textPrimary,
            isDark: isDark,
          ),
        ),
      );
    }

    final List<Widget> topInfoWidgets = [
                    // Room label (left) & live availability / units count (right) above room title
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _frostedHeroPill(
                          icon: modeIcon,
                          iconColor: accentSoft,
                          label: stayProfile.unitModeTagKey(unitMode).tr(),
                          borderColor: accent.withValues(alpha: 0.4),
                        ),
                        if (displayedUnits != null)
                          if (displayedUnits <= 0)
                            _frostedHeroPill(
                              dotColor: const Color(0xFFEF4444),
                              label: 'stay_hub.booked_out_tag'.tr(),
                              borderColor: const Color(0xFFEF4444).withValues(alpha: 0.45),
                            )
                          else if (remainingUnits != null &&
                              StayDisplayHelper.shouldShowScarcityBadge(
                                totalUnits: effectiveUnits,
                                remainingUnits: displayedUnits,
                              ))
                            _frostedHeroPill(
                              dotColor: const Color(0xFFF97316),
                              label: 'stay_hub.only_n_left'.tr(args: ['$displayedUnits']),
                              borderColor: const Color(0xFFF97316).withValues(alpha: 0.45),
                            )
                          else if (effectiveUnits <= 1)
                            _frostedHeroPill(
                              dotColor: const Color(0xFF10B981),
                              label: 'stay_hub.available_tag'.tr(),
                              borderColor: const Color(0xFF10B981).withValues(alpha: 0.4),
                            )
                          else
                            _frostedHeroPill(
                              dotColor: const Color(0xFF10B981),
                              label: stayProfile.storeUnitsAvailPillKey
                                  .tr(args: ['$displayedUnits']),
                              borderColor: const Color(0xFF10B981).withValues(alpha: 0.4),
                            ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Room / Unit Title
                    Text(
                      name,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        height: 1.15,
                      ),
                    ),

                    if (bedType.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedBedDouble,
                            color: accent,
                            size: 16,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              bedType,
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if ((room['dimensions'] ?? '').toString().trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedMaximize01,
                            color: accent,
                            size: 15,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              room['dimensions'].toString().trim(),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (hasDateContext) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: accent.withValues(alpha: isDark ? 0.30 : 0.22),
                          ),
                        ),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedCalendar03,
                              color: accent,
                              size: 16,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                '${DateFormat('d MMM', localeStr).format(checkIn!)} → ${DateFormat('d MMM', localeStr).format(StayAvailabilityHelper.addDays(checkIn!, safeNights))} · ${stayProfile.isPetHotel ? (safeRooms > 1 ? 'stay_hub.for_n_nights_cabins'.tr(args: ['$safeNights', '$safeRooms']) : 'stay_hub.for_n_nights_cabin'.tr(args: ['$safeNights'])) : (safeRooms > 1 ? 'stay_hub.for_n_nights_rooms'.tr(args: ['$safeNights', '$safeRooms']) : 'stay_hub.for_n_nights_room'.tr(args: ['$safeNights']))}${guests != null ? ' · ${(stayProfile.isPetHotel ? 'stay_hub.pets_short_hub' : 'stay_hub.guests_short').tr(args: ['$guests'])}' : ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (specCards.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      // Color-Coded Hospitality Specs Cards
                      Row(children: specCards),
                    ],
                    const SizedBox(height: 14),

                    // Vibrant Check-In / Check-Out Timeline Card
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            accent.withValues(alpha: isDark ? 0.14 : 0.07),
                            surface,
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: accent.withValues(alpha: isDark ? 0.26 : 0.18),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _timeBlock(
                              icon: HugeIcons.strokeRoundedLogin03,
                              tint: const Color(0xFF10B981),
                              label: stayProfile.isPetHotel
                                  ? 'store.pet_dropoff_label'.tr()
                                  : 'store.stay_checkin_label'.tr(),
                              time: checkInTime,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              isDark: isDark,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedArrowRight02,
                              color: textSecondary.withValues(alpha: 0.5),
                              size: 18,
                            ),
                          ),
                          Expanded(
                            child: _timeBlock(
                              icon: HugeIcons.strokeRoundedLogout03,
                              tint: const Color(0xFFF59E0B),
                              label: stayProfile.isPetHotel
                                  ? 'store.pet_pickup_label'.tr()
                                  : 'store.stay_checkout_label'.tr(),
                              time: checkOutTime,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              isDark: isDark,
                            ),
                          ),
                        ],
                      ),
                    ),
    ];

    final List<Widget> lowerDetailWidgets = [
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(
                        icon: HugeIcons.strokeRoundedInformationCircle,
                        title: 'store.stay_description_title'.tr(),
                        accent: accent,
                        textPrimary: textPrimary,
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: borderColor),
                        ),
                        child: Text(
                          description,
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 13.5,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],

                    // Susunan Bilik Tidur (mod Unit Penuh: baca child_rooms, fallback bedroom_layouts)
                    if ((room['child_rooms'] is List && (room['child_rooms'] as List).isNotEmpty) ||
                        (room['bedroom_layouts'] is List && (room['bedroom_layouts'] as List).isNotEmpty)) ...[
                      const SizedBox(height: 20),
                      Builder(
                        builder: (context) {
                          final srcList = (room['child_rooms'] is List && (room['child_rooms'] as List).isNotEmpty)
                              ? (room['child_rooms'] as List)
                              : (room['bedroom_layouts'] as List);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  HugeIcon(icon: HugeIcons.strokeRoundedBed, color: accent, size: 17),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'stay_booking_extra.sleeping_arrangements'.tr(),
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: isDark ? 0.18 : 0.10),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      'stay_booking_extra.rooms_count_badge'.tr(args: [srcList.length.toString()]),
                                      style: TextStyle(
                                        color: accentSoft,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 98,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: srcList.length,
                                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                                  itemBuilder: (_, idx) {
                                    final item = srcList[idx];
                                    if (item is! Map) return const SizedBox.shrink();
                                    final rawBName = (item['name'] ?? '').toString().trim();
                                    final bName = rawBName.isNotEmpty
                                        ? rawBName
                                        : 'stay_booking_extra.bedroom_label'
                                            .tr(args: ['${idx + 1}']);
                                    final bBeds = (item['bed_type'] ?? item['beds'] ?? '').toString().trim();
                                    final bBaths = (item['bathrooms'] as num?)?.toInt() ?? 0;
                                    final bImg = (item['image_url'] ?? '').toString().trim();
                                    final childMaxGuests = (item['max_guests'] as num?)?.toInt() ?? 0;
                                    final rawAm = (item['amenities'] is List)
                                        ? (item['amenities'] as List)
                                            .map((e) => e.toString().trim())
                                            .where((e) => e.isNotEmpty)
                                            .toList()
                                        : <String>[];
                                    // Prioritize AC first, then other room-specific amenities
                                    final orderedAm = <String>[
                                      ...rawAm.where((a) => a == 'ac'),
                                      ...rawAm.where((a) => a != 'ac'),
                                    ];

                                    // Build up to 2 extra highlight rows (Private Bath + top amenities like Aircond)
                                    final List<(List<List<dynamic>>, Color, String)> extraHighlights = [];
                                    if (bBaths > 0) {
                                      extraHighlights.add((
                                        HugeIcons.strokeRoundedBathtub01,
                                        accentSoft,
                                        'stay_booking_extra.private_bath_badge'.tr(),
                                      ));
                                    }
                                    for (final ak in orderedAm) {
                                      if (extraHighlights.length >= 2) break;
                                      final (amIcon, amColor) = _amenityVisual(ak);
                                      extraHighlights.add((
                                        amIcon,
                                        amColor,
                                        stayProfile.amenityLabelKey(ak).tr(),
                                      ));
                                    }

                                    return GestureDetector(
                                      onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => StayRoomDetailScreen(
                                            room: {
                                              'name': bName,
                                              'bed_type': bBeds,
                                              'unit_mode': 'room',
                                              'image_url': bImg.isNotEmpty
                                                  ? bImg
                                                  : (heroImages.isNotEmpty
                                                      ? heroImages.first
                                                      : ''),
                                              if (item['gallery_urls'] is List) 'gallery_urls': item['gallery_urls'],
                                              if (childMaxGuests > 0) 'max_guests': childMaxGuests,
                                              'bathrooms': bBaths,
                                              'units_count': 0,
                                              'check_in_time': checkInTime,
                                              'check_out_time': checkOutTime,
                                              'amenities': rawAm.isNotEmpty ? rawAm : amenities,
                                              if ((item['description'] ?? '').toString().trim().isNotEmpty)
                                                'description': item['description'],
                                              'night_rate': 0,
                                            },
                                            shopName: shopName,
                                            stayProfile: stayProfile,
                                            shop: shop,
                                            propertyGallery: propertyGallery,
                                            hideBookingBar: true,
                                            onBookNow: () {},
                                          ),
                                        ),
                                      ),
                                      child: Container(
                                        width: bImg.isNotEmpty ? 196 : 150,
                                        decoration: BoxDecoration(
                                          color: surface,
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(
                                            color: accent.withValues(alpha: isDark ? 0.28 : 0.18),
                                          ),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: Row(
                                          children: [
                                            if (bImg.isNotEmpty)
                                              SizedBox(
                                                width: 60,
                                                height: double.infinity,
                                                child: NgamNetworkImage(
                                                  imageUrl: bImg,
                                                  fit: BoxFit.cover,
                                                  cacheWidth: 160,
                                                ),
                                              ),
                                            Expanded(
                                              child: Padding(
                                                padding: const EdgeInsets.fromLTRB(11, 9, 9, 9),
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  mainAxisAlignment: MainAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            bName,
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              color: textPrimary,
                                                              fontSize: 13,
                                                              fontWeight: FontWeight.w800,
                                                            ),
                                                          ),
                                                        ),
                                                        HugeIcon(
                                                          icon: HugeIcons.strokeRoundedArrowRight01,
                                                          size: 14,
                                                          color: textSecondary,
                                                        ),
                                                      ],
                                                    ),
                                                    if (bBeds.isNotEmpty) ...[
                                                      const SizedBox(height: 6),
                                                      Row(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Padding(
                                                            padding: const EdgeInsets.only(top: 1),
                                                            child: HugeIcon(
                                                              icon: HugeIcons.strokeRoundedBed,
                                                              size: 12.5,
                                                              color: accentSoft,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 5),
                                                          Expanded(
                                                            child: Text(
                                                              bBeds,
                                                              maxLines: extraHighlights.length >= 2 ? 1 : 2,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: TextStyle(
                                                                color: textPrimary.withValues(alpha: 0.88),
                                                                fontSize: 11.5,
                                                                fontWeight: FontWeight.w600,
                                                                height: 1.25,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                    for (final hl in extraHighlights) ...[
                                                      const SizedBox(height: 4),
                                                      Row(
                                                        children: [
                                                          HugeIcon(
                                                            icon: hl.$1,
                                                            size: 12,
                                                            color: hl.$2,
                                                          ),
                                                          const SizedBox(width: 5),
                                                          Expanded(
                                                            child: Text(
                                                              hl.$3,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: TextStyle(
                                                                color: textSecondary,
                                                                fontSize: 11,
                                                                fontWeight: FontWeight.w600,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ],
                                                ),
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
                          );
                        },
                      ),
                    ],
                    Builder(builder: (_) {
                      final extraRoomPhotos = (room['gallery_urls'] is List)
                          ? (room['gallery_urls'] as List)
                              .map((e) => e.toString().trim())
                              .where((u) => u.isNotEmpty)
                              .map((u) => <String, dynamic>{
                                    'url': u,
                                    'category': stayProfile.isPetHotel
                                        ? 'pet_enclosures'
                                        : 'bedroom',
                                  })
                              .toList()
                          : const <Map<String, dynamic>>[];
                      final combined = [...extraRoomPhotos, ...propertyGallery];
                      if (combined.isEmpty) return const SizedBox.shrink();
                      return Column(
                        children: [
                          const SizedBox(height: 24),
                          StayPhotoTourSection(
                            photos: combined,
                            accentColor: accent,
                            propertyName: shopName,
                          ),
                        ],
                      );
                    }),

                    if (stayPolicies != null || resolvedDeposit > 0) ...[
                      const SizedBox(height: 20),
                      Builder(
                        builder: (_) {
                          final rawCancel = (stayPolicies?['cancellation'] ?? '')
                              .toString()
                              .trim()
                              .toLowerCase();
                          final cancel = (rawCancel == 'flexible' ||
                                  rawCancel == 'moderate' ||
                                  rawCancel == 'strict')
                              ? rawCancel
                              : (stayPolicies != null ? 'flexible' : '');
                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : Colors.black.withValues(alpha: 0.03),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.06),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    HugeIcon(
                                      icon: HugeIcons.strokeRoundedShield01,
                                      color: accent,
                                      size: 16,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        stayPolicies != null
                                            ? 'stay_booking_extra.policy_title'.tr()
                                            : 'stay_booking_extra.security_deposit_checkout'.tr(),
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (cancel.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    'stay_booking_extra.policy_$cancel'.tr(),
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 12.5,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                                if (resolvedDeposit > 0) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    'stay_booking_extra.deposit_notice'
                                        .tr(args: [_fmtMoney(resolvedDeposit)]),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ],

                    // Special Pet Boarding Requirements Card (Cat Hotel / Pet Hotel)
                    if (stayProfile.isPetHotel) ...[
                      const SizedBox(height: 16),
                      _buildPetBoardingRequirementsCard(
                        isDark: isDark,
                        accent: accent,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ] else if (stayPolicies != null) ...[
                      Builder(
                        builder: (_) {
                          final p = stayPolicies!;
                          final quiet = (p['quiet_hours'] ?? '').toString().trim();
                          final custom = (p['house_rules'] ?? '').toString().trim();
                          final noSmoking = p['no_smoking'] == true;
                          final noParties = p['no_parties'] == true;
                          final hasAny = quiet.isNotEmpty ||
                              custom.isNotEmpty ||
                              noSmoking ||
                              noParties ||
                              p.containsKey('pets_allowed_human_stay');
                          if (!hasAny) return const SizedBox.shrink();
                          final petsAllowed = p['pets_allowed_human_stay'] == true;
                          return Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.04)
                                    : Colors.black.withValues(alpha: 0.03),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      HugeIcon(
                                        icon: HugeIcons.strokeRoundedNote01,
                                        color: accent,
                                        size: 16,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'stay_booking_extra.house_rules_title'.tr(),
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 7,
                                    runSpacing: 7,
                                    children: [
                                      if (quiet.isNotEmpty)
                                        _policyBadge(
                                          'stay_booking_extra.house_rules_quiet_hours'
                                              .tr(args: [quiet]),
                                          accent,
                                          isDark,
                                        ),
                                      if (noSmoking)
                                        _policyBadge(
                                          'stay_booking_extra.house_rules_no_smoking'.tr(),
                                          const Color(0xFFEF4444),
                                          isDark,
                                        ),
                                      if (noParties)
                                        _policyBadge(
                                          'stay_booking_extra.house_rules_no_parties'.tr(),
                                          const Color(0xFFF59E0B),
                                          isDark,
                                        ),
                                      if (p.containsKey('pets_allowed_human_stay'))
                                        _policyBadge(
                                          petsAllowed
                                              ? 'stay_booking_extra.house_rules_pets_allowed'.tr()
                                              : 'stay_booking_extra.house_rules_no_pets'.tr(),
                                          petsAllowed
                                              ? const Color(0xFF10B981)
                                              : const Color(0xFF64748B),
                                          isDark,
                                        ),
                                    ],
                                  ),
                                  if (custom.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      custom,
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 12.5,
                                        height: 1.45,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],

                    if (amenities.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(
                        icon: HugeIcons.strokeRoundedSparkles,
                        title: 'store.stay_amenities_title'.tr(),
                        accent: accent,
                        textPrimary: textPrimary,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 9,
                        runSpacing: 9,
                        children: amenities.map((ak) {
                          final (amIcon, amColor) = _amenityVisual(ak);
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: amColor.withValues(alpha: isDark ? 0.12 : 0.08),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: amColor.withValues(alpha: isDark ? 0.28 : 0.22),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: amColor.withValues(alpha: isDark ? 0.20 : 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: HugeIcon(
                                    icon: amIcon,
                                    color: amColor,
                                    size: 13.5,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  stayProfile.amenityLabelKey(ak).tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ],

                    // Booking.com / Airbnb-style Verified Guest Reviews Section
                    if (!hideBookingBar &&
                        businessId != null &&
                        businessId!.trim().isNotEmpty) ...[
                      const SizedBox(height: 24),
                      PropertyReviewsSection(
                        businessId: businessId!.trim(),
                        businessName: shopName,
                        shop: {
                          if (shop != null) ...shop!,
                          'id': businessId!.trim(),
                          'business_id': businessId!.trim(),
                          'name': shopName,
                          'business_name': shopName,
                        },
                        roomId: (room['id'] ?? '').toString().trim(),
                        accentColor: accent,
                        maxPreviewReviews: 3,
                      ),
                    ],
    ];

    final Widget bookingActionRow = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      nightRate > 0
                          ? 'RM${_fmtMoney(displayNightRate)}'
                          : 'stay_hub.price_on_request'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: nightRate > 0 ? 22 : 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  if (nightRate > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      'store.stay_per_night'.tr(),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
              if (hasDateContext &&
                  stayTotal > 0 &&
                  (safeNights > 1 || safeRooms > 1)) ...[
                const SizedBox(height: 3),
                Text(
                  '${'stay_hub.total_incl_fees'.tr(args: [_fmtMoney(stayTotal)])} · ${stayProfile.isPetHotel ? (safeRooms > 1 ? 'stay_hub.for_n_nights_cabins'.tr(args: ['$safeNights', '$safeRooms']) : 'stay_hub.for_n_nights_cabin'.tr(args: ['$safeNights'])) : (safeRooms > 1 ? 'stay_hub.for_n_nights_rooms'.tr(args: ['$safeNights', '$safeRooms']) : 'stay_hub.for_n_nights_room'.tr(args: ['$safeNights']))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: accentSoft,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ] else if (weekendRate > 0) ...[
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'store.stay_weekend_rate_badge'.tr(args: [_fmtMoney(weekendRate)]),
                    style: const TextStyle(
                      color: Color(0xFFFBBF24),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 14),
        GestureDetector(
          onTap: () {
            Navigator.of(context).pop();
            onBookNow();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [accent, accentSecondary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.38),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCalendarCheckIn01,
                  color: Colors.white,
                  size: 17,
                ),
                const SizedBox(width: 8),
                Text(
                  stayProfile.storeBookBtnKey.tr(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    final Widget heroMedia = heroImages.isNotEmpty
        ? _RoomHeroCarousel(
            images: heroImages,
            fallback: _heroPlaceholder(surface, accent, modeIcon),
          )
        : _heroPlaceholder(surface, accent, modeIcon);

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          if (isDesktop)
            SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                24,
                MediaQuery.paddingOf(context).top + 74,
                24,
                56,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Top 2-Column Side-by-Side Split (matching Product & Service Detail Views)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // LEFT COLUMN: Rounded Hero Gallery
                          Expanded(
                            flex: 5,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: borderColor,
                                  width: 1.0,
                                ),
                                boxShadow: isDark
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.08),
                                          blurRadius: 24,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(23),
                                child: AspectRatio(
                                  aspectRatio: 4 / 3,
                                  child: heroMedia,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 28),
                          // RIGHT COLUMN: Room Info, Specs, Check-In/Out & Inline Booking Bar
                          Expanded(
                            flex: 6,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ...topInfoWidgets,
                                if (!hideBookingBar) ...[
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
                                    decoration: NgamSurfaceTokens.cardDecoration(
                                      isDark: isDark,
                                      radius: 20,
                                    ),
                                    child: bookingActionRow,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...lowerDetailWidgets,
                    ],
                  ),
                ),
              ),
            )
          else
            CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                // 1. Clean Full-Bleed Hero Image (Mobile / Tablet)
                SliverToBoxAdapter(
                  child: AspectRatio(
                    aspectRatio: 16 / 11.2,
                    child: heroMedia,
                  ),
                ),

                // 2. Soulful Content Body
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    ((screenW - 920.0) / 2).clamp(20.0, double.infinity),
                    6,
                    ((screenW - 920.0) / 2).clamp(20.0, double.infinity),
                    128,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      ...topInfoWidgets,
                      ...lowerDetailWidgets,
                    ]),
                  ),
                ),
              ],
            ),

          // 3. Soft Top Scrim (Mobile hero only) + Floating Ngam Glassmorphism Top Bar
          if (!isDesktop)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.paddingOf(context).top + 72,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.55, 1.0],
                      colors: [
                        Colors.black.withValues(alpha: isDark ? 0.55 : 0.28),
                        Colors.black.withValues(alpha: isDark ? 0.25 : 0.10),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 10,
            left: isDesktop ? 24 : 16,
            right: isDesktop ? 24 : 16,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: isDesktop ? 1200 : double.infinity,
                ),
                child: Row(
                  children: [
                    GlassNavButton.back(
                      context: context,
                      isDark: isDark,
                      size: 44,
                      iconSize: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GlassTitlePill(
                        title: shopName.isNotEmpty ? shopName : name,
                        subtitle: stayProfile.unitModeTagKey(unitMode).tr(),
                        isDark: isDark,
                        centerTitle: false,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 4. Signature Liquid Glassmorphism Sticky Bottom Booking Bar (Mobile / Tablet only; Desktop uses inline CTA card)
          if (!hideBookingBar && !isDesktop)
            Positioned(
              left: 14,
              right: 14,
              bottom: MediaQuery.paddingOf(context).bottom > 0
                  ? MediaQuery.paddingOf(context).bottom * 0.5 + 8
                  : 12,
              child: GlassContainer(
                shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
                settings: LiquidGlassSettings(
                  thickness: 0.1,
                  blur: 2.0,
                  glassColor: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.white.withValues(alpha: 0.15),
                  lightIntensity: isDark ? 0.3 : 1.0,
                  ambientStrength: isDark ? 0.15 : 0.4,
                  saturation: 1.0,
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 14, 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(50.0),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.15)
                          : Colors.white.withValues(alpha: 0.4),
                      width: 0.8,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: bookingActionRow,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _policyBadge(String label, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.15 : 0.09),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: isDark ? Colors.white.withValues(alpha: 0.92) : color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildPetBoardingRequirementsCard({
    required bool isDark,
    required Color accent,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final p = petPolicies ?? const <String, dynamic>{};
    final rawRoomSpecies = room['accepted_species'];
    final rawPolSpecies = p['accepted_species'];
    final List<String> species = (rawRoomSpecies is List && rawRoomSpecies.isNotEmpty)
        ? rawRoomSpecies
            .map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList()
        : ((rawPolSpecies is List && rawPolSpecies.isNotEmpty)
            ? rawPolSpecies
                .map((e) => e.toString().trim().toLowerCase())
                .where((e) => e.isNotEmpty)
                .toList()
            : const ['cat', 'dog', 'rabbit', 'bird', 'small_pet', 'reptile']);
    final rawSizes = p['accepted_sizes'];
    final List<String> sizes = (rawSizes is List && rawSizes.isNotEmpty)
        ? rawSizes
            .map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final String facilityEnv =
        (p['facility_environment'] ?? '').toString().trim().toLowerCase();
    final reqVacc = p['require_vaccination'] != false;
    final reqFlea = p['require_flea_free'] != false;
    final reqNeutered = p['require_neutered'] == true;
    final foodPolicy = (p['food_policy'] ?? 'both').toString().trim();
    final vetConsent = p['emergency_vet_policy'] != false;
    final notes = (p['boarding_notes'] ?? '').toString().trim();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.10 : 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedShield01,
                color: accent,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'pet_stay.requirements_card_title'.tr(),
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              if (facilityEnv.isNotEmpty)
                _policyBadge(
                  'pet_stay.env_$facilityEnv'.tr(),
                  const Color(0xFF0EA5E9),
                  isDark,
                ),
              for (final sp in species)
                _policyBadge('pet_stay.species_$sp'.tr(), accent, isDark),
              for (final sz in sizes)
                _policyBadge(
                  'pet_stay.size_$sz'.tr(),
                  const Color(0xFF6366F1),
                  isDark,
                ),
              if (reqVacc)
                _policyBadge(
                  'pet_stay.req_vaccine_badge'.tr(),
                  const Color(0xFF10B981),
                  isDark,
                ),
              if (reqFlea)
                _policyBadge(
                  'pet_stay.req_flea_free_badge'.tr(),
                  const Color(0xFF38BDF8),
                  isDark,
                ),
              if (reqNeutered)
                _policyBadge(
                  'pet_stay.req_neutered_badge'.tr(),
                  const Color(0xFFF97316),
                  isDark,
                ),
              _policyBadge(
                'pet_stay.food_policy_$foodPolicy'.tr(),
                const Color(0xFFA78BFA),
                isDark,
              ),
              if (vetConsent)
                _policyBadge(
                  'pet_stay.vet_emergency_consent_badge'.tr(),
                  const Color(0xFFEF4444),
                  isDark,
                ),
            ],
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              notes,
              style: TextStyle(
                color: textSecondary,
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _heroPlaceholder(Color surface, Color accent, List<List<dynamic>> modeIcon) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accent.withValues(alpha: 0.24),
            surface,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: HugeIcon(icon: modeIcon, color: accent, size: 46),
      ),
    );
  }

  Widget _frostedHeroPill({
    List<List<dynamic>>? icon,
    Color? iconColor,
    Color? dotColor,
    required String label,
    required Color borderColor,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0C).withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                HugeIcon(icon: icon, color: iconColor ?? Colors.white, size: 13.5),
                const SizedBox(width: 6),
              ] else if (dotColor != null) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(color: dotColor.withValues(alpha: 0.6), blurRadius: 6),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _specCard({
    required List<List<dynamic>> icon,
    required String value,
    required Color tint,
    required Color surface,
    required Color textPrimary,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: tint.withValues(alpha: isDark ? 0.24 : 0.18),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: tint.withValues(alpha: isDark ? 0.16 : 0.12),
              shape: BoxShape.circle,
            ),
            child: HugeIcon(icon: icon, color: tint, size: 18),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: textPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _timeBlock({
    required List<List<dynamic>> icon,
    required Color tint,
    required String label,
    required String time,
    required Color textPrimary,
    required Color textSecondary,
    required bool isDark,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: isDark ? 0.18 : 0.12),
            borderRadius: BorderRadius.circular(11),
          ),
          child: HugeIcon(icon: icon, color: tint, size: 17),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                time,
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle({
    required List<List<dynamic>> icon,
    required String title,
    required Color accent,
    required Color textPrimary,
  }) {
    return Row(
      children: [
        HugeIcon(icon: icon, color: accent, size: 18),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            color: textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
      ],
    );
  }
}

class _RoomHeroCarousel extends StatefulWidget {
  final List<String> images;
  final Widget fallback;
  const _RoomHeroCarousel({required this.images, required this.fallback});

  @override
  State<_RoomHeroCarousel> createState() => _RoomHeroCarouselState();
}

class _RoomHeroCarouselState extends State<_RoomHeroCarousel> {
  final PageController _ctrl = PageController();
  int _page = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: _ctrl,
          physics: const BouncingScrollPhysics(),
          itemCount: widget.images.length,
          onPageChanged: (i) => setState(() => _page = i),
          itemBuilder: (_, idx) => NgamNetworkImage(
            imageUrl: widget.images[idx],
            fit: BoxFit.cover,
            cacheWidth: 960,
            errorBuilder: (_) => widget.fallback,
          ),
        ),
        if (widget.images.length > 1)
          Positioned(
            right: 16,
            bottom: 16,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  '${_page + 1} / ${widget.images.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
