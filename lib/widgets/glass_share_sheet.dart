import 'dart:ui' as ui;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/saved_service.dart';
import 'glass_toast.dart';
import 'ngam_network_image.dart';

/// Builds a clean TikTok-style short link (`https://ngam.dev/v/<shortCode>`)
/// when `shortCode` is available, falling back gracefully to `/p/<id>`.
String buildNgamPostShareUrl(Map<String, dynamic> post) {
  final shortCode =
      (post['shortCode'] ?? post['short_code'] ?? '').toString().trim();
  if (shortCode.isNotEmpty) {
    return 'https://ngam.dev/v/$shortCode';
  }
  final postId = (post['id'] ?? '').toString().trim();
  return 'https://ngam.dev/p/$postId';
}

/// Membuka TikTok-style Liquid Glass Share Sheet serba moden & berfungsi penuh
void showGlassShareSheet(
  BuildContext context, {
  required Map<String, dynamic> post,
  VoidCallback? onPostHidden,
  VoidCallback? onShared,
  void Function(bool isSaved, int? serverCount)? onSaveToggled,
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: 0.60),
    builder: (ctx) => _GlassShareSheetContent(
      post: post,
      onPostHidden: onPostHidden,
      onShared: onShared,
      onSaveToggled: onSaveToggled,
    ),
  );
}

class _GlassShareSheetContent extends StatefulWidget {
  final Map<String, dynamic> post;
  final VoidCallback? onPostHidden;
  final VoidCallback? onShared;
  final void Function(bool isSaved, int? serverCount)? onSaveToggled;

  const _GlassShareSheetContent({
    required this.post,
    this.onPostHidden,
    this.onShared,
    this.onSaveToggled,
  });

  @override
  State<_GlassShareSheetContent> createState() => _GlassShareSheetContentState();
}

class _GlassShareSheetContentState extends State<_GlassShareSheetContent> {
  bool _copied = false;
  late bool _isSaved;

  @override
  void initState() {
    super.initState();
    _isSaved = widget.post['isSaved'] == true || SavedService.isPostSaved(_postId);
  }

  String get _postId => (widget.post['id'] ?? '').toString();
  String get _shopName =>
      (widget.post['shopName'] ?? 'share_sheet.default_shop'.tr()).toString();
  String get _title =>
      (widget.post['title'] ?? widget.post['caption'] ?? 'share_sheet.default_title'.tr())
          .toString()
          .trim();
  String get _shareUrl => buildNgamPostShareUrl(widget.post);
  String get _displayShortUrl => _shareUrl.replaceFirst('https://', '');
  String get _shareText =>
      'share_sheet.share_message'.tr(args: [_shopName, _title.isNotEmpty ? _title : _shopName, _shareUrl]);

  Future<bool> _openExternalUrl(String urlString) async {
    final uri = Uri.parse(urlString);
    try {
      final launched = await launchUrl(
        uri,
        mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
      return launched;
    } catch (_) {
      return false;
    }
  }

  Future<void> _launchChannel(String urlString) async {
    HapticFeedback.lightImpact();
    widget.onShared?.call();
    final ok = await _openExternalUrl(urlString);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: _shareUrl));
      if (mounted) {
        showGlassToast(
          context,
          'share_sheet.fallback_copied'.tr(),
          icon: HugeIcons.strokeRoundedCopy01,
        );
      }
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  void _shareToWhatsApp() {
    final encoded = Uri.encodeComponent(_shareText);
    _launchChannel('https://wa.me/?text=$encoded');
  }

  void _shareToTelegram() {
    final encodedText = Uri.encodeComponent('$_shopName — $_title');
    final encodedUrl = Uri.encodeComponent(_shareUrl);
    _launchChannel('https://t.me/share/url?url=$encodedUrl&text=$encodedText');
  }

  void _shareToThreads() {
    final encodedText = Uri.encodeComponent(_shareText);
    _launchChannel('https://www.threads.net/intent/post?text=$encodedText');
  }

  void _shareToX() {
    final tweet = Uri.encodeComponent('$_title · $_shopName');
    final encodedUrl = Uri.encodeComponent(_shareUrl);
    _launchChannel('https://twitter.com/intent/tweet?text=$tweet&url=$encodedUrl');
  }

  void _shareToFacebook() {
    final encodedUrl = Uri.encodeComponent(_shareUrl);
    _launchChannel('https://www.facebook.com/sharer/sharer.php?u=$encodedUrl');
  }

  Future<void> _shareToInstagram() async {
    HapticFeedback.lightImpact();
    widget.onShared?.call();
    await Clipboard.setData(ClipboardData(text: _shareUrl));
    if (mounted) {
      showGlassToast(
        context,
        'share_sheet.instagram_copied'.tr(),
        icon: HugeIcons.strokeRoundedInstagram,
      );
      Navigator.pop(context);
    }
    await _openExternalUrl('https://www.instagram.com/');
  }

  void _shareToSms() {
    final encoded = Uri.encodeComponent(_shareText);
    _launchChannel('sms:?body=$encoded');
  }

  Future<void> _shareSystemNative() async {
    HapticFeedback.lightImpact();
    widget.onShared?.call();
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: _shareText,
          subject: '$_title | Ngam',
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: _shareUrl));
      if (mounted) {
        showGlassToast(
          context,
          'share_sheet.link_copied'.tr(),
          icon: HugeIcons.strokeRoundedCopy01,
        );
      }
    }
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _shareUrl));
    HapticFeedback.lightImpact();
    widget.onShared?.call();
    if (!mounted) return;
    setState(() => _copied = true);
    showGlassToast(
      context,
      'share_sheet.link_copied'.tr(),
      icon: HugeIcons.strokeRoundedCopy01,
    );
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _toggleSave() async {
    HapticFeedback.lightImpact();
    final willSave = !_isSaved;
    setState(() => _isSaved = willSave);
    widget.post['isSaved'] = willSave;

    if (SavedService.isPostSaved(_postId) != willSave) {
      await SavedService.toggleSavePost(widget.post);
    }

    int? serverCount;
    if (_postId.length > 20) {
      try {
        final res = await Supabase.instance.client.rpc('toggle_feed_post_save', params: {
          'p_post_id': _postId,
          'p_save': willSave,
        });
        if (res is Map && res['saves_count'] is num) {
          serverCount = (res['saves_count'] as num).toInt();
        }
      } catch (_) {}
    }

    widget.onSaveToggled?.call(willSave, serverCount);

    if (mounted) {
      showGlassToast(
        context,
        willSave ? 'share_sheet.saved_toast'.tr() : 'share_sheet.unsaved_toast'.tr(),
        icon: HugeIcons.strokeRoundedBookmark02,
      );
    }
  }

  void _showQrDialog() {
    final parentCtx = context;
    Navigator.pop(context);
    final isDark = Theme.of(parentCtx).brightness == Brightness.dark;
    showDialog(
      context: parentCtx,
      barrierColor: Colors.black.withValues(alpha: 0.70),
      builder: (dlgCtx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF161F30).withValues(alpha: 0.94),
                          const Color(0xFF0D131F).withValues(alpha: 0.96),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.96),
                          const Color(0xFFF1F5F9).withValues(alpha: 0.94),
                        ],
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.8),
                  width: 1.2,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'share_sheet.qr_title'.tr(),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(dlgCtx),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white10
                                : Colors.black.withValues(alpha: 0.05),
                            shape: BoxShape.circle,
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedCancel01,
                            color: isDark ? Colors.white70 : Colors.black87,
                            size: 18,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: QrImageView(
                      data: _shareUrl,
                      version: QrVersions.auto,
                      size: 200.0,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _displayShortUrl,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF2563EB),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _shopName,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: _shareUrl));
                        widget.onShared?.call();
                        if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                        if (parentCtx.mounted) {
                          showGlassToast(
                            parentCtx,
                            'share_sheet.link_copied'.tr(),
                            icon: HugeIcons.strokeRoundedCopy01,
                          );
                        }
                      },
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedCopy01,
                        color: Colors.white,
                        size: 18,
                      ),
                      label: Text(
                        'share_sheet.copy_link'.tr(),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        elevation: 0,
                      ),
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

  void _showReportSheet() {
    final parentCtx = context;
    Navigator.pop(context);
    final isDark = Theme.of(parentCtx).brightness == Brightness.dark;
    final reasons = [
      'share_sheet.report_spam'.tr(),
      'share_sheet.report_inappropriate'.tr(),
      'share_sheet.report_misleading'.tr(),
      'share_sheet.report_copyright'.tr(),
    ];

    showModalBottomSheet(
      context: parentCtx,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (sheetCtx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 30),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? const [Color(0xEB131B2B), Color(0xF50B0F17)]
                    : [
                        Colors.white.withValues(alpha: 0.94),
                        const Color(0xFFF1F5F9).withValues(alpha: 0.96),
                      ],
              ),
              border: Border(
                top: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 1.2,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black26,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const HugeIcon(
                        icon: HugeIcons.strokeRoundedFlag01,
                        color: Color(0xFFEF4444),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'share_sheet.report_title'.tr(),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'share_sheet.report_subtitle'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 16),
                ...reasons.map(
                  (reason) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : Colors.black.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04),
                      ),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                      dense: true,
                      leading: const HugeIcon(
                        icon: HugeIcons.strokeRoundedAlert02,
                        size: 18,
                        color: Color(0xFFEF4444),
                      ),
                      title: Text(
                        reason,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      trailing: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowRight01,
                        size: 16,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                      onTap: () async {
                        Navigator.pop(sheetCtx);
                        if (_postId.length > 20) {
                          final bizId = (widget.post['business_id'] ?? widget.post['businessId'] ?? '').toString().trim();
                          final caption = (widget.post['caption'] ?? widget.post['title'] ?? '').toString().trim();
                          final media = (widget.post['thumbnail'] ?? widget.post['image'] ?? '').toString().trim();
                          try {
                            await Supabase.instance.client.from('feed_post_reports').insert({
                              'post_id': _postId,
                              if (bizId.length > 20) 'business_id': bizId,
                              'reporter_id': Supabase.instance.client.auth.currentUser?.id,
                              'report_type': 'report',
                              'reason': reason,
                              if (caption.isNotEmpty) 'post_caption': caption.length > 300 ? caption.substring(0, 300) : caption,
                              if (media.isNotEmpty) 'post_media_url': media,
                              'status': 'pending',
                            });
                          } catch (_) {}
                        }
                        if (parentCtx.mounted) {
                          showGlassToast(
                            parentCtx,
                            'share_sheet.report_submitted'.tr(),
                            icon: HugeIcons.strokeRoundedTick01,
                          );
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleNotInterested() {
    if (_postId.length > 20) {
      final bizId = (widget.post['business_id'] ?? widget.post['businessId'] ?? '').toString().trim();
      final caption = (widget.post['caption'] ?? widget.post['title'] ?? '').toString().trim();
      final media = (widget.post['thumbnail'] ?? widget.post['image'] ?? '').toString().trim();
      Supabase.instance.client.from('feed_post_reports').insert({
        'post_id': _postId,
        if (bizId.length > 20) 'business_id': bizId,
        'reporter_id': Supabase.instance.client.auth.currentUser?.id,
        'report_type': 'dislike',
        'reason': 'Not Interested / Dislike',
        if (caption.isNotEmpty) 'post_caption': caption.length > 300 ? caption.substring(0, 300) : caption,
        if (media.isNotEmpty) 'post_media_url': media,
        'status': 'pending',
      }).then((_) {}).catchError((_) {});
    }
    Navigator.pop(context);
    widget.onPostHidden?.call();
    showGlassToast(
      context,
      'share_sheet.not_interested_toast'.tr(),
      icon: HugeIcons.strokeRoundedThumbsDown,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final String mediaUrl = (widget.post['image'] ?? '').toString();
    final String coverUrl =
        (widget.post['thumbnail'] ?? widget.post['cover'] ?? '').toString();
    final String previewImg = coverUrl.isNotEmpty
        ? coverUrl
        : (mediaUrl.toLowerCase().contains('.mp4') ? '' : mediaUrl);
    final bool isVideo =
        (widget.post['mediaType'] == 'video') || mediaUrl.toLowerCase().endsWith('.mp4');

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: Container(
          padding: const EdgeInsets.only(top: 12, bottom: 26),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? const [Color(0xD80D1424), Color(0xF0080C14)]
                  : [
                      Colors.white.withValues(alpha: 0.90),
                      const Color(0xFFF1F5F9).withValues(alpha: 0.94),
                    ],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
            border: Border(
              top: BorderSide(
                color: isDark ? Colors.white.withValues(alpha: 0.22) : Colors.white,
                width: 1.4,
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.28)
                          : Colors.black.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'share_sheet.title'.tr(),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white10
                                : Colors.black.withValues(alpha: 0.06),
                            shape: BoxShape.circle,
                          ),
                          child: HugeIcon(
                            icon: HugeIcons.strokeRoundedCancel01,
                            size: 16,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // Mini Glass Preview Card with Short Link Pill
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: GestureDetector(
                    onTap: _copyLink,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.05)
                            : Colors.black.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : Colors.black.withValues(alpha: 0.06),
                        ),
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 48,
                              height: 48,
                              color: isDark ? Colors.white12 : Colors.black12,
                              child: previewImg.isNotEmpty
                                  ? NgamNetworkImage(
                                      imageUrl: previewImg,
                                      cacheWidth: 160,
                                      fit: BoxFit.cover,
                                    )
                                  : Center(
                                      child: HugeIcon(
                                        icon: isVideo
                                            ? HugeIcons.strokeRoundedVideo01
                                            : HugeIcons.strokeRoundedImage01,
                                        color: isDark ? Colors.white38 : Colors.black38,
                                        size: 22,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _title.isNotEmpty ? _title : _shopName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _displayShortUrl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0xFF2563EB),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: _copied
                                  ? const Color(0xFF10B981).withValues(alpha: 0.18)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _copied ? 'share_sheet.copied'.tr() : 'share_sheet.copy_short'.tr(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _copied
                                    ? const Color(0xFF10B981)
                                    : (isDark ? Colors.white : const Color(0xFF0F172A)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // ROW 1: Social Apps
                SizedBox(
                  height: 94,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    children: [
                      _buildSocialAppItem(
                        title: 'WhatsApp',
                        gradientColors: const [Color(0xFF25D366), Color(0xFF128C7E)],
                        hugeIcon: HugeIcons.strokeRoundedWhatsapp,
                        onTap: _shareToWhatsApp,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'Telegram',
                        gradientColors: const [Color(0xFF2AABEE), Color(0xFF229ED9)],
                        hugeIcon: HugeIcons.strokeRoundedTelegram,
                        onTap: _shareToTelegram,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'Threads',
                        gradientColors: isDark
                            ? const [Color(0xFF262626), Color(0xFF0D0D0D)]
                            : const [Color(0xFF1E293B), Color(0xFF0F172A)],
                        hugeIcon: HugeIcons.strokeRoundedThreads,
                        onTap: _shareToThreads,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'X',
                        gradientColors: isDark
                            ? const [Color(0xFF222733), Color(0xFF0D111A)]
                            : const [Color(0xFF0F172A), Color(0xFF020617)],
                        hugeIcon: HugeIcons.strokeRoundedNewTwitter,
                        onTap: _shareToX,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'Facebook',
                        gradientColors: const [Color(0xFF1877F2), Color(0xFF0C5EC9)],
                        hugeIcon: HugeIcons.strokeRoundedFacebook02,
                        onTap: _shareToFacebook,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'Instagram',
                        gradientColors: const [
                          Color(0xFF833AB4),
                          Color(0xFFFD1D1D),
                          Color(0xFFFCB045),
                        ],
                        hugeIcon: HugeIcons.strokeRoundedInstagram,
                        onTap: _shareToInstagram,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'share_sheet.sms'.tr(),
                        gradientColors: const [Color(0xFF10B981), Color(0xFF059669)],
                        hugeIcon: HugeIcons.strokeRoundedMessage01,
                        onTap: _shareToSms,
                        isDark: isDark,
                      ),
                      _buildSocialAppItem(
                        title: 'share_sheet.more'.tr(),
                        gradientColors: const [Color(0xFF6366F1), Color(0xFF4F46E5)],
                        hugeIcon: HugeIcons.strokeRoundedShare01,
                        onTap: _shareSystemNative,
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Divider(
                    color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
                    height: 1,
                  ),
                ),

                const SizedBox(height: 8),

                // ROW 2: Action Buttons
                SizedBox(
                  height: 94,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    children: [
                      _buildActionItem(
                        title: _copied
                            ? 'share_sheet.copied'.tr()
                            : 'share_sheet.copy_link'.tr(),
                        hugeIcon: _copied
                            ? HugeIcons.strokeRoundedTick01
                            : HugeIcons.strokeRoundedCopy01,
                        iconColor: _copied
                            ? const Color(0xFF10B981)
                            : (isDark ? Colors.white : Colors.black87),
                        bgColor: _copied
                            ? const Color(0xFF10B981).withValues(alpha: 0.2)
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.05)),
                        onTap: _copyLink,
                        isDark: isDark,
                      ),
                      _buildActionItem(
                        title: _isSaved
                            ? 'share_sheet.saved'.tr()
                            : 'share_sheet.save'.tr(),
                        hugeIcon: HugeIcons.strokeRoundedBookmark02,
                        iconColor: _isSaved
                            ? const Color(0xFFFBBF24)
                            : (isDark ? Colors.white : Colors.black87),
                        bgColor: _isSaved
                            ? const Color(0xFFFBBF24).withValues(alpha: 0.2)
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.05)),
                        onTap: _toggleSave,
                        isDark: isDark,
                      ),
                      _buildActionItem(
                        title: 'share_sheet.qr_code'.tr(),
                        hugeIcon: HugeIcons.strokeRoundedQrCode,
                        iconColor: isDark ? Colors.white : Colors.black87,
                        bgColor: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        onTap: _showQrDialog,
                        isDark: isDark,
                      ),
                      _buildActionItem(
                        title: 'share_sheet.report'.tr(),
                        hugeIcon: HugeIcons.strokeRoundedAlert02,
                        iconColor: const Color(0xFFEF4444),
                        bgColor: const Color(0xFFEF4444).withValues(alpha: 0.12),
                        onTap: _showReportSheet,
                        isDark: isDark,
                      ),
                      _buildActionItem(
                        title: 'share_sheet.not_interested'.tr(),
                        hugeIcon: HugeIcons.strokeRoundedThumbsDown,
                        iconColor: isDark ? Colors.white70 : Colors.black54,
                        bgColor: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        onTap: _handleNotInterested,
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSocialAppItem({
    required String title,
    required List<Color> gradientColors,
    required dynamic hugeIcon,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 72,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: gradientColors,
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.2),
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: gradientColors.first.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Center(
                child: HugeIcon(icon: hugeIcon, color: Colors.white, size: 26),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionItem({
    required String title,
    required dynamic hugeIcon,
    required Color iconColor,
    required Color bgColor,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 72,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: bgColor,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 1,
                ),
              ),
              child: Center(
                child: HugeIcon(icon: hugeIcon, color: iconColor, size: 22),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
