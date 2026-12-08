import 'dart:async';
import 'package:hugeicons/hugeicons.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ngam/widgets/glass_box.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/user_model.dart';
import '../../models/chat_model.dart';
import '../../utils/app_theme.dart';
import '../ngam_network_image.dart';
import '../typing_indicator.dart';

class UserGroupConversationCard extends StatefulWidget {
  final UserModel otherUser;
  final List<ConversationModel> conversations;
  final String currentUserId;
  final bool isDark;
  final bool isOnline;
  final String? searchQuery;
  final String? matchedMessageSnippet;
  final void Function(ConversationModel, String?) onTap;
  final void Function(ConversationModel) onLongPress;

  const UserGroupConversationCard({
    super.key,
    required this.otherUser,
    required this.conversations,
    required this.currentUserId,
    required this.isDark,
    required this.isOnline,
    this.searchQuery,
    this.matchedMessageSnippet,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  State<UserGroupConversationCard> createState() => _UserGroupConversationCardState();
}

class _UserGroupConversationCardState extends State<UserGroupConversationCard> {
  bool _isTyping = false;
  final List<RealtimeChannel> _typingChannels = [];
  Timer? _typingTimer;

  bool get _isBusinessChat => widget.otherUser.id.startsWith('biz_');

  @override
  void initState() {
    super.initState();
    _setupTypingListeners();
  }

  void _setupTypingListeners() {
    for (var conversation in widget.conversations) {
      final channel = Supabase.instance.client
          .channel('public:chat:${conversation.id}')
          .onBroadcast(
            event: 'typing',
            callback: (payload) {
              final userId = payload['user_id'] as String?;
              final isTyping = payload['is_typing'] as bool? ?? false;
              final matchesOther = _isBusinessChat
                  ? (userId != null && userId != widget.currentUserId)
                  : (userId == widget.otherUser.id);

              if (matchesOther && mounted) {
                setState(() {
                  _isTyping = isTyping;
                });

                if (isTyping) {
                  _typingTimer?.cancel();
                  _typingTimer = Timer(const Duration(seconds: 3), () {
                    if (mounted) setState(() => _isTyping = false);
                  });
                }
              }
            },
          );
      channel.subscribe();
      _typingChannels.add(channel);
    }
  }

  @override
  void dispose() {
    _typingTimer?.cancel();
    for (var channel in _typingChannels) {
      channel.unsubscribe();
    }
    super.dispose();
  }

  String _sanitizePreview(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('__SYSTEM__:')) {
      return trimmed.replaceFirst('__SYSTEM__:', '').trim();
    }
    if (trimmed.startsWith('__SYSTEM__')) return '';
    if (trimmed.startsWith('__TASK_CARD__:')) return 'Task';
    if (trimmed.startsWith('__QUOTE__:')) return 'Quote';
    if (trimmed.startsWith('__COUNTER__:')) return 'Offer';
    if (trimmed == '__REQUEST_LOC__') return 'Location';
    return trimmed;
  }

  Widget _buildHighlightedPreview(String text, String query, TextStyle baseStyle) {
    final q = query.trim();
    if (q.isEmpty) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    final lowerText = text.toLowerCase();
    final lowerQuery = q.toLowerCase();
    final idx = lowerText.indexOf(lowerQuery);
    if (idx < 0) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    // Center snippet around match if the match is far into a long message
    String display = text;
    int matchStart = idx;
    if (idx > 28) {
      final sliceStart = (idx - 16).clamp(0, text.length);
      display = '...${text.substring(sliceStart)}';
      matchStart = (idx - sliceStart) + 3;
    }
    final matchEnd = (matchStart + q.length).clamp(0, display.length);

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: baseStyle,
        children: [
          if (matchStart > 0) TextSpan(text: display.substring(0, matchStart)),
          TextSpan(
            text: display.substring(matchStart, matchEnd),
            style: baseStyle.copyWith(
              color: AppTheme.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (matchEnd < display.length) TextSpan(text: display.substring(matchEnd)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ConversationModel primaryConv = widget.conversations.first;

    int unreadCount = 0;
    for (var c in widget.conversations) {
      if (c.isBusinessChat) {
        unreadCount += c.customerUnreadCount;
        continue;
      }
      if (c.lastMessageSenderId == widget.currentUserId) {
        continue;
      }

      int specificUnreads = 0;
      if (c.taskUnreadCounts != null) {
        specificUnreads = c.taskUnreadCounts!.values.fold(0, (sum, val) => sum + val);
      }

      if (specificUnreads > 0) {
        unreadCount += specificUnreads;
      } else if (!c.lastMessageIsRead && c.lastMessage != null) {
        unreadCount += 1;
      }
    }

    final avatarColor = AppTheme.primary;
    final avatarUrl = widget.otherUser.userAvatarUrl;
    final name = widget.otherUser.userName;
    final avatar = (name?.isNotEmpty ?? false) ? name![0].toUpperCase() : '?';

    final String latestMessage = widget.conversations
        .map((c) => _sanitizePreview(c.lastMessage ?? ''))
        .firstWhere((m) => m.isNotEmpty, orElse: () => '');

    final String? matchedSnippet =
        (widget.matchedMessageSnippet != null && widget.matchedMessageSnippet!.trim().isNotEmpty)
            ? _sanitizePreview(widget.matchedMessageSnippet!)
            : null;
    final bool isShowingSearchMatch =
        (widget.searchQuery?.trim().isNotEmpty ?? false) &&
        matchedSnippet != null &&
        matchedSnippet.isNotEmpty;

    final bool isSentByMe = !isShowingSearchMatch &&
        primaryConv.lastMessageSenderId == widget.currentUserId &&
        latestMessage.isNotEmpty;

    final previewStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w500,
      color: unreadCount > 0
          ? (widget.isDark ? Colors.white : Colors.black87)
          : (widget.isDark ? Colors.white60 : Colors.black54),
    );

    Widget buildFallbackAvatar() {
      return Center(
        child: Text(
          avatar,
          style: GoogleFonts.outfit(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: avatarColor,
          ),
        ),
      );
    }

    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 18.0),
      settings: LiquidGlassSettings(
        thickness: 0.1,
        blur: 15,
        refractiveIndex: 1.0,
        glassColor: Colors.transparent,
        lightAngle: 45.0,
        lightIntensity: widget.isDark ? 0.1 : 0.2,
        ambientStrength: 1.0,
        saturation: 1.0,
        chromaticAberration: 0.0,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: widget.isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: widget.isDark ? 0.12 : 0.7),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: widget.isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => widget.onTap(
              primaryConv,
              primaryConv.isBusinessChat ? null : primaryConv.gigId,
            ),
            onLongPress: () => widget.onLongPress(primaryConv),
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Stack(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: avatarColor.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: avatarColor.withValues(alpha: 0.3),
                            width: 1.5,
                          ),
                        ),
                        child: ClipOval(
                          child: (avatarUrl != null && avatarUrl.trim().isNotEmpty)
                              ? NgamNetworkImage(
                                  imageUrl: avatarUrl,
                                  width: 44,
                                  height: 44,
                                  cacheWidth: 160,
                                  fit: BoxFit.cover,
                                  placeholderBuilder: (_) => buildFallbackAvatar(),
                                  errorBuilder: (_) => buildFallbackAvatar(),
                                )
                              : buildFallbackAvatar(),
                        ),
                      ),
                      if (widget.isOnline)
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 11,
                            height: 11,
                            decoration: BoxDecoration(
                              color: const Color(0xFF4CAF50),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: widget.isDark ? const Color(0xFF1E1E1E) : Colors.white,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Text(
                                name ?? '',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: widget.isDark ? Colors.white : Colors.black87,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              primaryConv.formattedTime,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w500,
                                color: unreadCount > 0
                                    ? AppTheme.primary
                                    : (widget.isDark ? Colors.white38 : Colors.black45),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (_isTyping)
                              Expanded(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'chat.typing'.tr(),
                                      style: const TextStyle(
                                        color: AppTheme.primary,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const SizedBox(
                                      width: 16,
                                      height: 10,
                                      child: TypingIndicator(isDark: false),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Expanded(
                                child: Row(
                                  children: [
                                    if (isSentByMe) ...[
                                      HugeIcon(
                                        icon: primaryConv.lastMessageIsRead
                                            ? HugeIcons.strokeRoundedTickDouble01
                                            : HugeIcons.strokeRoundedTick01,
                                        size: 14,
                                        color: primaryConv.lastMessageIsRead
                                            ? AppTheme.primary
                                            : (widget.isDark ? Colors.white54 : Colors.black45),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: isShowingSearchMatch
                                          ? _buildHighlightedPreview(
                                              matchedSnippet,
                                              widget.searchQuery!,
                                              previewStyle,
                                            )
                                          : Text(
                                              latestMessage.isNotEmpty
                                                  ? latestMessage
                                                  : 'chat.no_messages_yet'.tr(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: previewStyle,
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            if (unreadCount > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.redAccent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  unreadCount > 99 ? '99+' : '$unreadCount',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ],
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
