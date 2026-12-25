import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/notification_data.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../explore/my_bookings_view.dart';
import '../explore/order_status_tracker_screen.dart';
import '../shared/chat_screen.dart';

// =============================================================================
// CustomerActivityScreen — Hub Aktiviti Pelanggan Gaya Super-App Ngam
// Menyatukan: 1) Pesanan & Tempahan  2) Mesej Kedai  3) Notifikasi Langsung
// Header 1:1 FloatingTopBar + GlassTitlePill + Tema Terang & Gelap Ngam
// =============================================================================

class CustomerActivityScreen extends StatefulWidget {
  final int initialTab; // 0 = Pesanan, 1 = Mesej, 2 = Notifikasi

  const CustomerActivityScreen({
    super.key,
    this.initialTab = 0,
  });

  @override
  State<CustomerActivityScreen> createState() => _CustomerActivityScreenState();
}

class _CustomerActivityScreenState extends State<CustomerActivityScreen> {
  late int _activeTab;
  late final Set<int> _activatedTabs;

  int _activeOrdersCount = 0;
  int _unreadMessagesCount = 0;
  String _notifFilter = 'all'; // 'all', 'order', 'booking', 'promo'

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 2);
    // Aktifkan tab Pesanan & Mesej supaya lencana kiraan sentiasa hidup
    _activatedTabs = {_activeTab, 0, 1};
  }

  void _selectTab(int idx) {
    if (idx < 0 || idx > 2 || idx == _activeTab) return;
    HapticFeedback.selectionClick();
    setState(() {
      _activeTab = idx;
      _activatedTabs.add(idx);
    });
  }

  String _currentSubtitle() {
    switch (_activeTab) {
      case 0:
        return 'activity.subtitle_orders'.tr();
      case 1:
        return 'activity.subtitle_messages'.tr();
      case 2:
        return 'activity.subtitle_notifications'.tr();
      default:
        return 'activity.subtitle_orders'.tr();
    }
  }

  List<GlassNavPillItem>? _buildTopActions(bool isDark) {
    if (_activeTab == 2) {
      return [
        GlassNavPillItem(
          icon: HugeIcons.strokeRoundedCheckmarkBadge01,
          tooltip: 'notifications.mark_all_read'.tr(),
          iconColor: const Color(0xFF38BDF8),
          onTap: () {
            HapticFeedback.lightImpact();
            NotificationData.markAllAsRead();
            showGlassToast(
              context,
              'activity.notif_marked_all_read'.tr(),
              icon: HugeIcons.strokeRoundedCheckmarkBadge01,
            );
          },
        ),
        GlassNavPillItem(
          icon: HugeIcons.strokeRoundedDelete02,
          tooltip: 'notifications.clear_all'.tr(),
          iconColor: isDark ? Colors.white70 : const Color(0xFF475569),
          onTap: () {
            HapticFeedback.lightImpact();
            NotificationData.clearAll();
            showGlassToast(
              context,
              'activity.notif_cleared_all'.tr(),
              icon: HugeIcons.strokeRoundedDelete02,
            );
          },
        ),
      ];
    }

    return [
      GlassNavPillItem(
        icon: HugeIcons.strokeRoundedNotification01,
        tooltip: 'activity.tab_notifications'.tr(),
        iconColor: isDark ? Colors.white : const Color(0xFF0F172A),
        badge: ValueListenableBuilder<int>(
          valueListenable: NotificationData.unreadCount,
          builder: (_, count, __) {
            if (count <= 0) return const SizedBox.shrink();
            return Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: const Color(0xFFFF4757),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? const Color(0xFF0C0C0C) : Colors.white,
                  width: 1.5,
                ),
              ),
            );
          },
        ),
        onTap: () => _selectTab(2),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);
    final topInset = MediaQuery.of(context).padding.top;
    final double hubClearance = topInset + 56;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Persistent Zero-Lag Tab Content (full-bleed so cards flow beneath floating glass bars)
          Positioned.fill(
            child: IndexedStack(
              index: _activeTab,
              children: [
                _activatedTabs.contains(0)
                    ? MyBookingsView(
                        isEmbedded: true,
                        topHeaderClearance: hubClearance,
                        onActiveCountChanged: (count) {
                          if (mounted && count != _activeOrdersCount) {
                            setState(() => _activeOrdersCount = count);
                          }
                        },
                      )
                    : const SizedBox.shrink(),
                _activatedTabs.contains(1)
                    ? Padding(
                        padding: EdgeInsets.only(top: hubClearance),
                        child: ChatScreen(
                          isEmbedded: true,
                          onUnreadCountChanged: (count) {
                            if (mounted && count != _unreadMessagesCount) {
                              setState(() => _unreadMessagesCount = count);
                            }
                          },
                        ),
                      )
                    : const SizedBox.shrink(),
                Padding(
                  padding: EdgeInsets.only(top: hubClearance),
                  child: _buildNotificationsTab(isDark),
                ),
              ],
            ),
          ),

          // Floating Compact Liquid Glass 3-Pillar Pill Switcher
          Positioned(
            top: topInset + 6,
            left: 0,
            right: 0,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _buildHubTabBar(isDark),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHubTabBar(bool isDark) {
    Alignment pillAlignment;
    if (_activeTab == 0) {
      pillAlignment = Alignment.centerLeft;
    } else if (_activeTab == 1) {
      pillAlignment = Alignment.center;
    } else {
      pillAlignment = Alignment.centerRight;
    }

    return GlassContainer(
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
        height: 42,
        padding: const EdgeInsets.all(3.5),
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
        child: Stack(
          children: [
            AnimatedAlign(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: pillAlignment,
              child: FractionallySizedBox(
                widthFactor: 1 / 3,
                heightFactor: 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF2196F3).withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(50.0),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF38BDF8).withValues(alpha: 0.45)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? const Color(0xFF2196F3).withValues(alpha: 0.18)
                            : Colors.black.withValues(alpha: 0.07),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                _buildHubTabItem(
                  index: 0,
                  icon: HugeIcons.strokeRoundedInvoice01,
                label: 'activity.tab_orders'.tr(),
                badgeCount: _activeOrdersCount,
                badgeColor: const Color(0xFF2196F3),
                isDark: isDark,
              ),
              _buildHubTabItem(
                index: 1,
                icon: HugeIcons.strokeRoundedMessage02,
                label: 'activity.tab_messages'.tr(),
                badgeCount: _unreadMessagesCount,
                badgeColor: const Color(0xFFFF4757),
                isDark: isDark,
              ),
              Expanded(
                child: ValueListenableBuilder<int>(
                  valueListenable: NotificationData.unreadCount,
                  builder: (_, unreadNotifs, __) {
                    return _buildHubTabItemContent(
                      index: 2,
                      icon: HugeIcons.strokeRoundedNotification01,
                      label: 'activity.tab_notifications'.tr(),
                      badgeCount: unreadNotifs,
                      badgeColor: const Color(0xFFFF4757),
                      isDark: isDark,
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildHubTabItem({
    required int index,
    required dynamic icon,
    required String label,
    required int badgeCount,
    required Color badgeColor,
    required bool isDark,
  }) {
    return Expanded(
      child: _buildHubTabItemContent(
        index: index,
        icon: icon,
        label: label,
        badgeCount: badgeCount,
        badgeColor: badgeColor,
        isDark: isDark,
      ),
    );
  }

  Widget _buildHubTabItemContent({
    required int index,
    required dynamic icon,
    required String label,
    required int badgeCount,
    required Color badgeColor,
    required bool isDark,
  }) {
    final bool isSelected = _activeTab == index;
    final Color activeColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color inactiveColor = isDark ? Colors.white54 : const Color(0xFF64748B);

    return GestureDetector(
      onTap: () => _selectTab(index),
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    color: isSelected ? activeColor : inactiveColor,
                  ),
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Embedded Live Notifications Feed (Light & Dark Adaptive)
  // ---------------------------------------------------------------------------
  Widget _buildNotificationsTab(bool isDark) {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 96),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: const Color(0xFF2196F3).withValues(alpha: isDark ? 0.14 : 0.09),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF2196F3).withValues(alpha: 0.30),
                  ),
                ),
                alignment: Alignment.center,
                child: const HugeIcon(
                  icon: HugeIcons.strokeRoundedNotification01,
                  color: Color(0xFF2196F3),
                  size: 32,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'activity.notif_login_prompt'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pushNamed('/login'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2196F3),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  'chat.login_btn'.tr(),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Category Filter Chips
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    _buildNotifFilterChip('all', 'activity.notif_filter_all'.tr(), isDark),
                    _buildNotifFilterChip('order', 'activity.notif_filter_order'.tr(), isDark),
                    _buildNotifFilterChip('booking', 'activity.notif_filter_booking'.tr(), isDark),
                    _buildNotifFilterChip('promo', 'activity.notif_filter_promo'.tr(), isDark),
                  ],
                ),
              ),
            ),

            // Live Notification Cards
            Expanded(
              child: ValueListenableBuilder<List<Map<String, dynamic>>>(
                valueListenable: NotificationData.notifications,
                builder: (context, list, _) {
                  final filtered = list.where((n) {
                    if (_notifFilter == 'all') return true;
                    return n['type']?.toString() == _notifFilter;
                  }).toList();

                  if (filtered.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(32, 0, 32, 96),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : Colors.black.withValues(alpha: 0.04),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedNotification01,
                                color: isDark ? Colors.white38 : Colors.black38,
                                size: 32,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'activity.notif_empty_title'.tr(),
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'activity.notif_empty_desc'.tr(),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 118),
                    physics: const BouncingScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, idx) =>
                        _buildNotificationCard(filtered[idx], isDark),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotifFilterChip(String key, String label, bool isDark) {
    final bool selected = _notifFilter == key;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _notifFilter = key);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF2196F3)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.045)),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? const Color(0xFF2196F3)
                : (isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.07)),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? Colors.white
                : (isDark ? Colors.white70 : const Color(0xFF475569)),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationCard(Map<String, dynamic> item, bool isDark) {
    final String id = item['id']?.toString() ?? '';
    final String type = item['type']?.toString() ?? 'system';
    final String title = item['title']?.toString() ?? '';
    final String message = item['message']?.toString() ?? '';
    final String timeLabel = (item['time']?.toString().trim().isNotEmpty == true)
        ? item['time'].toString().trim()
        : 'activity.notif_just_now'.tr();
    final bool isUnread = item['isUnread'] == true;
    final Map<String, dynamic>? data = item['data'] as Map<String, dynamic>?;

    Color catColor = const Color(0xFF2196F3);
    dynamic iconData = HugeIcons.strokeRoundedNotification01;

    switch (type) {
      case 'order':
        catColor = const Color(0xFF38BDF8);
        iconData = HugeIcons.strokeRoundedDeliveryTruck01;
        break;
      case 'booking':
        catColor = const Color(0xFF818CF8);
        iconData = HugeIcons.strokeRoundedCalendar03;
        break;
      case 'promo':
        catColor = const Color(0xFFF472B6);
        iconData = HugeIcons.strokeRoundedTicket01;
        break;
      case 'message':
        catColor = const Color(0xFF10B981);
        iconData = HugeIcons.strokeRoundedChatting01;
        break;
    }

    return Dismissible(
      key: ValueKey('activity_notif_$id'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: const Color(0xFFEF4444).withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const HugeIcon(
          icon: HugeIcons.strokeRoundedDelete02,
          color: Color(0xFFEF4444),
          size: 20,
        ),
      ),
      onDismissed: (_) => NotificationData.removeNotification(id),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            NotificationData.markAsRead(id);
            if (type == 'order' && data?['order_id'] != null) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OrderStatusTrackerScreen(
                    orderId: data!['order_id'].toString(),
                  ),
                ),
              );
            } else if (type == 'booking') {
              _selectTab(0);
            } else if (type == 'message') {
              _selectTab(1);
            }
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isUnread
                  ? catColor.withValues(alpha: isDark ? 0.12 : 0.08)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.045)
                      : Colors.white),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isUnread
                    ? catColor.withValues(alpha: isDark ? 0.42 : 0.35)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.09)
                        : Colors.black.withValues(alpha: 0.06)),
              ),
              boxShadow: isDark
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: catColor.withValues(alpha: isDark ? 0.18 : 0.13),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: catColor.withValues(alpha: 0.38),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: HugeIcon(
                    icon: iconData,
                    color: catColor,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                                fontSize: 13.5,
                                fontWeight: isUnread ? FontWeight.w800 : FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            timeLabel,
                            style: TextStyle(
                              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (isUnread)
                            Container(
                              width: 8,
                              height: 8,
                              margin: const EdgeInsets.only(left: 6),
                              decoration: BoxDecoration(
                                color: catColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.72)
                              : const Color(0xFF475569),
                          fontSize: 12.5,
                          height: 1.38,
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
    );
  }
}
