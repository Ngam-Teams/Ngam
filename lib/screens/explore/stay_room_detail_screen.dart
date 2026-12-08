import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../utils/stay_profile_config.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';

/// Airbnb / Booking.com style Stay Unit Detail Screen.
/// Memaparkan foto penuh, spesifikasi bilik, waktu daftar masuk/keluar, kemudahan,
/// serta bar bawah kekal untuk meneruskan tempahan.
class StayRoomDetailScreen extends StatelessWidget {
  final Map<String, dynamic> room;
  final String shopName;
  final StayProfileConfig stayProfile;
  final VoidCallback onBookNow;

  const StayRoomDetailScreen({
    super.key,
    required this.room,
    required this.shopName,
    required this.stayProfile,
    required this.onBookNow,
  });

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0A0A14) : const Color(0xFFF8FAFC);
    final surface = isDark ? const Color(0xFF141722) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);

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
    final List<String> amenities = (room['amenities'] is List)
        ? (room['amenities'] as List).map((e) => e.toString()).toList()
        : const [];
    final modeIcon = stayProfile.unitModeIcon(unitMode);

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              // 1. Full-Bleed Hero Image
              SliverToBoxAdapter(
                child: AspectRatio(
                  aspectRatio: 16 / 11,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (roomImg.isNotEmpty)
                        NgamNetworkImage(
                          imageUrl: roomImg,
                          cacheWidth: 1080,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => Container(
                            color: surface,
                            child: Center(
                              child: HugeIcon(icon: modeIcon, color: textSecondary, size: 42),
                            ),
                          ),
                        )
                      else
                        Container(
                          color: surface,
                          child: Center(
                            child: HugeIcon(icon: modeIcon, color: textSecondary, size: 42),
                          ),
                        ),
                      // Subtle bottom fade into page bg
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 70,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                bg.withValues(alpha: 0.9),
                                bg,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 2. Content Body
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 120),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    // Unit type + store name
                    Text(
                      '${stayProfile.unitModeTagKey(unitMode).tr()} · $shopName',
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      name,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    if (bedType.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        bedType,
                        style: TextStyle(color: textSecondary, fontSize: 13.5),
                      ),
                    ],
                    const SizedBox(height: 18),

                    // Monochrome Key Specs Strip
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _specItem(
                              icon: HugeIcons.strokeRoundedUserGroup,
                              value: stayProfile.storeCapacityPillKey.tr(args: ['$maxGuests']),
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                            ),
                          ),
                          if (stayProfile.showBedroomsAndBathrooms && bedrooms > 0) ...[
                            Container(width: 1, height: 28, color: borderColor),
                            Expanded(
                              child: _specItem(
                                icon: modeIcon,
                                value: 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms']),
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                              ),
                            ),
                          ],
                          if (stayProfile.showBedroomsAndBathrooms && bathrooms > 0) ...[
                            Container(width: 1, height: 28, color: borderColor),
                            Expanded(
                              child: _specItem(
                                icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                                value: 'store.stay_bathrooms_pill'.tr(args: ['$bathrooms']),
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Check-in / Check-out & Units Available
                    Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          HugeIcon(icon: HugeIcons.strokeRoundedClock01, color: textSecondary, size: 18),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'store.stay_checkin_out_pill'.tr(args: [checkIn, checkOut]),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (unitsCount > 1)
                            Text(
                              stayProfile.storeUnitsAvailPillKey.tr(args: ['$unitsCount']),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),

                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Text(
                        'Penerangan',
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        description,
                        style: TextStyle(color: textSecondary, fontSize: 13.5, height: 1.55),
                      ),
                    ],

                    if (amenities.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Text(
                        'Kemudahan Disediakan',
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: amenities.map((ak) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedTick01,
                                  color: textPrimary,
                                  size: 14,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  stayProfile.amenityLabelKey(ak).tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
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

          // 4. Sticky Bottom Booking Bar
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ClipRRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    MediaQuery.paddingOf(context).bottom + 14,
                  ),
                  decoration: BoxDecoration(
                    color: (isDark ? const Color(0xFF0B0E1A) : Colors.white).withValues(alpha: 0.85),
                    border: Border(top: BorderSide(color: borderColor)),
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
                                  nightRate > 0 ? 'RM${_fmtMoney(nightRate)}' : 'Hubungi',
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                if (nightRate > 0) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    'store.stay_per_night'.tr(),
                                    style: TextStyle(color: textSecondary, fontSize: 12.5),
                                  ),
                                ],
                              ],
                            ),
                            if (weekendRate > 0)
                              Text(
                                'Hujung minggu: RM${_fmtMoney(weekendRate)}',
                                style: TextStyle(color: textSecondary, fontSize: 11),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onBookNow();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? Colors.white : const Color(0xFF0F172A),
                          foregroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Text(
                          stayProfile.storeBookBtnKey.tr(),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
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

  Widget _specItem({
    required dynamic icon,
    required String value,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        HugeIcon(icon: icon, color: textSecondary, size: 18),
        const SizedBox(height: 5),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
