import 'package:easy_localization/easy_localization.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_popover_menu.dart';
import '../../services/booking_notification_service.dart';
import 'dart:async'; //  Needed for Timer
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ngam/l10n/generated/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../services/chat_service.dart';
import '../../services/dispute_service.dart';
import '../../services/verified_review_service.dart';
import '../../utils/glass_toast.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/ngam_ref.dart';
import '../../utils/payment_method_formatter.dart';
import '../shared/chat_screen.dart';
import '../../widgets/customer_payment_modal.dart';
import '../../widgets/pet_profile_summary_card.dart';
import '../../widgets/verified_review_sheet.dart';
import 'bookings_view.dart';
import 'dispute_center_screen.dart';

class BookingTicketScreen extends StatefulWidget {
  final String shopId; //  Add this
  final String shopName;
  final String category;
  final String shopImage;
  final String providerName;
  final String date;
  final String time;
  final String totalPrice;
  final String bookingId;
  final bool isCancelled;
  final String status;
  final String? bookingDbId;
  final String? paymentMethod;
  final String? paymentStatus;

  const BookingTicketScreen({
    super.key,
    required this.shopId, //  Add this
    required this.shopName,
    required this.category,
    required this.shopImage,
    required this.providerName,
    required this.date,
    required this.time,
    required this.totalPrice,
    required this.bookingId,
    this.isCancelled = false,
    this.status = 'confirmed',
    this.bookingDbId,
    this.paymentMethod,
    this.paymentStatus,
  });

  @override
  State<BookingTicketScreen> createState() => _BookingTicketScreenState();
}

class _BookingTicketScreenState extends State<BookingTicketScreen> {
  Timer? _timer;
  Timer? _paymentExpiryTimer;
  Duration _timeLeft = Duration.zero;
  bool _isPast = false;
  late DateTime _targetDateTime;
  late String _currentStatus;
  late String _displayDate;
  late String _displayTime;
  late String _displayProvider;
  late String _displayTotalPrice;
  late String _displayCategory;
  String? _displayPaymentMethod;
  String? _displayPaymentStatus;
  DateTime? _paymentExpiresAt;
  int _paymentRemainingSeconds = 600;
  double _totalPriceNum = 0.0;
  Map<String, dynamic> _rawBookingMeta = {};
  String? _rawBookingDate;
  String? _rawBookingTime;
  bool _isExpiringPayment = false;
  bool _isPayingNow = false;
  StreamSubscription<List<Map<String, dynamic>>>? _statusSubscription;
  String? _shopPhoneNumber;
  String? _shopAddress;
  double? _shopLat;
  double? _shopLng;
  DateTime? _bookingCreatedAt;
  Map<String, dynamic> _checkinConfig = {};
  int _checkinCardTab = 1; // 0 = Guide & Access, 1 = QR Code
  bool _hasReviewedThisBooking = false;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String? get _resolvedBookingUuid {
    final dbId = (widget.bookingDbId ?? '').trim();
    if (_uuidPattern.hasMatch(dbId)) return dbId;
    final raw = widget.bookingId.trim();
    if (_uuidPattern.hasMatch(raw)) return raw;
    return null;
  }

  Future<void> _checkReviewStatus() async {
    final uuid = _resolvedBookingUuid;
    if (uuid == null) return;
    final res = await VerifiedReviewService.fetchMyReviewedIds();
    if (mounted && res.bookingIds.contains(uuid)) {
      setState(() => _hasReviewedThisBooking = true);
    }
  }

  bool get _isStayBooking {
    if ((_rawBookingMeta['room_id'] ?? '').toString().trim().isNotEmpty ||
        (_rawBookingMeta['room_name'] ?? '').toString().trim().isNotEmpty ||
        (_rawBookingMeta['check_out_date'] ?? '').toString().trim().isNotEmpty ||
        (_rawBookingMeta['stay_kind'] ?? '').toString().trim().isNotEmpty) {
      return true;
    }
    final bt = (_rawBookingMeta['booking_type'] ?? '').toString().toLowerCase().trim();
    if (bt == 'hospitality' || bt == 'pethotel') return true;
    final n = int.tryParse((_rawBookingMeta['nights_count'] ?? '').toString()) ?? 0;
    if (n > 0) return true;
    return false;
  }

  bool get _isPetHotelBooking {
    final sk = (_rawBookingMeta['stay_kind'] ?? '').toString().trim().toLowerCase();
    final bt = (_rawBookingMeta['booking_type'] ?? '').toString().trim().toLowerCase();
    if (sk == 'pet_hotel' || sk == 'cat_hotel' || bt == 'pethotel') return true;
    if (_rawBookingMeta['pet_profiles'] is List &&
        (_rawBookingMeta['pet_profiles'] as List).isNotEmpty) {
      return true;
    }
    return false;
  }

  bool get _isAwaitingPayment =>
      _currentStatus.toLowerCase() == 'holding' &&
      (_displayPaymentStatus ?? '').toLowerCase() == 'pending';

  double get _requiredSecurityDepositAmount {
    final raw = (_rawBookingMeta['security_deposit'] ?? '').toString().trim();
    return double.tryParse(raw.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
  }

  String get _securityDepositStatus =>
      (_rawBookingMeta['security_deposit_status'] ?? 'pending')
          .toString()
          .toLowerCase()
          .trim();

  bool get _isStayFullyPaid =>
      (_displayPaymentStatus ?? '').toLowerCase().trim() == 'paid';

  bool get _isSecurityDepositSatisfied =>
      _requiredSecurityDepositAmount <= 0 || _securityDepositStatus == 'collected';

  bool get _isBookingActiveForCheckin {
    final s = _currentStatus.toLowerCase().trim();
    if (s == 'cancelled' ||
        s == 'rejected' ||
        s == 'no_show' ||
        s == 'completed' ||
        _isAwaitingPayment) {
      return false;
    }
    if (_isStayBooking) {
      final bool statusOk =
          s == 'confirmed' || s == 'checked_in' || s == 'in_progress';
      return statusOk && _isStayFullyPaid && _isSecurityDepositSatisfied;
    }
    final payLower = (_displayPaymentStatus ?? '').toLowerCase();
    final isPaid = payLower == 'paid' || payLower == 'deposit_paid';
    return isPaid || s == 'confirmed' || s == 'ready' || s == 'in_progress';
  }

  DateTime? _parseBookingDate(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    final iso = DateTime.tryParse(cleaned.length >= 10 ? cleaned.substring(0, 10) : cleaned);
    if (iso != null) return iso;
    for (final pattern in ['EEE, d MMM yyyy', 'd MMM yyyy', 'EEE, d MMM', 'd MMM']) {
      try {
        final parsed = DateFormat(pattern, 'en_US').parseStrict(cleaned);
        if (!pattern.contains('yyyy')) {
          final now = DateTime.now();
          var candidate = DateTime(now.year, parsed.month, parsed.day);
          if (candidate.isBefore(now.subtract(const Duration(days: 180)))) {
            candidate = DateTime(now.year + 1, parsed.month, parsed.day);
          }
          return candidate;
        }
        return parsed;
      } catch (_) {}
    }
    return null;
  }

  DateTime? get _checkinUnlockDateTime {
    final rawMinutes = _checkinConfig['unlock_before_minutes'];
    final method = (_checkinConfig['method'] ?? 'reception').toString();
    final int unlockBeforeMinutes = rawMinutes != null
        ? (int.tryParse(rawMinutes.toString()) ?? 0)
        : ((method == 'smart_lock' || method == 'lockbox') ? 30 : 0);
    if (unlockBeforeMinutes <= 0) return null;

    final rawDate = (_rawBookingDate ??
            _rawBookingMeta['booking_date'] ??
            _rawBookingMeta['check_in_date'] ??
            widget.date ??
            '')
        .toString()
        .trim();
    final parsedDate = _parseBookingDate(rawDate);
    if (parsedDate == null) return null;

    final rawTime = (_rawBookingTime ??
            _rawBookingMeta['booking_time'] ??
            _rawBookingMeta['check_in_time'] ??
            widget.time ??
            '15:00')
        .toString()
        .trim();
    int hour = 15;
    int minute = 0;
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(rawTime);
    if (match != null) {
      hour = int.tryParse(match.group(1)!) ?? 15;
      minute = int.tryParse(match.group(2)!) ?? 0;
      if (rawTime.toUpperCase().contains('PM') && hour < 12) hour += 12;
      if (rawTime.toUpperCase().contains('AM') && hour == 12) hour = 0;
    }
    final checkInAt = DateTime(parsedDate.year, parsedDate.month, parsedDate.day, hour, minute);
    return checkInAt.subtract(Duration(minutes: unlockBeforeMinutes));
  }

  bool get _isWaitingForScheduledUnlock {
    final s = _currentStatus.toLowerCase().trim();
    if (s == 'checked_in' || s == 'in_progress' || s == 'completed') return false;
    if (!_isBookingActiveForCheckin) return false;
    final unlockAt = _checkinUnlockDateTime;
    return unlockAt != null && DateTime.now().isBefore(unlockAt);
  }

  bool get _isCheckinUnlocked {
    final s = _currentStatus.toLowerCase().trim();
    if (s == 'completed' || s == 'cancelled' || s == 'rejected' || s == 'no_show') {
      return false;
    }
    if (_isStayBooking && (!_isStayFullyPaid || !_isSecurityDepositSatisfied)) {
      return false;
    }
    if (s == 'checked_in' || s == 'in_progress') return true;
    if (!_isBookingActiveForCheckin) return false;
    return !_isWaitingForScheduledUnlock;
  }

  Timer? _unlockReminderTimer;
  List<Map<String, dynamic>> _stayRooms = [];

  static final RegExp _uuidRe = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Ambil PIN/kod lockbox/kata laluan Wi-Fi daripada RPC pelayan (`get_booking_checkin_secrets`).
  /// Pelayan hanya pulangkan rahsia jika pengguna sah, tempahan disahkan, & masuk tetingkap masa.
  Future<void> _fetchSecureCheckinSecrets() async {
    final bid = (_resolvedBookingDbId ?? widget.bookingDbId ?? widget.bookingId).trim();
    if (bid.isEmpty || !_uuidRe.hasMatch(bid)) return;
    try {
      final res = await Supabase.instance.client.rpc(
        'get_booking_checkin_secrets',
        params: {'p_booking_id': bid},
      );
      if (res is! Map || res['unlocked'] != true || !mounted) return;
      final data = Map<String, dynamic>.from(res);
      setState(() {
        final cfg = Map<String, dynamic>.from(_checkinConfig);
        for (final k in const [
          'access_code',
          'main_entrance_code',
          'lockbox_code',
          'lockbox_location',
          'wifi_password',
        ]) {
          final v = (data[k] ?? '').toString().trim();
          if (v.isNotEmpty) cfg[k] = v;
        }
        _checkinConfig = cfg;

        final unitSec = data['unit_secrets'];
        if (unitSec is Map && unitSec.isNotEmpty) {
          // 1) Write merged unit secrets back into _stayRooms so UI actually sees them
          final matched = _matchedStayRoom;
          if (matched != null && matched['unit_list'] is List) {
            final idx = _stayRooms.indexOf(matched);
            final room = Map<String, dynamic>.from(matched);
            room['unit_list'] = (room['unit_list'] as List).map((u) {
              if (u is! Map) return u;
              final um = Map<String, dynamic>.from(u);
              final uno = (um['unit_no'] ?? '').toString().trim();
              final us = unitSec[uno];
              if (us is Map) {
                for (final k in const ['pin', 'lockbox_code', 'lockbox_location']) {
                  final v = (us[k] ?? '').toString().trim();
                  if (v.isNotEmpty) um[k] = v;
                }
              }
              return um;
            }).toList();
            if (idx >= 0) {
              _stayRooms = List<Map<String, dynamic>>.from(_stayRooms)..[idx] = room;
            }
          }

          // 2) Also merge into _rawBookingMeta['assigned_units'] for per-unit PIN rendering
          final assigned = _rawBookingMeta['assigned_units'];
          if (assigned is List && assigned.isNotEmpty) {
            final updatedMeta = Map<String, dynamic>.from(_rawBookingMeta);
            updatedMeta['assigned_units'] = assigned.map((u) {
              if (u is! Map) return u;
              final um = Map<String, dynamic>.from(u);
              final uno = (um['unit_no'] ?? '').toString().trim();
              final us = unitSec[uno];
              if (us is Map) {
                for (final k in const ['pin', 'lockbox_code', 'lockbox_location']) {
                  final v = (us[k] ?? '').toString().trim();
                  if (v.isNotEmpty) um[k] = v;
                }
              }
              return um;
            }).toList();
            _rawBookingMeta = updatedMeta;
          }
        }
      });
    } catch (e) {
      debugPrint('[BookingTicket] secure checkin secrets notice: $e');
    }
  }

  void _scheduleCheckinUnlockTimer() {
    _unlockReminderTimer?.cancel();
    if (!_isBookingActiveForCheckin) return;
    final unlockAt = _checkinUnlockDateTime;
    if (unlockAt == null) return;
    final diff = unlockAt.difference(DateTime.now());
    if (diff.isNegative || diff.inHours > 12) return;
    _unlockReminderTimer = Timer(diff + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {});
      _fetchSecureCheckinSecrets();
      LocalNotificationService.showBookingReminder(
        shopName: widget.shopName,
        time: _displayTime,
      );
    });
  }

  Map<String, dynamic>? get _matchedStayRoom {
    if (_stayRooms.isEmpty) return null;
    final roomId = (_rawBookingMeta['room_id'] ?? '').toString().trim();
    if (roomId.isNotEmpty) {
      for (final r in _stayRooms) {
        if ((r['id'] ?? '').toString().trim() == roomId) return r;
      }
    }
    final roomName = (_rawBookingMeta['room_name'] ?? _displayProvider)
        .toString()
        .trim()
        .toLowerCase();
    if (roomName.isNotEmpty) {
      for (final r in _stayRooms) {
        if ((r['name'] ?? '').toString().trim().toLowerCase() == roomName) {
          return r;
        }
      }
    }
    return null;
  }

  Future<void> _loadCheckinConfig() async {
    final sid = (widget.shopId ?? '').trim();
    if (sid.isEmpty) return;
    try {
      final row = await Supabase.instance.client
          .from('business_settings')
          .select('operating_hours')
          .eq('business_id', sid)
          .maybeSingle();
      final oh = row?['operating_hours'];
      if (oh is Map) {
        final rawRooms = oh['rooms'];
        final parsedRooms = rawRooms is List
            ? rawRooms
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        final cfg = oh['checkin_config'] is Map
            ? Map<String, dynamic>.from(oh['checkin_config'] as Map)
            : <String, dynamic>{};
        final method = (cfg['method'] ?? '').toString().toLowerCase();
        if (mounted && (method.isNotEmpty || parsedRooms.isNotEmpty)) {
          setState(() {
            _stayRooms = parsedRooms;
            if (method.isNotEmpty) {
              _checkinConfig = cfg;
              // Auto-open Guide & Access tab for Self Check-in / Meet Host; QR for Reception
              _checkinCardTab = (method == 'reception') ? 1 : 0;
            }
          });
          _scheduleCheckinUnlockTimer();
          _fetchSecureCheckinSecrets();
        }
      }
    } catch (_) {}
  }

  double _parsePriceDouble(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(cleaned) ?? 0.0;
  }

  @override
  void initState() {
    super.initState();

    _currentStatus = widget.isCancelled ? 'cancelled' : widget.status;
    _displayDate = widget.date;
    _displayTime = widget.time;
    _displayProvider = widget.providerName;
    _displayTotalPrice = widget.totalPrice;
    _totalPriceNum = _parsePriceDouble(widget.totalPrice);
    _displayCategory = widget.category;
    _displayPaymentMethod = widget.paymentMethod;
    _displayPaymentStatus = widget.paymentStatus;
    _fetchShopPhone();
    _loadCheckinConfig();
    _checkReviewStatus();

    //  Realtime Supabase status sync with merchant
    _initRealtimeBookingStatusSync();

    //  ONLY run the timer if the booking is NOT cancelled!
    if (!widget.isCancelled && _currentStatus != 'cancelled') {
      _targetDateTime = _parseBookingDateTime(_displayDate, _displayTime);
      _updateTimeLeft();

      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        _updateTimeLeft();
      });
    }

    if (_isAwaitingPayment) {
      _paymentExpiresAt = DateTime.now().add(const Duration(minutes: 10));
      _syncPaymentExpiryTimer();
    }
  }

  void _syncPaymentExpiryTimer() {
    _paymentExpiryTimer?.cancel();
    if (!_isAwaitingPayment) return;
    final expiresAt = _paymentExpiresAt ?? DateTime.now().add(const Duration(minutes: 10));
    final rem = expiresAt.difference(DateTime.now()).inSeconds;
    if (rem <= 0) {
      _paymentRemainingSeconds = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _autoExpireAwaitingBooking();
      });
      return;
    }
    _paymentRemainingSeconds = rem;
    _paymentExpiryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_isAwaitingPayment) {
        timer.cancel();
        return;
      }
      final left = expiresAt.difference(DateTime.now()).inSeconds;
      if (left <= 0) {
        timer.cancel();
        setState(() => _paymentRemainingSeconds = 0);
        _autoExpireAwaitingBooking();
      } else {
        setState(() => _paymentRemainingSeconds = left);
      }
    });
  }

  Future<void> _autoExpireAwaitingBooking() async {
    if (!_isAwaitingPayment || _isExpiringPayment) return;
    _isExpiringPayment = true;
    try {
      final db = Supabase.instance.client;
      final targetId = _resolvedBookingDbId ?? widget.bookingDbId;
      Map<String, dynamic>? row;
      if (targetId != null && targetId.isNotEmpty) {
        row = await db
            .from('bookings')
            .select('id, status, booking_metadata')
            .eq('id', targetId)
            .maybeSingle();
      } else if (widget.bookingId.isNotEmpty) {
        row = await db
            .from('bookings')
            .select('id, status, booking_metadata')
            .eq('booking_metadata->>short_ref', widget.bookingId)
            .maybeSingle();
      }
      final meta = row?['booking_metadata'] is Map
          ? Map<String, dynamic>.from(row!['booking_metadata'] as Map)
          : Map<String, dynamic>.from(_rawBookingMeta);
      final dbPayStatus = (meta['payment_status'] ?? '').toString().toLowerCase();
      if (dbPayStatus == 'paid') {
        // Payment came through via webhook right before timeout! Promote to pending.
        final promoId = row?['id']?.toString() ?? targetId;
        if (promoId != null && promoId.isNotEmpty) {
          await db.from('bookings').update({'status': 'pending'}).eq('id', promoId);
        }
        if (mounted) {
          setState(() {
            _currentStatus = 'pending';
            _displayPaymentStatus = 'paid';
            _isExpiringPayment = false;
          });
        }
        return;
      }

      final cancelMeta = {
        ...meta,
        'cancellation_reason': 'order_status.cancel_reason_auto_expired'.tr(),
        'cancelled_at': DateTime.now().toUtc().toIso8601String(),
      };
      final updateId = row?['id']?.toString() ?? targetId;
      if (updateId != null && updateId.isNotEmpty) {
        await db
            .from('bookings')
            .update({'status': 'cancelled', 'booking_metadata': cancelMeta})
            .eq('id', updateId)
            .eq('status', 'holding');
      }
      if (mounted) {
        setState(() {
          _currentStatus = 'cancelled';
          _isExpiringPayment = false;
        });
        showGlassToast(context, 'booking.payment_expired_toast'.tr(), isError: true);
      }
    } catch (_) {
      if (mounted) setState(() => _isExpiringPayment = false);
    }
  }

  Future<void> _resumeBookingPayment() async {
    if (!_isAwaitingPayment || _isPayingNow) return;
    _isPayingNow = true;
    try {
      final db = Supabase.instance.client;
      final user = db.auth.currentUser;
      final targetId = _resolvedBookingDbId ?? widget.bookingDbId;
      final displayRef = NgamRef.isValid(widget.bookingId)
          ? widget.bookingId.replaceAll('#', '').toUpperCase()
          : (_rawBookingMeta['short_ref']?.toString().trim().isNotEmpty == true
              ? _rawBookingMeta['short_ref'].toString().trim().toUpperCase()
              : NgamRef.booking(targetId ?? widget.bookingId));

      final double amount = _totalPriceNum > 0
          ? _totalPriceNum
          : _parsePriceDouble(_displayTotalPrice);
      final String initMethod = (_rawBookingMeta['payment_type'] ??
              _displayPaymentMethod ??
              'duitnow')
          .toString();
      final int remSecs = _paymentRemainingSeconds > 30
          ? _paymentRemainingSeconds.clamp(60, 600)
          : 300;

      String nextPayStatus = 'paid';
      String nextMethodName = _displayPaymentMethod ?? 'DuitNow QR';
      String nextMethodType = initMethod;
      String txRef = '';

      final bool paid = await CustomerPaymentModal.show(
        context: context,
        amount: amount,
        orderTitle: 'Tempahan $_displayCategory - ${widget.shopName}',
        shopName: widget.shopName,
        orderId: displayRef,
        customerName: _rawBookingMeta['customer_name']?.toString(),
        customerEmail: user?.email,
        customerPhone: _rawBookingMeta['phone']?.toString(),
        initialMethod: initMethod,
        holdDurationSeconds: remSecs,
        onPaymentSuccess: (method, ref) async {
          txRef = ref;
          final lowerM = method.trim().toLowerCase();
          if (lowerM.contains('cash') || lowerM.contains('tunai')) {
            nextPayStatus = 'unpaid';
            nextMethodType = 'cash';
            nextMethodName = 'booking.pay_counter_title'.tr();
          } else {
            nextPayStatus = 'paid';
            if (method.trim().isNotEmpty) nextMethodType = method.trim();
          }
        },
      );

      bool confirmedPaid = paid;
      if (!confirmedPaid) {
        try {
          Map<String, dynamic>? row;
          if (targetId != null && targetId.isNotEmpty) {
            row = await db
                .from('bookings')
                .select('status, booking_metadata')
                .eq('id', targetId)
                .maybeSingle();
          }
          final meta = row?['booking_metadata'];
          if (meta is Map && meta['payment_status']?.toString().toLowerCase() == 'paid') {
            confirmedPaid = true;
            nextPayStatus = 'paid';
            final dbRef = (meta['transaction_ref'] ?? meta['chip_purchase_id'])?.toString() ?? '';
            if (dbRef.isNotEmpty) txRef = dbRef;
          }
        } catch (_) {}
      }

      if (confirmedPaid) {
        final updatedMeta = {
          ..._rawBookingMeta,
          'short_ref': displayRef,
          'booking_id': displayRef,
          'payment_status': nextPayStatus,
          'payment_method': nextMethodName,
          'payment_type': nextMethodType,
          if (txRef.isNotEmpty) 'transaction_ref': txRef,
        };
        if (targetId != null && targetId.isNotEmpty) {
          await db.from('bookings').update({
            'status': 'pending',
            'booking_metadata': updatedMeta,
          }).eq('id', targetId);
        }
        _paymentExpiryTimer?.cancel();
        if (mounted) {
          setState(() {
            _currentStatus = 'pending';
            _displayPaymentStatus = nextPayStatus;
            _displayPaymentMethod = nextMethodName;
            _rawBookingMeta = updatedMeta;
          });
          showGlassToast(
            context,
            'booking.payment_confirmed_toast'.tr(),
            type: GlassToastType.success,
          );
        }
      }
    } finally {
      _isPayingNow = false;
    }
  }

  void _applyBookingRow(Map<String, dynamic> row) {
    final prevStatus = _currentStatus.toLowerCase().trim();
    final prevPayStatus = (_displayPaymentStatus ?? '').toLowerCase().trim();
    final dbStatus = row['status']?.toString();
    final createdStr = row['created_at']?.toString().trim() ?? '';
    if (createdStr.isNotEmpty) {
      _bookingCreatedAt = DateTime.tryParse(createdStr)?.toLocal() ?? _bookingCreatedAt;
    }
    final dbDate = row['booking_date']?.toString().trim() ?? '';
    final dbTime = row['booking_time']?.toString().trim() ?? '';
    if (dbDate.isNotEmpty) _rawBookingDate = dbDate;
    if (dbTime.isNotEmpty) _rawBookingTime = dbTime;
    final dbService = row['service_name']?.toString().trim() ?? '';
    final dbTotal = (row['total_price'] as num?)?.toDouble();
    final meta = row['booking_metadata'] is Map
        ? Map<String, dynamic>.from(row['booking_metadata'] as Map)
        : <String, dynamic>{};
    if (row['pax'] != null && meta['pax'] == null) {
      meta['pax'] = row['pax'];
    }
    if (meta.isNotEmpty) {
      // Preserve previously unlocked per-unit PIN secrets when realtime updates arrive
      final oldAssigned = _rawBookingMeta['assigned_units'];
      final newAssigned = meta['assigned_units'];
      if (oldAssigned is List && newAssigned is List) {
        final secretByNo = <String, Map<String, dynamic>>{};
        for (final u in oldAssigned) {
          if (u is Map) {
            final no = (u['unit_no'] ?? '').toString().trim();
            if (no.isNotEmpty) secretByNo[no] = Map<String, dynamic>.from(u);
          }
        }
        meta['assigned_units'] = newAssigned.map((u) {
          if (u is! Map) return u;
          final um = Map<String, dynamic>.from(u);
          final no = (um['unit_no'] ?? '').toString().trim();
          final old = secretByNo[no];
          if (old != null) {
            for (final k in const ['pin', 'lockbox_code', 'lockbox_location']) {
              if ((um[k] ?? '').toString().trim().isEmpty &&
                  (old[k] ?? '').toString().trim().isNotEmpty) {
                um[k] = old[k];
              }
            }
          }
          return um;
        }).toList();
      }
      _rawBookingMeta = meta;
    }

    bool dateOrTimeChanged = false;
    if (dbStatus != null && dbStatus.isNotEmpty) {
      _currentStatus = dbStatus;
    }
    if (dbDate.isNotEmpty) {
      final parsedIn = DateTime.tryParse(dbDate);
      final rawOut = (meta['check_out_date'] ?? '').toString().trim();
      DateTime? parsedOut = rawOut.isNotEmpty ? DateTime.tryParse(rawOut) : null;
      if (parsedOut == null && parsedIn != null) {
        final n = int.tryParse((meta['nights_count'] ?? '').toString()) ?? 0;
        if (n > 0) parsedOut = parsedIn.add(Duration(days: n));
      }
      final String formatted;
      if (parsedIn != null && parsedOut != null && parsedOut.isAfter(parsedIn)) {
        formatted =
            '${DateFormat('EEE, d MMM').format(parsedIn)} → ${DateFormat('EEE, d MMM').format(parsedOut)}';
      } else {
        formatted = parsedIn != null ? DateFormat('EEE, d MMM').format(parsedIn) : dbDate;
      }
      if (formatted != _displayDate) {
        _displayDate = formatted;
        dateOrTimeChanged = true;
      }
    }
    if (dbTime.isNotEmpty) {
      final metaRange = (meta['time_range'] ?? '').toString().trim();
      final shortTime = metaRange.isNotEmpty
          ? metaRange
          : (dbTime.length >= 5 ? dbTime.substring(0, 5) : dbTime);
      if (shortTime != _displayTime) {
        _displayTime = shortTime;
        dateOrTimeChanged = true;
      }
    }
    final metaProvider = meta['provider_name']?.toString().trim() ?? '';
    if (metaProvider.isNotEmpty) _displayProvider = metaProvider;
    if (dbService.isNotEmpty && dbService.toLowerCase() != 'holding...') {
      _displayCategory = dbService;
    }
    if (dbTotal != null && dbTotal > 0) {
      _totalPriceNum = dbTotal;
      _displayTotalPrice = 'RM${dbTotal == dbTotal.roundToDouble() ? dbTotal.toInt() : dbTotal.toStringAsFixed(2)}';
    }
    final metaPayMethod = meta['payment_method']?.toString().trim() ?? '';
    if (metaPayMethod.isNotEmpty) _displayPaymentMethod = metaPayMethod;
    final metaPayStatus = meta['payment_status']?.toString().trim() ?? '';
    if (metaPayStatus.isNotEmpty) _displayPaymentStatus = metaPayStatus;

    // Resolve payment hold expiry timestamp for awaiting-payment bookings
    if (_isAwaitingPayment) {
      final expStr = meta['payment_expires_at']?.toString().trim() ?? '';
      final parsedExp = expStr.isNotEmpty ? DateTime.tryParse(expStr)?.toLocal() : null;
      final createdDt = DateTime.tryParse(row['created_at']?.toString() ?? '')?.toLocal();
      _paymentExpiresAt = parsedExp ?? (createdDt?.add(const Duration(minutes: 10))) ?? DateTime.now().add(const Duration(minutes: 10));
      _syncPaymentExpiryTimer();
    } else {
      _paymentExpiryTimer?.cancel();
    }

    if (dateOrTimeChanged && _currentStatus != 'cancelled') {
      _targetDateTime = _parseBookingDateTime(
        dbDate.isNotEmpty ? dbDate : _displayDate,
        dbTime.isNotEmpty ? dbTime : _displayTime,
      );
      _updateTimeLeft();
    }

    final newStatus = _currentStatus.toLowerCase().trim();
    final newPayStatus = (_displayPaymentStatus ?? '').toLowerCase().trim();
    final becameEligible =
        (newStatus != prevStatus || newPayStatus != prevPayStatus) &&
        (newStatus == 'confirmed' ||
            newStatus == 'in_progress' ||
            newStatus == 'checked_in' ||
            newPayStatus == 'paid' ||
            newPayStatus == 'deposit_paid');
    if (becameEligible) {
      Future.microtask(() {
        if (!mounted) return;
        _scheduleCheckinUnlockTimer();
        _fetchSecureCheckinSecrets();
      });
    }
  }

  String? _resolvedBookingDbId;
  DisputeCase? _activeDispute;

  Future<void> _initRealtimeBookingStatusSync() async {
    _resolvedBookingDbId = widget.bookingDbId;
    try {
      Map<String, dynamic>? found;
      if (_resolvedBookingDbId != null && _resolvedBookingDbId!.isNotEmpty) {
        found = await Supabase.instance.client
            .from('bookings')
            .select('id, status, booking_date, booking_time, service_name, total_price, pax, booking_metadata, created_at')
            .eq('id', _resolvedBookingDbId!)
            .maybeSingle();
      } else if (widget.bookingId.isNotEmpty) {
        found = await Supabase.instance.client
            .from('bookings')
            .select('id, status, booking_date, booking_time, service_name, total_price, pax, booking_metadata, created_at')
            .eq('booking_metadata->>booking_id', widget.bookingId)
            .maybeSingle();
      }
      if (found != null && mounted) {
        _resolvedBookingDbId = found['id']?.toString() ?? _resolvedBookingDbId;
        setState(() => _applyBookingRow(found!));
        _scheduleCheckinUnlockTimer();
        _fetchSecureCheckinSecrets();
      }
    } catch (_) {}

    final disp = await DisputeService.fetchDisputeByBooking(
      bookingId: _resolvedBookingDbId,
      bookingRef: widget.bookingId,
    );
    if (mounted && disp != null) {
      setState(() => _activeDispute = disp);
    }

    if (!mounted || _resolvedBookingDbId == null || _resolvedBookingDbId!.isEmpty) return;

    _statusSubscription = Supabase.instance.client
        .from('bookings')
        .stream(primaryKey: ['id'])
        .eq('id', _resolvedBookingDbId!)
        .listen((rows) {
      if (rows.isNotEmpty && mounted) {
        setState(() => _applyBookingRow(rows.first));
      }
    }, onError: (_) {});
  }

  Future<void> _openDisputeMediationRoom() async {
    _activeDispute ??= await DisputeService.fetchDisputeByBooking(
      bookingId: _resolvedBookingDbId ?? widget.bookingDbId,
      bookingRef: widget.bookingId,
    );
    if (!mounted) return;
    if (_activeDispute != null) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DisputeRoomScreen(initialDispute: _activeDispute!),
        ),
      );
      final refreshed = await DisputeService.fetchDisputeByBooking(
        bookingId: _resolvedBookingDbId ?? widget.bookingDbId,
        bookingRef: widget.bookingId,
      );
      if (mounted && refreshed != null) {
        setState(() => _activeDispute = refreshed);
      }
      return;
    }
    await _showDisputeModal();
  }

  @override
  void dispose() {
    _statusSubscription?.cancel();
    _timer?.cancel();
    _paymentExpiryTimer?.cancel();
    _unlockReminderTimer?.cancel();
    super.dispose();
  }

  DateTime _parseBookingDateTime(String dateStr, String timeStr) {
    final now = DateTime.now();
    try {
      final rawDate = dateStr.trim();
      int year = now.year;
      int month = now.month;
      int day = now.day;
      bool hasExplicitYear = false;

      if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(rawDate)) {
        final parts = rawDate.substring(0, 10).split('-');
        year = int.parse(parts[0]);
        month = int.parse(parts[1]);
        day = int.parse(parts[2]);
        hasExplicitYear = true;
      } else {
        // 1. Extract the Day
        final dayMatch = RegExp(r'\d+').firstMatch(rawDate);
        day = dayMatch != null ? int.parse(dayMatch.group(0)!) : now.day;

        // 2. Extract the Month
        final lowerDate = rawDate.toLowerCase();
        const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
        for (int i = 0; i < months.length; i++) {
          if (lowerDate.contains(months[i])) {
            month = i + 1;
            break;
          }
        }

        final yearMatch = RegExp(r'\b(20\d{2})\b').firstMatch(rawDate);
        if (yearMatch != null) {
          year = int.parse(yearMatch.group(1)!);
          hasExplicitYear = true;
        }
      }

      // 3. Handle Year Rollover (only if no explicit 4-digit year was parsed)
      if (!hasExplicitYear && month < now.month - 1) {
        year += 1;
      }

      // 4. Safely Extract the Start Time (handles both "20:00" and "20:00 – 22:00")
      final firstSegment = timeStr.split(RegExp(r'[–\-]')).first.trim();
      final cleanTimeStr = firstSegment.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      bool isPM = cleanTimeStr.contains('pm');
      bool isAM = cleanTimeStr.contains('am');

      final timeParts = cleanTimeStr.replaceAll(RegExp(r'[a-z]'), '').split(':');
      int hour = int.parse(timeParts[0]);
      int minute = timeParts.length > 1 ? int.parse(timeParts[1]) : 0;

      if (isPM && hour < 12) hour += 12;
      if (isAM && hour == 12) hour = 0;

      return DateTime(year, month, day, hour, minute);

    } catch (e) {
      debugPrint("Date Parsing Error: $e");
      // If it fails, fallback to exactly now so you don't get a fake 2-hour countdown
      return now;
    }
  }

  void _updateTimeLeft() {
    if (!mounted) return;
    final now = DateTime.now();

    if (_targetDateTime.isBefore(now)) {
      setState(() {
        _timeLeft = Duration.zero;
        _isPast = true;
      });
      _timer?.cancel();
    } else {
      setState(() {
        _timeLeft = _targetDateTime.difference(now);
        _isPast = false;
      });
    }
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    String days = duration.inDays > 0 ? "${duration.inDays}d " : "";
    String hours = twoDigits(duration.inHours.remainder(24));
    String minutes = twoDigits(duration.inMinutes.remainder(60));
    String seconds = twoDigits(duration.inSeconds.remainder(60));
    return "$days$hours:$minutes:$seconds";
  }

  void _applyShopInfo(Map<String, dynamic> res) {
    if (res['business_phone'] != null) {
      _shopPhoneNumber = res['business_phone']?.toString();
    }
    final rawAddr = (res['address'] ?? '').toString().trim();
    if (rawAddr.isNotEmpty) {
      _shopAddress = rawAddr;
    } else {
      final parts = [
        res['address_line'],
        res['postcode'],
        res['business_city'],
        res['state'],
      ].map((e) => (e ?? '').toString().trim()).where((s) => s.isNotEmpty).toList();
      if (parts.isNotEmpty) _shopAddress = parts.join(', ');
    }
    final lat = (res['latitude'] as num?)?.toDouble() ??
        double.tryParse((res['latitude'] ?? '').toString());
    final lng = (res['longitude'] as num?)?.toDouble() ??
        double.tryParse((res['longitude'] ?? '').toString());
    if (lat != null && lng != null && (lat != 0 || lng != 0)) {
      _shopLat = lat;
      _shopLng = lng;
    }
  }

  Future<void> _fetchShopPhone() async {
    const cols = 'business_phone, address, address_line, postcode, business_city, state, latitude, longitude';
    try {
      if (widget.shopId.isNotEmpty) {
        final res = await Supabase.instance.client
            .from('businesses')
            .select(cols)
            .eq('id', widget.shopId)
            .maybeSingle();
        if (res != null && mounted) {
          setState(() => _applyShopInfo(res));
          return;
        }
      }
      final byName = await Supabase.instance.client
          .from('businesses')
          .select(cols)
          .ilike('business_name', widget.shopName)
          .maybeSingle();
      if (byName != null && mounted) {
        setState(() => _applyShopInfo(byName));
      }
    } catch (e) {
      debugPrint('Error fetching shop phone: $e');
    }
  }

  Future<void> _openShopChat() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('chat.login_required'.tr())),
        );
      }
      return;
    }
    if (widget.shopId.isEmpty) return;
    try {
      final conv = await ChatService.getOrCreateBusinessConversation(
        widget.shopId,
        contextType: 'booking',
        contextId: _resolvedBookingDbId ?? widget.bookingDbId ?? widget.bookingId,
      );
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatThreadScreen(conversation: conv),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('chat.open_chat_failed'.tr())),
        );
      }
    }
  }

  Future<void> _openWhatsAppToShop() async {
    final rawPhone = _shopPhoneNumber ?? '+60123456789';
    String cleanPhone = rawPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanPhone.startsWith('0')) {
      cleanPhone = '6$cleanPhone';
    } else if (!cleanPhone.startsWith('60') && cleanPhone.length >= 9) {
      cleanPhone = '60$cleanPhone';
    }

    final cleanPrice = _displayTotalPrice.trim().toUpperCase().startsWith('RM')
        ? _displayTotalPrice.trim()
        : 'RM ${_displayTotalPrice.trim()}';
    final message = '''
Hai ${widget.shopName}! 
Saya ada tempahan melalui aplikasi *Ngam*:
 *No. Tempahan:* ${widget.bookingId}
 *Perkhidmatan:* $_displayCategory
 *$_providerLabel:* $_displayProvider
 *Tarikh:* $_displayDate
⏰ *Masa:* $_displayTime
 *Jumlah:* $cleanPrice

Boleh saya sahkan tempahan saya? Terima kasih!
''';

    final waUrl = Uri.parse('https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}');
    try {
      if (await canLaunchUrl(waUrl)) {
        await launchUrl(waUrl, mode: LaunchMode.externalApplication);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('booking.whatsapp_error'.tr())),
          );
        }
      }
    } catch (e) {
      debugPrint('Error launching WhatsApp: $e');
    }
  }

  Future<void> _contactOwner() async {
    final rawPhone = _shopPhoneNumber ?? '+60123456789';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Hubungi ${widget.shopName}',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Pilih saluran komunikasi langsung:',
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const HugeIcon(
                    icon: HugeIcons.strokeRoundedWhatsapp,
                    color: Color(0xFF25D366),
                    size: 24,
                  ),
                ),
                title: Text(
                  'WhatsApp Peniaga',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                subtitle: Text('booking.send_to_whatsapp'.tr()),
                trailing: const HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, size: 14),
                onTap: () {
                  Navigator.pop(context);
                  _openWhatsAppToShop();
                },
              ),
              const Divider(height: 16),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const HugeIcon(
                    icon: HugeIcons.strokeRoundedCall02,
                    color: Colors.blue,
                    size: 24,
                  ),
                ),
                title: Text(
                  'Panggilan Telefon',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                subtitle: Text(rawPhone),
                trailing: const HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, size: 14),
                onTap: () async {
                  Navigator.pop(context);
                  final Uri phoneUri = Uri(scheme: 'tel', path: rawPhone.replaceAll(RegExp(r'\s+'), ''));
                  if (await canLaunchUrl(phoneUri)) {
                    await launchUrl(phoneUri);
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openDirections() async {
    final String queryRaw;
    if (_shopLat != null && _shopLng != null) {
      queryRaw = '$_shopLat,$_shopLng';
    } else if (_shopAddress != null && _shopAddress!.isNotEmpty) {
      queryRaw = '${widget.shopName}, ${_shopAddress!}';
    } else {
      queryRaw = widget.shopName;
    }
    final query = Uri.encodeComponent(queryRaw);
    final mapUrl = Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    try {
      if (await canLaunchUrl(mapUrl)) {
        await launchUrl(mapUrl, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('Error opening maps: $e');
    }
  }

  void _showCancellationModal() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    String selectedReason = 'Tersalah pilih tarikh / masa';
    final customReasonCtrl = TextEditingController();
    bool isSubmitting = false;

    final reasons = [
      'Tersalah pilih tarikh / masa',
      'Kecemasan peribadi / Tidak dapat hadir',
      'Peniaga / Staf meminta batal',
      'Perkhidmatan tidak lagi diperlukan',
      'Lain-lain sebab',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, color: Colors.redAccent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Batal Tempahan Slot',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Sila nyatakan sebab pembatalan slot ini. Slot akan dibebaskan dan kedai akan dimaklumkan.',
                style: TextStyle(fontSize: 13, color: isDark ? Colors.white60 : Colors.black54),
              ),
              const SizedBox(height: 16),
              ...reasons.map((r) => RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: r,
                groupValue: selectedReason,
                title: Text(r, style: TextStyle(fontSize: 14, color: isDark ? Colors.white : Colors.black87)),
                activeColor: Colors.redAccent,
                onChanged: (val) {
                  if (val != null) setModalState(() => selectedReason = val);
                },
              )),
              if (selectedReason == 'Lain-lain sebab') ...[
                const SizedBox(height: 8),
                TextField(
                  controller: customReasonCtrl,
                  decoration: InputDecoration(
                    hintText: 'Nyatakan sebab pembatalan...',
                    hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38, fontSize: 13),
                    filled: true,
                    fillColor: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: isSubmitting ? null : () async {
                    setModalState(() => isSubmitting = true);
                    final finalReason = selectedReason == 'Lain-lain sebab' && customReasonCtrl.text.trim().isNotEmpty
                        ? customReasonCtrl.text.trim()
                        : selectedReason;

                    await _executeCancellation(finalReason);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: isSubmitting
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Text('booking.confirm_cancel_refund'.tr(), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _executeCancellation(String reason) async {
    try {
      final db = Supabase.instance.client;
      final user = db.auth.currentUser;
      String? targetId = _resolvedBookingDbId ?? widget.bookingDbId;

      if ((targetId == null || !_uuidRe.hasMatch(targetId)) && widget.bookingId.isNotEmpty) {
        try {
          final found = await db
              .from('bookings')
              .select('id')
              .eq('booking_metadata->>booking_id', widget.bookingId)
              .maybeSingle();
          if (found != null && found['id'] != null) {
            targetId = found['id'].toString();
            _resolvedBookingDbId = targetId;
          }
        } catch (_) {}
      }

      // 1) Prefer server-side RPC `cancel_customer_booking` (enforces strict/moderate/flexible
      //    cancellation policy, restores voucher_usages quota, marks refund_pending if paid, & notifies host)
      bool usedRpc = false;
      bool rpcRefundPending = false;
      if (targetId != null && _uuidRe.hasMatch(targetId)) {
        try {
          final res = await db.rpc(
            'cancel_customer_booking',
            params: {
              'p_booking_id': targetId,
              'p_reason': reason,
            },
          );
          usedRpc = true;
          if (res is Map) {
            final map = Map<String, dynamic>.from(res);
            if (map['success'] != true) {
              final errCode = (map['error'] ?? '').toString().toUpperCase();
              if (errCode.contains('STRICT')) {
                throw Exception('stay_booking_extra.cancel_policy_strict_blocked'.tr());
              }
              if (errCode.contains('MODERATE') || errCode.contains('48')) {
                throw Exception('stay_booking_extra.cancel_policy_moderate_blocked'.tr());
              }
              throw Exception((map['message'] ?? map['error'] ?? 'my_bookings.cancel_order_error'.tr()).toString());
            }
            rpcRefundPending = map['refund_pending'] == true;
          }
        } on PostgrestException catch (pe) {
          // Only fall back to legacy UPDATE if the RPC function does not exist yet
          if (pe.code != 'PGRST202' && pe.code != '42883') {
            final msg = pe.message.toUpperCase();
            if (msg.contains('STRICT')) {
              throw Exception('stay_booking_extra.cancel_policy_strict_blocked'.tr());
            }
            if (msg.contains('MODERATE')) {
              throw Exception('stay_booking_extra.cancel_policy_moderate_blocked'.tr());
            }
            rethrow;
          }
        }
      }

      // 2) Graceful fallback if RPC isn't deployed yet
      if (!usedRpc) {
        Map<String, dynamic> existingMeta = {};
        try {
          final row = (targetId != null && targetId.isNotEmpty)
              ? await db
                  .from('bookings')
                  .select('booking_metadata')
                  .eq('id', targetId)
                  .maybeSingle()
              : await db
                  .from('bookings')
                  .select('booking_metadata')
                  .eq('booking_metadata->>booking_id', widget.bookingId)
                  .maybeSingle();
          if (row != null && row['booking_metadata'] is Map) {
            existingMeta = Map<String, dynamic>.from(row['booking_metadata'] as Map);
          }
        } catch (_) {}

        final bool wasPaid = (existingMeta['payment_status']?.toString().toLowerCase() == 'paid') ||
            (widget.paymentStatus?.toLowerCase() == 'paid');
        rpcRefundPending = wasPaid;

        final updatedMeta = {
          ...existingMeta,
          'booking_id': existingMeta['booking_id'] ?? widget.bookingId,
          'shop_name': existingMeta['shop_name'] ?? widget.shopName,
          'provider_name': existingMeta['provider_name'] ?? widget.providerName,
          'total_price': existingMeta['total_price'] ?? widget.totalPrice,
          'cancellation_reason': reason,
          'cancelled_at': DateTime.now().toIso8601String(),
          'cancelled_by': user?.id,
          if (wasPaid) 'payment_status': 'refund_pending',
        };

        final List<dynamic> updatedRows;
        if (targetId != null && targetId.isNotEmpty) {
          updatedRows = await db.from('bookings').update({
            'status': 'cancelled',
            'booking_metadata': updatedMeta,
          }).eq('id', targetId).select('id');
        } else {
          updatedRows = await db.from('bookings').update({
            'status': 'cancelled',
            'booking_metadata': updatedMeta,
          }).eq('booking_metadata->>booking_id', widget.bookingId).select('id');
        }
        if (updatedRows.isEmpty) {
          throw Exception('my_bookings.cancel_order_error'.tr());
        }
      }

      if (mounted) {
        setState(() {
          _currentStatus = 'cancelled';
          if (rpcRefundPending) {
            _displayPaymentStatus = 'refund_pending';
          }
        });
        showGlassToast(
          context,
          rpcRefundPending
              ? 'stay_booking_extra.cancel_refund_pending'.tr()
              : 'my_bookings.cancel_order_success'.tr(),
          type: GlassToastType.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showGlassToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    }
  }

  Future<void> _showDisputeModal() async {
    if (_activeDispute != null || _currentStatus == 'disputed') {
      await _openDisputeMediationRoom();
      return;
    }

    final targetId = _resolvedBookingDbId ?? widget.bookingDbId;
    final price = double.tryParse(widget.totalPrice.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;

    final dispute = await showOpenDisputeSheet(
      context: context,
      targetType: 'booking',
      bookingId: targetId,
      bookingRef: widget.bookingId,
      businessId: widget.shopId,
      businessName: widget.shopName,
      totalAmount: price,
      itemSummary: '${widget.category} • ${widget.providerName}',
    );

    if (dispute != null && mounted) {
      setState(() {
        _activeDispute = dispute;
        _currentStatus = 'disputed';
      });
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DisputeRoomScreen(initialDispute: dispute),
        ),
      );
      final refreshed = await DisputeService.fetchDisputeByBooking(
        bookingId: targetId,
        bookingRef: widget.bookingId,
      );
      if (mounted && refreshed != null) {
        setState(() => _activeDispute = refreshed);
      }
    }
  }

  String get _formattedDisplayTimeWithDuration {
    final range = (_rawBookingMeta['time_range'] ?? '').toString().trim();
    final baseTime = range.isNotEmpty ? range : _displayTime;
    final durHrs = (_rawBookingMeta['duration_hours'] as num?)?.toDouble() ?? 0.0;
    final durMins = (_rawBookingMeta['estimated_duration_mins'] as num?)?.toInt() ?? 0;
    if (durHrs > 0) {
      final hStr = durHrs == durHrs.roundToDouble()
          ? durHrs.toInt().toString()
          : durHrs.toStringAsFixed(1);
      return '$baseTime · ${'booking.hours_unit'.tr(args: [hStr])}';
    }
    if (durMins > 0 && range.isNotEmpty) {
      return '$baseTime · ${durMins}m';
    }
    return baseTime;
  }

  String get _providerLabel {
    if (_isStayBooking) {
      return _isPetHotelBooking
          ? 'stay_booking_extra.cabin_unit_label'.tr()
          : 'stay_booking_extra.room_unit_label'.tr();
    }
    if ((_rawBookingMeta['court_id'] ?? '').toString().trim().isNotEmpty ||
        (_rawBookingMeta['court_name'] ?? '').toString().trim().isNotEmpty ||
        (_rawBookingMeta['booking_type'] ?? '').toString().toLowerCase() == 'facility') {
      return 'booking.provider_court'.tr();
    }
    final cat = _displayCategory.toLowerCase();
    if (cat.contains('hotel') || cat.contains('homestay') || cat.contains('resort') || cat.contains('chalet') || cat.contains('stay') || cat.contains('bilik') || cat.contains('penginapan')) {
      return 'stay_booking_extra.room_unit_label'.tr();
    }
    if (cat.contains('food') || cat.contains('restaurant') || cat.contains('cafe') || cat.contains('makan') || cat.contains('fnb') || cat.contains('dining')) {
      return 'booking.provider_dining'.tr();
    }
    if (cat.contains('auto') || cat.contains('workshop') || cat.contains('bengkel') || cat.contains('wash') || cat.contains('tyre')) {
      return 'booking.provider_automotive'.tr();
    }
    if (cat.contains('health') || cat.contains('clinic') || cat.contains('klinik') || cat.contains('dental') || cat.contains('farmasi')) {
      return 'booking.provider_health'.tr();
    }
    if (cat.contains('court') ||
        cat.contains('sport') ||
        cat.contains('badminton') ||
        cat.contains('futsal') ||
        cat.contains('pickleball') ||
        cat.contains('padel') ||
        cat.contains('tennis') ||
        cat.contains('squash') ||
        cat.contains('kemudahan')) {
      return 'booking.provider_court'.tr();
    }
    if (cat.contains('salon') || cat.contains('spa') || cat.contains('beauty') || cat.contains('facial') || cat.contains('massage') || cat.contains('urut')) {
      return 'booking.provider_beauty'.tr();
    }
    if (cat.contains('retail') || cat.contains('runcit') || cat.contains('butik') || cat.contains('boutique') || cat.contains('fashion')) {
      return 'booking.provider_retail'.tr();
    }
    return 'booking.provider_general'.tr();
  }

  Future<void> _shareTicketToWhatsApp() async {
    final String itemType = _providerLabel;
    final String displayPrice = _displayTotalPrice.startsWith('RM') ? _displayTotalPrice : 'RM $_displayTotalPrice';
    final String displayRef = NgamRef.isValid(widget.bookingId)
        ? widget.bookingId.replaceAll('#', '').toUpperCase()
        : NgamRef.booking(_resolvedBookingDbId ?? widget.bookingDbId ?? widget.bookingId);

    final text = '''
*NGAM — RESIT TEMPAHAN DIGITAL*
--------------------------------
*No. Tempahan:* #$displayRef
*Kedai:* ${widget.shopName}
*Kategori:* $_displayCategory
*$itemType:* $_displayProvider
*Tarikh:* $_displayDate
*Masa:* $_formattedDisplayTimeWithDuration
*Jumlah:* $displayPrice
*Status:* ${_currentStatus.toUpperCase()}

Disahkan melalui aplikasi *Ngam*.
''';
    final url = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('Error launching WhatsApp: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final bool isCancelledNow = widget.isCancelled ||
        _currentStatus == 'cancelled' ||
        _currentStatus == 'rejected' ||
        _currentStatus == 'declined';

    final String qrData = "ID:${widget.bookingId}|SHOP:${widget.shopName}|PROV:$_displayProvider|DATE:$_displayDate|TIME:$_displayTime";

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
        body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                // --- SCROLLABLE TICKET AREA ---
                Expanded(
                  child: SingleChildScrollView(
                    //  FIX: Added bottom: 40 padding so it doesn't get stuck behind buttons
                    padding: const EdgeInsets.only(left: 20, right: 20, top: 68, bottom: 40),
              physics: const BouncingScrollPhysics(),
              child: Column(
                children: [
                  if (isCancelledNow)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, color: Colors.redAccent, size: 16),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'booking.ticket_cancelled_banner'.tr(),
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: isDark ? Colors.redAccent : Colors.red.shade700),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_currentStatus == 'disputed')
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade900.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade600.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          HugeIcon(icon: HugeIcons.strokeRoundedAlert02, color: Colors.amber.shade400, size: 16),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'booking.ticket_disputed_banner'.tr(),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.amber.shade400,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_isAwaitingPayment) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.10),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.40),
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const HugeIcon(
                                  icon: HugeIcons.strokeRoundedClock01,
                                  color: Color(0xFFF59E0B),
                                  size: 14,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'order_status.awaiting_payment_countdown'.tr(args: [
                                    '${(_paymentRemainingSeconds ~/ 60).toString().padLeft(2, '0')}:${(_paymentRemainingSeconds % 60).toString().padLeft(2, '0')}',
                                  ]),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFF59E0B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'order_status.status_awaiting_payment_title'.tr(),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'booking.awaiting_payment_desc'.tr(),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: isDark ? Colors.white70 : const Color(0xFF475569),
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _resumeBookingPayment,
                              icon: const HugeIcon(
                                icon: HugeIcons.strokeRoundedWallet02,
                                color: Colors.white,
                                size: 18,
                              ),
                              label: Text(
                                'order_status.pay_now_btn'.tr(args: [_displayTotalPrice]),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: Colors.white,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFF59E0B),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ]
                  else ...[
                    //  LIVE STATUS STEP TRACKER CARD
                    _buildLiveStatusTrackerCard(context, isDark),
                    const SizedBox(height: 10),

                    if (_currentStatus.toLowerCase() == 'in_progress' ||
                        _currentStatus.toLowerCase() == 'checked_in' ||
                        _currentStatus.toLowerCase() == 'preparing')
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF8B5CF6).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFF8B5CF6).withValues(alpha: 0.42),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                              color: Color(0xFF8B5CF6),
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _isStayBooking
                                    ? 'booking.banner_currently_checked_in'.tr()
                                    : 'booking.banner_session_in_progress'.tr(),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: isDark
                                      ? const Color(0xFFC4B5FD)
                                      : const Color(0xFF6D28D9),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (_currentStatus.toLowerCase() != 'completed' &&
                        _currentStatus.toLowerCase() != 'no_show')
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: _isPast
                              ? Colors.green.withValues(alpha: 0.12)
                              : Colors.blue.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _isPast ? Colors.green.withValues(alpha: 0.4) : Colors.blue.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            HugeIcon(
                              icon: _isPast ? HugeIcons.strokeRoundedTickDouble01 : HugeIcons.strokeRoundedTime02,
                              color: _isPast ? Colors.green : Colors.blue,
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _isPast
                                    ? l10n.ticketCountdownPast
                                    : l10n.ticketCountdownStartsIn(_formatDuration(_timeLeft)),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: _isPast
                                      ? (isDark ? Colors.greenAccent : Colors.green.shade700)
                                      : (isDark ? Colors.blueAccent : Colors.blue.shade700),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],

                  // 1. CHECK-IN QR CODE CARD (hidden when cancelled, completed, no_show, or awaiting payment)
                  if (!isCancelledNow &&
                      !_isAwaitingPayment &&
                      _currentStatus.toLowerCase() != 'completed' &&
                      _currentStatus.toLowerCase() != 'no_show') ...[
                    Builder(
                      builder: (context) {
                        final displayRef = NgamRef.isValid(widget.bookingId)
                            ? widget.bookingId.replaceAll('#', '').toUpperCase()
                            : NgamRef.booking(_resolvedBookingDbId ?? widget.bookingDbId ?? widget.bookingId);
                        final hasGuide = _checkinConfig.isNotEmpty;
                        final showGuideTab = hasGuide && _checkinCardTab == 0;

                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : const Color(0xFFE2E8F0),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              // Combined 2-Tab Pill Switcher (Panduan & Akses | Kod QR)
                              if (hasGuide) ...[
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => setState(() => _checkinCardTab = 0),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 180),
                                            padding: const EdgeInsets.symmetric(vertical: 9),
                                            decoration: BoxDecoration(
                                              color: _checkinCardTab == 0
                                                  ? (isDark ? const Color(0xFF8B5CF6) : const Color(0xFF7C3AED))
                                                  : Colors.transparent,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                HugeIcon(
                                                  icon: HugeIcons.strokeRoundedKey01,
                                                  size: 14,
                                                  color: _checkinCardTab == 0
                                                      ? Colors.white
                                                      : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  'checkin_guide.tab_guide'.tr(),
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: _checkinCardTab == 0
                                                        ? Colors.white
                                                        : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => setState(() => _checkinCardTab = 1),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 180),
                                            padding: const EdgeInsets.symmetric(vertical: 9),
                                            decoration: BoxDecoration(
                                              color: _checkinCardTab == 1
                                                  ? (isDark ? const Color(0xFF8B5CF6) : const Color(0xFF7C3AED))
                                                  : Colors.transparent,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                HugeIcon(
                                                  icon: HugeIcons.strokeRoundedQrCode,
                                                  size: 14,
                                                  color: _checkinCardTab == 1
                                                      ? Colors.white
                                                      : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  'checkin_guide.tab_qr'.tr(),
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: _checkinCardTab == 1
                                                        ? Colors.white
                                                        : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],

                              if (showGuideTab)
                                _buildCheckinGuideContent(isDark)
                              else ...[
                                Text(
                                  'booking.checkin_qr_title'.tr(),
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'booking.checkin_qr_desc'.tr(),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.08),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: QrImageView(
                                    data: qrData,
                                    version: QrVersions.auto,
                                    size: 160.0,
                                    backgroundColor: Colors.white,
                                    eyeStyle: const QrEyeStyle(
                                      eyeShape: QrEyeShape.square,
                                      color: Colors.black87,
                                    ),
                                    dataModuleStyle: const QrDataModuleStyle(
                                      dataModuleShape: QrDataModuleShape.square,
                                      color: Colors.black87,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(ClipboardData(text: displayRef));
                                    showGlassToast(
                                      context,
                                      'order_status.copy_ref_success'.tr(),
                                      icon: HugeIcons.strokeRoundedCopy01,
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                    color: (isDark ? const Color(0xFF22D3EE) : const Color(0xFF0284C7))
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        displayRef,
                                        style: TextStyle(
                                          color: isDark
                                              ? const Color(0xFF22D3EE)
                                              : const Color(0xFF0284C7),
                                          fontWeight: FontWeight.w900,
                                          fontSize: 12,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      HugeIcon(
                                        icon: HugeIcons.strokeRoundedCopy01,
                                        size: 13,
                                        color: isDark ? Colors.white60 : Colors.black45,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                  ],

                  // 2. UNIVERSAL BOOKING & PAYMENT DETAILS CARD (1:1 OrderStatusTrackerScreen Template)
                  Builder(
                    builder: (context) {
                      final displayRef = NgamRef.isValid(widget.bookingId)
                          ? widget.bookingId.replaceAll('#', '').toUpperCase()
                          : NgamRef.booking(_resolvedBookingDbId ?? widget.bookingDbId ?? widget.bookingId);
                      final formattedCategory = NgamCategoryCatalog.formatShopLabel({
                        'category': _displayCategory,
                        'business_type': _displayCategory,
                      });
                      final payStatusLower = (_displayPaymentStatus ?? '').toLowerCase();
                      final bool isPaid = payStatusLower == 'paid';
                      final bool isDepositPaid = payStatusLower == 'deposit_paid';
                      final int depCents =
                          (_rawBookingMeta['deposit_paid_cents'] as num?)?.toInt() ?? 0;
                      final int balCents =
                          (_rawBookingMeta['balance_due_cents'] as num?)?.toInt() ?? 0;
                      final String courtSpecs =
                          (_rawBookingMeta['court_specs'] ?? '').toString().trim();
                      final List<Map<String, dynamic>> rentedEquipment =
                          (_rawBookingMeta['rented_equipment'] is List)
                              ? (_rawBookingMeta['rented_equipment'] as List)
                                  .whereType<Map>()
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList()
                              : const [];
                      final String payStatusLabel = isPaid
                          ? 'booking.status_paid'.tr()
                          : (isDepositPaid
                              ? 'booking.status_deposit_paid'.tr()
                              : (_isAwaitingPayment
                                  ? 'booking.status_awaiting_payment'.tr()
                                  : (_currentStatus.toLowerCase() == 'completed'
                                      ? 'booking.status_unpaid'.tr()
                                      : 'booking.status_pay_at_counter'.tr())));
                      final String payMethodLabel =
                          (_displayPaymentMethod != null && _displayPaymentMethod!.trim().isNotEmpty)
                              ? PaymentMethodFormatter.format(_displayPaymentMethod)
                              : 'booking.pay_counter_title'.tr();
                      final String rawNote = (_rawBookingMeta['notes'] ?? _rawBookingMeta['customer_notes'] ?? '')
                          .toString()
                          .replaceAll(RegExp(r'\[.*?\]'), '')
                          .trim();
                      final Color accentRef =
                          isDark ? const Color(0xFF22D3EE) : const Color(0xFF0284C7);

                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : const Color(0xFFE2E8F0),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Header: Title + Equal-Height Quick Action Pills (1:1 Order Details)
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 10,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(7),
                                        decoration: BoxDecoration(
                                          color: accentRef.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: HugeIcon(
                                          icon: HugeIcons.strokeRoundedInvoice02,
                                          color: accentRef,
                                          size: 16,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        'booking.booking_details_title'.tr(),
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      if (widget.shopId.isNotEmpty)
                                        GestureDetector(
                                          onTap: _openShopChat,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF42A5F5).withValues(alpha: 0.14),
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(
                                                color: const Color(0xFF42A5F5).withValues(alpha: 0.35),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const HugeIcon(
                                                  icon: HugeIcons.strokeRoundedChatting01,
                                                  color: Color(0xFF42A5F5),
                                                  size: 14,
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  'store.chat_shop'.tr(),
                                                  style: const TextStyle(
                                                    color: Color(0xFF42A5F5),
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      GestureDetector(
                                        onTap: _contactOwner,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF25D366).withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: const Color(0xFF25D366).withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const HugeIcon(
                                                icon: HugeIcons.strokeRoundedWhatsapp,
                                                color: Color(0xFF25D366),
                                                size: 14,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                'order_status.contact_shop'.tr(),
                                                style: const TextStyle(
                                                  color: Color(0xFF25D366),
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: _openDirections,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF818CF8).withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: const Color(0xFF818CF8).withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const HugeIcon(
                                                icon: HugeIcons.strokeRoundedDirections01,
                                                color: Color(0xFF818CF8),
                                                size: 14,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                'booking.directions_btn'.tr(),
                                                style: const TextStyle(
                                                  color: Color(0xFF818CF8),
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // 1. No. Rujukan Tempahan (NO # prefix!)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  l10n.ticketBookingId,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(ClipboardData(text: displayRef));
                                    showGlassToast(
                                      context,
                                      'order_status.copy_ref_success'.tr(),
                                      icon: HugeIcons.strokeRoundedCopy01,
                                    );
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: accentRef.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          displayRef,
                                          style: TextStyle(
                                            color: accentRef,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 12,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      HugeIcon(
                                        icon: HugeIcons.strokeRoundedCopy01,
                                        size: 14,
                                        color: isDark ? Colors.white54 : Colors.black45,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                            if (_bookingCreatedAt != null) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'booking.booked_at_label'.tr(),
                                DateFormat('dd MMM yyyy, hh:mm a').format(_bookingCreatedAt!),
                                isDark,
                              ),
                            ],

                            _thinDivider(isDark),
                            _buildDetailRow(
                              'booking.payment_status_label'.tr(),
                              payStatusLabel,
                              isDark,
                              isSuccess: isPaid || isDepositPaid,
                              isHighlight: !isPaid && !isDepositPaid,
                            ),

                            _thinDivider(isDark),
                            _buildDetailRow(
                              'booking.payment_method_label'.tr(),
                              payMethodLabel,
                              isDark,
                            ),

                            _thinDivider(isDark),
                            _buildDetailRow(
                              'order_status.store_label'.tr(),
                              widget.shopName,
                              isDark,
                            ),

                            if (_shopAddress != null && _shopAddress!.isNotEmpty) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'order_status.store_address'.tr(),
                                _shopAddress!,
                                isDark,
                              ),
                            ],

                            if (formattedCategory.isNotEmpty) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'booking.service_label'.tr(),
                                formattedCategory,
                                isDark,
                              ),
                            ],

                            if (_displayProvider.trim().isNotEmpty) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                _providerLabel,
                                _displayProvider,
                                isDark,
                              ),
                            ],

                            if (courtSpecs.isNotEmpty) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'booking.court_specs_label'.tr(),
                                courtSpecs,
                                isDark,
                              ),
                            ],

                            if (rentedEquipment.isNotEmpty) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'booking.equipment_rental_title'.tr(),
                                rentedEquipment
                                    .map((e) => '${e['name']} ×${e['qty'] ?? 1}')
                                    .join(', '),
                                isDark,
                              ),
                            ],

                            if (_isStayBooking) ...(() {
                              final rawIn = (_rawBookingMeta['check_in_date'] ?? _rawBookingDate ?? '').toString().trim();
                              final rawOut = (_rawBookingMeta['check_out_date'] ?? '').toString().trim();
                              final parsedIn = rawIn.isNotEmpty ? DateTime.tryParse(rawIn) : null;
                              DateTime? parsedOut = rawOut.isNotEmpty ? DateTime.tryParse(rawOut) : null;
                              final nightsMeta = int.tryParse((_rawBookingMeta['nights_count'] ?? '').toString()) ?? 0;
                              if (parsedOut == null && parsedIn != null && nightsMeta > 0) {
                                parsedOut = parsedIn.add(Duration(days: nightsMeta));
                              }
                              final effNights = nightsMeta > 0
                                  ? nightsMeta
                                  : (parsedIn != null && parsedOut != null && parsedOut.isAfter(parsedIn)
                                      ? parsedOut.difference(parsedIn).inDays
                                      : 1);
                              final roomsCount = int.tryParse((_rawBookingMeta['rooms_count'] ?? '1').toString()) ?? 1;
                              final paxCount = int.tryParse((_rawBookingMeta['pax'] ?? '').toString()) ?? 0;
                              final checkInStr = parsedIn != null
                                  ? '${DateFormat('EEE, d MMM yyyy').format(parsedIn)} • $_displayTime'
                                  : '$_displayDate • $_displayTime';
                              final checkOutTime = (_matchedStayRoom?['check_out_time'] ?? '12:00').toString().trim();
                              final checkOutStr = parsedOut != null
                                  ? '${DateFormat('EEE, d MMM yyyy').format(parsedOut)} • ${checkOutTime.isNotEmpty ? checkOutTime : '12:00'}'
                                  : null;
                              final voucherCode = (_rawBookingMeta['voucher_code'] ?? '').toString().trim();
                              final discountVal = (_rawBookingMeta['discount_amount'] as num?)?.toDouble() ??
                                  double.tryParse((_rawBookingMeta['discount_amount'] ?? '').toString()) ??
                                  0.0;
                              final depositRaw = (_rawBookingMeta['security_deposit'] ?? '').toString().trim();
                              final depositVal = double.tryParse(depositRaw.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                              final stayEta = (_rawBookingMeta['stay_eta'] ?? '').toString().trim();
                              final vehiclePlate = (_rawBookingMeta['stay_guest_vehicle_plate'] ?? '').toString().trim();
                              final stayAdults = int.tryParse((_rawBookingMeta['stay_adults'] ?? '').toString()) ?? 0;
                              final stayChildren = int.tryParse((_rawBookingMeta['stay_children'] ?? '').toString()) ?? 0;
                              final petProfiles = PetProfileSummaryCard.parseFromMetadata(_rawBookingMeta);
                              final petEmergPhone = (_rawBookingMeta['pet_emergency_contact'] ?? '').toString().trim();
                              final petVet = (_rawBookingMeta['pet_preferred_vet'] ?? '').toString().trim();
                              final isPet = _isPetHotelBooking;
                              String fmtRm(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

                              return <Widget>[
                                _thinDivider(isDark),
                                _buildDetailRow(
                                  isPet
                                      ? 'stay_booking_extra.dropoff_label'.tr()
                                      : 'stay_booking_extra.check_in_label'.tr(),
                                  checkInStr,
                                  isDark,
                                  isHighlight: true,
                                ),
                                if (checkOutStr != null) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    isPet
                                        ? 'stay_booking_extra.pickup_label'.tr()
                                        : 'stay_booking_extra.check_out_label'.tr(),
                                    checkOutStr,
                                    isDark,
                                  ),
                                ],
                                _thinDivider(isDark),
                                _buildDetailRow(
                                  'stay_booking_extra.nights_label'.tr(),
                                  'booking.nights_unit'.tr(args: ['$effNights']),
                                  isDark,
                                ),
                                _thinDivider(isDark),
                                _buildDetailRow(
                                  isPet
                                      ? 'stay_booking_extra.cabins_label'.tr()
                                      : 'stay_booking_extra.rooms_label'.tr(),
                                  isPet
                                      ? 'stay_booking_extra.cabins_count_badge'.tr(args: ['$roomsCount'])
                                      : 'stay_booking_extra.rooms_count_badge'.tr(args: ['$roomsCount']),
                                  isDark,
                                ),
                                if (paxCount > 0) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    isPet
                                        ? 'stay_booking_extra.pets_label'.tr()
                                        : 'stay_booking_extra.guests_label'.tr(),
                                    isPet
                                        ? 'stay_booking_extra.pets_short'.tr(args: ['$paxCount'])
                                        : (stayChildren > 0 && stayAdults > 0
                                            ? 'stay_booking_extra.adults_children_summary'
                                                .tr(args: ['$stayAdults', '$stayChildren'])
                                            : 'stay_booking_extra.guests_short'.tr(args: ['$paxCount'])),
                                    isDark,
                                  ),
                                ],
                                if (stayEta.isNotEmpty) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    isPet
                                        ? 'stay_booking_extra.pet_eta_label'.tr()
                                        : 'stay_booking_extra.eta_label'.tr(),
                                    stayEta,
                                    isDark,
                                  ),
                                ],
                                if (!isPet && vehiclePlate.isNotEmpty) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    'stay_booking_extra.vehicle_plate_label'.tr(),
                                    vehiclePlate,
                                    isDark,
                                  ),
                                ],
                                if (discountVal > 0) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    voucherCode.isNotEmpty
                                        ? '${'stay_booking_extra.voucher_discount_label'.tr()} ($voucherCode)'
                                        : 'stay_booking_extra.voucher_discount_label'.tr(),
                                    '-RM${fmtRm(discountVal)}',
                                    isDark,
                                  ),
                                ],
                                if (depositVal > 0) ...[
                                  _thinDivider(isDark),
                                  _buildDetailRow(
                                    'stay_booking_extra.security_deposit_checkout'.tr(),
                                    'RM${fmtRm(depositVal)} (${_securityDepositStatus == 'collected' ? 'stay_booking_extra.sec_dep_status_collected'.tr() : (_securityDepositStatus == 'refunded' ? 'stay_booking_extra.sec_dep_status_refunded'.tr() : (_securityDepositStatus == 'forfeited' ? 'stay_booking_extra.sec_dep_status_forfeited'.tr() : 'stay_booking_extra.security_deposit_pay_property'.tr()))})',
                                    isDark,
                                  ),
                                ],
                                if (petProfiles.isNotEmpty) ...[
                                  _thinDivider(isDark),
                                  PetProfileSummaryCard(
                                    pets: petProfiles,
                                    emergencyPhone: petEmergPhone,
                                    preferredVet: petVet,
                                    isDark: isDark,
                                  ),
                                ],
                              ];
                            })() else ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                l10n.ticketDate,
                                _displayDate,
                                isDark,
                              ),

                              _thinDivider(isDark),
                              _buildDetailRow(
                                l10n.ticketTime,
                                _formattedDisplayTimeWithDuration,
                                isDark,
                                isHighlight: true,
                              ),
                              if (PetProfileSummaryCard.parseFromMetadata(_rawBookingMeta).isNotEmpty) ...[
                                _thinDivider(isDark),
                                PetProfileSummaryCard(
                                  pets: PetProfileSummaryCard.parseFromMetadata(_rawBookingMeta),
                                  emergencyPhone:
                                      (_rawBookingMeta['pet_emergency_contact'] ?? '').toString().trim(),
                                  preferredVet:
                                      (_rawBookingMeta['pet_preferred_vet'] ?? '').toString().trim(),
                                  isDark: isDark,
                                ),
                              ],
                            ],

                            if (rawNote.isNotEmpty) ...[
                              _thinDivider(isDark),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: isDark ? 0.08 : 0.06),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.amber.withValues(alpha: isDark ? 0.22 : 0.16),
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    HugeIcon(
                                      icon: HugeIcons.strokeRoundedNote,
                                      size: 14,
                                      color: Colors.amber[700] ?? Colors.amber,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'order_status.customer_notes'.tr(),
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            rawNote,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isDark ? Colors.white70 : const Color(0xFF334155),
                                              height: 1.3,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],

                            if (isDepositPaid || depCents > 0) ...[
                              _thinDivider(isDark),
                              _buildDetailRow(
                                'booking.deposit_paid_label'.tr(),
                                'RM${(depCents / 100.0).toStringAsFixed(2)}',
                                isDark,
                                isSuccess: true,
                              ),
                              if (balCents > 0) ...[
                                const SizedBox(height: 6),
                                _buildDetailRow(
                                  'booking.balance_at_shop_label'.tr(),
                                  'RM${(balCents / 100.0).toStringAsFixed(2)}',
                                  isDark,
                                  isHighlight: true,
                                ),
                              ],
                            ],

                            const SizedBox(height: 14),
                            Divider(
                              height: 1,
                              color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                            ),
                            const SizedBox(height: 14),

                            // Grand Total Row (1:1 Order Details)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  isPaid ? l10n.ticketTotalPaid : 'booking.grand_total'.tr(),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  _displayTotalPrice,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 16),

                  // 3. CLEAN FULL-WIDTH ACTION BUTTONS (1:1 OrderStatusTrackerScreen — Zero Overflow!)
                  if (isCancelledNow)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => BookingsView(
                                shopId: widget.shopId,
                                shopName: widget.shopName,
                                category: widget.category,
                                shopImage: widget.shopImage,
                              ),
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2196F3),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(
                          'booking.book_again'.tr(),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                    )
                  else if (_currentStatus == 'completed')
                    SizedBox(
                      width: double.infinity,
                      child: _hasReviewedThisBooking
                          ? Container(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                                    size: 18,
                                    color: Color(0xFF10B981),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'review.reviewed_badge'.tr(),
                                    style: const TextStyle(
                                      color: Color(0xFF10B981),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ElevatedButton.icon(
                              onPressed: () async {
                                final uuid = _resolvedBookingUuid;
                                if (uuid == null || widget.shopId.trim().isEmpty) {
                                  showGlassToast(
                                    context,
                                    'review.err_not_completed'.tr(),
                                    isError: true,
                                  );
                                  return;
                                }
                                final roomName =
                                    (_rawBookingMeta['room_name'] ?? '').toString().trim();
                                final nights = int.tryParse(
                                      (_rawBookingMeta['nights_count'] ?? '').toString(),
                                    ) ??
                                    1;
                                final tx = ReviewableTransaction(
                                  kind: _isStayBooking ? 'stay' : 'booking',
                                  bookingId: uuid,
                                  title: roomName.isNotEmpty
                                      ? roomName
                                      : (_displayCategory.isNotEmpty
                                          ? _displayCategory
                                          : widget.shopName),
                                  roomId: (_rawBookingMeta['room_id'] ?? '').toString().trim(),
                                  roomName: roomName,
                                  date: _parseBookingDate(_rawBookingDate ?? _displayDate),
                                  nights: _isStayBooking ? nights : null,
                                  shortRef: widget.bookingId,
                                );
                                final ok = await VerifiedReviewSheet.show(
                                  context,
                                  businessId: widget.shopId,
                                  businessName: widget.shopName,
                                  eligibleItems: [tx],
                                );
                                if (ok && mounted) {
                                  setState(() => _hasReviewedThisBooking = true);
                                }
                              },
                              icon: const HugeIcon(
                                icon: HugeIcons.strokeRoundedStar,
                                size: 18,
                                color: Colors.white,
                              ),
                              label: Text(
                                _isStayBooking
                                    ? 'review.write_stay_review_btn'.tr()
                                    : 'booking.give_review'.tr(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber.shade700,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                    )
                  else if (_currentStatus != 'disputed')
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _showCancellationModal,
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedCancel01,
                          size: 16,
                          color: Color(0xFFEF4444),
                        ),
                        label: Text(
                          'booking.cancel_this_booking'.tr(),
                          style: const TextStyle(
                            color: Color(0xFFEF4444),
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0xFFEF4444).withValues(alpha: isDark ? 0.08 : 0.05),
                          side: BorderSide(
                            color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),

                  if (!isCancelledNow) ...[
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton.icon(
                        onPressed: _openDisputeMediationRoom,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: HugeIcon(
                          icon: (_currentStatus == 'disputed' || _activeDispute != null)
                              ? HugeIcons.strokeRoundedShield01
                              : HugeIcons.strokeRoundedAlert02,
                          color: Colors.orangeAccent,
                          size: 14,
                        ),
                        label: Text(
                          (_currentStatus == 'disputed' || _activeDispute != null)
                              ? 'dispute.open_mediation_room'.tr()
                              : 'booking.report_dispute'.tr(),
                          style: const TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
            FloatingTopBar(
              isDark: isDark,
              fallbackRoute: '/customer-home',
              leading: GlassNavButton.back(
                context: context,
                isDark: isDark,
                fallbackRoute: '/customer-home',
                size: 44,
                iconSize: 20,
              ),
              title: widget.shopName,
              subtitle: 'booking.ticket_subtitle'.tr(),
              actions: [
                GlassNavButton(
                  icon: HugeIcons.strokeRoundedMoreHorizontal,
                  isDark: isDark,
                  size: 44,
                  iconSize: 20,
                  onTap: () => _showGlassMoreMenu(isDark),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }

  void _showGlassMoreMenu(bool isDark) {
    final bool canCancel =
        _currentStatus != 'cancelled' && _currentStatus != 'completed' && _currentStatus != 'disputed';
    final bool canDispute = _currentStatus != 'cancelled';

    showGlassPopoverMenu(
      context: context,
      topOffset: MediaQuery.paddingOf(context).top + 64.0,
      menuWidth: 215.0,
      isDark: isDark,
      items: [
        GlassPopoverMenuItem(
          icon: HugeIcons.strokeRoundedShare01,
          iconColor: Colors.blueAccent,
          label: 'booking.share_slip'.tr(),
          onTap: _shareTicketToWhatsApp,
        ),
        if (canDispute)
          GlassPopoverMenuItem(
            icon: (_currentStatus == 'disputed' || _activeDispute != null)
                ? HugeIcons.strokeRoundedShield01
                : HugeIcons.strokeRoundedAlert02,
            iconColor: Colors.orangeAccent,
            label: (_currentStatus == 'disputed' || _activeDispute != null)
                ? 'dispute.open_mediation_room'.tr()
                : 'booking.report_dispute'.tr(),
            onTap: _showDisputeModal,
          ),
        if (canCancel)
          GlassPopoverMenuItem(
            icon: HugeIcons.strokeRoundedCancel01,
            iconColor: Colors.redAccent,
            textColor: Colors.redAccent,
            label: 'booking.cancel_booking'.tr(),
            onTap: _showCancellationModal,
          ),
      ],
    );
  }

  Widget _thinDivider(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Divider(
        height: 1,
        color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
      ),
    );
  }

  Widget _buildDetailRow(
    String title,
    String value,
    bool isDark, {
    bool isSuccess = false,
    bool isHighlight = false,
  }) {
    final Color valueColor = isSuccess
        ? const Color(0xFF10B981)
        : (isHighlight
            ? (isDark ? const Color(0xFF22D3EE) : const Color(0xFF0284C7))
            : (isDark ? Colors.white : const Color(0xFF0F172A)));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white54 : const Color(0xFF64748B),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13,
              fontWeight: (isSuccess || isHighlight) ? FontWeight.w800 : FontWeight.w600,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveStatusTrackerCard(BuildContext context, bool isDark) {
    Color statusColor;
    dynamic statusIcon;
    String statusTitle;
    String statusSubtitle;
    int currentStepIndex;

    switch (_currentStatus.toLowerCase()) {
      case 'pending':
        statusColor = const Color(0xFFF59E0B);
        statusIcon = HugeIcons.strokeRoundedTime02;
        statusTitle = 'booking.tracker_pending_title'.tr();
        statusSubtitle = 'booking.tracker_pending_sub'.tr();
        currentStepIndex = 0;
        break;
      case 'preparing':
      case 'in_progress':
      case 'checked_in':
        statusColor = const Color(0xFF8B5CF6);
        statusIcon = _isStayBooking
            ? HugeIcons.strokeRoundedKey01
            : HugeIcons.strokeRoundedHourglass;
        statusTitle = _isStayBooking
            ? 'booking.tracker_stay_checked_in_title'.tr()
            : 'booking.tracker_in_progress_title'.tr();
        statusSubtitle = _isStayBooking
            ? 'booking.tracker_stay_checked_in_sub'.tr()
            : 'booking.tracker_in_progress_sub'.tr();
        currentStepIndex = 2;
        break;
      case 'ready':
        statusColor = const Color(0xFF10B981);
        statusIcon = HugeIcons.strokeRoundedShoppingCart02;
        statusTitle = 'booking.tracker_ready_title'.tr();
        statusSubtitle = 'booking.tracker_ready_sub'.tr();
        currentStepIndex = 2;
        break;
      case 'completed':
        statusColor = const Color(0xFF10B981);
        statusIcon = HugeIcons.strokeRoundedTickDouble01;
        statusTitle = _isStayBooking
            ? 'booking.tracker_stay_completed_title'.tr()
            : 'booking.tracker_completed_title'.tr();
        statusSubtitle = _isStayBooking
            ? 'booking.tracker_stay_completed_sub'.tr()
            : 'booking.tracker_completed_sub'.tr();
        currentStepIndex = 3;
        break;
      case 'confirmed':
      default:
        statusColor = const Color(0xFF3B82F6);
        statusIcon = HugeIcons.strokeRoundedCheckmarkCircle02;
        statusTitle = 'booking.tracker_confirmed_title'.tr();
        statusSubtitle = 'booking.tracker_confirmed_sub'.tr();
        currentStepIndex = 1;
        break;
    }

    final steps = _isStayBooking
        ? [
            'booking.tracker_step_received'.tr(),
            'booking.tracker_step_confirmed'.tr(),
            'booking.tracker_step_checked_in'.tr(),
            'booking.tracker_step_completed'.tr(),
          ]
        : [
            'booking.tracker_step_received'.tr(),
            'booking.tracker_step_confirmed'.tr(),
            'booking.tracker_step_in_progress'.tr(),
            'booking.tracker_step_completed'.tr(),
          ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: statusColor.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: HugeIcon(
                  icon: statusIcon,
                  color: statusColor,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusTitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      statusSubtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'LIVE',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: List.generate(steps.length * 2 - 1, (index) {
              if (index.isOdd) {
                final lineIndex = index ~/ 2;
                final isPassed = lineIndex < currentStepIndex;
                return Expanded(
                  child: Container(
                    height: 2.5,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: isPassed
                          ? statusColor
                          : (isDark ? Colors.white12 : Colors.grey[300]),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                );
              }

              final stepIndex = index ~/ 2;
              final isDone = stepIndex < currentStepIndex ||
                  (_currentStatus.toLowerCase() == 'completed' &&
                      stepIndex < steps.length);
              final isCurrent = stepIndex == currentStepIndex &&
                  _currentStatus.toLowerCase() != 'completed';

              return Column(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: isDone || isCurrent
                          ? statusColor
                          : (isDark ? Colors.white10 : Colors.grey[200]),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isCurrent
                            ? statusColor.withValues(alpha: 0.4)
                            : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    child: Center(
                      child: isDone
                          ? const HugeIcon(icon: HugeIcons.strokeRoundedTick01, size: 12, color: Colors.white)
                          : isCurrent
                              ? Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                )
                              : Text(
                                  '${stepIndex + 1}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white38 : Colors.grey[500],
                                  ),
                                ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    steps[stepIndex],
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                      color: isCurrent
                          ? (isDark ? Colors.white : Colors.black87)
                          : (isDark ? Colors.white38 : Colors.grey[500]),
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckinGuideContent(bool isDark) {
    final String method = (_checkinConfig['method'] ?? 'reception').toString();
    final String methodLabel = switch (method) {
      'smart_lock' => 'checkin_guide.method_smart_lock'.tr(),
      'lockbox' => 'checkin_guide.method_lockbox'.tr(),
      'meet_host' => 'checkin_guide.method_meet_host'.tr(),
      _ => 'checkin_guide.method_reception'.tr(),
    };
    final dynamic methodIcon = switch (method) {
      'smart_lock' => HugeIcons.strokeRoundedLockPassword,
      'lockbox' => HugeIcons.strokeRoundedKey01,
      'meet_host' => HugeIcons.strokeRoundedUserCheck01,
      _ => HugeIcons.strokeRoundedBuilding06,
    };

    if (!_isCheckinUnlocked) {
      final bool isScheduled = _isWaitingForScheduledUnlock;
      final bool needsFullPay = _isStayBooking && !_isStayFullyPaid;
      final bool needsSecDep =
          _isStayBooking && _isStayFullyPaid && !_isSecurityDepositSatisfied;
      final int balCents =
          (_rawBookingMeta['balance_due_cents'] as num?)?.toInt() ?? 0;
      final DateTime? unlockAt = _checkinUnlockDateTime;
      final String formattedUnlock = unlockAt != null
          ? DateFormat('d MMM, h:mm a').format(unlockAt)
          : '';
      final Color accentLock = isScheduled
          ? const Color(0xFF00E5FF)
          : const Color(0xFFFFB300);

      final String lockTitle = isScheduled
          ? 'checkin_guide.scheduled_title'.tr()
          : (needsFullPay
              ? 'checkin_guide.locked_payment_title'.tr()
              : (needsSecDep
                  ? 'checkin_guide.locked_sec_dep_title'.tr()
                  : 'checkin_guide.locked_title'.tr()));

      final String lockDesc = isScheduled && formattedUnlock.isNotEmpty
          ? 'checkin_guide.scheduled_desc'.tr(args: [formattedUnlock])
          : (needsFullPay
              ? (balCents > 0
                  ? 'checkin_guide.locked_payment_desc'
                      .tr(args: [(balCents / 100.0).toStringAsFixed(2)])
                  : 'checkin_guide.locked_payment_unpaid_desc'.tr())
              : (needsSecDep
                  ? 'checkin_guide.locked_sec_dep_desc'
                      .tr(args: [_requiredSecurityDepositAmount.toStringAsFixed(2)])
                  : 'checkin_guide.locked_desc'.tr()));

      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: accentLock.withValues(alpha: isDark ? 0.10 : 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: accentLock.withValues(alpha: 0.30),
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accentLock.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: HugeIcon(
                  icon: isScheduled
                      ? HugeIcons.strokeRoundedClock01
                      : HugeIcons.strokeRoundedLockPassword,
                  color: accentLock,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              lockTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              lockDesc,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ],
        ),
      );
    }

    final matchedRoom = _matchedStayRoom;
    final String mainEntranceCode = (_checkinConfig['main_entrance_code'] ?? '').toString().trim();
    final String overridePin = (_rawBookingMeta['checkin_access_code'] ?? '').toString().trim();
    final String roomPin = (matchedRoom?['access_code'] ?? '').toString().trim();
    final String defaultPin = (_checkinConfig['access_code'] ?? '').toString().trim();
    final String accessCode = overridePin.isNotEmpty
        ? overridePin
        : (roomPin.isNotEmpty ? roomPin : defaultPin);
    final String roomLockboxCode = (matchedRoom?['lockbox_code'] ?? '').toString().trim();
    final String defaultLockboxCode = (_checkinConfig['lockbox_code'] ?? '').toString().trim();
    final String lockboxCode = roomLockboxCode.isNotEmpty ? roomLockboxCode : defaultLockboxCode;
    final String roomNo = (_rawBookingMeta['checkin_room_no'] ?? '').toString().trim();
    final String roomLockboxLocation = (matchedRoom?['lockbox_location'] ?? '').toString().trim();
    final String defaultLockboxLocation = (_checkinConfig['lockbox_location'] ?? '').toString().trim();
    final String lockboxLocation =
        roomLockboxLocation.isNotEmpty ? roomLockboxLocation : defaultLockboxLocation;
    final String instructions = (_checkinConfig['instructions'] ?? '').toString().trim();
    final String wifiName = (_checkinConfig['wifi_name'] ?? '').toString().trim();
    final String wifiPass = (_checkinConfig['wifi_password'] ?? '').toString().trim();
    final String parkingInfo = (_checkinConfig['parking_info'] ?? '').toString().trim();

    final String effectiveInstructions = instructions.isNotEmpty
        ? instructions
        : (method == 'meet_host'
            ? 'checkin_guide.meet_host_default_hint'.tr()
            : 'checkin_guide.reception_default_hint'.tr());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Method badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF00E5FF).withValues(alpha: isDark ? 0.14 : 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFF00E5FF).withValues(alpha: 0.28),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: methodIcon,
                color: const Color(0xFF00E5FF),
                size: 15,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  methodLabel,
                  style: const TextStyle(
                    color: Color(0xFF00E5FF),
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (roomNo.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedDoor01,
                  color: Color(0xFF00E5FF),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Text(
                  'checkin_guide.room_unit_label'.tr(),
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                    fontSize: 12,
                  ),
                ),
                const Spacer(),
                Text(
                  roomNo,
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.w900,
                    fontSize: 13.5,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (mainEntranceCode.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildCheckinCodeBox(
            isDark: isDark,
            label: 'checkin_guide.main_entrance_code_label'.tr(),
            code: mainEntranceCode,
          ),
        ],
        ...() {
          final assigned = _rawBookingMeta['assigned_units'] is List
              ? (_rawBookingMeta['assigned_units'] as List)
                  .whereType<Map>()
                  .map((u) => Map<String, dynamic>.from(u))
                  .toList()
              : const <Map<String, dynamic>>[];
          final widgets = <Widget>[];
          if (method == 'smart_lock') {
            final unitPins = assigned
                .where((u) => (u['pin'] ?? '').toString().trim().isNotEmpty)
                .toList();
            if (unitPins.isNotEmpty && overridePin.isEmpty) {
              for (final u in unitPins) {
                final uNo = (u['unit_no'] ?? '').toString().trim();
                final uPin = (u['pin'] ?? '').toString().trim();
                widgets.add(const SizedBox(height: 10));
                widgets.add(
                  _buildCheckinCodeBox(
                    isDark: isDark,
                    label: uNo.isNotEmpty
                        ? '${'checkin_guide.access_code_label'.tr()} • $uNo'
                        : 'checkin_guide.access_code_label'.tr(),
                    code: uPin,
                  ),
                );
              }
            } else if (accessCode.isNotEmpty) {
              widgets.add(const SizedBox(height: 10));
              widgets.add(
                _buildCheckinCodeBox(
                  isDark: isDark,
                  label: 'checkin_guide.access_code_label'.tr(),
                  code: accessCode,
                ),
              );
            }
          } else if (method == 'lockbox') {
            final unitLockboxes = assigned
                .where((u) =>
                    (u['lockbox_code'] ?? '').toString().trim().isNotEmpty)
                .toList();
            if (unitLockboxes.isNotEmpty) {
              for (final u in unitLockboxes) {
                final uNo = (u['unit_no'] ?? '').toString().trim();
                final uLb = (u['lockbox_code'] ?? '').toString().trim();
                final uLoc = (u['lockbox_location'] ?? '').toString().trim();
                widgets.add(const SizedBox(height: 10));
                widgets.add(
                  _buildCheckinCodeBox(
                    isDark: isDark,
                    label: uNo.isNotEmpty
                        ? '${'checkin_guide.lockbox_code_label'.tr()} • $uNo'
                        : 'checkin_guide.lockbox_code_label'.tr(),
                    code: uLb,
                  ),
                );
                if (uLoc.isNotEmpty) {
                  widgets.add(const SizedBox(height: 8));
                  widgets.add(
                    _buildCheckinInfoRow(
                      isDark: isDark,
                      icon: HugeIcons.strokeRoundedKey01,
                      label: uNo.isNotEmpty
                          ? '${'checkin_guide.lockbox_loc_label'.tr()} • $uNo'
                          : 'checkin_guide.lockbox_loc_label'.tr(),
                      value: uLoc,
                    ),
                  );
                }
              }
            } else {
              if (lockboxCode.isNotEmpty) {
                widgets.add(const SizedBox(height: 10));
                widgets.add(
                  _buildCheckinCodeBox(
                    isDark: isDark,
                    label: 'checkin_guide.lockbox_code_label'.tr(),
                    code: lockboxCode,
                  ),
                );
              }
              if (lockboxLocation.isNotEmpty) {
                widgets.add(const SizedBox(height: 10));
                widgets.add(
                  _buildCheckinInfoRow(
                    isDark: isDark,
                    icon: HugeIcons.strokeRoundedKey01,
                    label: 'checkin_guide.lockbox_loc_label'.tr(),
                    value: lockboxLocation,
                  ),
                );
              }
            }
          }
          return widgets;
        }(),
        const SizedBox(height: 10),
        _buildCheckinInfoRow(
          isDark: isDark,
          icon: HugeIcons.strokeRoundedInformationCircle,
          label: 'checkin_guide.steps_label'.tr(),
          value: effectiveInstructions,
        ),
        ...() {
          final depStr = (_rawBookingMeta['security_deposit'] ??
                  matchedRoom?['security_deposit'] ??
                  '')
              .toString()
              .trim();
          final depVal = double.tryParse(depStr) ?? 0.0;
          final now = DateTime.now();
          final todayIso =
              '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
          final inDate = (_rawBookingDate ??
                  _rawBookingMeta['booking_date'] ??
                  _rawBookingMeta['check_in_date'] ??
                  '')
              .toString()
              .trim();
          final outDate = (_rawBookingMeta['check_out_date'] ?? '').toString().trim();
          final isCheckInToday = inDate.startsWith(todayIso);
          final isCheckOutToday = outDate.startsWith(todayIso);
          return <Widget>[
            if (depVal > 0) ...[
              const SizedBox(height: 10),
              _buildCheckinInfoRow(
                isDark: isDark,
                icon: HugeIcons.strokeRoundedShield01,
                label: 'stay_booking_extra.policy_title'.tr(),
                value: 'stay_booking_extra.security_deposit_note'
                    .tr(args: [depStr]),
              ),
            ],
            if (isCheckInToday || isCheckOutToday) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withValues(alpha: isDark ? 0.12 : 0.09),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedNotification01,
                      size: 16,
                      color: Color(0xFF00E5FF),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isCheckOutToday
                            ? 'stay_booking_extra.checkout_today_reminder'.tr()
                            : 'stay_booking_extra.checkin_today_reminder'.tr(),
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ];
        }(),
        if (wifiName.isNotEmpty || wifiPass.isNotEmpty) ...[
          const SizedBox(height: 10),
          GestureDetector(
            onTap: wifiPass.isNotEmpty
                ? () {
                    Clipboard.setData(ClipboardData(text: wifiPass));
                    showGlassToast(
                      context,
                      'checkin_guide.copied_toast'.tr(),
                      icon: HugeIcons.strokeRoundedCopy01,
                    );
                  }
                : null,
            child: _buildCheckinInfoRow(
              isDark: isDark,
              icon: HugeIcons.strokeRoundedWifi01,
              label: 'checkin_guide.wifi_label'.tr(),
              value: [
                if (wifiName.isNotEmpty) wifiName,
                if (wifiPass.isNotEmpty) wifiPass,
              ].join(' • '),
              showCopyIcon: wifiPass.isNotEmpty,
            ),
          ),
        ],
        if (parkingInfo.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildCheckinInfoRow(
            isDark: isDark,
            icon: HugeIcons.strokeRoundedCar01,
            label: 'checkin_guide.parking_label'.tr(),
            value: parkingInfo,
          ),
        ],
        if ((_shopAddress ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    final q = Uri.encodeComponent(_shopAddress!.trim());
                    launchUrl(
                      Uri.parse('https://www.google.com/maps/search/?api=1&query=$q'),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF00E5FF),
                    side: BorderSide(
                      color: const Color(0xFF00E5FF).withValues(alpha: 0.35),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedMapsLocation01,
                    color: Color(0xFF00E5FF),
                    size: 16,
                  ),
                  label: Text(
                    'stay_booking_extra.open_maps'.tr(),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    final q = Uri.encodeComponent(_shopAddress!.trim());
                    launchUrl(
                      Uri.parse('https://waze.com/ul?q=$q&navigate=yes'),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    side: BorderSide(
                      color: const Color(0xFF38BDF8).withValues(alpha: 0.35),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedNavigation03,
                    color: Color(0xFF38BDF8),
                    size: 16,
                  ),
                  label: Text(
                    'stay_booking_extra.open_waze'.tr(),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCheckinCodeBox({
    required bool isDark,
    required String label,
    required String code,
  }) {
    bool isRevealed = false;
    final String masked = '*' * code.length.clamp(4, 10);

    return StatefulBuilder(
      builder: (ctx, setBoxState) {
        return GestureDetector(
          onTap: () => setBoxState(() => isRevealed = !isRevealed),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF00E5FF).withValues(alpha: isDark ? 0.10 : 0.07),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFF00E5FF).withValues(alpha: 0.30),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    // Balancing spacer on left so code stays truly centered
                    const SizedBox(width: 36),
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            isRevealed ? code : masked,
                            maxLines: 1,
                            style: TextStyle(
                              color: isDark ? Colors.white : Colors.black87,
                              fontWeight: FontWeight.w900,
                              fontSize: 25,
                              letterSpacing: isRevealed ? 3.2 : 4.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF00E5FF).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: HugeIcon(
                          icon: isRevealed
                              ? HugeIcons.strokeRoundedViewOff
                              : HugeIcons.strokeRoundedView,
                          color: const Color(0xFF00E5FF),
                          size: 18,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCheckinInfoRow({
    required bool isDark,
    required dynamic icon,
    required String label,
    required String value,
    bool showCopyIcon = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: HugeIcon(
              icon: icon,
              color: const Color(0xFF00E5FF),
              size: 16,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (showCopyIcon)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 2),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedCopy01,
                color: isDark ? Colors.white54 : Colors.black45,
                size: 15,
              ),
            ),
        ],
      ),
    );
  }
}