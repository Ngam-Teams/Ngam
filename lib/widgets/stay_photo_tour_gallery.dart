import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:hugeicons/hugeicons.dart';
import 'ngam_network_image.dart';

/// Resolves the localized display label for a stay gallery photo item.
String stayGalleryPhotoLabel(Map<String, dynamic> photo) {
  final cat = (photo['category'] ?? 'custom').toString().trim();
  final custom = (photo['custom_label'] ?? '').toString().trim();
  if (cat == 'custom' && custom.isNotEmpty) return custom;
  return 'stay_gallery.cat_$cat'.tr();
}

/// Horizontal Airbnb-style Categorized Property Photo Tour section for
/// [StayRoomDetailScreen]. Displays category filter pills + labeled photo cards
/// and opens [StayPhotoTourViewerScreen] on tap.
class StayPhotoTourSection extends StatefulWidget {
  final List<Map<String, dynamic>> photos;
  final Color accentColor;
  final String propertyName;

  const StayPhotoTourSection({
    super.key,
    required this.photos,
    required this.accentColor,
    required this.propertyName,
  });

  @override
  State<StayPhotoTourSection> createState() => _StayPhotoTourSectionState();
}

class _StayPhotoTourSectionState extends State<StayPhotoTourSection> {
  String _selectedLabel = '__all__';

  List<String> get _availableLabels {
    final seen = <String>{};
    final out = <String>[];
    for (final p in widget.photos) {
      final lbl = stayGalleryPhotoLabel(p);
      if (lbl.isNotEmpty && seen.add(lbl)) out.add(lbl);
    }
    return out;
  }

  List<Map<String, dynamic>> get _filteredPhotos {
    if (_selectedLabel == '__all__') return widget.photos;
    return widget.photos
        .where((p) => stayGalleryPhotoLabel(p) == _selectedLabel)
        .toList();
  }

  void _openViewer(int initialIndex) {
    final list = _filteredPhotos;
    if (list.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StayPhotoTourViewerScreen(
          photos: widget.photos,
          initialUrl: (list[initialIndex]['url'] ?? '').toString(),
          propertyName: widget.propertyName,
          accentColor: widget.accentColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final labels = _availableLabels;
    final visible = _filteredPhotos;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedImage02,
              color: widget.accentColor,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'stay_gallery.section_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            GestureDetector(
              onTap: () => _openViewer(0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  'stay_gallery.view_all_photos'.tr(args: ['${widget.photos.length}']),
                  style: TextStyle(
                    color: widget.accentColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (labels.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _buildFilterChip(
                  label: 'stay_gallery.all_areas'.tr(),
                  active: _selectedLabel == '__all__',
                  isDark: isDark,
                  onTap: () => setState(() => _selectedLabel = '__all__'),
                ),
                const SizedBox(width: 6),
                ...labels.map(
                  (lbl) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _buildFilterChip(
                      label: lbl,
                      active: _selectedLabel == lbl,
                      isDark: isDark,
                      onTap: () => setState(() => _selectedLabel = lbl),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        MasonryGridView.count(
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: visible.length,
          itemBuilder: (_, i) {
            final p = visible[i];
            final url = (p['url'] ?? '').toString();
            final lbl = stayGalleryPhotoLabel(p);
            final aspect = i % 3 == 0 ? 1.15 : (i % 2 == 0 ? 0.85 : 1.0);
            return GestureDetector(
              onTap: () => _openViewer(i),
              child: AspectRatio(
                aspectRatio: aspect,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: NgamNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.cover,
                        cacheWidth: 420,
                      ),
                    ),
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          lbl,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool active,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? widget.accentColor
              : (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.05)),
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: active
                ? widget.accentColor
                : (isDark ? Colors.white12 : Colors.black12),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active
                ? Colors.white
                : (isDark ? Colors.white70 : Colors.black87),
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Full-screen categorized Photo Tour lightbox viewer.
class StayPhotoTourViewerScreen extends StatefulWidget {
  final List<Map<String, dynamic>> photos;
  final String initialUrl;
  final String propertyName;
  final Color accentColor;

  const StayPhotoTourViewerScreen({
    super.key,
    required this.photos,
    required this.initialUrl,
    required this.propertyName,
    required this.accentColor,
  });

  @override
  State<StayPhotoTourViewerScreen> createState() =>
      _StayPhotoTourViewerScreenState();
}

class _StayPhotoTourViewerScreenState extends State<StayPhotoTourViewerScreen> {
  late PageController _pageController;
  late int _currentIndex;
  String _selectedLabel = '__all__';

  List<Map<String, dynamic>> get _filtered {
    if (_selectedLabel == '__all__') return widget.photos;
    return widget.photos
        .where((p) => stayGalleryPhotoLabel(p) == _selectedLabel)
        .toList();
  }

  List<String> get _labels {
    final seen = <String>{};
    final out = <String>[];
    for (final p in widget.photos) {
      final lbl = stayGalleryPhotoLabel(p);
      if (lbl.isNotEmpty && seen.add(lbl)) out.add(lbl);
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    final idx = widget.photos.indexWhere(
      (p) => (p['url'] ?? '').toString() == widget.initialUrl,
    );
    _currentIndex = idx >= 0 ? idx : 0;
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    final safeIdx = _currentIndex.clamp(0, items.isEmpty ? 0 : items.length - 1);
    final current = items.isNotEmpty ? items[safeIdx] : null;
    final caption = (current?['caption'] ?? '').toString().trim();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0B12),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: Colors.white,
            size: 22,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.propertyName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (items.isNotEmpty)
              Text(
                '${safeIdx + 1} / ${items.length} • ${stayGalleryPhotoLabel(current!)}',
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_labels.length > 1)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _pill('stay_gallery.all_areas'.tr(), '__all__'),
                  ..._labels.map((l) => _pill(l, l)),
                ],
              ),
            ),
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              itemCount: items.length,
              onPageChanged: (i) => setState(() => _currentIndex = i),
              itemBuilder: (_, i) {
                final url = (items[i]['url'] ?? '').toString();
                return InteractiveViewer(
                  minScale: 1.0,
                  maxScale: 3.5,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: NgamNetworkImage(
                          imageUrl: url,
                          fit: BoxFit.contain,
                          cacheWidth: 960,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (caption.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              color: Colors.black.withValues(alpha: 0.45),
              child: Text(
                caption,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pill(String title, String keyVal) {
    final active = _selectedLabel == keyVal;
    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedLabel = keyVal;
          _currentIndex = 0;
        });
        if (_pageController.hasClients) {
          _pageController.jumpToPage(0);
        }
      },
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? widget.accentColor : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(100),
        ),
        child: Center(
          child: Text(
            title,
            style: TextStyle(
              color: active ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
