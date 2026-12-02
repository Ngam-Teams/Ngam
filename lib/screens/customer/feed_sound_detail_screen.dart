import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:video_player/video_player.dart';

import '../../services/feed_music_service.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/ngam_network_image.dart';
import 'feed_music_picker_screen.dart';

/// TikTok-style Sound / Music Detail Page opened when tapping the spinning
/// music disc or music ticker on any Feed post.
class FeedSoundDetailScreen extends StatefulWidget {
  final FeedMusicTrack track;
  final ValueChanged<FeedMusicTrack>? onUseSound;

  const FeedSoundDetailScreen({
    super.key,
    required this.track,
    this.onUseSound,
  });

  static Future<FeedMusicTrack?> show(
    BuildContext context, {
    required FeedMusicTrack track,
    ValueChanged<FeedMusicTrack>? onUseSound,
  }) {
    return Navigator.of(context).push<FeedMusicTrack>(
      MaterialPageRoute(
        builder: (_) => FeedSoundDetailScreen(
          track: track,
          onUseSound: onUseSound,
        ),
      ),
    );
  }

  @override
  State<FeedSoundDetailScreen> createState() => _FeedSoundDetailScreenState();
}

class _FeedSoundDetailScreenState extends State<FeedSoundDetailScreen> {
  late FeedMusicTrack _track;
  bool _isSaved = false;
  bool _isSaving = false;
  bool _isLoadingPosts = true;
  List<Map<String, dynamic>> _posts = [];

  bool _isPlaying = false;
  bool _isPreviewLoading = false;
  VideoPlayerController? _previewController;
  int _previewToken = 0;

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _loadData();
  }

  @override
  void dispose() {
    _stopPreview();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoadingPosts = true);
    final results = await Future.wait([
      FeedMusicService.isTrackSaved(_track.id),
      FeedMusicService.fetchPostsUsingTrack(_track),
    ]);
    if (!mounted) return;
    setState(() {
      _isSaved = results[0] as bool;
      _posts = results[1] as List<Map<String, dynamic>>;
      _isLoadingPosts = false;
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

  Future<void> _togglePreview() async {
    if (_isPlaying) {
      await _stopPreview();
      if (mounted) setState(() => _isPlaying = false);
      return;
    }

    if (_track.audioUrl.trim().isEmpty) {
      showGlassToast(context, 'feed.music_no_preview'.tr(), isError: true);
      return;
    }

    await _stopPreview();
    if (!mounted) return;
    final token = ++_previewToken;
    setState(() {
      _isPlaying = true;
      _isPreviewLoading = true;
    });

    VideoPlayerController? ctrl;
    try {
      ctrl = VideoPlayerController.networkUrl(Uri.parse(_track.audioUrl));
      _previewController = ctrl;
      await ctrl.initialize();
      if (!mounted || token != _previewToken || _previewController != ctrl) {
        try {
          await ctrl.pause();
          await ctrl.dispose();
        } catch (_) {}
        return;
      }
      final totalSec = ctrl.value.duration.inSeconds;
      final startSec = (_track.startSeconds > 0 && (totalSec <= 0 || _track.startSeconds < totalSec))
          ? _track.startSeconds
          : 0;
      final endSec = (_track.durationSeconds > 0 && totalSec > 0 && (startSec + _track.durationSeconds) < totalSec)
          ? (startSec + _track.durationSeconds)
          : null;
      if (startSec > 0) {
        await ctrl.seekTo(Duration(seconds: startSec));
      }
      final activeCtrl = ctrl;
      if (endSec != null) {
        activeCtrl.addListener(() {
          if (_previewController != activeCtrl || !activeCtrl.value.isInitialized) return;
          if (activeCtrl.value.position.inSeconds >= endSec) {
            activeCtrl.seekTo(Duration(seconds: startSec));
          }
        });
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
          _isPlaying = false;
          _isPreviewLoading = false;
        });
        showGlassToast(context, 'feed.music_no_preview'.tr(), isError: true);
      }
    }
  }

  Future<void> _toggleSave() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final saved = await FeedMusicService.toggleSaveTrack(_track);
      if (!mounted) return;
      setState(() => _isSaved = saved);
      showGlassToast(
        context,
        saved ? 'feed.music_saved_toast'.tr() : 'feed.music_unsaved_toast'.tr(),
      );
    } catch (_) {
      if (mounted) {
        showGlassToast(context, 'feed.music_save_login_required'.tr(), isError: true);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _openPicker() async {
    await _stopPreview();
    if (mounted) setState(() => _isPlaying = false);
    if (!mounted) return;
    final picked = await FeedMusicPickerScreen.show(
      context,
      initialSelected: _track,
      currentOriginalSound: _track.isOriginalSound ? _track : null,
    );
    if (picked != null && mounted) {
      setState(() => _track = picked);
      _loadData();
    }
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

    final int videoCount = _posts.isNotEmpty ? _posts.length : (_track.useCount > 0 ? _track.useCount : 1);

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
          'feed.music_page_title'.tr(),
          style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'feed.share'.tr(),
            icon: HugeIcon(icon: HugeIcons.strokeRoundedShare01, color: textPrimary, size: 20),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: '${_track.title} · ${_track.artist}'));
              showGlassToast(context, 'feed.link_copied'.tr());
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Sound Hero Card
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: _togglePreview,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        width: 86,
                        height: 86,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_track.coverUrl.isNotEmpty)
                              NgamNetworkImage(
                                imageUrl: _track.coverUrl,
                                cacheWidth: 200,
                                fit: BoxFit.cover,
                              )
                            else
                              Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [Color(0xFFED0058), Color(0xFF7C3AED)],
                                  ),
                                ),
                              ),
                            Container(
                              color: Colors.black.withValues(alpha: 0.32),
                              alignment: Alignment.center,
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: _isPlaying && _isPreviewLoading
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : HugeIcon(
                                        icon: _isPlaying
                                            ? HugeIcons.strokeRoundedPause
                                            : HugeIcons.strokeRoundedPlay,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _track.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_track.artist} · ${_track.formattedDuration}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'feed.music_video_count'.tr(args: [videoCount.toString()]),
                          style: TextStyle(color: textSecondary, fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _buildActionChip(
                              icon: _isSaved
                                  ? HugeIcons.strokeRoundedBookmarkCheck01
                                  : HugeIcons.strokeRoundedBookmark01,
                              label: _isSaved ? 'feed.music_saved'.tr() : 'feed.save'.tr(),
                              active: _isSaved,
                              isDark: isDark,
                              textPrimary: textPrimary,
                              border: border,
                              onTap: _toggleSave,
                            ),
                            _buildActionChip(
                              icon: HugeIcons.strokeRoundedMusicNote03,
                              label: 'feed.music_browse'.tr(),
                              active: false,
                              isDark: isDark,
                              textPrimary: textPrimary,
                              border: border,
                              onTap: _openPicker,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Section Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'feed.music_videos_header'.tr(),
                style: TextStyle(color: textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),

          // 3-Column Video Grid
          Expanded(
            child: _isLoadingPosts
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                : _posts.isEmpty
                    ? Center(
                        child: Text(
                          'feed.music_no_videos'.tr(),
                          style: TextStyle(color: textSecondary, fontSize: 13),
                        ),
                      )
                    : GridView.builder(
                        physics: const ClampingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 6,
                          mainAxisSpacing: 6,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: _posts.length,
                        itemBuilder: (_, i) {
                          final post = _posts[i];
                          final resolved = _extractFirstMedia(
                            (post['media_url'] ?? '').toString(),
                            (post['media_type'] ?? '').toString(),
                          );
                          final mediaUrl = resolved.$1;
                          final isVideo = resolved.$2;
                          final views = (post['views_count'] as num?)?.toInt() ??
                              (post['likes_count'] as num?)?.toInt() ??
                              0;
                          final isOriginalPost = _track.isOriginalSound &&
                              post['id']?.toString() == _track.sourcePostId;
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (mediaUrl.isNotEmpty && !isVideo)
                                  NgamNetworkImage(
                                    imageUrl: mediaUrl,
                                    cacheWidth: 320,
                                    fit: BoxFit.cover,
                                  )
                                else if (mediaUrl.isNotEmpty && isVideo)
                                  IgnorePointer(
                                    child: _VideoFirstFrameThumb(
                                      videoUrl: mediaUrl,
                                      isDark: isDark,
                                    ),
                                  )
                                else
                                  Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: isDark
                                            ? const [Color(0xFF1E293B), Color(0xFF0F172A)]
                                            : const [Color(0xFF334155), Color(0xFF0F172A)],
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: const HugeIcon(
                                      icon: HugeIcons.strokeRoundedVideo01,
                                      color: Colors.white54,
                                      size: 28,
                                    ),
                                  ),
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: 44,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.transparent,
                                          Colors.black.withValues(alpha: 0.72),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (isOriginalPost)
                                  Positioned(
                                    top: 8,
                                    left: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: accent,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'feed.music_original_badge'.tr(),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  left: 6,
                                  bottom: 6,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const HugeIcon(
                                        icon: HugeIcons.strokeRoundedPlay,
                                        color: Colors.white,
                                        size: 11,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '$views',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),

          // Use This Sound CTA
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    _stopPreview();
                    widget.onUseSound?.call(_track);
                    showGlassToast(context, 'feed.music_use_selected_toast'.tr(args: [_track.title]));
                    Navigator.of(context).pop(_track);
                  },
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedMusicNote03,
                    color: Colors.white,
                    size: 18,
                  ),
                  label: Text(
                    'feed.music_use_this'.tr(),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionChip({
    required List<List<dynamic>> icon,
    required String label,
    required bool active,
    required bool isDark,
    required Color textPrimary,
    required Color border,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFFED0058).withValues(alpha: 0.14)
              : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? const Color(0xFFED0058) : border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: icon,
              color: active ? const Color(0xFFED0058) : textPrimary,
              size: 14,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? const Color(0xFFED0058) : textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


(String, bool) _extractFirstMedia(String rawMediaUrl, String mediaType) {
  final trimmed = rawMediaUrl.trim();
  if (trimmed.isEmpty) return ('', false);
  String url = trimmed;
  String type = mediaType.toLowerCase();
  if (trimmed.startsWith('[')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List && decoded.isNotEmpty) {
        final first = decoded.first;
        if (first is Map) {
          url = (first['url'] ?? '').toString().trim();
          type = (first['type'] ?? type).toString().toLowerCase();
        } else if (first is String) {
          url = first.trim();
        }
      }
    } catch (_) {}
  }
  final lower = url.toLowerCase();
  final isVid = type == 'video' ||
      lower.endsWith('.mp4') ||
      lower.endsWith('.mov') ||
      lower.endsWith('.webm') ||
      lower.contains('.mp4?');
  return (url, isVid);
}

class _VideoFirstFrameThumb extends StatefulWidget {
  final String videoUrl;
  final bool isDark;

  const _VideoFirstFrameThumb({
    required this.videoUrl,
    required this.isDark,
  });

  @override
  State<_VideoFirstFrameThumb> createState() => _VideoFirstFrameThumbState();
}

class _VideoFirstFrameThumbState extends State<_VideoFirstFrameThumb> {
  VideoPlayerController? _ctrl;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
      _ctrl = c;
      await c.initialize();
      await c.setVolume(0);
      await c.seekTo(const Duration(milliseconds: 200));
      await c.pause();
      if (mounted) setState(() => _ready = true);
    } catch (_) {}
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ready && _ctrl != null && _ctrl!.value.isInitialized) {
      final size = _ctrl!.value.size;
      return FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width > 0 ? size.width : 360,
          height: size.height > 0 ? size.height : 640,
          child: VideoPlayer(_ctrl!),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.isDark
              ? const [Color(0xFF1E293B), Color(0xFF0F172A)]
              : const [Color(0xFF334155), Color(0xFF0F172A)],
        ),
      ),
      alignment: Alignment.center,
      child: const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white38),
      ),
    );
  }
}
