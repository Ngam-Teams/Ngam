import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:easy_localization/easy_localization.dart';
import '../explore/booking_ticket_screen.dart';
import '../explore/business_store_view.dart';
import '../explore/order_status_tracker_screen.dart';
import '../../services/chip_payment_service.dart';
import '../../services/store_cart_service.dart';
import '../../utils/glass_toast.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/ngam_ref.dart';
import '../../utils/payment_method_formatter.dart';
import 'ereceipt_screen.dart';

class PaymentResultScreen extends StatefulWidget {
  final String status; // 'success', 'failed', 'cancel'
  final String? orderId;

  const PaymentResultScreen({
    super.key,
    required this.status,
    this.orderId,
  });

  @override
  State<PaymentResultScreen> createState() => _PaymentResultScreenState();
}

class _PaymentResultScreenState extends State<PaymentResultScreen> {
  Map<String, dynamic>? _orderData;
  Map<String, dynamic>? _businessData;
  List<Map<String, dynamic>> _orderItems = [];
  String? _fulfillmentLabel;
  bool _verifiedPaidOverride = false;
  bool _isBookingRecord = false;
  bool _isVerifying = false;
  bool _showUnverifiedNotice = false;

  bool _isRowPaid(Map<String, dynamic>? row, bool isBooking) {
    if (row == null) return false;
    if (isBooking) {
      final meta = row['booking_metadata'];
      if (meta is Map && meta['payment_status']?.toString().toLowerCase() == 'paid') {
        return true;
      }
      return false;
    }
    return row['payment_status']?.toString().toLowerCase() == 'paid';
  }

  bool get isSuccess => _verifiedPaidOverride || _isRowPaid(_orderData, _isBookingRecord);
  bool get isOrderCancelled =>
      !isSuccess &&
      (_orderData?['status']?.toString().toLowerCase() == 'cancelled');
  bool get isAwaitingPayment => !isSuccess && !isOrderCancelled;

  @override
  void initState() {
    super.initState();
    if (widget.orderId != null && widget.orderId!.trim().isNotEmpty) {
      _isVerifying = true;
      _fetchOrderDetails();
    } else if (widget.status.toLowerCase() == 'success' ||
        widget.status.toLowerCase() == 'paid') {
      _showUnverifiedNotice = true;
    }
  }

  Future<Map<String, dynamic>?> _reloadTargetRow(
    SupabaseClient db,
    String targetId,
    bool isBooking,
  ) async {
    try {
      if (isBooking) {
        final fresh = await db
            .from('bookings')
            .select('*, businesses(*)')
            .eq('id', targetId)
            .maybeSingle();
        if (fresh != null) {
          return {
            ...fresh,
            'total': fresh['total_price'],
          };
        }
      } else {
        final fresh = await db
            .from('orders')
            .select('*, businesses(*)')
            .eq('id', targetId)
            .maybeSingle();
        if (fresh != null) {
          return Map<String, dynamic>.from(fresh);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _fetchOrderDetails() async {
    final rawId = widget.orderId!.trim();
    if (rawId.isEmpty) {
      if (mounted) setState(() => _isVerifying = false);
      return;
    }

    final db = Supabase.instance.client;
    Map<String, dynamic>? orderRow;
    Map<String, dynamic>? bizRow;
    List<Map<String, dynamic>> items = [];
    bool isBookingRecord = false;
    bool serverVerifiedPaid = false;
    final bool returnedSuccess = widget.status.toLowerCase() == 'success' ||
        widget.status.toLowerCase() == 'paid';

    // 1. Fetch order row (joined with valid businesses columns; fallback to plain select)
    try {
      orderRow = await db
          .from('orders')
          .select('*, businesses(*)')
          .eq('id', rawId)
          .maybeSingle();
    } catch (_) {
      try {
        orderRow = await db
            .from('orders')
            .select('*, businesses(id, business_name, business_phone, address_line)')
            .eq('id', rawId)
            .maybeSingle();
      } catch (_) {
        try {
          orderRow = await db
              .from('orders')
              .select('*')
              .eq('id', rawId)
              .maybeSingle();
        } catch (_) {}
      }
    }

    // 2. Fallback to bookings table if not found in orders (e.g. NB... / RZRV-... booking checkout redirect)
    if (orderRow == null) {
      try {
        Map<String, dynamic>? bRes;
        try {
          bRes = await db
              .from('bookings')
              .select('*, businesses(*)')
              .eq('id', rawId)
              .maybeSingle();
        } catch (_) {}
        bRes ??= await db
            .from('bookings')
            .select('*, businesses(*)')
            .or('booking_metadata->>short_ref.eq.$rawId,booking_metadata->>booking_id.eq.$rawId')
            .maybeSingle();
        if (bRes != null) {
          isBookingRecord = true;
          orderRow = {
            ...bRes,
            'total': bRes['total_price'],
          };
        }
      } catch (_) {}
    }

    if (orderRow != null) {
      if (orderRow['businesses'] is Map) {
        bizRow = Map<String, dynamic>.from(orderRow['businesses'] as Map);
      } else if (orderRow['business_id'] != null) {
        try {
          final fetchedBiz = await db
              .from('businesses')
              .select('*')
              .eq('id', orderRow['business_id'].toString())
              .maybeSingle();
          if (fetchedBiz != null) {
            bizRow = Map<String, dynamic>.from(fetchedBiz);
          }
        } catch (_) {}
      }

      // 3. Fetch order_items independently so item list is always preserved
      if (!isBookingRecord) {
        try {
          final itemsRes = await db
              .from('order_items')
              .select()
              .eq('order_id', orderRow['id'].toString());
          if ((itemsRes as List).isNotEmpty) {
            items = itemsRes.map<Map<String, dynamic>>((row) {
              return Map<String, dynamic>.from(row as Map);
            }).toList();
          }
        } catch (_) {}
      }

      // 4. Strictly verify payment status via CHIP Edge Function & authoritative DB row
      //    NEVER trust widget.status == 'success' alone and NEVER promote unpaid rows client-side!
      final String targetRowId = orderRow['id']?.toString() ?? '';
      final String chipPurchaseId = isBookingRecord
          ? ((orderRow['booking_metadata'] is Map
                      ? (orderRow['booking_metadata'] as Map)['chip_purchase_id']
                      : null)
                  ?.toString()
                  .trim() ??
              '')
          : (orderRow['chip_purchase_id']?.toString().trim() ?? '');

      bool confirmedPaid = _isRowPaid(orderRow, isBookingRecord);
      if (confirmedPaid) {
        serverVerifiedPaid = true;
      }

      if (!confirmedPaid && chipPurchaseId.isNotEmpty) {
        if (returnedSuccess) {
          try {
            final liveStatus =
                await ChipPaymentService.instance.checkPurchaseStatus(chipPurchaseId);
            if (liveStatus.toLowerCase() == 'paid') {
              confirmedPaid = true;
              serverVerifiedPaid = true;
            }
          } catch (_) {}

          // Re-read authoritative DB row after server-side check_status settlement
          if (targetRowId.isNotEmpty) {
            final freshRow = await _reloadTargetRow(db, targetRowId, isBookingRecord);
            if (freshRow != null) {
              orderRow = freshRow;
              if (_isRowPaid(orderRow, isBookingRecord)) {
                confirmedPaid = true;
                serverVerifiedPaid = true;
              }
            }
          }
        } else {
          // User returned via /receipt/cancel or /receipt/failed -> check & cancel CHIP session safely
          try {
            final cancelStatus = await ChipPaymentService.instance.cancelPurchase(
              chipPurchaseId,
              orderId: targetRowId.isNotEmpty ? targetRowId : rawId,
            );
            if (cancelStatus.toLowerCase() == 'paid') {
              confirmedPaid = true;
              serverVerifiedPaid = true;
              if (targetRowId.isNotEmpty) {
                final freshRow = await _reloadTargetRow(db, targetRowId, isBookingRecord);
                if (freshRow != null) orderRow = freshRow;
              }
            }
          } catch (_) {}
        }
      } else if (!confirmedPaid && returnedSuccess && targetRowId.isNotEmpty) {
        // Webhook may still be settling; re-read DB row once after a short grace period
        await Future<void>.delayed(const Duration(milliseconds: 900));
        final freshRow = await _reloadTargetRow(db, targetRowId, isBookingRecord);
        if (freshRow != null) {
          orderRow = freshRow;
          if (_isRowPaid(orderRow, isBookingRecord)) {
            confirmedPaid = true;
            serverVerifiedPaid = true;
          }
        }
      }

      final bizId = orderRow?['business_id']?.toString() ?? '';
      if (confirmedPaid || !isBookingRecord) {
        if (bizId.isNotEmpty) {
          StoreCartService.clearShop(bizId);
        }
      }
    }

    String? parsedFulfillment;
    final notesStr = orderRow?['notes']?.toString();
    if (notesStr != null && notesStr.isNotEmpty) {
      final match = RegExp(r'\[([^\]]+)\]').firstMatch(notesStr);
      if (match != null) {
        parsedFulfillment = match.group(1);
      }
    }

    if (mounted) {
      setState(() {
        _orderData = orderRow;
        _businessData = bizRow;
        _orderItems = items;
        _fulfillmentLabel = parsedFulfillment;
        _isBookingRecord = isBookingRecord;
        _verifiedPaidOverride = serverVerifiedPaid;
        _showUnverifiedNotice = !serverVerifiedPaid && returnedSuccess;
        _isVerifying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final DateTime? orderCreatedDt = _orderData?['created_at'] != null
        ? DateTime.tryParse(_orderData!['created_at'].toString())?.toLocal()
        : null;
    final DateTime? orderDate = _orderData?['paid_at'] != null
        ? DateTime.tryParse(_orderData!['paid_at'].toString())?.toLocal()
        : orderCreatedDt;
    final nowStr = DateFormat('dd MMM yyyy, hh:mm a').format(orderDate ?? DateTime.now());

    final totalAmount = (_orderData?['total'] as num?)?.toDouble();
    final shopName = _businessData?['business_name']?.toString() ?? 'Kedai Ngam';
    final rawRefId = (_orderData?['id']?.toString() ?? widget.orderId ?? '').trim();
    final isPos = (_orderData?['source']?.toString().toLowerCase() == 'pos');
    final metaBookingRef = (_orderData?['booking_metadata'] is Map)
        ? ((_orderData!['booking_metadata'] as Map)['booking_id'] ??
                (_orderData!['booking_metadata'] as Map)['short_ref'])
            ?.toString()
            .trim()
        : null;
    final String displayOrderId = (metaBookingRef != null && NgamRef.isValid(metaBookingRef))
        ? metaBookingRef.toUpperCase()
        : ((_isBookingRecord || NgamRef.isBookingReference(widget.orderId))
            ? NgamRef.booking(rawRefId, orderCreatedDt)
            : (isPos
                ? NgamRef.pos(rawRefId, orderCreatedDt)
                : NgamRef.order(rawRefId, createdAt: orderCreatedDt)));

    final Color statusColor = _isVerifying
        ? const Color(0xFF38BDF8)
        : (isSuccess
            ? const Color(0xFF10B981)
            : (isAwaitingPayment ? const Color(0xFFF59E0B) : const Color(0xFFEF4444)));

    final String titleText = _isVerifying
        ? 'payment_modal.checking_status'.tr()
        : (isSuccess
            ? 'payment_result.success_title'.tr()
            : (isAwaitingPayment
                ? 'payment_result.pending_title'.tr()
                : 'payment_result.cancelled_title'.tr()));

    final String subtitleText = _isVerifying
        ? 'payment_modal.waiting_realtime_conf'.tr()
        : (isSuccess
            ? 'payment_result.success_subtitle'.tr()
            : (_showUnverifiedNotice
                ? 'stay_booking_extra.payment_unverified_notice'.tr()
                : (isAwaitingPayment
                    ? 'payment_result.pending_subtitle'.tr()
                    : 'payment_result.cancelled_subtitle'.tr())));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
      },
      child: Scaffold(
        backgroundColor: dark ? const Color(0xFF0A0E17) : const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Animated Status Header Badge
                Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor.withValues(alpha: 0.12),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.35),
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: statusColor.withValues(alpha: 0.25),
                        blurRadius: 28,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Center(
                    child: HugeIcon(
                      icon: isSuccess
                          ? HugeIcons.strokeRoundedCheckmarkCircle02
                          : (isAwaitingPayment
                              ? HugeIcons.strokeRoundedTime02
                              : HugeIcons.strokeRoundedCancel01),
                      color: statusColor,
                      size: 46,
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                Text(
                  titleText,
                  style: TextStyle(
                    color: dark ? Colors.white : const Color(0xFF0F172A),
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    subtitleText,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: dark ? Colors.white70 : const Color(0xFF64748B),
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 32),

                // Digital Receipt Card (Glassmorphism)
                ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: dark ? const Color(0xFF131D2E).withValues(alpha: 0.75) : Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: dark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  HugeIcon(
                                    icon: HugeIcons.strokeRoundedTicket01,
                                    color: dark ? Colors.white70 : Colors.black54,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'payment_result.receipt_title'.tr().toUpperCase(),
                                    style: TextStyle(
                                      color: dark ? Colors.white60 : Colors.black45,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  isSuccess
                                      ? 'payment_result.badge_paid'.tr()
                                      : (isAwaitingPayment
                                          ? 'payment_result.badge_pending'.tr()
                                          : 'payment_result.badge_cancelled'.tr()),
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 28),

                          GestureDetector(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: displayOrderId));
                              showGlassToast(
                                context,
                                'order_status.copy_ref_success'.tr(),
                                icon: HugeIcons.strokeRoundedCopy01,
                              );
                            },
                            behavior: HitTestBehavior.opaque,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'payment_result.order_id'.tr(),
                                  style: TextStyle(
                                    color: dark ? Colors.white54 : const Color(0xFF64748B),
                                    fontSize: 13,
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      displayOrderId,
                                      style: const TextStyle(
                                        color: Color(0xFF00E5FF),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    HugeIcon(
                                      icon: HugeIcons.strokeRoundedCopy01,
                                      color: dark ? Colors.white54 : const Color(0xFF64748B),
                                      size: 14,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          _buildReceiptRow('store.store_information'.tr(), shopName, dark),
                          const SizedBox(height: 12),
                          _buildReceiptRow('payment_result.date_time'.tr(), nowStr, dark),
                          const SizedBox(height: 12),
                          _buildReceiptRow(
                            'payment_result.payment_method'.tr(),
                            PaymentMethodFormatter.format(
                              _orderData?['payment_method']?.toString() ??
                                  (_orderData?['booking_metadata'] is Map
                                      ? (_orderData!['booking_metadata'] as Map)['payment_method']?.toString()
                                      : null),
                            ),
                            dark,
                          ),

                          if (totalAmount != null) ...[
                            const Divider(height: 28),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'payment_result.total_paid'.tr(),
                                  style: TextStyle(
                                    color: dark ? Colors.white70 : const Color(0xFF475569),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  'RM ${totalAmount.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 32),

                // Action Buttons
                if ((isSuccess || isAwaitingPayment) && widget.orderId != null && widget.orderId!.isNotEmpty) ...[
                  Builder(
                    builder: (context) {
                      final bool isBooking = _isBookingRecord || NgamRef.isBookingReference(widget.orderId);
                      return SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            if (isBooking) {
                              final meta = _orderData?['booking_metadata'] is Map
                                  ? Map<String, dynamic>.from(_orderData!['booking_metadata'] as Map)
                                  : <String, dynamic>{};
                              final rawDate = _orderData?['booking_date']?.toString() ?? '';
                              String formattedDate = rawDate;
                              if (rawDate.isNotEmpty) {
                                final parsed = DateTime.tryParse(rawDate);
                                if (parsed != null) {
                                  formattedDate = DateFormat('EEE, d MMM').format(parsed);
                                }
                              }
                              final rawCat = (meta['service_name'] ??
                                      _orderData?['service_name'] ??
                                      meta['category'] ??
                                      _businessData?['business_type'] ??
                                      '')
                                  .toString()
                                  .trim();
                              final cleanCat = rawCat.isNotEmpty && rawCat.toLowerCase() != 'holding...'
                                  ? NgamCategoryCatalog.formatShopLabel({'business_type': rawCat})
                                  : 'my_bookings.default_service'.tr();
                              final bizLogo = _businessData?['business_logo_url']?.toString().trim() ?? '';
                              final bizCover = _businessData?['business_cover_url']?.toString().trim() ?? '';
                              final shopImg = bizLogo.isNotEmpty
                                  ? bizLogo
                                  : (bizCover.isNotEmpty ? bizCover : (meta['shop_image']?.toString() ?? ''));
                              final totalStr = totalAmount != null
                                  ? 'RM${totalAmount == totalAmount.roundToDouble() ? totalAmount.toInt() : totalAmount.toStringAsFixed(2)}'
                                  : (meta['total_price']?.toString() ?? 'RM0');

                              Navigator.of(context).pushReplacement(
                                MaterialPageRoute(
                                  builder: (_) => BookingTicketScreen(
                                    shopId: _orderData?['business_id']?.toString() ?? '',
                                    shopName: shopName,
                                    category: cleanCat,
                                    shopImage: shopImg,
                                    providerName: (meta['provider_name'] ?? meta['court_name'] ?? 'my_bookings.default_staff'.tr()).toString(),
                                    date: formattedDate,
                                    time: _orderData?['booking_time']?.toString() ?? '',
                                    totalPrice: totalStr,
                                    bookingId: displayOrderId,
                                    status: (_orderData?['status']?.toString() ?? (isSuccess ? 'pending' : 'holding')).toLowerCase(),
                                    bookingDbId: _orderData?['id']?.toString(),
                                    paymentMethod: meta['payment_method']?.toString(),
                                    paymentStatus: isSuccess
                                        ? 'paid'
                                        : (meta['payment_status']?.toString() ?? 'pending'),
                                  ),
                                ),
                              );
                              return;
                            }
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                builder: (_) => OrderStatusTrackerScreen(
                                  orderId: _orderData?['id']?.toString() ?? widget.orderId!,
                                  shopId: _orderData?['business_id']?.toString(),
                                  shopName: shopName,
                                  totalAmount: totalAmount ?? 0.0,
                                  paymentMethod: _orderData?['payment_method']?.toString(),
                                  fulfillmentType: _fulfillmentLabel,
                                  items: _orderItems,
                                ),
                              ),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isAwaitingPayment ? const Color(0xFFF59E0B) : const Color(0xFF2196F3),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: HugeIcon(
                            icon: isAwaitingPayment
                                ? HugeIcons.strokeRoundedWallet02
                                : (isBooking
                                    ? HugeIcons.strokeRoundedTicket02
                                    : HugeIcons.strokeRoundedDeliveryTruck01),
                            color: Colors.white,
                            size: 20,
                          ),
                          label: Text(
                            isAwaitingPayment
                                ? 'payment_result.pay_now_btn'.tr()
                                : (isBooking
                                    ? 'my_bookings.action_view_ticket'.tr()
                                    : 'payment_result.track_order_btn'.tr()),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  if (isSuccess) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          final bool isBooking = _isBookingRecord || NgamRef.isBookingReference(widget.orderId);
                          final meta = _orderData?['booking_metadata'] is Map
                              ? Map<String, dynamic>.from(_orderData!['booking_metadata'] as Map)
                              : <String, dynamic>{};
                          final double resolvedAmt = totalAmount ?? 0.0;
                          final List<Map<String, dynamic>> receiptItems = isBooking
                              ? [
                                  {
                                    'name': _orderData?['service_name']?.toString().trim().isNotEmpty == true
                                        ? _orderData!['service_name'].toString().trim()
                                        : NgamCategoryCatalog.formatShopLabel({
                                            'category': meta['category']?.toString() ?? '',
                                            'business_type': meta['business_type']?.toString() ?? '',
                                          }),
                                    'qty': 1,
                                    'unit_price': resolvedAmt,
                                    'price': resolvedAmt,
                                  },
                                ]
                              : _orderItems
                                  .map((it) => {
                                        'name': (it['product_name'] ?? it['name'] ?? 'Item').toString(),
                                        'qty': (it['quantity'] ?? it['qty'] ?? 1) as num,
                                        'unit_price': ((it['unit_price'] ?? 0) as num).toDouble(),
                                        'price': ((it['subtotal'] ?? it['price'] ?? 0) as num).toDouble(),
                                      })
                                  .toList();

                          final initialReceipt = <String, dynamic>{
                            'order_id': _orderData?['id']?.toString() ?? widget.orderId!,
                            'ref': displayOrderId,
                            'source': isBooking ? 'booking' : 'online',
                            if (_orderData?['business_id'] != null)
                              'business_id': _orderData!['business_id'].toString(),
                            'shop_name': shopName,
                            if (_businessData?['business_logo_url'] != null)
                              'shop_logo': _businessData!['business_logo_url'].toString(),
                            if (_businessData?['business_phone'] != null)
                              'shop_phone': _businessData!['business_phone'].toString(),
                            if (_businessData?['address_line'] != null || _businessData?['address'] != null)
                              'shop_address': (_businessData?['address_line'] ?? _businessData?['address']).toString(),
                            'total': resolvedAmt,
                            'subtotal': resolvedAmt,
                            'payment_method': (_orderData?['payment_method'] ??
                                    meta['payment_method'] ??
                                    'DuitNow QR')
                                .toString(),
                            'payment_status': 'paid',
                            'status': (_orderData?['status'] ?? 'confirmed').toString(),
                            'created_at': (_orderData?['created_at'] ?? DateTime.now().toIso8601String()).toString(),
                            'date': (_orderData?['paid_at'] ??
                                    meta['paid_at'] ??
                                    _orderData?['created_at'] ??
                                    DateTime.now().toIso8601String())
                                .toString(),
                            if (isBooking && _orderData?['booking_date'] != null)
                              'booking_date': _orderData!['booking_date'].toString(),
                            if (isBooking && (meta['time_range'] != null || _orderData?['booking_time'] != null))
                              'booking_time': (meta['time_range'] ?? _orderData?['booking_time']).toString(),
                            if (isBooking && (meta['court_name'] != null || meta['provider_name'] != null))
                              'provider_name': (meta['court_name'] ?? meta['provider_name']).toString(),
                            'items': receiptItems,
                          };

                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => EreceiptScreen(
                                orderId: _orderData?['id']?.toString() ?? widget.orderId!,
                                initialReceipt: initialReceipt,
                              ),
                            ),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF38BDF8),
                          side: BorderSide(
                            color: const Color(0xFF38BDF8).withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedInvoice01,
                          color: Color(0xFF38BDF8),
                          size: 19,
                        ),
                        label: Text(
                          'payment_result.view_ereceipt_btn'.tr(),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],

                if (_businessData != null && !isSuccess) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => BusinessStoreView(
                              shop: _businessData!,
                              autoShowPromoPopup: false,
                            ),
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF38BDF8),
                        side: BorderSide(
                          color: const Color(0xFF38BDF8).withValues(alpha: 0.45),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedStore01,
                        color: Color(0xFF38BDF8),
                        size: 19,
                      ),
                      label: Text(
                        'payment_result.return_to_store_btn'.tr(),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: dark ? Colors.white : const Color(0xFF0F172A),
                      side: BorderSide(
                        color: dark ? Colors.white.withValues(alpha: 0.15) : Colors.black.withValues(alpha: 0.15),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: Text(
                      'payment_result.back_home_btn'.tr(),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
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
  );
}

  Widget _buildReceiptRow(String label, String value, bool dark) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: dark ? Colors.white60 : const Color(0xFF64748B),
            fontSize: 13,
          ),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: dark ? Colors.white : const Color(0xFF0F172A),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
