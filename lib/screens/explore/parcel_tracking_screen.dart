import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_toast.dart';

/// Shopee-style full parcel tracking timeline screen using 1:1 Ngam GlassScaffold.
class ParcelTrackingScreen extends StatelessWidget {
  final String orderRef;
  final String? courierName;
  final String? trackingNumber;
  final String? trackingUrl;
  final String? shipmentStatus;
  final String? latestTrackingStatus;
  final String orderStatus;
  final String? deliveryAddress;
  final DateTime? orderCreatedAt;
  final DateTime? shipmentUpdatedAt;
  final List<Map<String, dynamic>> trackingEvents;

  const ParcelTrackingScreen({
    super.key,
    required this.orderRef,
    this.courierName,
    this.trackingNumber,
    this.trackingUrl,
    this.shipmentStatus,
    this.latestTrackingStatus,
    required this.orderStatus,
    this.deliveryAddress,
    this.orderCreatedAt,
    this.shipmentUpdatedAt,
    this.trackingEvents = const [],
  });

  int get _activeMilestoneStep {
    final s = '${shipmentStatus ?? ''} ${latestTrackingStatus ?? ''} $orderStatus'.toLowerCase();
    if (s.contains('delivered') || orderStatus == 'completed') return 2;
    if (s.contains('out_for_delivery') || s.contains('out for delivery')) return 1;
    if (s.contains('in_transit') ||
        s.contains('transit') ||
        s.contains('shipped') ||
        s.contains('picked') ||
        (trackingNumber != null && trackingNumber!.trim().isNotEmpty)) {
      return 0;
    }
    return -1; // Preparing to ship
  }

  String get _headlineText {
    final step = _activeMilestoneStep;
    if (step >= 2) return 'easyparcel.headline_delivered'.tr();
    if (step == 1) return 'easyparcel.headline_out_for_delivery'.tr();
    if (step == 0) return 'easyparcel.headline_in_transit'.tr();
    return 'easyparcel.headline_preparing'.tr();
  }

  List<_TimelineEntry> _buildTimelineEntries() {
    final entries = <_TimelineEntry>[];

    // 1. Parse live tracking events from courier if available
    for (final raw in trackingEvents) {
      final desc = (raw['status'] ?? raw['description'] ?? raw['event'] ?? raw['message'] ?? '')
          .toString()
          .trim();
      if (desc.isEmpty) continue;
      final loc = (raw['location'] ?? raw['hub'] ?? '').toString().trim();
      final tsRaw = raw['timestamp'] ?? raw['date'] ?? raw['event_time'] ?? raw['created_at'];
      final dt = tsRaw != null ? DateTime.tryParse(tsRaw.toString())?.toLocal() : null;
      entries.add(_TimelineEntry(
        title: desc,
        subtitle: loc.isNotEmpty ? loc : null,
        timestamp: dt,
      ));
    }

    // 2. If no live courier events array yet, synthesize real milestones from order & shipment state
    if (entries.isEmpty) {
      final step = _activeMilestoneStep;
      final nowOrUpdated = (shipmentUpdatedAt ?? DateTime.now()).toLocal();
      final placedAt = (orderCreatedAt ?? nowOrUpdated).toLocal();
      final courierLabel = (courierName != null && courierName!.trim().isNotEmpty)
          ? courierName!.trim()
          : 'Courier';

      if (step >= 2) {
        entries.add(_TimelineEntry(
          title: 'easyparcel.event_delivered'.tr(),
          timestamp: nowOrUpdated,
        ));
      }

      if (latestTrackingStatus != null && latestTrackingStatus!.trim().isNotEmpty) {
        entries.add(_TimelineEntry(
          title: latestTrackingStatus!.trim(),
          subtitle: trackingNumber != null && trackingNumber!.isNotEmpty
              ? '$courierLabel • $trackingNumber'
              : courierLabel,
          timestamp: nowOrUpdated,
        ));
      } else if (trackingNumber != null && trackingNumber!.trim().isNotEmpty) {
        entries.add(_TimelineEntry(
          title: 'easyparcel.event_awb_arranged'.tr(args: [courierLabel]),
          subtitle: trackingNumber,
          timestamp: nowOrUpdated,
        ));
      }

      if (orderStatus != 'pending') {
        entries.add(_TimelineEntry(
          title: 'easyparcel.event_seller_preparing'.tr(),
          timestamp: placedAt,
        ));
      }

      entries.add(_TimelineEntry(
        title: 'easyparcel.event_order_placed'.tr(),
        subtitle: '#$orderRef',
        timestamp: placedAt,
      ));
    }

    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = Theme.of(context).scaffoldBackgroundColor;
    final cardBg = isDark ? const Color(0xFF14141F) : Colors.white;
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final accent = const Color(0xFF10B981);
    final step = _activeMilestoneStep;
    final entries = _buildTimelineEntries();

    final milestoneLabels = [
      'easyparcel.step_shipped'.tr(),
      'easyparcel.step_out_for_delivery'.tr(),
      'easyparcel.step_delivered'.tr(),
    ];

    return GlassScaffold(
      backgroundColor: pageBg,
      isDark: isDark,
      title: 'easyparcel.timeline_page_title'.tr(),
      subtitle: (courierName != null && courierName!.trim().isNotEmpty)
          ? courierName!.trim()
          : '#$orderRef',
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 76, 16, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top 3-Step Delivery Milestone Card (Shopee-style)
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: step >= 0 ? accent : const Color(0xFF00B8D4),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _headlineText,
                              style: TextStyle(
                                color: step >= 0 ? accent : const Color(0xFF00B8D4),
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: List.generate(milestoneLabels.length, (i) {
                          final isDone = i < step;
                          final isCurrent = i == step;
                          final isFirst = i == 0;
                          final isLast = i == milestoneLabels.length - 1;
                          final trackInactive = isDark
                              ? Colors.white.withValues(alpha: 0.1)
                              : Colors.grey.shade300;

                          return Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  height: 24,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: isFirst
                                            ? const SizedBox.shrink()
                                            : Container(
                                                height: 2.5,
                                                color: (isDone || isCurrent)
                                                    ? accent
                                                    : trackInactive,
                                              ),
                                      ),
                                      Container(
                                        width: isCurrent ? 24 : 16,
                                        height: isCurrent ? 24 : 16,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isCurrent
                                              ? accent.withValues(alpha: 0.2)
                                              : Colors.transparent,
                                        ),
                                        child: Center(
                                          child: Container(
                                            width: isCurrent ? 18 : 13,
                                            height: isCurrent ? 18 : 13,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: (isDone || isCurrent)
                                                  ? accent
                                                  : (isDark
                                                      ? const Color(0xFF1F2230)
                                                      : Colors.white),
                                              border: (isDone || isCurrent)
                                                  ? null
                                                  : Border.all(
                                                      color: isDark
                                                          ? Colors.white24
                                                          : Colors.grey.shade400,
                                                      width: 1.5,
                                                    ),
                                            ),
                                            child: (isDone || (isCurrent && step >= 2))
                                                ? const Center(
                                                    child: HugeIcon(
                                                      icon: HugeIcons.strokeRoundedTick01,
                                                      size: 10,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : isCurrent
                                                    ? Center(
                                                        child: Container(
                                                          width: 6,
                                                          height: 6,
                                                          decoration: const BoxDecoration(
                                                            color: Colors.white,
                                                            shape: BoxShape.circle,
                                                          ),
                                                        ),
                                                      )
                                                    : null,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: isLast
                                            ? const SizedBox.shrink()
                                            : Container(
                                                height: 2.5,
                                                color: isDone ? accent : trackInactive,
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  milestoneLabels[i],
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: isCurrent
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: isCurrent
                                        ? accent
                                        : isDone
                                            ? textPrimary
                                            : textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 2. Courier & Tracking Number Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0xFF00B8D4).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: const Center(
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedDeliveryTruck01,
                                color: Color(0xFF00B8D4),
                                size: 21,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (courierName != null && courierName!.trim().isNotEmpty)
                                      ? courierName!.trim()
                                      : 'easyparcel.order_shipping_title'.tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (trackingNumber != null && trackingNumber!.trim().isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  GestureDetector(
                                    onTap: () {
                                      Clipboard.setData(ClipboardData(text: trackingNumber!));
                                      showGlassToast(context, 'easyparcel.tracking_copied'.tr());
                                    },
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            trackingNumber!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textSecondary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Icon(
                                          Icons.copy_rounded,
                                          size: 14,
                                          color: const Color(0xFF00B8D4),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (deliveryAddress != null && deliveryAddress!.trim().isNotEmpty) ...[
                        Divider(height: 22, thickness: 0.8, color: cardBorder),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              size: 16,
                              color: textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'easyparcel.delivery_address_label'.tr(),
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    deliveryAddress!.trim(),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 12.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (trackingUrl != null && trackingUrl!.trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF00B8D4),
                              side: BorderSide(
                                color: const Color(0xFF00B8D4).withValues(alpha: 0.4),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () async {
                              final uri = Uri.tryParse(trackingUrl!.trim());
                              if (uri != null) {
                                await launchUrl(uri, mode: LaunchMode.externalApplication);
                              }
                            },
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: Text(
                              'easyparcel.track_parcel_btn'.tr(),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 3. Full Shopee-Style Vertical Tracking Timeline
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Column(
                    children: List.generate(entries.length, (i) {
                      final entry = entries[i];
                      final isLatest = i == 0;
                      final isLast = i == entries.length - 1;
                      final dateStr = entry.timestamp != null
                          ? DateFormat('dd MMM').format(entry.timestamp!)
                          : '';
                      final timeStr = entry.timestamp != null
                          ? DateFormat('HH:mm').format(entry.timestamp!)
                          : '';

                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Left date & time
                            SizedBox(
                              width: 54,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (dateStr.isNotEmpty)
                                      Text(
                                        dateStr,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: isLatest ? FontWeight.w700 : FontWeight.w500,
                                          color: isLatest ? textPrimary : textSecondary,
                                        ),
                                      ),
                                    if (timeStr.isNotEmpty)
                                      Text(
                                        timeStr,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            // Center vertical rail & node
                            SizedBox(
                              width: 18,
                              child: Column(
                                children: [
                                  Container(
                                    width: isLatest ? 14 : 9,
                                    height: isLatest ? 14 : 9,
                                    margin: EdgeInsets.only(top: isLatest ? 2 : 4),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isLatest
                                          ? accent
                                          : (isDark
                                              ? Colors.white24
                                              : Colors.grey.shade400),
                                      boxShadow: isLatest
                                          ? [
                                              BoxShadow(
                                                color: accent.withValues(alpha: 0.35),
                                                blurRadius: 8,
                                                spreadRadius: 1,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                  if (!isLast)
                                    Expanded(
                                      child: Container(
                                        width: 1.5,
                                        margin: const EdgeInsets.symmetric(vertical: 4),
                                        color: isDark
                                            ? Colors.white.withValues(alpha: 0.1)
                                            : Colors.grey.shade300,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            // Right status text
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(bottom: isLast ? 0 : 20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        height: 1.35,
                                        fontWeight: isLatest ? FontWeight.w700 : FontWeight.w500,
                                        color: isLatest ? accent : textPrimary.withValues(alpha: 0.78),
                                      ),
                                    ),
                                    if (entry.subtitle != null && entry.subtitle!.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        entry.subtitle!,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: textSecondary,
                                          height: 1.3,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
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

class _TimelineEntry {
  final String title;
  final String? subtitle;
  final DateTime? timestamp;

  const _TimelineEntry({
    required this.title,
    this.subtitle,
    this.timestamp,
  });
}
