import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../models/product_model.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/liquid_glass_compat.dart';
import 'home_search_screen.dart';
import 'stay_discovery_hub_screen.dart';
import 'sports_discovery_hub_screen.dart';

/// Dedicated "Explore Categories" directory page showing all Main Categories
/// (Kategori Besar) and their Sub-Categories (Anak-Anak) with live store counts.
class CategoryExploreScreen extends StatefulWidget {
  final List<Map<String, dynamic>> shops;
  final List<ProductModel> products;
  final double? userLat;
  final double? userLng;

  const CategoryExploreScreen({
    super.key,
    this.shops = const [],
    this.products = const [],
    this.userLat,
    this.userLng,
  });

  @override
  State<CategoryExploreScreen> createState() => _CategoryExploreScreenState();
}

class _CategoryExploreScreenState extends State<CategoryExploreScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String? _clayAssetForGroup(String groupId) {
    switch (groupId) {
      case 'fnb':
        return 'assets/icons/clay/fnb.png';
      case 'beauty':
        return 'assets/icons/clay/beauty.png';
      case 'automotive':
        return 'assets/icons/clay/automotive.png';
      case 'retail':
        return 'assets/icons/clay/retail.png';
      case 'health':
        return 'assets/icons/clay/health.png';
      case 'pets':
        return 'assets/icons/clay/pets.png';
      case 'stay':
        return 'assets/icons/clay/stay.png';
      case 'home_services':
        return 'assets/icons/clay/home_services.png';
      case 'sports':
        return 'assets/icons/clay/sports.png';
      case 'education':
        return 'assets/icons/clay/education.png';
      case 'professional':
        return 'assets/icons/clay/professional.png';
      default:
        return null;
    }
  }

  int _countShops(String catId) {
    if (widget.shops.isEmpty) return 0;
    return widget.shops
        .where((s) =>
            NgamCategoryCatalog.isShopReadyForDiscovery(s) &&
            NgamCategoryCatalog.matchesShop(s, catId))
        .length;
  }

  void _openCategoryResults(String catId, String displayLabel) {
    final low = catId.toLowerCase().trim();
    const stayCats = {
      'stay',
      'hospitality',
      'homestay',
      'hotel',
      'resort',
      'chalet',
      'roomstay',
      'glamping',
      'pet_hotel',
    };
    const sportsCats = {
      'sports',
      'futsal',
      'futsal_court',
      'badminton',
      'badminton_court',
      'pickleball',
      'pickleball_court',
      'padel',
      'football',
      'tennis',
      'sports_complex',
    };

    if (stayCats.contains(low)) {
      final String stayFilter =
          (low == 'stay' || low == 'hospitality') ? 'all' : low;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StayDiscoveryHubScreen(
            initialCategoryFilter: stayFilter,
          ),
        ),
      );
      return;
    }
    if (sportsCats.contains(low)) {
      final normalizedSport = low.replaceAll('_court', '');
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SportsDiscoveryHubScreen(
            initialSportFilter: {
              'futsal',
              'badminton',
              'pickleball',
              'padel',
              'football',
              'tennis',
            }.contains(normalizedSport)
                ? normalizedSport
                : 'all',
          ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => HomeSearchScreen(
          initialShops: widget.shops,
          initialProducts: widget.products,
          userLat: widget.userLat,
          userLng: widget.userLng,
          initialCategoryFilter: catId,
          initialCategoryLabel: displayLabel,
        ),
      ),
    );
  }

  List<({NgamCategoryGroup group, List<NgamSubCategory> children})>
      get _filteredSections {
    final q = _query.trim().toLowerCase();
    final out = <({NgamCategoryGroup group, List<NgamSubCategory> children})>[];
    for (final g in NgamCategoryCatalog.groups) {
      if (q.isEmpty) {
        out.add((group: g, children: g.children));
        continue;
      }
      final gTitle = g.titleKey.tr().toLowerCase();
      final groupMatches = gTitle.contains(q) ||
          g.id.contains(q) ||
          g.groupSynonyms.any((s) => s.contains(q));
      if (groupMatches) {
        out.add((group: g, children: g.children));
        continue;
      }
      final matchingSubs = g.children.where((c) {
        final cTitle = c.titleKey.tr().toLowerCase();
        return cTitle.contains(q) ||
            c.id.contains(q) ||
            c.synonyms.any((s) => s.contains(q));
      }).toList();
      if (matchingSubs.isNotEmpty) {
        out.add((group: g, children: matchingSubs));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bgColor = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);
    final Color cardBg = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final sections = _filteredSections;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        GlassNavButton.safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Stack(
                children: [
                  // Main Category -> Sub-Category Tree List (flows cleanly underneath floating glass header)
                  Positioned.fill(
                    child: sections.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 112),
                              child: Text(
                                'category_explore.empty_search'.tr(),
                                style: TextStyle(color: textSecondary, fontSize: 13.5),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 120, 16, 32),
                            physics: const BouncingScrollPhysics(),
                            itemCount: sections.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 12),
                            itemBuilder: (context, idx) {
                              final sec = sections[idx];
                              final g = sec.group;
                              final gLabel = g.titleKey.tr();
                              final gCount = _countShops(g.id);

                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Main Category Header (Kategori Besar)
                                  InkWell(
                                    onTap: () => _openCategoryResults(g.id, gLabel),
                                    borderRadius: BorderRadius.circular(12),
                                    child: Row(
                                      children: [
                                        Builder(
                                          builder: (_) {
                                            final clayPath = _clayAssetForGroup(g.id);
                                            if (clayPath != null) {
                                              return SizedBox(
                                                width: 44,
                                                height: 44,
                                                child: Center(
                                                  child: Image.asset(
                                                    clayPath,
                                                    width: 42,
                                                    height: 42,
                                                    fit: BoxFit.contain,
                                                    filterQuality: FilterQuality.medium,
                                                  ),
                                                ),
                                              );
                                            }
                                            return Container(
                                              width: 40,
                                              height: 40,
                                              decoration: BoxDecoration(
                                                color: g.color.withValues(
                                                  alpha: isDark ? 0.16 : 0.12,
                                                ),
                                                borderRadius: BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: g.color.withValues(alpha: 0.35),
                                                ),
                                              ),
                                              child: Center(
                                                child: HugeIcon(
                                                  icon: g.icon,
                                                  color: g.color,
                                                  size: 19,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                gLabel,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: textPrimary,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              if (gCount > 0)
                                                Text(
                                                  'category_explore.shops_count'
                                                      .tr(args: ['$gCount']),
                                                  style: TextStyle(
                                                    color: g.color,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: g.color.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(100),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                'category_explore.view_all'.tr(),
                                                style: TextStyle(
                                                  color: g.color,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01,
                                                size: 15,
                                                color: g.color,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  // Sub-Categories (Anak-Anak)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: sec.children.map((sub) {
                                      final subLabel = sub.titleKey.tr();
                                      final subCount = _countShops(sub.id);
                                      return InkWell(
                                        onTap: () =>
                                            _openCategoryResults(sub.id, subLabel),
                                        borderRadius: BorderRadius.circular(12),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 7.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.white.withValues(alpha: 0.05)
                                                : Colors.black.withValues(alpha: 0.035),
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: isDark
                                                  ? Colors.white.withValues(alpha: 0.09)
                                                  : Colors.black.withValues(alpha: 0.07),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              HugeIcon(
                                                icon: sub.icon,
                                                color: g.color.withValues(alpha: 0.85),
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  subLabel,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: textPrimary,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              if (subCount > 0) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 5.5,
                                                    vertical: 1.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: g.color.withValues(alpha: 0.18),
                                                    borderRadius:
                                                        BorderRadius.circular(8),
                                                  ),
                                                  child: Text(
                                                    '$subCount',
                                                    style: TextStyle(
                                                      color: g.color,
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),

                  // Floating Glass Header Bar + Glass Search Pill
                  Positioned(
                    top: 10,
                    left: 16,
                    right: 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            GlassNavButton.back(
                              context: context,
                              isDark: isDark,
                              size: 42,
                              iconSize: 20,
                              fallbackRoute: '/customer-home',
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: GlassTitlePill(
                                title: 'category_explore.title'.tr(),
                                subtitle: 'category_explore.subtitle'.tr(),
                                isDark: isDark,
                                centerTitle: false,
                                height: 42,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        GlassContainer(
                          useOwnLayer: true,
                          quality: GlassQuality.standard,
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
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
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
                            child: Row(
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedSearch01,
                                  color: textSecondary,
                                  size: 18,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _searchCtrl,
                                    onChanged: (v) => setState(() => _query = v),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    cursorColor: const Color(0xFF3B82F6),
                                    decoration: InputDecoration(
                                      hintText: 'category_explore.search_hint'.tr(),
                                      hintStyle: TextStyle(
                                        color: textSecondary,
                                        fontSize: 13,
                                      ),
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      isDense: true,
                                      filled: false,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                if (_query.isNotEmpty)
                                  GestureDetector(
                                    onTap: () {
                                      _searchCtrl.clear();
                                      setState(() => _query = '');
                                    },
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedCancel01,
                                      color: textSecondary,
                                      size: 18,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
