import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../utils/stay_profile_config.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/stay_photo_tour_gallery.dart';

/// Boutique Hospitality Stay Unit Detail Screen.
/// Memaparkan foto hero penuh dengan overlay kaca berfros, kad spesifikasi berwarna,
/// garis masa daftar masuk/keluar, kemudahan berikon khusus, serta bar tempahan gradien.
class StayRoomDetailScreen extends StatelessWidget {
  final Map<String, dynamic> room;
  final String shopName;
  final StayProfileConfig stayProfile;
  final VoidCallback onBookNow;
  final List<Map<String, dynamic>> propertyGallery;
  final Map<String, dynamic>? stayPolicies;
  final bool hideBookingBar;

  const StayRoomDetailScreen({
    super.key,
    required this.room,
    required this.shopName,
    required this.stayProfile,
    required this.onBookNow,
    this.propertyGallery = const [],
    this.stayPolicies,
    this.hideBookingBar = false,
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
      default:
        return (HugeIcons.strokeRoundedCheckmarkCircle02, stayProfile.accentColor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF090B14) : const Color(0xFFF7F8FC);
    final surface = isDark ? const Color(0xFF131626) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFFA5B0C7) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    final accent = stayProfile.accentColor;
    final accentSecondary = stayProfile.accentSecondary;
    final accentSoft = stayProfile.accentSoft;

    final String name = (room['name'] ?? '').toString().trim();
    final String bedType = (room['bed_type'] ?? '').toString().trim();
    final String description = (room['description'] ?? '').toString().trim();
    final String unitMode = (room['unit_mode'] ?? 'room').toString();
    final double nightRate = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final double weekendRate = (room['weekend_rate'] as num?)?.toDouble() ?? 0.0;
    final int maxGuests = (room['max_guests'] as num?)?.toInt() ?? 2;
    final int bedrooms = (room['bedrooms'] as num?)?.toInt() ?? 0;
    final int bathrooms = (room['bathrooms'] as num?)?.toInt() ?? 0;
    final int unitsCount = (room['units_count'] as num?)?.toInt() ?? 1;
    final String checkIn = (room['check_in_time'] ?? '15:00').toString().trim();
    final String checkOut = (room['check_out_time'] ?? '12:00').toString().trim();
    final String roomImg = (room['image_url'] ?? '').toString().trim();
    final List<String> heroImages = [
      if (roomImg.isNotEmpty) roomImg,
      if (room['gallery_urls'] is List)
        ...(room['gallery_urls'] as List)
            .map((e) => e.toString().trim())
            .where((u) => u.isNotEmpty && u != roomImg),
    ];
    final List<String> amenities = (room['amenities'] is List)
        ? (room['amenities'] as List).map((e) => e.toString()).toList()
        : const [];
    final modeIcon = stayProfile.unitModeIcon(unitMode);

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Subtle ambient radial accent glow behind top content
          if (isDark)
            Positioned(
              top: 220,
              right: -70,
              child: IgnorePointer(
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accent.withValues(alpha: 0.16),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),

          CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              // 1. Full-Bleed Hero Image with Frosted Badges
              SliverToBoxAdapter(
                child: AspectRatio(
                  aspectRatio: 16 / 11.2,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (heroImages.isNotEmpty)
                        _RoomHeroCarousel(
                          images: heroImages,
                          fallback: _heroPlaceholder(surface, accent, modeIcon),
                        )
                      else
                        _heroPlaceholder(surface, accent, modeIcon),

                      // Soft top scrim for back button legibility
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 92,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.45),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Cinematic bottom fade into page bg
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 110,
                        child: IgnorePointer(
                          child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                bg.withValues(alpha: 0.78),
                                bg,
                              ],
                            ),
                          ),
                        ),
                        ),
                      ),


                    ],
                  ),
                ),
              ),

              // 2. Soulful Content Body
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 128),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    // Room label (left) & Units count (right) above room title
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _frostedHeroPill(
                          icon: modeIcon,
                          iconColor: accentSoft,
                          label: stayProfile.unitModeTagKey(unitMode).tr(),
                          borderColor: accent.withValues(alpha: 0.4),
                        ),
                        if (unitsCount > 0)
                          _frostedHeroPill(
                            dotColor: const Color(0xFF10B981),
                            label: stayProfile.storeUnitsAvailPillKey.tr(args: ['$unitsCount']),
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
                    const SizedBox(height: 20),

                    // Color-Coded Hospitality Specs Cards
                    Row(
                      children: [
                        Expanded(
                          child: _specCard(
                            icon: HugeIcons.strokeRoundedUserGroup,
                            value: stayProfile.storeCapacityPillKey.tr(args: ['$maxGuests']),
                            tint: accent,
                            surface: surface,
                            textPrimary: textPrimary,
                            isDark: isDark,
                          ),
                        ),
                        if (stayProfile.showBedroomsAndBathrooms && unitMode == 'whole_unit' && bedrooms > 0) ...[
                          const SizedBox(width: 10),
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
                        ],
                        if (stayProfile.showBedroomsAndBathrooms && bathrooms > 0) ...[
                          const SizedBox(width: 10),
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
                        ],
                      ],
                    ),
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
                              label: 'store.stay_checkin_label'.tr(),
                              time: checkIn,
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
                              label: 'store.stay_checkout_label'.tr(),
                              time: checkOut,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              isDark: isDark,
                            ),
                          ),
                        ],
                      ),
                    ),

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
                                    final bName = (item['name'] ?? 'Bilik ${idx + 1}').toString();
                                    final bBeds = (item['bed_type'] ?? item['beds'] ?? '').toString().trim();
                                    final bBaths = (item['bathrooms'] as num?)?.toInt() ?? 0;
                                    final bImg = (item['image_url'] ?? '').toString().trim();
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
                                              'image_url': bImg.isNotEmpty ? bImg : roomImg,
                                              if (item['gallery_urls'] is List) 'gallery_urls': item['gallery_urls'],
                                              'max_guests': item['max_guests'] ?? room['max_guests'] ?? 2,
                                              'bathrooms': bBaths,
                                              'units_count': 0,
                                              'check_in_time': checkIn,
                                              'check_out_time': checkOut,
                                              'amenities': rawAm.isNotEmpty ? rawAm : amenities,
                                              if ((item['description'] ?? '').toString().trim().isNotEmpty)
                                                'description': item['description'],
                                              'night_rate': 0,
                                            },
                                            shopName: shopName,
                                            stayProfile: stayProfile,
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
                                    'category': 'bedroom',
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

                    if (stayPolicies != null) ...[
                      const SizedBox(height: 20),
                      Builder(
                        builder: (_) {
                          final cancel =
                              (stayPolicies!['cancellation'] ?? 'flexible').toString();
                          final num dep = (stayPolicies!['security_deposit'] is num)
                              ? stayPolicies!['security_deposit'] as num
                              : (num.tryParse(
                                      (stayPolicies!['security_deposit'] ?? '0').toString()) ??
                                  0);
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
                                    Text(
                                      'stay_booking_extra.policy_title'.tr(),
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'stay_booking_extra.policy_$cancel'.tr(),
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 12.5,
                                    height: 1.4,
                                  ),
                                ),
                                if (dep > 0) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    'stay_booking_extra.deposit_notice'
                                        .tr(args: [dep.toStringAsFixed(0)]),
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
                  ]),
                ),
              ),
            ],
          ),

          // 3. Floating Top Back Button
          Positioned(
            top: MediaQuery.paddingOf(context).top + 12,
            left: 16,
            child: GlassNavButton.back(
              context: context,
              isDark: true,
              size: 42,
              iconSize: 20,
            ),
          ),

          // 4. Signature Gradient Sticky Bottom Booking Bar (disembunyikan untuk sub-bilik Unit Penuh)
          if (!hideBookingBar)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ClipRRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    MediaQuery.paddingOf(context).bottom + 14,
                  ),
                  decoration: BoxDecoration(
                    color: (isDark ? const Color(0xFF0C0F1D) : Colors.white)
                        .withValues(alpha: 0.88),
                    border: Border(
                      top: BorderSide(
                        color: accent.withValues(alpha: isDark ? 0.28 : 0.16),
                      ),
                    ),
                  ),
                  child: Row(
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
                                Text(
                                  nightRate > 0
                                      ? 'RM${_fmtMoney(nightRate)}'
                                      : 'store.stay_contact_price'.tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.4,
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
                            if (weekendRate > 0) ...[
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
                            borderRadius: BorderRadius.circular(16),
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
                  ),
                ),
              ),
            ),
          ),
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
            color: const Color(0xFF0A0D18).withValues(alpha: 0.62),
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
