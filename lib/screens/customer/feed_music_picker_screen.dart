import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:video_player/video_player.dart';

import '../../services/feed_music_service.dart';
import '../../widgets/ngam_network_image.dart';

/// TikTok-style Music Picker screen (Trending / Saved / Original Sound)
/// with live audio preview and search. Returns the selected [FeedMusicTrack].
class FeedMusicPickerScreen extends StatefulWidget {
  final FeedMusicTrack? initialSelected;
  final FeedMusicTrack? currentOriginalSound;

  const FeedMusicPickerScreen({
    super.key,
    this.initialSelected,
    this.currentOriginalSound,
  });

  static Future<FeedMusicTrack?> show(
    BuildContext context, {
    FeedMusicTrack? initialSelected,
    FeedMusicTrack? currentOriginalSound,
  }) {
    return Navigator.of(context).push<FeedMusicTrack>(
      MaterialPageRoute(
        builder: (_) => FeedMusicPickerScreen(
          initialSelected: initialSelected,
          currentOriginalSound: currentOriginalSound,
        ),
      ),
    );
  }

  @override
  State<FeedMusicPickerScreen> createState() => _FeedMusicPickerScreenState();
}

class _FeedMusicPickerScreenState extends State<FeedMusicPickerScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  int _tabIndex = 0; // 0 = Trending, 1 = Saved, 2 = Original
  bool _isLoading = true;
  List<FeedMusicTrack> _libraryTracks = [];
  List<FeedMusicTrack> _savedTracks = [];

  FeedMusicTrack? _selectedTrack;
  String? _playingTrackId;
  bool _isPreviewLoading = false;
  VideoPlayerController? _previewController;
  int _previewToken = 0;

  @override
  void initState() {
    super.initState();
    _selectedTrack = widget.initialSelected;
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _stopPreview();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _isLoading = true);
    final results = await Future.wait([
      FeedMusicService.fetchLibraryTracks(),
      FeedMusicService.fetchSavedTracks(),
    ]);
    if (!mounted) return;
    setState(() {
      _libraryTracks = results[0];
      _savedTracks = results[1];
      _isLoading = false;
    });
  }

  Future<void> _stopPreview() async {
    _previewToken++;
    final ctrl = _previewController;
    _previewController = null;
    if (ctrl != null) {
      try {
        await ctrl.pause();
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  Future<void> _togglePreview(FeedMusicTrack track) async {
    if (_playingTrackId == track.id) {
      await _stopPreview();
      if (mounted) setState(() => _playingTrackId = null);
      return;
    }

    if (track.audioUrl.trim().isEmpty) return;

    await _stopPreview();
    if (!mounted) return;
    final token = ++_previewToken;
    setState(() {
      _playingTrackId = track.id;
      _isPreviewLoading = true;
    });

    VideoPlayerController? ctrl;
    try {
      ctrl = VideoPlayerController.networkUrl(Uri.parse(track.audioUrl));
      _previewController = ctrl;
      await ctrl.initialize();
      if (!mounted || token != _previewToken || _previewController != ctrl) {
        try {
          await ctrl.pause();
          await ctrl.dispose();
        } catch (_) {}
        return;
      }
      if (track.startSeconds > 0 && track.startSeconds < ctrl.value.duration.inSeconds) {
        await ctrl.seekTo(Duration(seconds: track.startSeconds));
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(1.0);
      if (!mounted || token != _previewToken || _previewController != ctrl) {
        await _stopPreview();
        return;
      }
      await ctrl.play();
      if (mounted) setState(() => _isPreviewLoading = false);
    } catch (_) {
      if (ctrl != null && _previewController != ctrl) {
        try {
          await ctrl.pause();
          await ctrl.dispose();
        } catch (_) {}
      }
      await _stopPreview();
      if (mounted) {
        setState(() {
          _playingTrackId = null;
          _isPreviewLoading = false;
        });
      }
    }
  }

  List<FeedMusicTrack> get _visibleTracks {
    final q = _searchCtrl.text.trim().toLowerCase();
    List<FeedMusicTrack> base;
    if (_tabIndex == 0) {
      base = _libraryTracks;
    } else if (_tabIndex == 1) {
      base = _savedTracks;
    } else {
      base = [
        if (widget.currentOriginalSound != null) widget.currentOriginalSound!,
        ..._savedTracks.where((t) => t.isOriginalSound && t.id != widget.currentOriginalSound?.id),
      ];
    }
    if (q.isEmpty) return base;
    return base
        .where((t) =>
            t.title.toLowerCase().contains(q) ||
            t.artist.toLowerCase().contains(q) ||
            t.mood.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg = isDark ? const Color(0xFF0B0E14) : const Color(0xFFF8FAFC);
    final Color cardBg = isDark ? const Color(0xFF141923) : Colors.white;
    final Color border = isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.07);
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    const Color accent = Color(0xFFED0058);

    final tracks = _visibleTracks;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft01, color: textPrimary, size: 22),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'feed.music_picker_title'.tr(),
          style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              style: TextStyle(color: textPrimary, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'feed.music_search_hint'.tr(),
                hintStyle: TextStyle(color: textSecondary, fontSize: 13.5),
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: HugeIcon(icon: HugeIcons.strokeRoundedSearch01, color: textSecondary, size: 18),
                ),
                filled: true,
                fillColor: cardBg,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: accent, width: 1.2),
                ),
              ),
            ),
          ),

          // Filter Tabs
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _buildTabChip(0, 'feed.music_tab_trending'.tr(), isDark, textPrimary, textSecondary),
                const SizedBox(width: 8),
                _buildTabChip(1, 'feed.music_tab_saved'.tr(), isDark, textPrimary, textSecondary),
                const SizedBox(width: 8),
                _buildTabChip(2, 'feed.music_tab_original'.tr(), isDark, textPrimary, textSecondary),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Track List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                : tracks.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedMusicNote03,
                                color: textSecondary,
                                size: 42,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _tabIndex == 0
                                    ? 'feed.music_empty_library'.tr()
                                    : (_tabIndex == 1
                                        ? 'feed.music_empty_saved'.tr()
                                        : 'feed.music_empty_original'.tr()),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textSecondary, fontSize: 13, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadAll,
                        color: accent,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          itemCount: tracks.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final track = tracks[i];
                            final bool isSelected = _selectedTrack?.id == track.id;
                            final bool isPlaying = _playingTrackId == track.id;
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected ? accent : border,
                                  width: isSelected ? 1.4 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  // Cover + Play/Pause
                                  GestureDetector(
                                    onTap: () => _togglePreview(track),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: SizedBox(
                                        width: 52,
                                        height: 52,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            if (track.coverUrl.isNotEmpty)
                                              NgamNetworkImage(
                                                imageUrl: track.coverUrl,
                                                cacheWidth: 160,
                                                fit: BoxFit.cover,
                                              )
                                            else
                                              Container(
                                                decoration: const BoxDecoration(
                                                  gradient: LinearGradient(
                                                    colors: [Color(0xFFED0058), Color(0xFF7C3AED)],
                                                  ),
                                                ),
                                              ),
                                            Container(
                                              color: Colors.black.withValues(alpha: 0.35),
                                              alignment: Alignment.center,
                                              child: isPlaying && _isPreviewLoading
                                                  ? const SizedBox(
                                                      width: 18,
                                                      height: 18,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white,
                                                      ),
                                                    )
                                                  : HugeIcon(
                                                      icon: isPlaying
                                                          ? HugeIcons.strokeRoundedPause
                                                          : HugeIcons.strokeRoundedPlay,
                                                      color: Colors.white,
                                                      size: 20,
                                                    ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => setState(() => _selectedTrack = track),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            track.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${track.artist} · ${track.formattedDuration}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: textSecondary, fontSize: 12),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () => setState(() => _selectedTrack = track),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? accent
                                            : (isDark
                                                ? Colors.white.withValues(alpha: 0.08)
                                                : const Color(0xFFF1F5F9)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        isSelected
                                            ? 'feed.music_selected'.tr()
                                            : 'feed.music_select'.tr(),
                                        style: TextStyle(
                                          color: isSelected ? Colors.white : textPrimary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
          ),

          // Confirm Bottom Bar
          if (_selectedTrack != null)
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: cardBg,
                  border: Border(top: BorderSide(color: border)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'feed.music_selected_label'.tr(),
                            style: TextStyle(color: textSecondary, fontSize: 11),
                          ),
                          Text(
                            _selectedTrack!.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      onPressed: () {
                        _stopPreview();
                        Navigator.of(context).pop(_selectedTrack);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                      ),
                      child: Text(
                        'feed.music_confirm'.tr(),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTabChip(int idx, String label, bool isDark, Color textPrimary, Color textSecondary) {
    final bool active = _tabIndex == idx;
    return GestureDetector(
      onTap: () => setState(() => _tabIndex = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? (isDark ? Colors.white : const Color(0xFF0F172A))
              : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? (isDark ? Colors.black : Colors.white) : textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
