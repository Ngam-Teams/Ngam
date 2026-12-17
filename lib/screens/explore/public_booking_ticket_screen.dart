import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../utils/glass_toast.dart';
import '../../widgets/ngam_network_image.dart';
import 'booking_ticket_screen.dart';

/// Public, privacy-safe booking pass accessible via `https://ngam.dev/t/<token>`
/// without requiring login. Sensitive secrets (check-in PIN, Wi-Fi, chat) remain
/// gated behind sign-in as the booking owner.
class PublicBookingTicketScreen extends StatefulWidget {
  final String token;

  const PublicBookingTicketScreen({
    super.key,
    required this.token,
  });

  @override
  State<PublicBookingTicketScreen> createState() => _PublicBookingTicketScreenState();
}

class _PublicBookingTicketScreenState extends State<PublicBookingTicketScreen> {
  bool _isLoading = true;
  String? _errorKey;
  Map<String, dynamic>? _ticket;

  @override
  void initState() {
    super.initState();
    _loadTicket();
  }

  Future<void> _loadTicket() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorKey = null;
      });
    }
    try {
      final token = widget.token.trim();
      if (token.length < 12) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorKey = 'public_ticket.not_found_desc';
          });
        }
        return;
      }

      final res = await Supabase.instance.client.rpc(
        'get_booking_ticket_by_token',
        params: {'p_token': token},
      );

      if (!mounted) return;
      if (res == null || res is! Map) {
        setState(() {
          _isLoading = false;
          _ticket = null;
          _errorKey = 'public_ticket.not_found_desc';
        });
        return;
      }

      setState(() {
        _ticket = Map<String, dynamic>.from(res);
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _ticket = null;
        _errorKey = 'public_ticket.load_error';
      });
    }
  }

  (Color, String) _statusStyle(String status) {
    switch (status.toLowerCase().trim()) {
      case 'confirmed':
        return (const Color(0xFF10B981), 'public_ticket.status_confirmed'.tr());
      case 'in_progress':
      case 'checked_in':
        return (const Color(0xFF3B82F6), 'public_ticket.status_in_progress'.tr());
      case 'completed':
        return (const Color(0xFF8B5CF6), 'public_ticket.status_completed'.tr());
      case 'cancelled':
      case 'rejected':
        return (const Color(0xFFEF4444), 'public_ticket.status_cancelled'.tr());
      default:
        return (const Color(0xFFF59E0B), 'public_ticket.status_pending'.tr());
    }
  }

  Future<void> _openMaps({required bool waze}) async {
    final t = _ticket;
    if (t == null) return;
    final lat = (t['business_latitude'] as num?)?.toDouble();
    final lng = (t['business_longitude'] as num?)?.toDouble();
    final address = (t['business_address'] ?? '').toString().trim();
    final bizName = (t['business_name'] ?? '').toString().trim();

    Uri uri;
    if (lat != null && lng != null && (lat != 0 || lng != 0)) {
      uri = waze
          ? Uri.parse('https://waze.com/ul?ll=$lat,$lng&navigate=yes')
          : Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
    } else {
      final q = Uri.encodeComponent(address.isNotEmpty ? address : bizName);
      uri = waze
          ? Uri.parse('https://waze.com/ul?q=$q&navigate=yes')
          : Uri.parse('https://www.google.com/maps/search/?api=1&query=$q');
    }

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openWhatsAppHost() async {
    final t = _ticket;
    if (t == null) return;
    final rawPhone = (t['business_phone'] ?? '').toString();
    String clean = rawPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (clean.startsWith('0')) {
      clean = '6$clean';
    } else if (!clean.startsWith('60') && clean.length >= 9) {
      clean = '60$clean';
    }
    if (clean.length < 8) return;

    final ref = (t['short_ref'] ?? '').toString();
    final msg = 'public_ticket.whatsapp_prefill'.tr(args: [ref]);
    final uri = Uri.parse('https://wa.me/$clean?text=${Uri.encodeComponent(msg)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _openFullOwnerTicket() {
    final t = _ticket;
    if (t == null) return;
    final priceNum = (t['total_price'] as num?)?.toDouble() ?? 0.0;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BookingTicketScreen(
          shopId: (t['business_id'] ?? '').toString(),
          shopName: (t['business_name'] ?? '').toString(),
          category: (t['business_industry'] ?? 'services').toString(),
          shopImage: (t['business_logo_url'] ?? '').toString(),
          providerName: (t['room_name'] ?? t['service_name'] ?? '').toString(),
          date: (t['check_in_date'] ?? t['booking_date'] ?? '').toString(),
          time: (t['booking_time'] ?? '').toString(),
          totalPrice: 'RM ${priceNum.toStringAsFixed(2)}',
          bookingId: (t['short_ref'] ?? '').toString(),
          status: (t['status'] ?? 'confirmed').toString(),
          isCancelled: (t['status'] ?? '').toString().toLowerCase() == 'cancelled',
          bookingDbId: (t['booking_id'] ?? '').toString(),
          paymentStatus: t['payment_status']?.toString(),
        ),
      ),
    );
  }

  Future<void> _goSignIn() async {
    await Navigator.of(context).pushNamed('/login');
    if (mounted) {
      _loadTicket();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0A0A0D) : const Color(0xFFF6F7F9);
    final cardBg = isDark ? const Color(0xFF141418) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final textPrimary = isDark ? Colors.white : const Color(0xFF111827);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF6B7280);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          'public_ticket.title'.tr(),
          style: TextStyle(
            color: textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        leading: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedHome01,
            color: textPrimary,
            size: 22,
          ),
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              Navigator.of(context).pushReplacementNamed('/');
            }
          },
        ),
        actions: [
          IconButton(
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedRefresh,
              color: textPrimary,
              size: 20,
            ),
            onPressed: _loadTicket,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _ticket == null
                    ? _buildErrorState(textPrimary, textSecondary, cardBg, borderColor)
                    : _buildTicketBody(
                        isDark: isDark,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(
    Color textPrimary,
    Color textSecondary,
    Color cardBg,
    Color borderColor,
  ) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedTicket02,
              size: 48,
              color: textSecondary,
            ),
            const SizedBox(height: 16),
            Text(
              'public_ticket.not_found_title'.tr(),
              style: TextStyle(
                color: textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              (_errorKey ?? 'public_ticket.not_found_desc').tr(),
              style: TextStyle(color: textSecondary, fontSize: 14, height: 1.45),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).pushReplacementNamed('/'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text('public_ticket.explore_ngam'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTicketBody({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final t = _ticket!;
    final bizName = (t['business_name'] ?? 'Ngam').toString();
    final logoUrl = (t['business_logo_url'] ?? '').toString().trim();
    final shortRef = (t['short_ref'] ?? '').toString();
    final status = (t['status'] ?? 'pending').toString();
    final (statusColor, statusLabel) = _statusStyle(status);

    final roomName = (t['room_name'] ?? '').toString().trim();
    final serviceName = (t['service_name'] ?? '').toString().trim();
    final unitDisplay = roomName.isNotEmpty ? roomName : serviceName;

    final checkIn = (t['check_in_date'] ?? '').toString().trim();
    final checkOut = (t['check_out_date'] ?? '').toString().trim();
    final nights = t['nights_count'] as int?;
    final bookingDate = (t['booking_date'] ?? '').toString().trim();
    final bookingTime = (t['booking_time'] ?? '').toString().trim();

    final pax = (t['pax'] as num?)?.toInt() ?? 1;
    final priceNum = (t['total_price'] as num?)?.toDouble() ?? 0.0;
    final guestFirst = (t['guest_first_name'] ?? '').toString().trim();
    final address = (t['business_address'] ?? '').toString().trim();
    final hasPhone = (t['business_phone'] ?? '').toString().trim().isNotEmpty;
    final isOwner = t['is_owner'] == true;
    final isSignedIn = Supabase.instance.client.auth.currentUser != null;

    final dateDisplay = (checkIn.isNotEmpty && checkOut.isNotEmpty)
        ? '$checkIn → $checkOut${nights != null ? ' ($nights ${'public_ticket.nights'.tr()})' : ''}'
        : (bookingTime.isNotEmpty ? '$bookingDate, $bookingTime' : bookingDate);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Main Ticket Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: Business logo + name + status badge
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: logoUrl.isNotEmpty
                          ? NgamNetworkImage(
                              imageUrl: logoUrl,
                              width: 48,
                              height: 48,
                              cacheWidth: 200,
                              fit: BoxFit.cover,
                            )
                          : Container(
                              width: 48,
                              height: 48,
                              color: statusColor.withValues(alpha: 0.14),
                              child: Center(
                                child: HugeIcon(
                                  icon: HugeIcons.strokeRoundedStore01,
                                  color: statusColor,
                                  size: 24,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bizName,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              statusLabel,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),
                Divider(height: 1, color: borderColor),
                const SizedBox(height: 16),

                // Reference + QR
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'public_ticket.reference'.tr(),
                            style: TextStyle(color: textSecondary, fontSize: 12),
                          ),
                          const SizedBox(height: 4),
                          InkWell(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: shortRef));
                              showGlassToast(
                                context,
                                'public_ticket.ref_copied'.tr(),
                                type: GlassToastType.success,
                              );
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '#$shortRef',
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedCopy01,
                                  size: 16,
                                  color: textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: QrImageView(
                        data: 'NGAM:$shortRef',
                        version: QrVersions.auto,
                        size: 72,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),
                Divider(height: 1, color: borderColor),
                const SizedBox(height: 16),

                // Details rows
                _infoRow(
                  icon: HugeIcons.strokeRoundedBedDouble,
                  label: 'public_ticket.unit_service'.tr(),
                  value: unitDisplay,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
                const SizedBox(height: 12),
                _infoRow(
                  icon: HugeIcons.strokeRoundedCalendar03,
                  label: 'public_ticket.date_time'.tr(),
                  value: dateDisplay,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
                if (guestFirst.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _infoRow(
                    icon: HugeIcons.strokeRoundedUser,
                    label: 'public_ticket.guest'.tr(),
                    value: '$guestFirst • $pax ${'public_ticket.pax'.tr()}',
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ],
                const SizedBox(height: 12),
                _infoRow(
                  icon: HugeIcons.strokeRoundedMoneyBag02,
                  label: 'public_ticket.total'.tr(),
                  value: 'RM ${priceNum.toStringAsFixed(2)}',
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  isBold: true,
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Location & Host Contact Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'public_ticket.location_title'.tr(),
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (address.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    address,
                    style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openMaps(waze: false),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedMapsLocation01,
                          size: 16,
                          color: textPrimary,
                        ),
                        label: Text(
                          'public_ticket.google_maps'.tr(),
                          style: TextStyle(color: textPrimary, fontSize: 13),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openMaps(waze: true),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedNavigation03,
                          size: 16,
                          color: textPrimary,
                        ),
                        label: Text(
                          'public_ticket.waze'.tr(),
                          style: TextStyle(color: textPrimary, fontSize: 13),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (hasPhone) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _openWhatsAppHost,
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedWhatsapp,
                        size: 18,
                        color: Color(0xFF25D366),
                      ),
                      label: Text(
                        'public_ticket.whatsapp_host'.tr(),
                        style: const TextStyle(
                          color: Color(0xFF25D366),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF25D366)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Owner / Sign-in CTA Card
          if (isOwner)
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _openFullOwnerTicket,
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedKey01,
                  size: 18,
                  color: Colors.white,
                ),
                label: Text(
                  'public_ticket.open_full_ticket'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const HugeIcon(
                        icon: HugeIcons.strokeRoundedShieldKey,
                        size: 18,
                        color: Color(0xFF10B981),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'public_ticket.privacy_title'.tr(),
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'public_ticket.privacy_desc'.tr(),
                    style: TextStyle(color: textSecondary, fontSize: 12, height: 1.45),
                  ),
                  if (!isSignedIn) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _goSignIn,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? Colors.white : const Color(0xFF111827),
                          foregroundColor: isDark ? Colors.black : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'public_ticket.sign_in_cta'.tr(),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _infoRow({
    required List<List<dynamic>> icon,
    required String label,
    required String value,
    required Color textPrimary,
    required Color textSecondary,
    bool isBold = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: HugeIcon(icon: icon, size: 17, color: textSecondary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: textSecondary, fontSize: 11.5)),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: textPrimary,
                  fontSize: isBold ? 15 : 14,
                  fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
