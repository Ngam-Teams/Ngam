import 'dart:ui';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../../widgets/glass_toast.dart';
import '../../widgets/ngam_network_image.dart';
import 'bookings_view.dart';
import 'business_store_view.dart';

/// Dedicated Sports Court / Facility Detail Page shown before entering
/// [BookingsView] when tapping any sports court card from Home or Store.
/// Displays court hero photo, day/night hourly rates, specs (surface, capacity,
/// indoor/outdoor, LED lighting), amenities/features, and Book Court CTA.
class CourtDetailScreen extends StatefulWidget {
  final String courtId;
  final Map<String, dynamic> courtData;
  final Map<String, dynamic> shop;
  final String categoryLabel;

  const CourtDetailScreen({
    super.key,
    required this.courtId,
    required this.courtData,
    required this.shop,
    this.categoryLabel = 'Sports',
  });

  @override
  State<CourtDetailScreen> createState() => _CourtDetailScreenState();
}

class _CourtDetailScreenState extends State<CourtDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  bool _isScrolledPastHero = false;
  bool _isLiked = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    final scrolled = _scrollController.hasClients && _scrollController.offset > 220;
    if (scrolled != _isScrolledPastHero && mounted) {
      setState(() => _isScrolledPastHero = scrolled);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final courtId = widget.courtId;
    final courtData = widget.courtData;
    final shop = widget.shop;
    final categoryLabel = widget.categoryLabel;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg = isDark ? const Color(0xFF0A0C12) : const Color(0xFFF6F7FB);
    final Color cardBg = isDark ? const Color(0xFF131722) : Colors.white;
    final Color border = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    const Color accent = Color(0xFF10B981);

    final String shopId = (shop['id'] ?? '').toString();
    final String shopName =
        (shop['name'] ?? shop['business_name'] ?? 'Ngam Sports').toString();
    final String shopLogo =
        (shop['business_logo_url'] ?? shop['logo_url'] ?? shop['image'] ?? '').toString();
    final String shopCover =
        (shop['business_cover_url'] ?? shop['image'] ?? shopLogo).toString();
    final String shopCategory =
        (shop['business_type'] ?? shop['business_industry'] ?? shop['category'] ?? categoryLabel)
            .toString();

    final String courtName = (courtData['name'] ?? 'Court').toString().trim();
    final String courtImage = (courtData['image_url'] ?? '').toString().trim();
    final String heroImage = courtImage.isNotEmpty ? courtImage : shopCover;
    final String surface = (courtData['surface'] ?? '').toString().trim();
    final double dayRate = (courtData['hourly_rate'] as num?)?.toDouble() ?? 0.0;
    final double nightRate = (courtData['night_rate'] as num?)?.toDouble() ?? 0.0;
    final int nightStartHour = (courtData['night_start_hour'] as num?)?.toInt() ?? 19;
    final int maxPlayers = (courtData['max_players'] as num?)?.toInt() ?? 10;
    final bool isIndoor = courtData['is_indoor'] == true;
    final bool hasLed = courtData['has_led'] != false;
    final String description = (courtData['description'] ?? '').toString().trim();
    final List<String> features = (courtData['features'] is List)
        ? (courtData['features'] as List).map((e) => e.toString()).toList()
        : const [];

    String fmtRate(double r) => r == r.truncateToDouble()
        ? 'RM${r.toInt()}'
        : 'RM${r.toStringAsFixed(2)}';

    void openBookingFlow() {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => BookingsView(
            shopId: shopId,
            shopName: shopName,
            category: shopCategory,
            shopImage: heroImage,
            initialCourtId: courtId,
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scrollController,
            slivers: [
              // 1. Full-Bleed Court Hero Photo
              SliverAppBar(
                expandedHeight: 290,
                pinned: true,
                backgroundColor: isDark ? const Color(0xFF0A0C12) : Colors.white,
                surfaceTintColor: Colors.transparent,
                automaticallyImplyLeading: false,
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (heroImage.isNotEmpty)
                        NgamNetworkImage(
                          imageUrl: heroImage,
                          cacheWidth: 960,
                          fit: BoxFit.cover,
                        )
                      else
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF065F46), Color(0xFF0F172A)],
                            ),
                          ),
                          alignment: Alignment.center,
                          child: const HugeIcon(
                            icon: HugeIcons.strokeRoundedFootballPitch,
                            color: Colors.white38,
                            size: 64,
                          ),
                        ),
                      // Smooth bottom scrim
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.45, 1.0],
                              colors: [
                                Colors.black.withValues(alpha: 0.35),
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.78),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Category & Indoor/Outdoor badges on photo
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _heroBadge(categoryLabel, accent),
                            _heroBadge(
                              isIndoor
                                  ? 'court_detail.indoor'.tr()
                                  : 'court_detail.outdoor'.tr(),
                              const Color(0xFF38BDF8),
                            ),
                            if (hasLed)
                              _heroBadge('court_detail.led_lighting'.tr(), const Color(0xFFF59E0B)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 2. Court Details Body
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    // Title & Pricing Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            courtName,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 21,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 8),
                          // Shop row (tappable)
                          GestureDetector(
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => BusinessStoreView(shop: shop),
                                ),
                              );
                            },
                            child: Row(
                              children: [
                                ClipOval(
                                  child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: shopLogo.isNotEmpty
                                        ? NgamNetworkImage(
                                            imageUrl: shopLogo,
                                            cacheWidth: 100,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            color: accent.withValues(alpha: 0.2),
                                            alignment: Alignment.center,
                                            child: const HugeIcon(
                                              icon: HugeIcons.strokeRoundedStore03,
                                              color: accent,
                                              size: 13,
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    shopName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded, color: textSecondary, size: 18),
                              ],
                            ),
                          ),
                          Divider(height: 24, color: border),
                          Row(
                            children: [
                              Expanded(
                                child: _rateTile(
                                  label: 'court_detail.day_rate'.tr(),
                                  value: '${fmtRate(dayRate)} / ${'court_detail.per_hour'.tr()}',
                                  color: accent,
                                  isDark: isDark,
                                  textPrimary: textPrimary,
                                  textSecondary: textSecondary,
                                ),
                              ),
                              if (nightRate > 0) ...[
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _rateTile(
                                    label: 'court_detail.night_rate_from'.tr(
                                      args: ['${nightStartHour.toString().padLeft(2, '0')}:00'],
                                    ),
                                    value: '${fmtRate(nightRate)} / ${'court_detail.per_hour'.tr()}',
                                    color: const Color(0xFF818CF8),
                                    isDark: isDark,
                                    textPrimary: textPrimary,
                                    textSecondary: textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Court Specifications Grid
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'court_detail.specs_title'.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _specItem(
                                  icon: HugeIcons.strokeRoundedFootballPitch,
                                  label: 'court_detail.spec_surface'.tr(),
                                  value: surface.isNotEmpty ? surface : 'court_detail.standard_surface'.tr(),
                                  color: accent,
                                  isDark: isDark,
                                  textPrimary: textPrimary,
                                  textSecondary: textSecondary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _specItem(
                                  icon: HugeIcons.strokeRoundedUserGroup,
                                  label: 'court_detail.spec_capacity'.tr(),
                                  value: 'court_detail.max_players'.tr(args: [maxPlayers.toString()]),
                                  color: const Color(0xFF38BDF8),
                                  isDark: isDark,
                                  textPrimary: textPrimary,
                                  textSecondary: textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _specItem(
                                  icon: HugeIcons.strokeRoundedBuilding03,
                                  label: 'court_detail.spec_venue'.tr(),
                                  value: isIndoor
                                      ? 'court_detail.indoor'.tr()
                                      : 'court_detail.outdoor'.tr(),
                                  color: const Color(0xFFA78BFA),
                                  isDark: isDark,
                                  textPrimary: textPrimary,
                                  textSecondary: textSecondary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _specItem(
                                  icon: HugeIcons.strokeRoundedSun01,
                                  label: 'court_detail.spec_lighting'.tr(),
                                  value: hasLed
                                      ? 'court_detail.led_lighting'.tr()
                                      : 'court_detail.standard_lighting'.tr(),
                                  color: const Color(0xFFF59E0B),
                                  isDark: isDark,
                                  textPrimary: textPrimary,
                                  textSecondary: textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    if (features.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'court_detail.features_title'.tr(),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: features.map((fk) {
                                final translated = 'court_detail.$fk'.tr();
                                final label = translated == 'court_detail.$fk' ? fk : translated;
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: accent.withValues(alpha: 0.30)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const HugeIcon(
                                        icon: HugeIcons.strokeRoundedTick01,
                                        color: accent,
                                        size: 13,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        label,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'court_detail.notes_title'.tr(),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              description,
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
            ],
          ),

          // 2.5 Floating Top Bar (1:1 ProductDetailScreen LiquidGlass Design)
          _buildFloatingTopBar(
            isDark: isDark,
            courtName: courtName,
            shopName: shopName,
            shop: shop,
          ),

          // 3. Sleek Sticky Bottom Action Bar (Store + Book Court Now pill)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    10,
                    14,
                    MediaQuery.of(context).padding.bottom > 0
                        ? MediaQuery.of(context).padding.bottom + 6
                        : 12,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF10131C).withValues(alpha: 0.90)
                        : Colors.white.withValues(alpha: 0.92),
                    border: Border(top: BorderSide(color: border)),
                  ),
                  child: Row(
                    children: [
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => BusinessStoreView(shop: shop),
                              ),
                            );
                          },
                          child: SizedBox(
                            width: 60,
                            height: 46,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedStore03,
                                  color: textPrimary,
                                  size: 20,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'court_detail.store_btn'.tr(),
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 26,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        color: border,
                      ),
                      Expanded(
                        child: Container(
                          height: 48,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF10B981), Color(0xFF059669)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.32),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: openBookingFlow,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedCalendar03,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'court_detail.book_now_btn'.tr(),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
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
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavbarGlassShell({
    required bool isDark,
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
      settings: LiquidGlassSettings(
        thickness: 0.1,
        blur: 2.0,
        refractiveIndex: 1.0,
        glassColor: Colors.transparent,
        lightAngle: 45.0,
        lightIntensity: isDark ? 0.1 : 0.2,
        ambientStrength: 1.0,
        saturation: 1.0,
        chromaticAberration: 0.0,
      ),
      child: Container(
        height: 42.0,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(50),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    const Color(0xFF1A1E2E).withValues(alpha: 0.52),
                    const Color(0xFF10131C).withValues(alpha: 0.64),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.58),
                    Colors.white.withValues(alpha: 0.36),
                  ],
          ),
        ),
        child: child,
      ),
    );
  }

  Widget _buildNavbarGlassIconTap({
    required bool useWhiteIcon,
    required dynamic icon,
    required VoidCallback onTap,
    double width = 36.0,
    Color? iconColor,
  }) {
    final Color effectiveColor = iconColor ??
        (useWhiteIcon ? Colors.white.withValues(alpha: 0.96) : const Color(0xFF1E293B));
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(50),
        splashColor: useWhiteIcon ? Colors.white12 : Colors.black12,
        highlightColor: useWhiteIcon ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
        child: SizedBox(
          width: width,
          height: 42.0,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (useWhiteIcon && iconColor == null && icon is! IconData)
                  Transform.translate(
                    offset: const Offset(0, 1),
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                      child: HugeIcon(
                        icon: icon,
                        size: 19,
                        color: Colors.black.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                icon is IconData
                    ? Icon(icon, size: 21, color: effectiveColor)
                    : HugeIcon(icon: icon, size: 19, color: effectiveColor),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingTopBar({
    required bool isDark,
    required String courtName,
    required String shopName,
    required Map<String, dynamic> shop,
  }) {
    final topPadding = MediaQuery.of(context).padding.top;
    final bool useWhiteIcons = !_isScrolledPastHero || isDark;

    return Positioned(
      top: topPadding + 12.0,
      left: 16.0,
      right: 16.0,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Back Button (1:1 ProductDetailScreen)
          _buildNavbarGlassShell(
            isDark: isDark,
            child: _buildNavbarGlassIconTap(
              useWhiteIcon: useWhiteIcons,
              width: 42.0,
              icon: HugeIcons.strokeRoundedArrowLeft01,
              onTap: () => Navigator.pop(context),
            ),
          ),
          // Compact Share + Like Pill (1:1 ProductDetailScreen)
          _buildNavbarGlassShell(
            isDark: isDark,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildNavbarGlassIconTap(
                  useWhiteIcon: useWhiteIcons,
                  width: 36.0,
                  icon: HugeIcons.strokeRoundedShare01,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: '$courtName · $shopName'));
                    showGlassToast(context, 'feed.link_copied'.tr());
                  },
                ),
                _buildNavbarGlassIconTap(
                  useWhiteIcon: useWhiteIcons,
                  width: 36.0,
                  icon: _isLiked ? Icons.favorite : HugeIcons.strokeRoundedFavourite,
                  iconColor: _isLiked ? const Color(0xFFFE2C55) : null,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() => _isLiked = !_isLiked);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _rateTile({
    required String label,
    required String value,
    required Color color,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 15.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _specItem({
    required dynamic icon,
    required String label,
    required String value,
    required Color color,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: isDark ? 0.16 : 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: HugeIcon(icon: icon, color: color, size: 16),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textSecondary, fontSize: 10.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
