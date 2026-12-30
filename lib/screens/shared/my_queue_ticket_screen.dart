import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers/auth_provider.dart';
import '../../utils/glass_toast.dart';
import '../../widgets/glass_dialog.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/ngam_network_image.dart';
import '../explore/qr_scanner_screen.dart';

// =============================================================================
// MyQueueTicketScreen — Live Customer Walk-In Queue Ticket & Board
// Uses server-verified SECURITY DEFINER RPCs:
//   - get_public_queue_summary
//   - join_walkin_queue
//   - get_my_queue_ticket
//   - cancel_my_queue_ticket
//   - get_public_bookable_staff
// =============================================================================

class _QueueNicheStyle {
  final String stationLabelKey;
  final String staffLabelKey;
  final String defaultServiceKey;
  final String anyStaffKey;
  final List<List<dynamic>> servingIcon;

  const _QueueNicheStyle({
    required this.stationLabelKey,
    required this.staffLabelKey,
    required this.defaultServiceKey,
    required this.anyStaffKey,
    required this.servingIcon,
  });
}

class MyQueueTicketScreen extends StatefulWidget {
  final Map<String, dynamic>? initialTicket;
  final String? initialBusinessId;
  final Map<String, dynamic>? initialShop;
  final bool allowDirectJoin;

  const MyQueueTicketScreen({
    super.key,
    this.initialTicket,
    this.initialBusinessId,
    this.initialShop,
    this.allowDirectJoin = false,
  });

  @override
  State<MyQueueTicketScreen> createState() => _MyQueueTicketScreenState();
}

class _MyQueueTicketScreenState extends State<MyQueueTicketScreen>
    with SingleTickerProviderStateMixin {
  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  bool _isLoading = true;
  Map<String, dynamic>? _activeTicket;
  Map<String, dynamic>? _targetShop;
  int _peopleAhead = 0;
  String? _currentServingNumber;
  int _shopLiveWaitingCount = 0;
  String? _shopLiveServingNumber;
  int _shopLiveEstWait = 0;
  int _shopTotalChairs = 1;
  int _shopAvgMins = 15;
  bool _shopAllowRemoteJoin = true;
  Map<String, int> _shopStaffQueues = {};
  bool _canDirectJoin = false;
  bool _didAutoPromptJoin = false;
  Timer? _refreshTimer;
  StreamSubscription<List<Map<String, dynamic>>>? _realtimeSub;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _canDirectJoin = widget.allowDirectJoin;
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.96, end: 1.04).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    if (widget.initialShop != null) {
      _targetShop = Map<String, dynamic>.from(widget.initialShop!);
    }

    if (widget.initialTicket != null) {
      _activeTicket = Map<String, dynamic>.from(widget.initialTicket!);
      _isLoading = false;
      _syncQueuePosition();
      final bId = _activeTicket!['business_id']?.toString();
      if (bId != null && bId.isNotEmpty) {
        _setupRealtimeSubscription(bId);
      }
    } else {
      _loadCustomerTicket();
    }

    // Auto poll every 10s via SECURITY DEFINER RPC (works for guests too)
    _refreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted) return;
      if (_activeTicket != null) {
        _loadCustomerTicket(silent: true);
      } else {
        final targetId =
            _targetShop?['id']?.toString() ?? widget.initialBusinessId ?? '';
        if (_uuidPattern.hasMatch(targetId)) {
          _syncTargetShopQueue(targetId);
        }
      }
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _refreshTimer?.cancel();
    _realtimeSub?.cancel();
    super.dispose();
  }

  _QueueNicheStyle _nicheForShop(Map<String, dynamic>? biz) {
    final bType = (biz?['business_type'] ?? '').toString().toLowerCase().trim();
    final cGroup = (biz?['category_group'] ?? '').toString().toLowerCase().trim();
    final ind = (biz?['business_industry'] ?? '').toString().toLowerCase().trim();
    final combined = '$bType $cGroup $ind';

    if (bType == 'barbershop' ||
        combined.contains('barber') ||
        combined.contains('gunting')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_chair',
        staffLabelKey: 'queue.staff_barber',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedScissor,
      );
    }
    if (cGroup == 'automotive' ||
        combined.contains('car') ||
        combined.contains('wash') ||
        combined.contains('workshop') ||
        combined.contains('bengkel') ||
        combined.contains('detailing') ||
        combined.contains('tyre')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_bay',
        staffLabelKey: 'queue.staff_technician',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedCar01,
      );
    }
    if (cGroup == 'beauty' ||
        combined.contains('salon') ||
        combined.contains('spa') ||
        combined.contains('massage') ||
        combined.contains('facial') ||
        combined.contains('muslimah')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_room',
        staffLabelKey: 'queue.staff_therapist',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedSparkles,
      );
    }
    if (cGroup == 'pets' ||
        bType.contains('pet') ||
        combined.contains('groom') ||
        combined.contains('vet') ||
        combined.contains('kucing')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_table',
        staffLabelKey: 'queue.staff_groomer',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedSparkles,
      );
    }
    if (cGroup == 'health' ||
        combined.contains('clinic') ||
        combined.contains('klinik') ||
        combined.contains('dental')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_room',
        staffLabelKey: 'queue.staff_doctor',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedHospital02,
      );
    }
    if (cGroup == 'fnb' ||
        combined.contains('restaurant') ||
        combined.contains('cafe') ||
        combined.contains('makan') ||
        combined.contains('dining')) {
      return const _QueueNicheStyle(
        stationLabelKey: 'queue.station_table',
        staffLabelKey: 'queue.staff_host',
        defaultServiceKey: 'queue.default_service_walkin',
        anyStaffKey: 'queue.any_available_staff',
        servingIcon: HugeIcons.strokeRoundedRestaurant01,
      );
    }
    return const _QueueNicheStyle(
      stationLabelKey: 'queue.station_generic',
      staffLabelKey: 'queue.staff_specialist',
      defaultServiceKey: 'queue.default_service_walkin',
      anyStaffKey: 'queue.any_available_staff',
      servingIcon: HugeIcons.strokeRoundedStore01,
    );
  }

  Future<Map<String, dynamic>?> _resolveBusiness(
    String rawId, {
    Map<String, dynamic>? preloadedShop,
  }) async {
    final clean = rawId.trim();
    if (clean.isEmpty && preloadedShop != null) return preloadedShop;

    final cleanHandle = clean.replaceAll('@', '').trim().toLowerCase();
    final isUuid = _uuidPattern.hasMatch(clean);

    try {
      final client = Supabase.instance.client;
      Map<String, dynamic>? row;

      if (isUuid) {
        row = await client
            .from('businesses')
            .select()
            .eq('id', clean)
            .maybeSingle();
      }

      row ??= await client
          .from('businesses')
          .select()
          .eq('business_handle', cleanHandle)
          .maybeSingle();

      row ??= await client
          .from('businesses')
          .select()
          .ilike('business_name', cleanHandle)
          .maybeSingle();

      if (row == null && cleanHandle.contains('-')) {
        row = await client
            .from('businesses')
            .select()
            .ilike('business_name', cleanHandle.replaceAll('-', ' '))
            .maybeSingle();
      }

      if (row != null) {
        return Map<String, dynamic>.from(row);
      }
    } catch (_) {}

    return preloadedShop;
  }

  String _formatBusinessAddress(Map<String, dynamic>? bizMap, {String? fallback}) {
    if (bizMap == null) return fallback ?? '';
    final parts = <String>[];
    final line = bizMap['address_line']?.toString().trim() ?? '';
    final city = bizMap['business_city']?.toString().trim() ?? '';
    final state = bizMap['state']?.toString().trim() ?? '';
    if (line.isNotEmpty) parts.add(line);
    if (city.isNotEmpty && !line.toLowerCase().contains(city.toLowerCase())) {
      parts.add(city);
    }
    if (state.isNotEmpty && !line.toLowerCase().contains(state.toLowerCase())) {
      parts.add(state);
    }
    if (parts.isNotEmpty) return parts.join(', ');
    return fallback ?? '';
  }

  Future<void> _loadCustomerTicket({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);

    try {
      if (_targetShop == null &&
          widget.initialBusinessId != null &&
          widget.initialBusinessId!.trim().isNotEmpty) {
        _targetShop = await _resolveBusiness(
          widget.initialBusinessId!,
          preloadedShop: widget.initialShop,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      final savedTicketId = prefs.getString('active_queue_ticket_id')?.trim();
      final client = Supabase.instance.client;

      Map<String, dynamic>? loadedTicket;

      // 1. Fetch active ticket via SECURITY DEFINER RPC (RLS-safe for logged-in & guest users!)
      if (savedTicketId != null && _uuidPattern.hasMatch(savedTicketId)) {
        try {
          final rpcRes = await client.rpc(
            'get_my_queue_ticket',
            params: {'p_ticket_id': savedTicketId},
          );
          if (rpcRes is Map) {
            final tMap = Map<String, dynamic>.from(rpcRes);
            final st = (tMap['status'] ?? '').toString().toLowerCase();
            if (st == 'completed' || st == 'cancelled' || st == 'no_show') {
              await prefs.remove('active_queue_ticket_id');
            } else if (tMap['id'] != null) {
              loadedTicket = tMap;
            }
          }
        } catch (e) {
          debugPrint('[Queue] get_my_queue_ticket error: $e');
        }
      }

      if (loadedTicket != null && mounted) {
        final bId = loadedTicket['business_id']?.toString() ?? '';
        Map<String, dynamic>? bizMap = _targetShop;
        if (bId.isNotEmpty &&
            (bizMap == null || bizMap['id']?.toString() != bId)) {
          bizMap = await _resolveBusiness(bId, preloadedShop: _targetShop);
        }
        if (bizMap != null) {
          loadedTicket['businesses'] = bizMap;
          loadedTicket['business_name'] =
              bizMap['business_name'] ?? bizMap['name'];
          loadedTicket['business_phone'] =
              bizMap['business_phone'] ?? bizMap['phone'];
          loadedTicket['business_address'] = _formatBusinessAddress(bizMap);
          _targetShop = bizMap;
        }
        if (!mounted) return;
        setState(() {
          _activeTicket = loadedTicket;
          _isLoading = false;
        });
        await _syncQueuePosition();
        if (bId.isNotEmpty) {
          _setupRealtimeSubscription(bId);
        }
        return;
      }

      if (mounted) {
        setState(() {
          _activeTicket = null;
          _isLoading = false;
        });

        final targetId =
            _targetShop?['id']?.toString() ?? widget.initialBusinessId ?? '';
        if (targetId.isNotEmpty) {
          await _syncTargetShopQueue(targetId);
          _setupRealtimeSubscription(targetId);
        }

        // Auto-open join queue sheet if scanned counter QR OR merchant enabled remote join
        final bool canJoinNow = _canDirectJoin || _shopAllowRemoteJoin;
        if (canJoinNow &&
            widget.allowDirectJoin &&
            !_didAutoPromptJoin &&
            (widget.initialBusinessId != null || _targetShop != null)) {
          _didAutoPromptJoin = true;
          if (targetId.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _showJoinQueueSheet(targetId, preloadedShop: _targetShop);
              }
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[Queue] _loadCustomerTicket error: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<Map<String, dynamic>?> _fetchQueueSummary(String bizId) async {
    if (!_uuidPattern.hasMatch(bizId)) return null;
    try {
      final res = await Supabase.instance.client.rpc(
        'get_public_queue_summary',
        params: {'p_business_id': bizId},
      );
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } catch (e) {
      debugPrint('[Queue] get_public_queue_summary error: $e');
    }
    return null;
  }

  void _applyQueueSummary(Map<String, dynamic> summary) {
    final waiting = (summary['waiting_count'] as num?)?.toInt() ?? 0;
    final servingNum = summary['now_serving_number']?.toString();
    final totalChairs = ((summary['total_chairs'] as num?)?.toInt() ?? 1).clamp(1, 50);
    final avgMins = ((summary['avg_service_mins'] as num?)?.toInt() ?? 15).clamp(5, 180);
    final estWait = (summary['estimated_wait_mins'] as num?)?.toInt() ?? 0;
    final allowRemote = summary['allow_remote_join'] != false;
    final Map<String, int> staffQueues = {};
    if (summary['staff_queues'] is Map) {
      (summary['staff_queues'] as Map).forEach((k, v) {
        staffQueues[k.toString()] = (v as num?)?.toInt() ?? 0;
      });
    }

    _shopLiveWaitingCount = waiting;
    _shopLiveServingNumber = (servingNum != null && servingNum.isNotEmpty) ? servingNum : null;
    _shopTotalChairs = totalChairs;
    _shopAvgMins = avgMins;
    _shopLiveEstWait = estWait;
    _shopAllowRemoteJoin = allowRemote;
    _shopStaffQueues = staffQueues;
  }

  Future<void> _syncQueuePosition() async {
    final ticket = _activeTicket;
    if (ticket == null) return;

    final status = ticket['status']?.toString().toLowerCase() ?? 'waiting';
    if (status == 'calling' || status == 'serving' || status == 'completed') {
      if (mounted) {
        setState(() {
          _peopleAhead = 0;
          _currentServingNumber = ticket['ticket_number']?.toString();
        });
      }
      return;
    }

    final bizId = ticket['business_id']?.toString() ?? '';
    if (!_uuidPattern.hasMatch(bizId)) return;

    final summary = await _fetchQueueSummary(bizId);
    if (summary == null || !mounted) return;
    _applyQueueSummary(summary);

    final boardRaw = summary['board'];
    final list = (boardRaw is List ? boardRaw : const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final myId = ticket['id']?.toString() ?? '';
    final myStaffId = ticket['assigned_staff_id']?.toString().trim() ?? '';
    final myCreated = DateTime.tryParse(ticket['created_at']?.toString() ?? '');

    int ahead = 0;
    String? servingNum = _shopLiveServingNumber;

    for (final r in list) {
      final rId = r['id']?.toString() ?? '';
      final rStatus = r['status']?.toString().toLowerCase() ?? '';
      final rNum = r['ticket_number']?.toString();

      if (rStatus == 'calling' || rStatus == 'serving') {
        servingNum ??= rNum;
      }
      if (rId == myId) continue;

      if (rStatus == 'waiting' || rStatus == 'calling') {
        if (myStaffId.isNotEmpty) {
          final rStaff = r['assigned_staff_id']?.toString().trim() ?? '';
          if (rStaff.isNotEmpty && rStaff != myStaffId) continue;
        }
        final rCreated = DateTime.tryParse(r['created_at']?.toString() ?? '');
        if (myCreated != null && rCreated != null && rCreated.isBefore(myCreated)) {
          ahead++;
        }
      }
    }

    if (mounted) {
      setState(() {
        _peopleAhead = ahead;
        _currentServingNumber = servingNum;
      });
    }
  }

  Future<void> _syncTargetShopQueue(String bizId) async {
    final summary = await _fetchQueueSummary(bizId);
    if (summary == null || !mounted) return;
    setState(() {
      _applyQueueSummary(summary);
    });
  }

  void _setupRealtimeSubscription(String businessId) {
    if (!_uuidPattern.hasMatch(businessId)) return;
    _realtimeSub?.cancel();
    try {
      _realtimeSub = Supabase.instance.client
          .from('queue_tickets')
          .stream(primaryKey: ['id'])
          .eq('business_id', businessId)
          .listen((data) {
            if (!mounted) return;
            if (_activeTicket == null) {
              _syncTargetShopQueue(businessId);
              return;
            }
            _loadCustomerTicket(silent: true);
          }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _cancelTicket() async {
    final confirm = await showGlassConfirmDialog(
      context: context,
      title: 'queue.cancel_title'.tr(),
      message: 'queue.cancel_desc'.tr(),
      confirmText: 'queue.confirm_cancel'.tr(),
      cancelText: 'common.back'.tr(),
      icon: HugeIcons.strokeRoundedCancel01,
      isDestructive: true,
    );

    if (confirm != true) return;

    if (_activeTicket != null) {
      final ticketId = _activeTicket!['id']?.toString() ?? '';
      if (_uuidPattern.hasMatch(ticketId)) {
        try {
          await Supabase.instance.client.rpc(
            'cancel_my_queue_ticket',
            params: {'p_ticket_id': ticketId},
          );
        } catch (e) {
          debugPrint('[Queue] cancel_my_queue_ticket error: $e');
        }
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('active_queue_ticket_id');

      if (mounted) {
        setState(() {
          _activeTicket?['status'] = 'cancelled';
        });
        showGlassToast(context, 'queue.cancelled_toast'.tr());
      }
    }
  }

  void _callShop(String? phone) async {
    if (phone == null || phone.isEmpty) return;
    final clean = phone.replaceAll(RegExp(r'\s+'), '');
    final uri = Uri.parse('tel:$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      if (mounted) {
        showGlassToast(
          context,
          'queue.call_error'.tr(),
          isError: true,
        );
      }
    }
  }

  void _whatsappShop(String? phone) async {
    if (phone == null || phone.isEmpty) return;
    String clean = phone.replaceAll(RegExp(r'[^\d]'), '');
    if (clean.startsWith('0')) clean = '6$clean';
    final uri = Uri.parse('https://wa.me/$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        showGlassToast(context, 'booking.whatsapp_error'.tr(), isError: true);
      }
    }
  }

  Future<void> _scanQueueQr() async {
    final scanned = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QRScannerScreen()),
    );

    if (scanned == null || scanned.isEmpty || !mounted) return;

    String bizId = scanned.trim();
    if (bizId.startsWith('NGAM_QUEUE:')) {
      bizId = bizId.replaceFirst('NGAM_QUEUE:', '').trim();
    } else {
      final uri = Uri.tryParse(bizId);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        bizId = uri.pathSegments.last;
      }
    }

    if (mounted) {
      setState(() => _canDirectJoin = true);
    }
    _showJoinQueueSheet(bizId, scannedOnPremise: true);
  }

  Future<void> _showJoinQueueSheet(
    String rawBizId, {
    Map<String, dynamic>? preloadedShop,
    bool scannedOnPremise = false,
  }) async {
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    final prefs = await SharedPreferences.getInstance();
    final savedPhone = prefs.getString('active_queue_ticket_phone') ?? '';
    final savedName = prefs.getString('active_queue_ticket_name') ?? '';

    final nameCtrl = TextEditingController(
      text: (user?.userName?.isNotEmpty == true) ? user!.userName : savedName,
    );
    final phoneCtrl = TextEditingController(
      text: (user?.userPhone?.isNotEmpty == true) ? user!.userPhone : savedPhone,
    );
    final notesCtrl = TextEditingController();

    // 1. Resolve business record
    final resolvedShop = await _resolveBusiness(
      rawBizId,
      preloadedShop: preloadedShop ?? _targetShop,
    );

    final String realBizId =
        resolvedShop?['id']?.toString() ?? rawBizId.replaceAll('@', '').trim();
    final String shopName = (resolvedShop?['business_name'] ??
            resolvedShop?['name'] ??
            'my_bookings.default_store'.tr())
        .toString();
    final String shopPhone =
        (resolvedShop?['business_phone'] ?? resolvedShop?['phone'] ?? '').toString();
    final String shopAddress = _formatBusinessAddress(
      resolvedShop,
      fallback: resolvedShop?['address']?.toString() ?? '',
    );
    final niche = _nicheForShop(resolvedShop);

    if (resolvedShop != null && mounted) {
      setState(() => _targetShop = resolvedShop);
    }

    // 2. Fetch live queue summary, real services (item_type = 'service'), & bookable staff
    List<Map<String, dynamic>> services = [];
    List<Map<String, dynamic>> bookableStaff = [];
    int activeWaitingCount = _shopLiveWaitingCount;
    int baseWaitMins = _shopAvgMins;
    int totalChairs = _shopTotalChairs;
    bool allowRemoteJoin = _shopAllowRemoteJoin;
    Map<String, int> staffQueues = Map<String, int>.from(_shopStaffQueues);

    final isUuid = _uuidPattern.hasMatch(realBizId);

    if (isUuid) {
      final client = Supabase.instance.client;
      final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

      await Future.wait([
        // Queue summary RPC
        _fetchQueueSummary(realBizId).then((summary) {
          if (summary != null) {
            activeWaitingCount = (summary['waiting_count'] as num?)?.toInt() ?? 0;
            totalChairs = ((summary['total_chairs'] as num?)?.toInt() ?? 1).clamp(1, 50);
            baseWaitMins = ((summary['avg_service_mins'] as num?)?.toInt() ?? 15).clamp(5, 180);
            allowRemoteJoin = summary['allow_remote_join'] != false;
            staffQueues = {};
            if (summary['staff_queues'] is Map) {
              (summary['staff_queues'] as Map).forEach((k, v) {
                staffQueues[k.toString()] = (v as num?)?.toInt() ?? 0;
              });
            }
          }
        }),
        // Real services from business_products (item_type = 'service' preferred)
        () async {
          try {
            final prodRows = await client
                .from('business_products')
                .select('id, name, duration_minutes, price, item_type, is_active')
                .eq('shop_id', realBizId)
                .eq('is_active', true)
                .order('created_at', ascending: true);
            final all = (prodRows as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .where((r) => (r['name'] ?? '').toString().trim().isNotEmpty)
                .toList();
            final onlyServices = all
                .where((r) => (r['item_type'] ?? '').toString().toLowerCase() == 'service')
                .toList();
            services = (onlyServices.isNotEmpty ? onlyServices : all).take(30).toList();
          } catch (_) {}
        }(),
        // Real bookable staff via RPC
        () async {
          try {
            final staffRes = await client.rpc(
              'get_public_bookable_staff',
              params: {'p_business_id': realBizId, 'p_date': todayStr},
            );
            if (staffRes is List) {
              bookableStaff = staffRes
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .where((s) => s['is_on_leave'] != true)
                  .toList();
            }
          } catch (_) {}
        }(),
      ]);
    }

    if (services.isEmpty) {
      services = [
        {
          'id': null,
          'name': niche.defaultServiceKey.tr(),
          'duration_minutes': baseWaitMins,
          'price': null,
        },
      ];
    }

    final bool isOnPremiseQr = scannedOnPremise || _canDirectJoin;
    if (!allowRemoteJoin && !isOnPremiseQr) {
      if (mounted) {
        showGlassToast(
          context,
          'queue.scan_at_counter_notice'.tr(),
          isError: true,
        );
      }
      return;
    }

    int selectedServiceIdx = 0;
    String? selectedStaffId; // null = Any Available
    String? selectedStaffName;

    int computeEstWait() {
      final svc = services[selectedServiceIdx.clamp(0, services.length - 1)];
      final svcDur = ((svc['duration_minutes'] as num?)?.toInt() ?? baseWaitMins).clamp(5, 180);
      if (selectedStaffId != null) {
        final staffWaiting = staffQueues[selectedStaffId!] ?? 0;
        return (staffWaiting + 1) * svcDur;
      }
      final denom = totalChairs > 0 ? totalChairs : 1;
      return (((activeWaitingCount + 1) * svcDur) / denom).ceil();
    }

    if (!mounted) return;
    final scaffoldCtx = context;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF141722) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final inputFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF1F5F9);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        bool isSubmitting = false;
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final estWaitTotal = computeEstWait();
            return GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.standard,
              shape: const BorderRadius.vertical(top: Radius.circular(28)),
              settings: LiquidGlassSettings(
                thickness: 0.1,
                blur: 14.0,
                glassColor: sheetBg.withValues(alpha: isDark ? 0.94 : 0.96),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: sheetBg.withValues(alpha: isDark ? 0.92 : 0.96),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(top: BorderSide(color: borderColor)),
                ),
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 14,
                  bottom: MediaQuery.of(modalCtx).viewInsets.bottom +
                      MediaQuery.of(modalCtx).padding.bottom +
                      20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white24 : Colors.black26,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const HugeIcon(
                              icon: HugeIcons.strokeRoundedTicket01,
                              color: Color(0xFF10B981),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'queue.join_walkin_title'.tr(),
                                  style: GoogleFonts.outfit(
                                    color: textPrimary,
                                    fontSize: 19,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  shopName,
                                  style: const TextStyle(
                                    color: Color(0xFF0EA5E9),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Live Queue Status Pill inside Modal
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: activeWaitingCount == 0
                              ? const Color(0xFF10B981).withValues(alpha: 0.12)
                              : const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: activeWaitingCount == 0
                                ? const Color(0xFF10B981).withValues(alpha: 0.35)
                                : const Color(0xFF0EA5E9).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: activeWaitingCount == 0
                                  ? HugeIcons.strokeRoundedFlash
                                  : HugeIcons.strokeRoundedUserGroup,
                              size: 16,
                              color: activeWaitingCount == 0
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF0EA5E9),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                activeWaitingCount == 0
                                    ? 'queue.no_waiting_now'.tr()
                                    : 'queue.live_waiting_badge'.tr(
                                        args: [
                                          activeWaitingCount.toString(),
                                          estWaitTotal.toString(),
                                        ],
                                      ),
                                style: TextStyle(
                                  color: activeWaitingCount == 0
                                      ? const Color(0xFF059669)
                                      : (isDark
                                          ? const Color(0xFF7DD3FC)
                                          : const Color(0xFF0369A1)),
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Customer Name
                      Text(
                        '${'queue.customer_name'.tr()} *',
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: nameCtrl,
                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: inputFill,
                          hintText: 'queue.enter_name_hint'.tr(),
                          hintStyle: TextStyle(color: textSecondary.withValues(alpha: 0.7)),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Phone Number
                      Text(
                        'queue.phone_number'.tr(),
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: phoneCtrl,
                        keyboardType: TextInputType.phone,
                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: inputFill,
                          hintText: 'booking.phone_hint'.tr(),
                          hintStyle: TextStyle(color: textSecondary.withValues(alpha: 0.7)),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Service selection
                      Text(
                        'queue.select_service'.tr(),
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: List.generate(services.length, (idx) {
                          final svc = services[idx];
                          final isSel = idx == selectedServiceIdx;
                          final sName = (svc['name'] ?? '').toString();
                          final sDur = (svc['duration_minutes'] as num?)?.toInt();
                          final chipLabel =
                              (sDur != null && sDur > 0) ? '$sName (${sDur}m)' : sName;
                          return ChoiceChip(
                            label: Text(chipLabel),
                            selected: isSel,
                            selectedColor: const Color(0xFF0EA5E9),
                            backgroundColor: inputFill,
                            side: BorderSide(
                              color: isSel ? const Color(0xFF0EA5E9) : borderColor,
                            ),
                            labelStyle: TextStyle(
                              color: isSel ? Colors.white : textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            onSelected: (val) {
                              if (val) {
                                HapticFeedback.selectionClick();
                                setModalState(() => selectedServiceIdx = idx);
                              }
                            },
                          );
                        }),
                      ),

                      // Real Bookable Staff Picker (with per-staff waiting counts!)
                      if (bookableStaff.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'queue.select_staff_label'.tr(),
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 70,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: bookableStaff.length + 1,
                            separatorBuilder: (_, __) => const SizedBox(width: 8),
                            itemBuilder: (_, idx) {
                              final bool isAny = idx == 0;
                              final Map<String, dynamic>? st =
                                  isAny ? null : bookableStaff[idx - 1];
                              final String? stId =
                                  isAny ? null : st!['id']?.toString();
                              final String stName = isAny
                                  ? niche.anyStaffKey.tr()
                                  : (st!['name'] ?? '').toString();
                              final String avatar = isAny
                                  ? ''
                                  : (st!['avatar_url'] ?? '').toString().trim();
                              final int qCount = isAny
                                  ? activeWaitingCount
                                  : (staffQueues[stId] ?? 0);
                              final bool isSel = selectedStaffId == stId;

                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setModalState(() {
                                    selectedStaffId = stId;
                                    selectedStaffName = isAny ? null : stName;
                                  });
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSel
                                        ? const Color(0xFF10B981)
                                            .withValues(alpha: isDark ? 0.22 : 0.14)
                                        : inputFill,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isSel
                                          ? const Color(0xFF10B981)
                                          : borderColor,
                                      width: isSel ? 1.3 : 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ClipOval(
                                        child: Container(
                                          width: 34,
                                          height: 34,
                                          color: const Color(0xFF10B981)
                                              .withValues(alpha: 0.16),
                                          alignment: Alignment.center,
                                          child: avatar.isNotEmpty
                                              ? NgamNetworkImage(
                                                  imageUrl: avatar,
                                                  width: 34,
                                                  height: 34,
                                                  cacheWidth: 120,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (_) => HugeIcon(
                                                    icon: isAny
                                                        ? HugeIcons.strokeRoundedUserGroup
                                                        : HugeIcons.strokeRoundedUser,
                                                    color: const Color(0xFF10B981),
                                                    size: 16,
                                                  ),
                                                )
                                              : HugeIcon(
                                                  icon: isAny
                                                      ? HugeIcons.strokeRoundedUserGroup
                                                      : HugeIcons.strokeRoundedUser,
                                                  color: const Color(0xFF10B981),
                                                  size: 16,
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            stName,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'queue.staff_waiting_count'.tr(
                                              args: ['$qCount'],
                                            ),
                                            style: TextStyle(
                                              color: qCount == 0
                                                  ? const Color(0xFF10B981)
                                                  : textSecondary,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),

                      // Optional notes
                      Text(
                        'booking.notes_label'.tr(),
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: notesCtrl,
                        style: TextStyle(color: textPrimary, fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: inputFill,
                          hintText: 'queue.notes_hint'.tr(),
                          hintStyle: TextStyle(color: textSecondary.withValues(alpha: 0.7)),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: borderColor),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Confirm button
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            elevation: 0,
                          ),
                          onPressed: isSubmitting
                              ? null
                              : () async {
                                  final name = nameCtrl.text.trim();
                                  final phone = phoneCtrl.text.trim();
                                  final notes = notesCtrl.text.trim();
                                  if (name.isEmpty) {
                                    showGlassToast(
                                      modalCtx,
                                      'queue.enter_name_error'.tr(),
                                      isError: true,
                                    );
                                    return;
                                  }
                                  if (!isUuid) {
                                    showGlassToast(
                                      modalCtx,
                                      'queue.join_error'.tr(),
                                      isError: true,
                                    );
                                    return;
                                  }

                                  setModalState(() => isSubmitting = true);

                                  final chosenSvc = services[
                                      selectedServiceIdx.clamp(0, services.length - 1)];
                                  final String chosenSvcName =
                                      (chosenSvc['name'] ?? niche.defaultServiceKey.tr())
                                          .toString();
                                  final String? chosenSvcId =
                                      chosenSvc['id']?.toString();

                                  Map<String, dynamic>? createdTicket;
                                  try {
                                    final rpcRes = await Supabase.instance.client.rpc(
                                      'join_walkin_queue',
                                      params: {
                                        'p_business_id': realBizId,
                                        'p_customer_name': name,
                                        'p_phone_number': phone.isNotEmpty ? phone : null,
                                        'p_service_name': chosenSvcName,
                                        'p_service_id': (chosenSvcId != null &&
                                                _uuidPattern.hasMatch(chosenSvcId))
                                            ? chosenSvcId
                                            : null,
                                        'p_assigned_staff_id': (selectedStaffId != null &&
                                                _uuidPattern.hasMatch(selectedStaffId!))
                                            ? selectedStaffId
                                            : null,
                                        'p_assigned_staff_name': selectedStaffName,
                                        'p_notes': notes.isNotEmpty ? notes : null,
                                        'p_is_on_premise_qr': isOnPremiseQr,
                                      },
                                    );
                                    if (rpcRes is Map) {
                                      createdTicket = Map<String, dynamic>.from(rpcRes);
                                      createdTicket['business_name'] = shopName;
                                      createdTicket['business_phone'] = shopPhone;
                                      createdTicket['business_address'] = shopAddress;
                                      if (resolvedShop != null) {
                                        createdTicket['businesses'] = resolvedShop;
                                      }
                                    }
                                  } on PostgrestException catch (e) {
                                    if (modalCtx.mounted) {
                                      setModalState(() => isSubmitting = false);
                                      showGlassToast(
                                        modalCtx,
                                        e.message.trim().isNotEmpty
                                            ? e.message.trim()
                                            : 'queue.join_error'.tr(),
                                        isError: true,
                                      );
                                    }
                                    return;
                                  } catch (_) {
                                    if (modalCtx.mounted) {
                                      setModalState(() => isSubmitting = false);
                                      showGlassToast(
                                        modalCtx,
                                        'queue.join_error'.tr(),
                                        isError: true,
                                      );
                                    }
                                    return;
                                  }

                                  if (createdTicket == null) {
                                    if (modalCtx.mounted) {
                                      setModalState(() => isSubmitting = false);
                                      showGlassToast(
                                        modalCtx,
                                        'queue.join_error'.tr(),
                                        isError: true,
                                      );
                                    }
                                    return;
                                  }

                                  final ticketNum =
                                      (createdTicket['ticket_number'] ?? 'A001').toString();

                                  if (modalCtx.mounted) {
                                    Navigator.pop(modalCtx);
                                  }

                                  if (mounted) {
                                    SharedPreferences.getInstance().then((p) {
                                      if (createdTicket!['id'] != null) {
                                        p.setString(
                                          'active_queue_ticket_id',
                                          createdTicket['id'].toString(),
                                        );
                                      }
                                      p.setString('active_queue_ticket_name', name);
                                      if (phone.isNotEmpty) {
                                        p.setString('active_queue_ticket_phone', phone);
                                      }
                                    });
                                    setState(() {
                                      _activeTicket = createdTicket;
                                      _peopleAhead = activeWaitingCount;
                                      _isLoading = false;
                                    });
                                    await _syncQueuePosition();
                                    _setupRealtimeSubscription(realBizId);
                                    if (!scaffoldCtx.mounted) return;
                                    showGlassToast(
                                      scaffoldCtx,
                                      'queue.joined_success'.tr(args: [ticketNum]),
                                    );
                                  }
                                },
                          icon: isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const HugeIcon(
                                  icon: HugeIcons.strokeRoundedTicket01,
                                  color: Colors.white,
                                  size: 20,
                                ),
                          label: Text(
                            'queue.confirm_take_ticket'.tr(),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        GlassNavButton.safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor:
            isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF8FAFC),
        body: SafeArea(
          child: Stack(
            children: [
              // Content flows seamlessly underneath FloatingTopBar (no top: 56 wall)
              Positioned.fill(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _activeTicket == null ||
                            _activeTicket!['status'] == 'cancelled'
                        ? _buildEmptyState(isDark)
                        : _buildTicketContent(isDark),
              ),

              FloatingTopBar(
                isDark: isDark,
                title: 'profile.live_queue'.tr(),
                fallbackRoute: '/customer-home',
                actions: [
                  GlassNavPill(
                    isDark: isDark,
                    items: [
                      GlassNavPillItem(
                        icon: HugeIcons.strokeRoundedQrCode,
                        iconColor: isDark ? Colors.white : Colors.black87,
                        tooltip: 'queue.scan_qr_short'.tr(),
                        onTap: _scanQueueQr,
                      ),
                      GlassNavPillItem(
                        icon: HugeIcons.strokeRoundedRefresh,
                        iconColor: isDark ? Colors.white : Colors.black87,
                        tooltip: 'queue.refresh_status'.tr(),
                        onTap: () => _loadCustomerTicket(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    final targetShopName =
        (_targetShop?['business_name'] ?? _targetShop?['name'])?.toString();
    final targetShopId =
        (_targetShop?['id'] ?? widget.initialBusinessId)?.toString();
    final bool canJoinDirect =
        (_canDirectJoin || _shopAllowRemoteJoin) &&
            targetShopId != null &&
            targetShopId.isNotEmpty;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 76, 28, 36),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const HugeIcon(
              icon: HugeIcons.strokeRoundedTicket01,
              color: Color(0xFF10B981),
              size: 48,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'queue.no_active_queue'.tr(),
            style: GoogleFonts.outfit(
              color: isDark ? Colors.white : Colors.black87,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'queue.no_active_queue_desc'.tr(),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isDark ? Colors.white60 : Colors.black54,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 24),
          if (targetShopName != null &&
              targetShopName.isNotEmpty &&
              targetShopId != null &&
              targetShopId.isNotEmpty) ...[
            // Live Queue Status Board
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                  width: 1.2,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Color(0xFF10B981),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '${'queue.live_board_title'.tr()} • $targetShopName',
                          style: const TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.04)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Text(
                                'queue.now_serving_label'.tr(),
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _shopLiveServingNumber ?? '-',
                                style: GoogleFonts.outfit(
                                  color: isDark
                                      ? Colors.white
                                      : Colors.black87,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.04)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Text(
                                'queue.waiting_count_label'.tr(),
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _shopLiveWaitingCount == 0
                                    ? '0'
                                    : 'queue.waiting_people_val'.tr(
                                        args: [
                                          _shopLiveWaitingCount.toString(),
                                          _shopLiveEstWait.toString(),
                                        ],
                                      ),
                                textAlign: TextAlign.center,
                                style: GoogleFonts.outfit(
                                  color: const Color(0xFF10B981),
                                  fontSize: _shopLiveWaitingCount == 0
                                      ? 22
                                      : 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (canJoinDirect) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () => _showJoinQueueSheet(
                          targetShopId,
                          preloadedShop: _targetShop,
                        ),
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedTicket01,
                          size: 18,
                          color: Colors.white,
                        ),
                        label: Text(
                          'queue.take_ticket_for_shop'.tr(args: [targetShopName]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedQrCode,
                            color: Color(0xFFF59E0B),
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'queue.scan_at_counter_notice'.tr(),
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white70
                                    : Colors.black87,
                                fontSize: 11.5,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF42A5F5),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _scanQueueQr,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const HugeIcon(
                    icon: HugeIcons.strokeRoundedQrCode,
                    size: 20,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'queue.scan_qr_short'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? Colors.white : Colors.black87,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                side: BorderSide(
                  color: isDark ? Colors.white24 : Colors.black26,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () {
                Navigator.pop(context);
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedStore01,
                    size: 18,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'queue.find_nearby'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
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

  Widget _buildTicketContent(bool isDark) {
    final ticket = _activeTicket!;
    final bizMap = ticket['businesses'] is Map
        ? Map<String, dynamic>.from(ticket['businesses'] as Map)
        : _targetShop;
    final niche = _nicheForShop(bizMap);

    final ticketNum = ticket['ticket_number'] as String? ?? 'A001';
    final shopName = (ticket['business_name'] ??
            bizMap?['business_name'] ??
            'my_bookings.default_store'.tr())
        .toString();
    final shopPhone =
        (ticket['business_phone'] ?? bizMap?['business_phone'] ?? '').toString();
    final shopAddress = _formatBusinessAddress(
      bizMap,
      fallback: ticket['business_address']?.toString() ?? '',
    );
    final rawService = (ticket['service_name'] ?? '').toString().trim();
    final serviceName =
        rawService.isNotEmpty ? rawService : niche.defaultServiceKey.tr();
    final station = ticket['station_or_chair']?.toString().trim();
    final staffName = ticket['assigned_staff_name']?.toString().trim();
    final status = (ticket['status'] as String? ?? 'waiting').toLowerCase();

    final int effAvg = _shopAvgMins > 0 ? _shopAvgMins : 15;
    final int effChairs = (staffName != null && staffName.isNotEmpty)
        ? 1
        : (_shopTotalChairs > 0 ? _shopTotalChairs : 1);
    final int waitMin = _peopleAhead == 0
        ? (effAvg < 10 ? effAvg : 5)
        : ((_peopleAhead * effAvg) / effChairs).ceil();

    final isCalling = status == 'calling';
    final isServing = status == 'serving';
    final isCompleted = status == 'completed';

    Color bannerColor;
    String bannerTitle;
    String bannerSubtitle;
    List<List<dynamic>> bannerIcon;

    if (isCalling) {
      bannerColor = const Color(0xFFF59E0B);
      bannerTitle = 'queue.banner_calling_title'.tr();
      bannerSubtitle = (station != null && station.isNotEmpty)
          ? 'queue.banner_calling_station'.tr(args: [station])
          : 'queue.banner_calling_counter'.tr();
      bannerIcon = HugeIcons.strokeRoundedNotification01;
    } else if (isServing) {
      bannerColor = const Color(0xFF10B981);
      bannerTitle = 'queue.banner_serving_title'.tr();
      bannerSubtitle = 'queue.banner_serving_sub'.tr(
        args: [
          (station != null && station.isNotEmpty)
              ? station
              : niche.stationLabelKey.tr(),
        ],
      );
      bannerIcon = niche.servingIcon;
    } else if (isCompleted) {
      bannerColor = const Color(0xFF6B7280);
      bannerTitle = 'queue.banner_completed_title'.tr();
      bannerSubtitle = 'queue.banner_completed_sub'.tr();
      bannerIcon = HugeIcons.strokeRoundedCheckmarkCircle02;
    } else {
      bannerColor = const Color(0xFF3B82F6);
      bannerTitle = 'queue.banner_waiting_title'.tr();
      bannerSubtitle = 'queue.banner_waiting_sub'.tr(args: ['$waitMin']);
      bannerIcon = HugeIcons.strokeRoundedHourglass;
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 74, 20, 32),
      child: Column(
        children: [
          // 1. Live Animated Status Banner
          ScaleTransition(
            scale: isCalling
                ? _pulseAnimation
                : const AlwaysStoppedAnimation(1.0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [bannerColor, bannerColor.withValues(alpha: 0.8)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: bannerColor.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: HugeIcon(
                      icon: bannerIcon,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bannerTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          bannerSubtitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          // 2. Main Boarding-Pass Style Ticket Card
          Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: isCalling
                    ? const Color(0xFFF59E0B)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.06)),
                width: isCalling ? 2 : 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.06),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                // Ticket Header: Shop Info
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: const Color(0xFF42A5F5).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const HugeIcon(
                          icon: HugeIcons.strokeRoundedStore01,
                          color: Color(0xFF42A5F5),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shopName,
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            if (shopAddress.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                shopAddress,
                                style: TextStyle(
                                  color: isDark ? Colors.white60 : Colors.black54,
                                  fontSize: 12,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Perforated Divider
                _buildPerforatedDivider(isDark),

                // Ticket Number & Live Queue Rank
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: Column(
                    children: [
                      if (_currentServingNumber != null &&
                          _currentServingNumber != ticketNum) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${'queue.now_serving_label'.tr()}: $_currentServingNumber',
                            style: const TextStyle(
                              color: Color(0xFF10B981),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                      Text(
                        'queue.your_number'.tr().toUpperCase(),
                        style: TextStyle(
                          color: isDark ? Colors.white38 : Colors.black38,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        ticketNum,
                        style: GoogleFonts.outfit(
                          color: bannerColor,
                          fontSize: 48,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Queue Position Pill
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF303030)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            HugeIcon(
                              icon: _peopleAhead == 0
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedUserGroup,
                              size: 16,
                              color: _peopleAhead == 0
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF3B82F6),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _peopleAhead == 0
                                  ? 'queue.people_ahead_zero'.tr()
                                  : 'queue.people_ahead_count'.tr(
                                      args: [_peopleAhead.toString()],
                                    ),
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Niche-Aware Service & Assignment Details
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0C0C0C)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark ? Colors.white10 : Colors.black12,
                      ),
                    ),
                    child: Column(
                      children: [
                        _buildDetailRow(
                          'queue.detail_service'.tr(),
                          serviceName,
                          isDark,
                        ),
                        const SizedBox(height: 10),
                        _buildDetailRow(
                          niche.stationLabelKey.tr(),
                          (station != null && station.isNotEmpty)
                              ? station
                              : 'queue.to_be_assigned'.tr(),
                          isDark,
                          highlight: station != null && station.isNotEmpty,
                        ),
                        const SizedBox(height: 10),
                        _buildDetailRow(
                          niche.staffLabelKey.tr(),
                          (staffName != null && staffName.isNotEmpty)
                              ? staffName
                              : niche.anyStaffKey.tr(),
                          isDark,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 20),

                // QR Code for counter scanning
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: 'NGAM_QUEUE:${ticket['id']}:$ticketNum',
                    version: QrVersions.auto,
                    size: 140,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'queue.show_qr_when_called'.tr(),
                  style: TextStyle(
                    color: isDark ? Colors.white38 : Colors.black45,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    'queue.guest_saved_note'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isDark ? Colors.white30 : Colors.black38,
                      fontSize: 10.5,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 3. Quick Actions
          if (shopPhone.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF10B981),
                      side: const BorderSide(color: Color(0xFF10B981)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => _callShop(shopPhone),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedCall,
                      size: 18,
                      color: Color(0xFF10B981),
                    ),
                    label: Text(
                      'queue.contact_store'.tr(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF25D366),
                      side: const BorderSide(color: Color(0xFF25D366)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => _whatsappShop(shopPhone),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedMessage01,
                      color: Color(0xFF25D366),
                      size: 18,
                    ),
                    label: Text(
                      'queue.whatsapp'.tr(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),

          if (!isCompleted) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFEF4444),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _cancelTicket,
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedCancel01,
                  size: 16,
                  color: Colors.redAccent,
                ),
                label: Text(
                  'queue.cancel_ticket'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String value,
    bool isDark, {
    bool highlight = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: isDark ? Colors.white60 : Colors.black54,
            fontSize: 13,
          ),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: highlight
                  ? const Color(0xFF10B981)
                  : (isDark ? Colors.white : Colors.black87),
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPerforatedDivider(bool isDark) {
    return Row(
      children: [
        Container(
          width: 16,
          height: 32,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF8FAFC),
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(16),
              bottomRight: Radius.circular(16),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final boxWidth = constraints.constrainWidth();
              const dashWidth = 6.0;
              const dashHeight = 1.0;
              final dashCount = (boxWidth / (2 * dashWidth)).floor();
              return Flex(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                direction: Axis.horizontal,
                children: List.generate(dashCount, (_) {
                  return SizedBox(
                    width: dashWidth,
                    height: dashHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                      ),
                    ),
                  );
                }),
              );
            },
          ),
        ),
        Container(
          width: 16,
          height: 32,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF8FAFC),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              bottomLeft: Radius.circular(16),
            ),
          ),
        ),
      ],
    );
  }
}
