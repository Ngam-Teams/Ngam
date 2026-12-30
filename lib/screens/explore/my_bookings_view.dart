import 'dart:async';
import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../widgets/ngam_skeleton_shimmer.dart';
import '../../widgets/ngam_network_image.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../utils/business_industry_helper.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/ngam_ref.dart';
import '../../utils/payment_method_formatter.dart';
import '../../services/verified_review_service.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/verified_review_sheet.dart';
import 'booking_ticket_screen.dart';
import 'store_route_loader.dart';
import 'order_status_tracker_screen.dart';

class MyBookingsView extends StatefulWidget {
  final int initialCategoryFilter; // 0 = Semua, 1 = Tempahan, 2 = Pesanan
  final bool isEmbedded;
  final double topHeaderClearance;
  final ValueChanged<int>? onActiveCountChanged;
  const MyBookingsView({
    super.key,
    this.initialCategoryFilter = 0,
    this.isEmbedded = false,
    this.topHeaderClearance = 0.0,
    this.onActiveCountChanged,
  });

  @override
  State<MyBookingsView> createState() => _MyBookingsViewState();
}

class _MyBookingsViewState extends State<MyBookingsView> with WidgetsBindingObserver {
  // Sticky in-memory cache per user so reopening or WebSocket reconnect never flashes/disappears
  static String? _cachedUid;
  static List<Map<String, dynamic>> _cachedBookings = [];
  static List<Map<String, dynamic>> _cachedOrders = [];
  static final Map<String, Map<String, dynamic>> _staticBusinessCache = {};
  static final Map<String, List<Map<String, dynamic>>> _staticOrderItemsCache = {};
  static final Map<String, Map<String, dynamic>> _staticOrderShipmentCache = {};

  int _selectedTab = 0; // 0 = Aktif / Akan Datang, 1 = Sejarah
  late int _categoryFilter; // 0 = Semua, 1 = Tempahan (Booking), 2 = Pesanan (Order)

  List<Map<String, dynamic>> _bookings = [];
  List<Map<String, dynamic>> _orders = [];
  bool _isInitialLoading = true;
  bool _isRefreshing = false;

  RealtimeChannel? _realtimeChannel;
  Timer? _periodicRefreshTimer;
  Timer? _debounceRefreshTimer;
  final Set<String> _autoExpiredOrderIds = {};
  final Set<String> _autoExpiredBookingIds = {};

  final Map<String, Map<String, dynamic>> _businessCache = {};
  final Map<String, List<Map<String, dynamic>>> _orderItemsCache = {};
  final Map<String, Map<String, dynamic>> _orderShipmentCache = {};
  final Set<String> _pendingOrderItemFetches = {};
  final Set<String> _pendingBizFetches = {};

  void _loadOrderItemsForIds(List<String> orderIds) async {
    final toFetch = orderIds
        .map((id) => id.trim().toLowerCase())
        .where((id) => id.isNotEmpty && !_orderItemsCache.containsKey(id) && !_pendingOrderItemFetches.contains(id))
        .toSet()
        .toList();
    if (toFetch.isEmpty) return;
    _pendingOrderItemFetches.addAll(toFetch);

    try {
      final rows = await Supabase.instance.client
          .from('order_items')
          .select('order_id, product_name, quantity, unit_price, subtotal')
          .inFilter('order_id', toFetch);

      List<dynamic> shipmentRows = [];
      try {
        shipmentRows = await Supabase.instance.client
            .from('order_shipments')
            .select('order_id, courier_name, awb_number, status, latest_tracking_status, created_at')
            .inFilter('order_id', toFetch)
            .order('created_at', ascending: false);
      } catch (se) {
        debugPrint('[MyBookingsView] Shipment fetch skipped/error: $se');
      }

      if (!mounted) return;
      setState(() {
        for (final id in toFetch) {
          _orderItemsCache[id] = [];
          _staticOrderItemsCache[id] = [];
        }
        for (final r in (rows as List)) {
          final oid = (r['order_id']?.toString() ?? '').trim().toLowerCase();
          if (oid.isNotEmpty) {
            final map = Map<String, dynamic>.from(r as Map);
            _orderItemsCache.putIfAbsent(oid, () => []).add(map);
            _staticOrderItemsCache.putIfAbsent(oid, () => []).add(map);
          }
        }
        for (final s in shipmentRows) {
          final oid = (s['order_id']?.toString() ?? '').trim().toLowerCase();
          if (oid.isNotEmpty && !_orderShipmentCache.containsKey(oid)) {
            final map = Map<String, dynamic>.from(s as Map);
            _orderShipmentCache[oid] = map;
            _staticOrderShipmentCache[oid] = map;
          }
        }
      });
    } catch (e) {
      debugPrint('[MyBookingsView] Error loading order items: $e');
    } finally {
      _pendingOrderItemFetches.removeAll(toFetch);
    }
  }

  void _loadBusinessIfNeeded(String bizId) async {
    if (bizId.isEmpty || _businessCache.containsKey(bizId) || _pendingBizFetches.contains(bizId)) return;
    _pendingBizFetches.add(bizId);

    try {
      final row = await Supabase.instance.client
          .from('businesses')
          .select('id, business_name, business_industry, business_logo_url, business_cover_url')
          .eq('id', bizId)
          .maybeSingle();

      if (row != null && mounted) {
        setState(() {
          _businessCache[bizId] = Map<String, dynamic>.from(row);
        });
      }
    } catch (_) {
    } finally {
      _pendingBizFetches.remove(bizId);
    }
  }

  Widget _buildStoreLogo(String? logoUrl, String storeName, {double size = 60, BorderRadius? borderRadius}) {
    final radius = borderRadius ?? BorderRadius.circular(16);
    final hasUrl = logoUrl != null && logoUrl.trim().isNotEmpty && logoUrl.startsWith('http');
    final initial = storeName.trim().isNotEmpty ? storeName.trim().substring(0, 1).toUpperCase() : 'N';

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: size,
        height: size,
        child: hasUrl
            ? NgamNetworkImage(
                imageUrl: logoUrl,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round().clamp(160, 240),
                errorBuilder: (_) => _buildAvatarFallback(initial, size),
              )
            : _buildAvatarFallback(initial, size),
      ),
    );
  }

  Widget _buildAvatarFallback(String initial, double size) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF2563EB), Color(0xFF00E5FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w900,
          fontSize: size * 0.42,
          letterSpacing: -0.5,
        ),
      ),
    );
  }

  Set<String> _reviewedBookingIds = {};

  Future<void> _loadReviewedBookingIds() async {
    final res = await VerifiedReviewService.fetchMyReviewedIds();
    if (mounted) {
      setState(() => _reviewedBookingIds = res.bookingIds);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _categoryFilter = widget.initialCategoryFilter;
    _loadReviewedBookingIds();

    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid != null && uid == _cachedUid) {
      _bookings = List<Map<String, dynamic>>.from(_cachedBookings);
      _orders = List<Map<String, dynamic>>.from(_cachedOrders);
      _businessCache.addAll(_staticBusinessCache);
      _orderItemsCache.addAll(_staticOrderItemsCache);
      _orderShipmentCache.addAll(_staticOrderShipmentCache);
      if (_bookings.isNotEmpty || _orders.isNotEmpty) {
        _isInitialLoading = false;
      }
    } else if (uid != _cachedUid) {
      _cachedUid = uid;
      _cachedBookings = [];
      _cachedOrders = [];
      _staticOrderItemsCache.clear();
      _staticOrderShipmentCache.clear();
    }

    _preloadBusinesses();
    _refreshAll(silent: !_isInitialLoading);
    _setupRealtime();

    // Keep data fresh even when WebSocket sleeps on mobile Chrome/PWA
    _periodicRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) _refreshAll(silent: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _periodicRefreshTimer?.cancel();
    _debounceRefreshTimer?.cancel();
    if (_realtimeChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_realtimeChannel!);
      } catch (_) {}
      _realtimeChannel = null;
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshAll(silent: true);
    }
  }

  void _setupRealtime() {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      _realtimeChannel = Supabase.instance.client
          .channel('my_bookings_live_${uid.substring(0, 8)}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'bookings',
            callback: (_) => _scheduleSilentRefresh(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'orders',
            callback: (_) => _scheduleSilentRefresh(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'order_shipments',
            callback: (_) => _scheduleSilentRefresh(),
          )
          .subscribe();
    } catch (e) {
      debugPrint('[MyBookingsView] Realtime channel setup error: $e');
    }
  }

  void _scheduleSilentRefresh() {
    _debounceRefreshTimer?.cancel();
    _debounceRefreshTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _refreshAll(silent: true);
    });
  }

  Future<void> _refreshAll({bool silent = true}) async {
    if (_isRefreshing) return;
    final myUid = Supabase.instance.client.auth.currentUser?.id;
    if (myUid == null) {
      if (mounted && _isInitialLoading) {
        setState(() => _isInitialLoading = false);
      }
      return;
    }

    _isRefreshing = true;
    final db = Supabase.instance.client;

    try {
      List<Map<String, dynamic>>? fetchedBookings;
      List<Map<String, dynamic>>? fetchedOrders;

      // 1. Fetch user bookings (with resilient fallback)
      try {
        final bRows = await db
            .from('bookings')
            .select('*')
            .or('customer_id.eq.$myUid,booking_metadata->>customer_auth_id.eq.$myUid')
            .order('created_at', ascending: false)
            .limit(100);
        fetchedBookings = (bRows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } catch (_) {
        try {
          final bRows = await db
              .from('bookings')
              .select('*')
              .order('created_at', ascending: false)
              .limit(150);
          fetchedBookings = (bRows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        } catch (be) {
          debugPrint('[MyBookingsView] Bookings fetch error (keeping cache): $be');
        }
      }

      // 2. Fetch user orders
      try {
        final oRows = await db
            .from('orders')
            .select('*')
            .eq('owner_user_id', myUid)
            .order('created_at', ascending: false)
            .limit(100);
        fetchedOrders = (oRows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } catch (oe) {
        debugPrint('[MyBookingsView] Orders fetch error (keeping cache): $oe');
      }

      // 3. Always refresh order_shipments for current orders so courier steps stay up to date
      final ordersForShipments = fetchedOrders ?? _orders;
      final orderIds = ordersForShipments
          .map((o) => (o['id']?.toString() ?? '').trim().toLowerCase())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      Map<String, Map<String, dynamic>>? freshShipments;
      if (orderIds.isNotEmpty) {
        try {
          final sRows = await db
              .from('order_shipments')
              .select('order_id, courier_name, awb_number, status, latest_tracking_status, created_at')
              .inFilter('order_id', orderIds)
              .order('created_at', ascending: false);
          freshShipments = {};
          for (final s in (sRows as List)) {
            final oid = (s['order_id']?.toString() ?? '').trim().toLowerCase();
            if (oid.isNotEmpty && !freshShipments.containsKey(oid)) {
              freshShipments[oid] = Map<String, dynamic>.from(s as Map);
            }
          }
        } catch (se) {
          debugPrint('[MyBookingsView] Shipments refresh skipped: $se');
        }
      }

      if (!mounted) return;
      setState(() {
        if (fetchedBookings != null) {
          _bookings = fetchedBookings;
          _cachedUid = myUid;
          _cachedBookings = List<Map<String, dynamic>>.from(fetchedBookings);
        }
        if (fetchedOrders != null) {
          _orders = fetchedOrders;
          _cachedUid = myUid;
          _cachedOrders = List<Map<String, dynamic>>.from(fetchedOrders);
        }
        if (freshShipments != null) {
          _orderShipmentCache.addAll(freshShipments);
          _staticOrderShipmentCache.addAll(freshShipments);
        }
        _isInitialLoading = false;
      });
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _preloadBusinesses() async {
    try {
      final rows = await Supabase.instance.client
          .from('businesses')
          .select('id, business_name, business_industry, business_logo_url, business_cover_url');
      if (!mounted) return;
      setState(() {
        for (final r in (rows as List)) {
          final id = r['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            final map = Map<String, dynamic>.from(r as Map);
            _businessCache[id] = map;
            _staticBusinessCache[id] = map;
          }
        }
      });
    } catch (_) {}
  }

  int _lastReportedActiveCount = -1;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final double filtersTopOffset = widget.isEmbedded
        ? widget.topHeaderClearance
        : 66.0;
    final double listTopPadding = filtersTopOffset + 90.0;

    final Widget floatingFilters = Positioned(
      top: filtersTopOffset,
      left: 16,
      right: 16,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // --- COMPACT CATEGORY FILTER PILLS (Semua / Tempahan / Pesanan) ---
          GlassContainer(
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
              height: 36,
              padding: const EdgeInsets.all(3),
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
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  _buildCategoryChip('my_bookings.filter_all'.tr(), 0, HugeIcons.strokeRoundedLayers01, isDark),
                  const SizedBox(width: 4),
                  _buildCategoryChip('my_bookings.filter_slot'.tr(), 1, HugeIcons.strokeRoundedCalendar03, isDark),
                  const SizedBox(width: 4),
                  _buildCategoryChip('my_bookings.filter_orders'.tr(), 2, HugeIcons.strokeRoundedShoppingCart02, isDark),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // --- COMPACT TAB BAR (Aktif vs Sejarah) — Liquid Glass Sliding Pill ---
          GlassContainer(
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
              height: 38,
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
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    alignment: _selectedTab == 0 ? Alignment.centerLeft : Alignment.centerRight,
                    child: FractionallySizedBox(
                      widthFactor: 0.5,
                      heightFactor: 1.0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(50.0),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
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
                      _buildTabButton(
                        'my_bookings.tab_active'.tr(),
                        0,
                        isDark,
                        icon: HugeIcons.strokeRoundedFlash,
                      ),
                      _buildTabButton(
                        'my_bookings.tab_history'.tr(),
                        1,
                        isDark,
                        icon: HugeIcons.strokeRoundedTime02,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    final Widget bodyColumn = Stack(
      children: [
        // --- FULL-BLEED SCROLLABLE LIST (flows underneath all 3 Liquid Glass bars) ---
        Positioned.fill(
          child: Builder(
            builder: (context) {
              if (_isInitialLoading && _bookings.isEmpty && _orders.isEmpty) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(16, listTopPadding, 16, 0),
                  child: NgamSkeletonShimmer.cardList(cardHeight: 112),
                );
              }

                            final myUid = Supabase.instance.client.auth.currentUser?.id;

                            // 1. Format Bookings (including prepaid bookings awaiting online payment!)
                            final rawBookings = _bookings;
                            final myBookings = rawBookings.where((b) {
                              final meta = b['booking_metadata'] as Map<String, dynamic>?;
                              final belongsToUser =
                                  b['customer_id'] == myUid || meta?['customer_auth_id'] == myUid;
                              if (!belongsToUser) return false;

                              final st = (b['status']?.toString() ?? '').toLowerCase();
                              if (st != 'holding') return true;

                              // Only include 'holding' rows that have entered payment (prepaid awaiting payment)
                              final paySt = (meta?['payment_status']?.toString() ?? '').toLowerCase();
                              final hasRef = ((meta?['short_ref'] ?? meta?['booking_id'])?.toString().trim().isNotEmpty ?? false);
                              final isAwaitingPayHold = paySt == 'pending' && hasRef;
                              if (!isAwaitingPayHold) return false;

                              // Auto-expire unpaid prepaid booking holds after 10 minutes (or payment_expires_at)
                              final expStr = meta?['payment_expires_at']?.toString().trim() ?? '';
                              final parsedExp = expStr.isNotEmpty ? DateTime.tryParse(expStr)?.toLocal() : null;
                              final createdDt = DateTime.tryParse(b['created_at']?.toString() ?? '')?.toLocal();
                              final expiresAt = parsedExp ?? createdDt?.add(const Duration(minutes: 10));
                              if (expiresAt != null && DateTime.now().isAfter(expiresAt)) {
                                final bid = b['id']?.toString() ?? '';
                                if (bid.isNotEmpty && !_autoExpiredBookingIds.contains(bid)) {
                                  _autoExpiredBookingIds.add(bid);
                                  final cancelMeta = {
                                    ...?meta,
                                    'cancellation_reason': 'order_status.cancel_reason_auto_expired'.tr(),
                                    'cancelled_at': DateTime.now().toUtc().toIso8601String(),
                                  };
                                  Supabase.instance.client
                                      .from('bookings')
                                      .update({'status': 'cancelled', 'booking_metadata': cancelMeta})
                                      .eq('id', bid)
                                      .eq('status', 'holding')
                                      .then((_) => _scheduleSilentRefresh(), onError: (_) {});
                                }
                              }
                              return true;
                            }).toList();

                            final formattedBookings = myBookings.map<Map<String, dynamic>>((dbItem) {
                              final meta = dbItem['booking_metadata'] as Map<String, dynamic>? ?? {};
                              final bizId = dbItem['business_id']?.toString() ?? '';
                              if (bizId.isNotEmpty && !_businessCache.containsKey(bizId)) {
                                _loadBusinessIfNeeded(bizId);
                              }
                              final biz = _businessCache[bizId];

                              String displayDate = dbItem['booking_date'] ?? '';
                              final rawOutStr = (meta['check_out_date'] ?? '').toString().trim();
                              final nightsNum = int.tryParse((meta['nights_count'] ?? '').toString()) ?? 0;
                              final bool isStayBooking =
                                  rawOutStr.isNotEmpty ||
                                  nightsNum > 0 ||
                                  (meta['room_id'] ?? '').toString().trim().isNotEmpty ||
                                  (meta['room_name'] ?? '').toString().trim().isNotEmpty ||
                                  (meta['stay_kind'] ?? '').toString().trim().isNotEmpty ||
                                  (meta['booking_type']?.toString().toLowerCase() == 'hospitality') ||
                                  (meta['booking_type']?.toString().toLowerCase() == 'pethotel');
                              if (displayDate.isNotEmpty) {
                                try {
                                  DateTime parsed = DateTime.parse(displayDate);
                                  const weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
                                  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
                                  final inFmt = "${weekdays[parsed.weekday - 1]}, ${parsed.day} ${months[parsed.month - 1]}";
                                  DateTime? parsedOut = rawOutStr.isNotEmpty ? DateTime.tryParse(rawOutStr) : null;
                                  if (parsedOut == null && nightsNum > 0) {
                                    parsedOut = parsed.add(Duration(days: nightsNum));
                                  }
                                  if (parsedOut != null && parsedOut.isAfter(parsed)) {
                                    final outFmt = "${weekdays[parsedOut.weekday - 1]}, ${parsedOut.day} ${months[parsedOut.month - 1]}";
                                    final effN = nightsNum > 0 ? nightsNum : parsedOut.difference(parsed).inDays;
                                    displayDate = "$inFmt → $outFmt (${'booking.nights_unit'.tr(args: ['$effN'])})";
                                  } else {
                                    displayDate = inFmt;
                                  }
                                } catch (_) {}
                              }

                              String displayPrice = meta['total_price']?.toString() ?? 'RM0';
                              if (!displayPrice.startsWith('RM')) displayPrice = 'RM$displayPrice';

                              // Prioritize store logo url
                              final bizLogo = biz?['business_logo_url']?.toString().trim();
                              final bizCover = biz?['business_cover_url']?.toString().trim();
                              final shopImg = (bizLogo != null && bizLogo.isNotEmpty && bizLogo.startsWith('http'))
                                  ? bizLogo
                                  : ((bizCover != null && bizCover.isNotEmpty && bizCover.startsWith('http'))
                                      ? bizCover
                                      : (meta['shop_image']?.toString() ?? ''));

                              final shopName = (meta['shop_name'] != null &&
                                      meta['shop_name'].toString().trim().isNotEmpty &&
                                      meta['shop_name'].toString().toLowerCase() != 'kedai ngam' &&
                                      meta['shop_name'].toString().toLowerCase() != 'store')
                                  ? meta['shop_name']
                                  : (biz?['business_name'] ?? meta['shop_name'] ?? 'my_bookings.default_store'.tr());

                              final dbServiceName = dbItem['service_name']?.toString().trim();
                              final validDbService = (dbServiceName != null &&
                                      dbServiceName.isNotEmpty &&
                                      dbServiceName.toLowerCase() != 'holding...')
                                  ? dbServiceName
                                  : null;
                              final serviceName = meta['service_name'] ??
                                  validDbService ??
                                  meta['service'] ??
                                  meta['title'] ??
                                  'my_bookings.default_service'.tr();
                              final providerName = meta['provider_name'] ?? meta['court_name'] ?? meta['staff_name'] ?? 'my_bookings.default_staff'.tr();
                              final specialRequest = meta['special_request'] ?? meta['notes'] ?? dbItem['notes']?.toString();

                              final rawBookingMetaRef = (meta['booking_id'] ?? meta['short_ref'])?.toString().trim();
                              final bookingCreatedDt = DateTime.tryParse(dbItem['created_at']?.toString() ?? '');
                              final bookingDisplayRef = (rawBookingMetaRef != null && NgamRef.isValid(rawBookingMetaRef))
                                  ? rawBookingMetaRef.toUpperCase()
                                  : NgamRef.booking(dbItem['id']?.toString(), bookingCreatedDt);

                              final normStatus = (dbItem['status']?.toString() ?? 'pending').toLowerCase();
                              final normPayStatus = (meta['payment_status']?.toString() ?? 'unpaid').toLowerCase();
                              final isAwaitingPayment = normStatus == 'holding' && normPayStatus == 'pending';

                              return {
                                'record_type': 'booking',
                                'created_at': dbItem['created_at']?.toString() ?? '',
                                'db_id': dbItem['id'],
                                'shopId': bizId,
                                'id': bookingDisplayRef,
                                'title': shopName,
                                'serviceName': serviceName,
                                'providerName': providerName,
                                'specialRequest': specialRequest,
                                'category': (() {
                                  final rawCat = (meta['category'] ?? biz?['business_industry'] ?? '').toString().trim();
                                  if (rawCat.isEmpty) return 'my_bookings.default_service'.tr();
                                  return NgamCategoryCatalog.formatShopLabel({'business_type': rawCat});
                                })(),
                                'img': shopImg,
                                'date': displayDate,
                                'rawDate': dbItem['booking_date']?.toString() ?? '',
                                'time': dbItem['booking_time'] ?? '',
                                'totalPrice': displayPrice,
                                'status': normStatus,
                                'paymentMethod': meta['payment_method']?.toString(),
                                'paymentStatus': normPayStatus,
                                'isAwaitingPayment': isAwaitingPayment,
                                'paymentExpiresAt': meta['payment_expires_at']?.toString(),
                                'rawMeta': meta,
                                'pax': dbItem['pax'] ?? meta['pax'],
                                'checkOutDate': meta['check_out_date'],
                                'nightsCount': nightsNum,
                                'isStay': isStayBooking,
                              };
                            }).toList();

                            // 2. Format Orders
                            final rawOrders = _orders;
                            final myOrders = rawOrders.where((o) {
                              if (myUid == null) return false;
                              if (o['owner_user_id'] != myUid) return false;
                              final src = (o['source'] ?? 'online').toString().toLowerCase();
                              final payMethod = (o['payment_method'] ?? 'cash').toString().toLowerCase();
                              final payStatus = (o['payment_status'] ?? '').toString().toLowerCase();
                              final status = (o['status'] ?? '').toString().toLowerCase();
                              final rawNotes = (o['notes'] ?? '').toString();

                              // Auto-expire unpaid online orders after 1 hour (60 minutes) and restore stock
                              if (src != 'pos' &&
                                  payMethod != 'cash' &&
                                  payStatus == 'pending' &&
                                  status == 'pending') {
                                final createdDt = DateTime.tryParse(o['created_at']?.toString() ?? '')?.toLocal();
                                if (createdDt != null &&
                                    DateTime.now().difference(createdDt).inMinutes >= 60) {
                                  final oid = o['id']?.toString() ?? '';
                                  if (oid.isNotEmpty && !_autoExpiredOrderIds.contains(oid)) {
                                    _autoExpiredOrderIds.add(oid);
                                    final expReason = 'order_status.cancel_reason_auto_expired'.tr();
                                    final cleanNotes = rawNotes.replaceAll(RegExp(r'\[Sebab Batal:[^\]]*\]'), '').trim();
                                    final newNotes = cleanNotes.isEmpty
                                        ? '[Sebab Batal: $expReason]'
                                        : '$cleanNotes [Sebab Batal: $expReason]';
                                    Supabase.instance.client
                                        .from('orders')
                                        .update({'status': 'cancelled', 'notes': newNotes})
                                        .eq('id', oid)
                                        .neq('payment_status', 'paid')
                                        .then((_) async {
                                          try {
                                            await Supabase.instance.client.rpc(
                                              'restore_order_stock',
                                              params: {'p_order_id': oid},
                                            );
                                          } catch (_) {}
                                          _scheduleSilentRefresh();
                                        }, onError: (_) {});
                                  }
                                }
                              }

                              // Hide legacy silent draft cancellations that have no cancellation reason
                              if (status == 'cancelled' &&
                                  payStatus == 'pending' &&
                                  !rawNotes.contains('[Sebab Batal:')) {
                                return false;
                              }
                              return true;
                            }).toList();

                            // Collect uncached order ids for batch fetch
                            final uncachedOids = myOrders
                                .map((o) => (o['id']?.toString() ?? '').toLowerCase().trim())
                                .where((id) => id.isNotEmpty && !_orderItemsCache.containsKey(id) && !_pendingOrderItemFetches.contains(id))
                                .toSet()
                                .toList();
                            if (uncachedOids.isNotEmpty) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _loadOrderItemsForIds(uncachedOids);
                              });
                            }

                            final formattedOrders = myOrders.map<Map<String, dynamic>>((o) {
                              final bizId = o['business_id']?.toString() ?? '';
                              if (bizId.isNotEmpty && !_businessCache.containsKey(bizId)) {
                                _loadBusinessIfNeeded(bizId);
                              }
                              final biz = _businessCache[bizId];
                              final String rawNotes = o['notes']?.toString() ?? '';
                              
                              final isFnbOrder = BusinessIndustryHelper.isFnb(
                                industry: biz?['business_industry']?.toString(),
                                shopName: biz?['business_name']?.toString(),
                              );
                              String fulfillment = isFnbOrder
                                  ? 'my_bookings.fulfillment_takeaway'.tr()
                                  : 'my_bookings.fulfillment_pickup'.tr();
                              final match = RegExp(r'\[([^\]]+)\]').firstMatch(rawNotes);
                              if (match != null) {
                                fulfillment = match.group(1) ?? fulfillment;
                              } else if (o['source'] == 'table') {
                                fulfillment = 'my_bookings.fulfillment_dine_in'.tr();
                              } else if (o['source'] == 'delivery') {
                                fulfillment = 'my_bookings.fulfillment_delivery'.tr();
                              } else if (o['source'] == 'pre_order') {
                                fulfillment = 'my_bookings.fulfillment_preorder'.tr();
                              }

                              // Extract clean customer note
                              final cleanNote = rawNotes.replaceAll(RegExp(r'\[.*?\]'), '').trim();

                              String formattedTime = '';
                              final createdStr = o['created_at']?.toString() ?? '';
                              DateTime? orderCreatedDt;
                              if (createdStr.isNotEmpty) {
                                try {
                                  orderCreatedDt = DateTime.parse(createdStr).toLocal();
                                  formattedTime = DateFormat('d MMM, h:mm a').format(orderCreatedDt);
                                } catch (_) {}
                              }

                              final double totalVal = (o['total'] as num?)?.toDouble() ?? 0.0;
                              final String oid = (o['id']?.toString() ?? '').toLowerCase().trim();
                              final bool isPos = (o['source']?.toString().toLowerCase() == 'pos');
                              final String orderDisplayRef = isPos
                                  ? NgamRef.pos(oid, orderCreatedDt)
                                  : NgamRef.order(oid, createdAt: orderCreatedDt);

                              // Prioritize store logo url
                              final bizLogo = biz?['business_logo_url']?.toString().trim();
                              final bizCover = biz?['business_cover_url']?.toString().trim();
                              final shopImg = (bizLogo != null && bizLogo.isNotEmpty && bizLogo.startsWith('http'))
                                  ? bizLogo
                                  : ((bizCover != null && bizCover.isNotEmpty && bizCover.startsWith('http'))
                                      ? bizCover
                                      : '');

                              final payMethod = (o['payment_method'] ?? 'cash').toString();
                              final payStatus = (o['payment_status'] ?? 'paid').toString().toLowerCase();

                              return {
                                'record_type': 'order',
                                'created_at': createdStr,
                                'db_id': oid,
                                'shopId': bizId,
                                'id': orderDisplayRef,
                                'title': biz?['business_name']?.toString() ?? 'my_bookings.default_store'.tr(),
                                'category': fulfillment,
                                'img': shopImg,
                                'date': formattedTime,
                                'time': fulfillment,
                                'totalAmount': totalVal,
                                'totalPrice': 'RM ${totalVal.toStringAsFixed(2)}',
                                'status': (o['status']?.toString() ?? 'pending').toLowerCase(),
                                'paymentMethod': payMethod,
                                'paymentStatus': payStatus,
                                'notes': rawNotes,
                                'customerNote': cleanNote,
                                'source': o['source']?.toString().toLowerCase() ?? '',
                                'courierName': o['courier_name']?.toString() ?? '',
                                'trackingNumber': o['tracking_number']?.toString() ?? '',
                                'shipment': _orderShipmentCache[oid],
                                'items': _orderItemsCache[oid] ?? [],
                              };
                            }).toList();

                            // 3. Merge & Filter by Category
                            List<Map<String, dynamic>> combined = [];
                            if (_categoryFilter == 0) {
                              combined = [...formattedBookings, ...formattedOrders];
                            } else if (_categoryFilter == 1) {
                              combined = formattedBookings;
                            } else {
                              combined = formattedOrders;
                            }

                            combined.sort((a, b) {
                              final ca = a['created_at']?.toString() ?? '';
                              final cb = b['created_at']?.toString() ?? '';
                              return cb.compareTo(ca);
                            });

                            const terminalStatuses = {
                              'cancelled',
                              'completed',
                              'rejected',
                              'declined',
                              'no_show',
                            };
                            final upcomingList = combined
                                .where((item) =>
                                    !terminalStatuses.contains(item['status']) &&
                                    (item['status'] != 'holding' || item['isAwaitingPayment'] == true))
                                .toList();
                            final historyList = combined
                                .where((item) => terminalStatuses.contains(item['status']))
                                .toList();

                            if (widget.onActiveCountChanged != null &&
                                upcomingList.length != _lastReportedActiveCount) {
                              _lastReportedActiveCount = upcomingList.length;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) {
                                  widget.onActiveCountChanged?.call(upcomingList.length);
                                }
                              });
                            }

                            return AnimatedSwitcher(
                              duration: const Duration(milliseconds: 250),
                              child: _selectedTab == 0
                                  ? _buildListView(upcomingList, isDark, isHistory: false, topPadding: listTopPadding)
                                  : _buildListView(historyList, isDark, isHistory: true, topPadding: listTopPadding),
                            );
                      },
                    ),
                  ),
                  floatingFilters,
                ],
              );

    if (widget.isEmbedded) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: bodyColumn,
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
        body: SafeArea(
          child: Stack(
            children: [
              bodyColumn,
              FloatingTopBar(
                isDark: isDark,
                fallbackRoute: '/customer-home',
                title: 'my_bookings.title'.tr(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryChip(String label, int idx, dynamic icon, bool isDark) {
    final bool selected = _categoryFilter == idx;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _categoryFilter = idx),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF2196F3)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(50.0),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HugeIcon(
                icon: icon,
                size: 13,
                color: selected ? Colors.white : (isDark ? Colors.white60 : Colors.black54),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabButton(String title, int index, bool isDark, {dynamic icon}) {
    final bool isSelected = _selectedTab == index;
    final Color textColor = isSelected
        ? (isDark ? Colors.white : const Color(0xFF0F172A))
        : (isDark ? Colors.white54 : Colors.grey.shade600);

    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                icon is IconData
                    ? Icon(icon, size: 14, color: textColor)
                    : HugeIcon(icon: icon, size: 14, color: textColor),
                const SizedBox(width: 5),
              ],
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: textColor,
                ),
                child: Text(title),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListView(
    List<Map<String, dynamic>> items,
    bool isDark, {
    required bool isHistory,
    double topPadding = 0.0,
  }) {
    if (items.isEmpty) {
      final emptyText = isHistory
          ? 'my_bookings.empty_history'.tr()
          : 'my_bookings.empty_active'.tr();
      return RefreshIndicator(
        color: const Color(0xFF2196F3),
        onRefresh: () => _refreshAll(silent: true),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                          shape: BoxShape.circle,
                        ),
                        child: HugeIcon(
                          icon: isHistory ? HugeIcons.strokeRoundedClock01 : HugeIcons.strokeRoundedCalendar03,
                          color: isDark ? Colors.white38 : Colors.grey.shade400,
                          size: 32,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        emptyText,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: isDark ? Colors.white54 : Colors.grey.shade600,
                          height: 1.5,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: const Color(0xFF2196F3),
      edgeOffset: topPadding,
      onRefresh: () => _refreshAll(silent: true),
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(16, topPadding, 16, widget.isEmbedded ? 112 : 24),
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final isOrder = item['record_type'] == 'order';

          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: isOrder
                ? _buildOrderCard(context, item, isDark, isHistory: isHistory)
                : (isHistory
                    ? _buildHistoryTicket(context, item, isDark)
                    : _buildUpcomingTicket(context, item, isDark)),
          );
        },
      ),
    );
  }

  Widget _buildOrderCard(BuildContext context, Map<String, dynamic> item, bool isDark,
      {required bool isHistory}) {
    final String status = (item['status'] as String? ?? 'pending').toLowerCase();
    final String orderDbId = item['db_id']?.toString() ?? '';
    final bool isCancelled = status == 'cancelled';
    final List<Map<String, dynamic>> items = List<Map<String, dynamic>>.from(item['items'] ?? []);
    final String customerNote = item['customerNote']?.toString() ?? '';
    final String payMethod = PaymentMethodFormatter.format(item['paymentMethod']?.toString());
    final String payStatus = (item['paymentStatus']?.toString() ?? 'paid').toLowerCase();
    final bool isPaid = payStatus == 'paid';

    int totalQty = 0;
    for (final it in items) {
      totalQty += (it['quantity'] as num?)?.toInt() ?? 1;
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
        ),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                )
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // --- HEADER: STORE LOGO, ID, STATUS, STORE NAME, TIME ---
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildStoreLogo(item['img'], item['title'] ?? 'my_bookings.default_store'.tr(), size: 60),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'my_bookings.order_badge'.tr(args: [item['id']]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF00B8D4),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                          if (isHistory) ...[
                            const SizedBox(width: 6),
                            _buildStatusBadge(status, isDark),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item['title'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black,
                          decoration: isCancelled ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedShoppingCart02,
                            size: 12,
                            color: isDark ? Colors.white54 : Colors.grey[600],
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              "${item['category']}${item['date'].toString().isNotEmpty ? ' • ${item['date']}' : ''}",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark ? Colors.white60 : Colors.grey[600],
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // --- ORDER ITEMS BREAKDOWN CONTAINER ---
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedTag01,
                      size: 13,
                      color: Color(0xFF00B8D4),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'my_bookings.items_ordered'.tr(),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white70 : Colors.black87,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00B8D4).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        totalQty > 0
                            ? (totalQty == 1
                                ? 'my_bookings.items_count_single'.tr()
                                : 'my_bookings.items_count'.tr(args: [totalQty.toString()]))
                            : 'my_bookings.items_count_single'.tr(),
                        style: const TextStyle(
                          color: Color(0xFF00B8D4),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (items.isEmpty && !_orderItemsCache.containsKey(orderDbId)) ...[
                  Row(
                    children: [
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00B8D4)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'my_bookings.loading_items'.tr(),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white38 : Colors.grey[500],
                        ),
                      ),
                    ],
                  ),
                ] else if (items.isNotEmpty) ...[
                  ...items.take(3).map((it) {
                    final qty = (it['quantity'] as num?)?.toInt() ?? 1;
                    final pName = it['product_name']?.toString() ?? 'Item';
                    final sub = (it['subtotal'] as num?)?.toDouble() ??
                        (((it['unit_price'] as num?)?.toDouble() ?? 0.0) * qty);

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${qty}x',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: isDark ? const Color(0xFF00E5FF) : const Color(0xFF0097A7),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              pName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white.withValues(alpha: 0.85) : Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'RM ${sub.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white60 : Colors.grey[700],
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (items.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'my_bookings.more_items'.tr(args: [(items.length - 3).toString()]),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white38 : Colors.grey[500],
                        ),
                      ),
                    ),
                ] else ...[
                  // Fallback when order items list is empty in database (e.g. legacy/counter order)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '1x',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: isDark ? const Color(0xFF00E5FF) : const Color(0xFF0097A7),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            customerNote.isNotEmpty
                                ? customerNote
                                : ((item['category'] != null && item['category'].toString().isNotEmpty)
                                    ? 'my_bookings.general_order'.tr(args: [item['category'].toString()])
                                    : 'my_bookings.default_item'.tr()),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white.withValues(alpha: 0.85) : Colors.black87,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          item['totalPrice'] ?? 'RM 0.00',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white60 : Colors.grey[700],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // --- CUSTOMER NOTE CONTAINER (IF SPECIFIED) ---
          if (customerNote.isNotEmpty) ...[
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: isDark ? 0.08 : 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.15),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedNote,
                    size: 13,
                    color: Colors.amber[700] ?? Colors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'my_bookings.note'.tr(args: [customerNote]),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // --- PAYMENT METHOD & TOTAL AMOUNT ROW ---
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: (isPaid ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (isPaid ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.3),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        HugeIcon(
                          icon: isPaid
                              ? HugeIcons.strokeRoundedCheckmarkCircle02
                              : HugeIcons.strokeRoundedWallet02,
                          size: 12,
                          color: isPaid ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            isPaid
                                ? 'my_bookings.paid_online'.tr()
                                : ((item['paymentStatus'] == 'pending' &&
                                        !(payMethod.toLowerCase().contains('cash') || payMethod.toLowerCase().contains('tunai')))
                                    ? 'my_bookings.awaiting_payment'.tr()
                                    : 'my_bookings.pay_at_counter'.tr()),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isPaid ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'my_bookings.total_payment'.tr(args: [item['totalPrice']]),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),

          // --- STEP PROGRESS TRACKER (or Awaiting Payment banner) ---
          if (!isHistory) ...[
            if (!isPaid &&
                item['paymentStatus'] == 'pending' &&
                !(payMethod.toLowerCase().contains('cash') ||
                    payMethod.toLowerCase().contains('tunai')))
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16.0),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedClock01,
                      color: Color(0xFFF59E0B),
                      size: 15,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'order_status.order_saved_awaiting_payment'.tr(),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.amber.shade200 : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: _buildOrderProgressTracker(item, isDark),
              ),
            const SizedBox(height: 12),
          ],

          Divider(height: 1, color: isDark ? Colors.white10 : Colors.grey[200]),

          // --- BOTTOM ACTION BUTTONS ---
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: Row(
              children: [
                if (status == 'pending') ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        final List<String> presetReasons = [
                          'order_status.cancel_reason_1'.tr(),
                          'order_status.cancel_reason_2'.tr(),
                          'order_status.cancel_reason_3'.tr(),
                          'order_status.cancel_reason_4'.tr(),
                          'order_status.cancel_reason_5'.tr(),
                          'order_status.cancel_reason_6'.tr(),
                        ];
                        int selectedIdx = -1;
                        final otherCtrl = TextEditingController();

                        final String? chosenReason = await showDialog<String>(
                          context: context,
                          builder: (ctx) => StatefulBuilder(
                            builder: (ctx, setModalState) {
                              final bool isOther = selectedIdx == presetReasons.length - 1;
                              return AlertDialog(
                                backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                title: Text(
                                  'order_status.cancel_reason_title'.tr(),
                                  style: TextStyle(
                                    color: isDark ? Colors.white : Colors.black,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16.5,
                                  ),
                                ),
                                content: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isPaid
                                            ? 'order_status.cancel_reason_subtitle_paid'.tr()
                                            : 'order_status.cancel_reason_subtitle_unpaid'.tr(),
                                        style: TextStyle(
                                          color: isDark ? Colors.white70 : Colors.black87,
                                          fontSize: 12.5,
                                          height: 1.35,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      ...List.generate(presetReasons.length, (idx) {
                                        final sel = selectedIdx == idx;
                                        return Padding(
                                          padding: const EdgeInsets.only(bottom: 6),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(10),
                                            onTap: () => setModalState(() => selectedIdx = idx),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                              decoration: BoxDecoration(
                                                color: sel
                                                    ? Colors.redAccent.withValues(alpha: 0.12)
                                                    : Colors.transparent,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: sel
                                                      ? Colors.redAccent
                                                      : (isDark ? Colors.white12 : Colors.black12),
                                                ),
                                              ),
                                              child: Row(
                                                children: [
                                                  HugeIcon(
                                                    icon: sel
                                                        ? HugeIcons.strokeRoundedRadioButton
                                                        : HugeIcons.strokeRoundedCircle,
                                                    size: 17,
                                                    color: sel ? Colors.redAccent : Colors.grey,
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Text(
                                                      presetReasons[idx],
                                                      style: TextStyle(
                                                        color: isDark ? Colors.white : Colors.black87,
                                                        fontSize: 12.5,
                                                        fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                      if (isOther) ...[
                                        const SizedBox(height: 4),
                                        TextField(
                                          controller: otherCtrl,
                                          maxLines: 2,
                                          style: TextStyle(
                                            color: isDark ? Colors.white : Colors.black87,
                                            fontSize: 12.5,
                                          ),
                                          decoration: InputDecoration(
                                            hintText: 'order_status.cancel_reason_other_hint'.tr(),
                                            isDense: true,
                                            border: OutlineInputBorder(
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: Text('common.back'.tr(), style: const TextStyle(color: Colors.grey)),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      if (selectedIdx < 0) {
                                        showGlassToast(context, 'order_status.cancel_reason_required_toast'.tr(), isError: true);
                                        return;
                                      }
                                      String reason = presetReasons[selectedIdx];
                                      if (isOther) {
                                        final custom = otherCtrl.text.trim();
                                        if (custom.isEmpty) {
                                          showGlassToast(context, 'order_status.cancel_reason_required_toast'.tr(), isError: true);
                                          return;
                                        }
                                        reason = custom;
                                      }
                                      Navigator.pop(ctx, reason);
                                    },
                                    child: Text(
                                      'my_bookings.cancel_order_confirm'.tr(),
                                      style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        );
                        otherCtrl.dispose();
                        if (chosenReason == null || chosenReason.trim().isEmpty) return;
                        try {
                          final rawExistingNotes = (item['notes']?.toString() ?? '')
                              .replaceAll(RegExp(r'\[Sebab Batal:[^\]]*\]'), '')
                              .trim();
                          final updatedNotes = rawExistingNotes.isEmpty
                              ? '[Sebab Batal: ${chosenReason.trim()}]'
                              : '$rawExistingNotes [Sebab Batal: ${chosenReason.trim()}]';

                          await Supabase.instance.client
                              .from('orders')
                              .update({
                                'status': 'cancelled',
                                'notes': updatedNotes,
                                if (isPaid) 'payment_status': 'refund_pending',
                              })
                              .eq('id', orderDbId);

                          try {
                            await Supabase.instance.client.rpc(
                              'restore_order_stock',
                              params: {'p_order_id': orderDbId},
                            );
                          } catch (_) {}

                          if (context.mounted) {
                            showGlassToast(context, 'my_bookings.cancel_order_success'.tr());
                          }
                        } catch (e) {
                          if (context.mounted) {
                            showGlassToast(context, 'my_bookings.cancel_order_error'.tr(), isError: true);
                          }
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Center(
                          child: Text(
                            'my_bookings.action_cancel'.tr(),
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 2,
                  child: GestureDetector(
                    onTap: () {
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute(
                          builder: (_) => OrderStatusTrackerScreen(
                            orderId: orderDbId,
                            shopName: item['title'] ?? 'my_bookings.default_store'.tr(),
                            totalAmount: (item['totalAmount'] as num?)?.toDouble() ?? 0.0,
                            fulfillmentType: item['category'],
                            items: items,
                            shopId: item['shopId']?.toString(),
                            paymentMethod: item['paymentMethod']?.toString(),
                          ),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: (!isHistory &&
                                !isPaid &&
                                item['paymentStatus'] == 'pending' &&
                                !(payMethod.toLowerCase().contains('cash') || payMethod.toLowerCase().contains('tunai')))
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF00B8D4),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: ((!isHistory &&
                                        !isPaid &&
                                        item['paymentStatus'] == 'pending' &&
                                        !(payMethod.toLowerCase().contains('cash') || payMethod.toLowerCase().contains('tunai')))
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFF00B8D4))
                                .withValues(alpha: 0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          )
                        ],
                      ),
                      child: Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            HugeIcon(
                              icon: isHistory
                                  ? HugeIcons.strokeRoundedInvoice01
                                  : ((!isPaid &&
                                          item['paymentStatus'] == 'pending' &&
                                          !(payMethod.toLowerCase().contains('cash') || payMethod.toLowerCase().contains('tunai')))
                                      ? HugeIcons.strokeRoundedWallet02
                                      : HugeIcons.strokeRoundedDeliveryView01),
                              color: Colors.white,
                              size: 15,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                isHistory
                                    ? 'my_bookings.action_view_receipt'.tr()
                                    : ((!isPaid &&
                                            item['paymentStatus'] == 'pending' &&
                                            !(payMethod.toLowerCase().contains('cash') || payMethod.toLowerCase().contains('tunai')))
                                        ? 'my_bookings.action_pay_now'.tr()
                                        : ((item['courier_name']?.toString().trim().isNotEmpty == true ||
                                                item['tracking_number']?.toString().trim().isNotEmpty == true ||
                                                (item['notes']?.toString().toLowerCase() ?? '').contains('[courier:') ||
                                                (item['notes']?.toString().toLowerCase() ?? '').contains('[kurier:'))
                                            ? 'my_bookings.action_track_delivery'.tr()
                                            : 'my_bookings.action_track_order'.tr())),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool _isOrderCourierDelivery(Map<String, dynamic> item) {
    final lowerNotes = (item['notes'] ?? '').toString().toLowerCase();
    final lowerFulfill = (item['category'] ?? '').toString().toLowerCase();
    final bool isExplicitPickupOrDineIn =
        lowerFulfill.contains('self-pickup') ||
        lowerFulfill.contains('self pickup') ||
        lowerFulfill.contains('pickup') ||
        lowerFulfill.contains('ambil sendiri') ||
        lowerFulfill.contains('bungkus') ||
        lowerFulfill.contains('dine-in') ||
        lowerFulfill.contains('dine in') ||
        lowerFulfill.contains('makan di sini');
    final bool isExplicitCourierTag =
        lowerNotes.contains('[courier:') ||
        lowerNotes.contains('[kurier:') ||
        lowerFulfill.contains('courier') ||
        lowerFulfill.contains('kurier') ||
        lowerFulfill.contains('delivery') ||
        lowerFulfill.contains('penghantaran');
    if (isExplicitPickupOrDineIn && !isExplicitCourierTag) return false;

    final shipment = item['shipment'] as Map<String, dynamic>?;
    final courierName = (shipment?['courier_name'] ?? item['courierName'] ?? '').toString().trim();
    final awb = (shipment?['awb_number'] ?? item['trackingNumber'] ?? '').toString().trim();
    if (courierName.isNotEmpty || awb.isNotEmpty || shipment != null) return true;
    final source = (item['source'] ?? '').toString().toLowerCase();
    if (source == 'delivery') return true;
    return isExplicitCourierTag;
  }

  int _resolveDeliveryStepIndex(Map<String, dynamic> item) {
    final status = (item['status'] ?? 'pending').toString().toLowerCase();
    final shipment = item['shipment'] as Map<String, dynamic>?;
    final awb = (shipment?['awb_number'] ?? item['trackingNumber'] ?? '').toString().trim();
    final shipStatus = (shipment?['status'] ?? '').toString();
    final latestStatus = (shipment?['latest_tracking_status'] ?? '').toString();
    final combined = '$shipStatus $latestStatus $status'.toLowerCase();

    if (combined.contains('delivered') || status == 'completed') return 3;
    if (combined.contains('out_for_delivery') || combined.contains('out for delivery')) return 2;
    if (awb.isNotEmpty ||
        combined.contains('in_transit') ||
        combined.contains('transit') ||
        combined.contains('shipped') ||
        combined.contains('picked')) {
      return 1;
    }
    return 0;
  }

  Widget _buildOrderProgressTracker(Map<String, dynamic> item, bool isDark) {
    if (_isOrderCourierDelivery(item)) {
      return _buildSegmentedStepper(
        steps: [
          'order_status.delivery_step_preparing'.tr(),
          'order_status.delivery_step_shipped'.tr(),
          'order_status.delivery_step_out'.tr(),
          'order_status.delivery_step_delivered'.tr(),
        ],
        activeStep: _resolveDeliveryStepIndex(item),
        accentColor: const Color(0xFF00B8D4),
        isDark: isDark,
      );
    }

    final status = (item['status'] ?? 'pending').toString().toLowerCase();
    int activeStep = 0;
    if (status == 'preparing' || status == 'in_progress') {
      activeStep = 1;
    } else if (status == 'ready') {
      activeStep = 2;
    } else if (status == 'completed') {
      activeStep = 3;
    }

    final steps = [
      'my_bookings.step_received'.tr(),
      'my_bookings.step_preparing'.tr(),
      'my_bookings.step_ready'.tr(),
      'my_bookings.step_completed'.tr(),
    ];

    return _buildSegmentedStepper(
      steps: steps,
      activeStep: activeStep,
      accentColor: const Color(0xFF00B8D4),
      isDark: isDark,
    );
  }

  Widget _buildSegmentedStepper({
    required List<String> steps,
    required int activeStep,
    required Color accentColor,
    required bool isDark,
  }) {
    final trackInactive = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.grey.shade300;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.035)
            : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.grey.shade200,
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(steps.length, (i) {
          final isDone = i < activeStep;
          final isCurrent = i == activeStep;
          final isFirst = i == 0;
          final isLast = i == steps.length - 1;

          return Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 22,
                  child: Row(
                    children: [
                      // Left connector
                      Expanded(
                        child: isFirst
                            ? const SizedBox.shrink()
                            : Container(
                                height: 2.5,
                                decoration: BoxDecoration(
                                  color: (isDone || isCurrent)
                                      ? accentColor
                                      : trackInactive,
                                  borderRadius: const BorderRadius.horizontal(
                                    left: Radius.circular(2),
                                  ),
                                ),
                              ),
                      ),
                      // Step node
                      Container(
                        width: isCurrent ? 22 : 16,
                        height: isCurrent ? 22 : 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCurrent
                              ? accentColor.withValues(alpha: 0.2)
                              : Colors.transparent,
                        ),
                        child: Center(
                          child: Container(
                            width: 15,
                            height: 15,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: (isDone || isCurrent)
                                  ? accentColor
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
                            child: Center(
                              child: isDone
                                  ? const HugeIcon(
                                      icon: HugeIcons.strokeRoundedTick01,
                                      size: 9,
                                      color: Colors.white,
                                    )
                                  : isCurrent
                                      ? Container(
                                          width: 5,
                                          height: 5,
                                          decoration: const BoxDecoration(
                                            color: Colors.white,
                                            shape: BoxShape.circle,
                                          ),
                                        )
                                      : null,
                            ),
                          ),
                        ),
                      ),
                      // Right connector
                      Expanded(
                        child: isLast
                            ? const SizedBox.shrink()
                            : Container(
                                height: 2.5,
                                decoration: BoxDecoration(
                                  color: isDone ? accentColor : trackInactive,
                                  borderRadius: const BorderRadius.horizontal(
                                    right: Radius.circular(2),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    steps[i],
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.2,
                      fontWeight: isCurrent
                          ? FontWeight.w700
                          : (isDone ? FontWeight.w600 : FontWeight.w500),
                      color: isCurrent
                          ? (isDark ? Colors.white : Colors.black87)
                          : isDone
                              ? accentColor.withValues(alpha: 0.9)
                              : (isDark
                                  ? Colors.white38
                                  : Colors.grey.shade500),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Future<void> _showRescheduleDialog(BuildContext context, Map<String, dynamic> item, bool isDark) async {
    final rawMeta = item['rawMeta'] is Map ? item['rawMeta'] as Map : const {};
    final bool isStay = item['isStay'] == true ||
        (item['checkOutDate']?.toString().trim().isNotEmpty ?? false) ||
        (rawMeta['room_id']?.toString().trim().isNotEmpty ?? false) ||
        ((int.tryParse((rawMeta['nights_count'] ?? '').toString()) ?? 0) > 0);
    if (isStay) {
      showGlassToast(
        context,
        'stay_booking_extra.stay_reschedule_contact_host'.tr(),
      );
      return;
    }

    final now = DateTime.now();
    final minDate = DateTime(now.year, now.month, now.day);
    final maxDate = minDate.add(const Duration(days: 90));

    DateTime pickedDate = minDate;
    try {
      if (item['rawDate'] != null && item['rawDate'].toString().isNotEmpty) {
        final parsed = DateTime.parse(item['rawDate'].toString());
        final dayOnly = DateTime(parsed.year, parsed.month, parsed.day);
        pickedDate = dayOnly.isBefore(minDate) ? minDate : dayOnly;
      }
    } catch (_) {}

    final String shopId = (item['shopId'] ?? '').toString().trim();
    final String bookingDbId = (item['db_id'] ?? '').toString().trim();
    final String myProvider = (item['providerName'] ?? '').toString().trim().toLowerCase();
    final String myCourtId = (rawMeta['court_id'] ?? '').toString().trim().toLowerCase();
    final String myStaffId = (rawMeta['staff_id'] ?? '').toString().trim().toLowerCase();
    final int myDurationMins = (() {
      final est = (rawMeta['estimated_duration_mins'] as num?)?.toInt() ??
          int.tryParse((rawMeta['estimated_duration_mins'] ?? '').toString());
      if (est != null && est > 0) return est;
      final hrs = (rawMeta['duration_hours'] as num?)?.toDouble() ??
          double.tryParse((rawMeta['duration_hours'] ?? '').toString());
      if (hrs != null && hrs > 0) return (hrs * 60).round();
      return 60;
    })();
    final int myBufferMins =
        ((rawMeta['buffer_minutes'] as num?)?.toInt() ?? 0).clamp(0, 60);

    int openH = 9;
    int closeH = 22;
    int slotStepMins = myCourtId.isNotEmpty ? 60 : 30;
    List<Map<String, dynamic>> bookedSlots = [];
    bool loadingSlots = shopId.length > 20;

    List<String> buildShopHours(int startH, int endH) {
      final out = <String>[];
      final int startMins = startH * 60;
      final int endMins = endH > startH ? endH * 60 : (endH + 24) * 60;
      final int step = slotStepMins.clamp(15, 60);
      for (int m = startMins; m + myDurationMins <= endMins; m += step) {
        final norm = m % 1440;
        final h = norm ~/ 60;
        final min = norm % 60;
        out.add('${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}');
      }
      return out;
    }

    int? parseTimeMins(String raw) {
      final p = raw.trim().split(':');
      if (p.length < 2) return null;
      final h = int.tryParse(p[0]);
      final m = int.tryParse(p[1].replaceAll(RegExp(r'[^0-9]'), ''));
      if (h == null || m == null) return null;
      return h * 60 + m;
    }

    bool isSlotAvailableForDate(String hhmm, DateTime date) {
      final slotRaw = parseTimeMins(hhmm);
      if (slotRaw == null) return false;
      final h = slotRaw ~/ 60;
      final m = slotRaw % 60;
      final bool wrapsMidnight = closeH <= openH && closeH > 0;
      // Block past times if date is today
      if (date.year == now.year && date.month == now.month && date.day == now.day) {
        final slotDt = (wrapsMidnight && h < closeH)
            ? DateTime(date.year, date.month, date.day + 1, h, m)
            : DateTime(date.year, date.month, date.day, h, m);
        if (!slotDt.isAfter(now)) return false;
      }
      final dateStr =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final int slotMins =
          (wrapsMidnight && slotRaw < closeH * 60) ? slotRaw + 1440 : slotRaw;
      final int slotEnd = slotMins + myDurationMins + myBufferMins;

      for (final b in bookedSlots) {
        if (bookingDbId.isNotEmpty && b['id']?.toString() == bookingDbId) continue;
        final bStatus = (b['status'] ?? '').toString().toLowerCase();
        if (const ['cancelled', 'rejected', 'declined', 'no_show', 'completed'].contains(bStatus)) {
          continue;
        }
        final rawBDate = b['booking_date']?.toString().trim() ?? '';
        final bDate = rawBDate.length >= 10 ? rawBDate.substring(0, 10) : rawBDate;
        if (bDate != dateStr) continue;

        final meta = b['booking_metadata'] is Map
            ? Map<String, dynamic>.from(b['booking_metadata'] as Map)
            : <String, dynamic>{};
        final bCourtId = (meta['court_id'] ?? '').toString().trim().toLowerCase();
        final bStaffId = (b['staff_id'] ?? meta['staff_id'] ?? '').toString().trim().toLowerCase();
        final bProv = (meta['provider_name'] ?? meta['court_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();

        if (myCourtId.isNotEmpty) {
          if (bCourtId.isNotEmpty && bCourtId != myCourtId) continue;
        } else if (myStaffId.isNotEmpty) {
          if (bStaffId.isNotEmpty && bStaffId != myStaffId) continue;
        } else if (myProvider.isNotEmpty &&
            !myProvider.contains('mana-mana') &&
            !myProvider.contains('any') &&
            bProv.isNotEmpty &&
            !bProv.contains('mana-mana') &&
            !bProv.contains('any') &&
            bProv != myProvider &&
            !bProv.contains(myProvider) &&
            !myProvider.contains(bProv)) {
          continue;
        }

        final bStartRaw = parseTimeMins((b['booking_time'] ?? '').toString());
        if (bStartRaw != null) {
          final bStart =
              (wrapsMidnight && bStartRaw < closeH * 60) ? bStartRaw + 1440 : bStartRaw;
          int bDur = (meta['estimated_duration_mins'] as num?)?.toInt() ?? 0;
          if (bDur <= 0) {
            final hrs = (meta['duration_hours'] as num?)?.toDouble() ?? 0.0;
            bDur = hrs > 0 ? (hrs * 60).round() : 60;
          }
          final bBuf = ((meta['buffer_minutes'] as num?)?.toInt() ?? 0).clamp(0, 60);
          final bEnd = bStart + bDur + bBuf;
          if (slotMins < bEnd && slotEnd > bStart) return false;
        }
      }
      return true;
    }

    String selectedTime = '';
    bool isSaving = false;
    bool initializedFetch = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          if (!initializedFetch) {
            initializedFetch = true;
            if (shopId.length > 20) {
              Future.wait([
                Supabase.instance.client
                    .from('business_settings')
                    .select('operating_hours, slot_duration')
                    .eq('business_id', shopId)
                    .maybeSingle()
                    .catchError((_) => null),
                Supabase.instance.client
                    .rpc('get_booked_slots', params: {'p_business_id': shopId})
                    .catchError((_) => const []),
              ]).then((results) {
                if (!ctx.mounted) return;
                final settings = results[0];
                if (settings is Map) {
                  final sd = (settings['slot_duration'] as num?)?.toInt();
                  if (myCourtId.isEmpty && sd != null && sd >= 15 && sd <= 60) {
                    slotStepMins = sd;
                  }
                  if (settings['operating_hours'] is Map) {
                    final op = settings['operating_hours'] as Map;
                    final oStr = op['open_time']?.toString() ?? '';
                    final cStr = op['close_time']?.toString() ?? '';
                    if (oStr.contains(':')) openH = int.tryParse(oStr.split(':')[0]) ?? 9;
                    if (cStr.contains(':')) closeH = int.tryParse(cStr.split(':')[0]) ?? 22;
                  }
                }
                final rpcRes = results[1];
                if (rpcRes is List) {
                  bookedSlots = rpcRes.map((e) => Map<String, dynamic>.from(e as Map)).toList();
                }
                final avail = buildShopHours(openH, closeH)
                    .where((t) => isSlotAvailableForDate(t, pickedDate))
                    .toList();
                setModal(() {
                  loadingSlots = false;
                  if (avail.isEmpty && pickedDate == minDate) {
                    pickedDate = minDate.add(const Duration(days: 1));
                    final tmrAvail = buildShopHours(openH, closeH)
                        .where((t) => isSlotAvailableForDate(t, pickedDate))
                        .toList();
                    selectedTime = tmrAvail.isNotEmpty ? tmrAvail.first : '';
                  } else if (avail.isNotEmpty && !avail.contains(selectedTime)) {
                    final rawCurrent = (item['time'] ?? '').toString().trim();
                    final curMins = parseTimeMins(rawCurrent);
                    final normCurrent = curMins != null
                        ? '${(curMins ~/ 60).toString().padLeft(2, '0')}:${(curMins % 60).toString().padLeft(2, '0')}'
                        : rawCurrent;
                    selectedTime = avail.contains(normCurrent) ? normCurrent : avail.first;
                  }
                });
              });
            } else {
              final avail = buildShopHours(openH, closeH)
                  .where((t) => isSlotAvailableForDate(t, pickedDate))
                  .toList();
              selectedTime = avail.isNotEmpty ? avail.first : '';
            }
          }

          final availableTimes = buildShopHours(openH, closeH)
              .where((t) => isSlotAvailableForDate(t, pickedDate))
              .toList();
          if (selectedTime.isNotEmpty && !availableTimes.contains(selectedTime)) {
            selectedTime = availableTimes.isNotEmpty ? availableTimes.first : '';
          }

          final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

          Future<void> openNgamDateSheet() async {
            DateTime tempDate = pickedDate.isBefore(minDate) ? minDate : pickedDate;
            await showModalBottomSheet<void>(
              context: ctx,
              backgroundColor: Colors.transparent,
              builder: (pickerCtx) => Container(
                height: 320,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF121420) : Colors.white,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border.all(
                    color: isDark ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Column(
                      children: [
                        Center(
                          child: Container(
                            margin: const EdgeInsets.only(top: 12, bottom: 4),
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white24 : Colors.black26,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TextButton(
                                onPressed: () {
                                  setModal(() {
                                    pickedDate = minDate;
                                    final nextAvail = buildShopHours(openH, closeH)
                                        .where((t) => isSlotAvailableForDate(t, pickedDate))
                                        .toList();
                                    selectedTime = nextAvail.isNotEmpty ? nextAvail.first : '';
                                  });
                                  Navigator.pop(pickerCtx);
                                },
                                child: Text(
                                  'cart.picker_today'.tr(),
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w800),
                                ),
                              ),
                              Text(
                                'cart.select_date_title'.tr(),
                                style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                              TextButton(
                                onPressed: () {
                                  setModal(() {
                                    pickedDate = DateTime(tempDate.year, tempDate.month, tempDate.day);
                                    final nextAvail = buildShopHours(openH, closeH)
                                        .where((t) => isSlotAvailableForDate(t, pickedDate))
                                        .toList();
                                    selectedTime = nextAvail.isNotEmpty ? nextAvail.first : '';
                                  });
                                  Navigator.pop(pickerCtx);
                                },
                                child: Text(
                                  'cart.picker_done'.tr(),
                                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: CupertinoTheme(
                            data: CupertinoThemeData(
                              brightness: isDark ? Brightness.dark : Brightness.light,
                              textTheme: CupertinoTextThemeData(
                                dateTimePickerTextStyle: TextStyle(
                                  color: textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            child: CupertinoDatePicker(
                              mode: CupertinoDatePickerMode.date,
                              initialDateTime: tempDate,
                              minimumDate: minDate,
                              maximumDate: maxDate,
                              onDateTimeChanged: (d) => tempDate = d,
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

          return Container(
            padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(ctx).padding.bottom + 24),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF121420) : Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black26,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Text(
                  'my_bookings.reschedule_title'.tr(),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item['title'] ?? 'my_bookings.default_store'.tr(),
                  style: TextStyle(fontSize: 13, color: textSecondary),
                ),
                const SizedBox(height: 18),
                Text(
                  'my_bookings.reschedule_pick_date'.tr(),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textSecondary),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: openNgamDateSheet,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          DateFormat('EEE, d MMM yyyy').format(pickedDate),
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: textPrimary),
                        ),
                        const HugeIcon(
                          icon: HugeIcons.strokeRoundedCalendar03,
                          color: Color(0xFF38BDF8),
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'my_bookings.reschedule_pick_time'.tr(),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textSecondary),
                ),
                const SizedBox(height: 8),
                if (loadingSlots)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFF38BDF8)),
                      ),
                    ),
                  )
                else if (availableTimes.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'booking.no_slots_today'.tr(),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSecondary),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: availableTimes.map((t) {
                          final sel = t == selectedTime;
                          return GestureDetector(
                            onTap: () => setModal(() => selectedTime = t),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              decoration: BoxDecoration(
                                color: sel
                                    ? const Color(0xFF2563EB)
                                    : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: sel
                                      ? const Color(0xFF3B82F6)
                                      : (isDark ? Colors.white.withValues(alpha: 0.09) : Colors.black.withValues(alpha: 0.06)),
                                ),
                              ),
                              child: Text(
                                t,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: sel ? Colors.white : textPrimary,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      elevation: 0,
                    ),
                    onPressed: (isSaving || selectedTime.isEmpty || loadingSlots)
                        ? null
                        : () async {
                            setModal(() => isSaving = true);
                            final newDateStr =
                                '${pickedDate.year}-${pickedDate.month.toString().padLeft(2, '0')}-${pickedDate.day.toString().padLeft(2, '0')}';
                            final parsedSel = parseTimeMins(selectedTime);
                            final String time24h = parsedSel != null
                                ? '${(parsedSel ~/ 60).toString().padLeft(2, '0')}:${(parsedSel % 60).toString().padLeft(2, '0')}'
                                : selectedTime;
                            try {
                              await Supabase.instance.client.rpc(
                                'reschedule_customer_booking',
                                params: {
                                  'p_booking_id': bookingDbId,
                                  'p_new_date': newDateStr,
                                  'p_new_time': time24h,
                                },
                              );
                              if (ctx.mounted) Navigator.pop(ctx, true);
                            } on PostgrestException catch (e) {
                              setModal(() => isSaving = false);
                              if (ctx.mounted) {
                                final isConflict = e.code == '23P01' ||
                                    e.code == '23505' ||
                                    e.message.toLowerCase().contains('overlap') ||
                                    e.message.toLowerCase().contains('bertindih');
                                final serverMsg = e.message.trim();
                                showGlassToast(
                                  ctx,
                                  isConflict
                                      ? (serverMsg.isNotEmpty
                                          ? serverMsg
                                          : 'booking.slot_taken_choose_another'.tr())
                                      : (serverMsg.isNotEmpty
                                          ? serverMsg
                                          : 'my_bookings.reschedule_failed'.tr()),
                                  isError: true,
                                );
                              }
                            } catch (e) {
                              setModal(() => isSaving = false);
                              if (ctx.mounted) {
                                final errStr = e.toString();
                                final isConflict = errStr.contains('23P01') ||
                                    errStr.contains('23505') ||
                                    errStr.toLowerCase().contains('overlap');
                                showGlassToast(
                                  ctx,
                                  isConflict
                                      ? 'booking.slot_taken_choose_another'.tr()
                                      : 'my_bookings.reschedule_failed'.tr(),
                                  isError: true,
                                );
                              }
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Text(
                            'my_bookings.reschedule_save_btn'.tr(),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (saved == true && context.mounted) {
      _scheduleSilentRefresh();
      showGlassToast(context, 'my_bookings.reschedule_success'.tr());
    }
  }

  Future<void> _cancelAwaitingBooking(Map<String, dynamic> item) async {
    final dbId = item['db_id']?.toString() ?? '';
    if (dbId.isEmpty) return;
    try {
      final rawMeta = item['rawMeta'] is Map
          ? Map<String, dynamic>.from(item['rawMeta'] as Map)
          : <String, dynamic>{};
      final cancelMeta = {
        ...rawMeta,
        'cancellation_reason': 'booking.payment_cancelled'.tr(),
        'cancelled_at': DateTime.now().toUtc().toIso8601String(),
      };
      await Supabase.instance.client
          .from('bookings')
          .update({'status': 'cancelled', 'booking_metadata': cancelMeta})
          .eq('id', dbId)
          .eq('status', 'holding');
      if (mounted) {
        showGlassToast(context, 'my_bookings.cancel_order_success'.tr());
        _scheduleSilentRefresh();
      }
    } catch (_) {
      if (mounted) {
        showGlassToast(context, 'my_bookings.cancel_order_error'.tr(), isError: true);
      }
    }
  }

  Widget _buildUpcomingTicket(BuildContext context, Map<String, dynamic> item, bool isDark) {
    final String status = (item['status'] as String? ?? 'pending').toLowerCase();
    final bool isAwaitingPayment = item['isAwaitingPayment'] == true ||
        (status == 'holding' && (item['paymentStatus']?.toString().toLowerCase() == 'pending'));
    final String payStatusLow = (item['paymentStatus']?.toString() ?? '').toLowerCase();
    final bool isDepositPaid = payStatusLow == 'deposit_paid';
    final Map<String, dynamic> cardMeta = item['rawMeta'] is Map
        ? Map<String, dynamic>.from(item['rawMeta'] as Map)
        : const {};
    final double balanceDueRm = (() {
      final balCents = (cardMeta['balance_due_cents'] as num?)?.toDouble();
      if (balCents != null && balCents > 0) return balCents / 100.0;
      final balRm = (cardMeta['balance_due_rm'] as num?)?.toDouble() ??
          double.tryParse((cardMeta['balance_due_rm'] ?? '').toString());
      if (balRm != null && balRm > 0) return balRm;
      final fullCents = (cardMeta['full_total_cents'] as num?)?.toDouble();
      final depCents = (cardMeta['deposit_cents'] as num?)?.toDouble();
      if (fullCents != null && depCents != null && fullCents > depCents) {
        return (fullCents - depCents) / 100.0;
      }
      return 0.0;
    })();
    String fmtCardMoney(double v) =>
        v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    final String serviceName = item['serviceName']?.toString() ?? 'my_bookings.default_service'.tr();
    final String providerName = item['providerName']?.toString() ?? 'my_bookings.default_staff'.tr();
    final String provLower = providerName.trim().toLowerCase();
    final String svcLower = serviceName.trim().toLowerCase();
    final bool showProviderRow = provLower.isNotEmpty &&
        !svcLower.contains(provLower) &&
        provLower != 'my_bookings.default_staff'.tr().toLowerCase();

    final String statusLower = status.toLowerCase();
    final Color statusBadgeColor = isAwaitingPayment
        ? const Color(0xFFF59E0B)
        : (statusLower == 'confirmed' || statusLower == 'accepted' || statusLower == 'checked_in' || statusLower == 'in_progress')
            ? const Color(0xFF10B981)
            : (statusLower == 'disputed' ? const Color(0xFFEF4444) : const Color(0xFF2196F3));
    final String statusBadgeLabel = isAwaitingPayment
        ? 'my_bookings.awaiting_payment'.tr()
        : (statusLower == 'confirmed' || statusLower == 'accepted')
            ? 'my_bookings.status_confirmed'.tr()
            : (statusLower == 'checked_in' || statusLower == 'in_progress')
                ? 'my_bookings.status_checked_in'.tr()
                : (statusLower == 'disputed'
                    ? 'my_bookings.dispute_in_progress'.tr()
                    : 'my_bookings.status_pending'.tr());

    Future<void> openBookingDetails() async {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => BookingTicketScreen(
            shopId: item['shopId'],
            shopName: item['title'],
            category: item['category'],
            shopImage: item['img'],
            providerName: item['providerName'],
            date: item['date'],
            time: item['time'],
            totalPrice: item['totalPrice'],
            bookingId: item['id'],
            status: status,
            bookingDbId: item['db_id']?.toString(),
            paymentMethod: item['paymentMethod']?.toString(),
            paymentStatus: item['paymentStatus']?.toString(),
          ),
        ),
      );
      if (mounted) _scheduleSilentRefresh();
    }

    return GestureDetector(
      onTap: openBookingDetails,
      behavior: HitTestBehavior.opaque,
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isAwaitingPayment
                ? const Color(0xFFF59E0B).withValues(alpha: 0.35)
                : (isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05)),
          ),
          boxShadow: isDark ? [] : [BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () {
                      final sid = item['shopId']?.toString().trim() ?? '';
                      if (sid.isEmpty) return;
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute(
                          builder: (_) => StoreRouteLoader(businessId: sid),
                        ),
                      );
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildStoreLogo(item['img'], item['title'] ?? 'my_bookings.default_store'.tr(), size: 60),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF2196F3).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'my_bookings.booking_badge'.tr(args: [item['id']]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF2196F3),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: statusBadgeColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: statusBadgeColor.withValues(alpha: 0.32)),
                            ),
                            child: Text(
                              statusBadgeLabel,
                              style: TextStyle(
                                color: statusBadgeColor,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item['title'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedCalendar03,
                            size: 12,
                            color: Color(0xFF2196F3),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              "${item['date']} • ${item['time']}${item['pax'] != null && (item['pax'] as num) > 1 ? ' • ${'my_bookings.pax_count'.tr(args: [item['pax'].toString()])}' : ''}",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark ? Colors.white60 : Colors.grey[600],
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // --- SERVICE & PROVIDER DETAILS CONTAINER ---
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const HugeIcon(icon: HugeIcons.strokeRoundedTicket01, size: 14, color: Color(0xFF2196F3)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        serviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white.withValues(alpha: 0.92) : Colors.black87,
                        ),
                      ),
                    ),
                    if (!showProviderRow) ...[
                      const SizedBox(width: 8),
                      Text(
                        item['totalPrice'] ?? '',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: isDark ? const Color(0xFF00E5FF) : const Color(0xFF0097A7),
                        ),
                      ),
                    ],
                  ],
                ),
                if (showProviderRow) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const HugeIcon(icon: HugeIcons.strokeRoundedUser, size: 13, color: Colors.grey),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'my_bookings.provider_assigned'.tr(args: [providerName]),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white60 : Colors.grey[700],
                          ),
                        ),
                      ),
                      Text(
                        item['totalPrice'] ?? '',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: isDark ? const Color(0xFF00E5FF) : const Color(0xFF0097A7),
                        ),
                      ),
                    ],
                  ),
                ],
                if (isDepositPaid) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.16 : 0.12),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: const Color(0xFF10B981).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                              size: 11,
                              color: Color(0xFF10B981),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'my_bookings.deposit_paid_badge'.tr(),
                              style: TextStyle(
                                color: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (balanceDueRm > 0)
                        Flexible(
                          child: Text(
                            'my_bookings.balance_due_label'.tr(
                              args: ['RM${fmtCardMoney(balanceDueRm)}'],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.amber.shade300 : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // Awaiting Payment banner (only shown when unpaid)
          if (isAwaitingPayment) ...[
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const HugeIcon(
                    icon: HugeIcons.strokeRoundedClock01,
                    color: Color(0xFFF59E0B),
                    size: 15,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'booking.awaiting_payment_desc'.tr(),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.amber.shade200 : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Divider(height: 1, color: isDark ? Colors.white10 : Colors.grey[200]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: Row(
              children: [
                if (status == 'disputed')
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade900.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.amber.shade600.withValues(alpha: 0.4)),
                      ),
                      child: Center(
                        child: Text(
                          'my_bookings.dispute_in_progress'.tr(),
                          style: TextStyle(color: Colors.amber.shade400, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                    ),
                  )
                else if (isAwaitingPayment) ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _cancelAwaitingBooking(item),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: isDark ? 0.14 : 0.10),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.3)),
                        ),
                        child: Center(
                          child: Text(
                            'my_bookings.action_cancel'.tr(),
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _showRescheduleDialog(context, item, isDark),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Center(
                          child: Text(
                            'my_bookings.action_reschedule'.tr(),
                            style: TextStyle(
                              color: isDark ? Colors.white70 : Colors.black87,
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  flex: 2,
                  child: GestureDetector(
                    onTap: () async {
                      await Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute(
                          builder: (_) => BookingTicketScreen(
                            shopId: item['shopId'],
                            shopName: item['title'],
                            category: item['category'],
                            shopImage: item['img'],
                            providerName: item['providerName'],
                            date: item['date'],
                            time: item['time'],
                            totalPrice: item['totalPrice'],
                            bookingId: item['id'],
                            status: status,
                            bookingDbId: item['db_id']?.toString(),
                            paymentMethod: item['paymentMethod']?.toString(),
                            paymentStatus: item['paymentStatus']?.toString(),
                          ),
                        ),
                      );
                      if (mounted) _scheduleSilentRefresh();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: isAwaitingPayment ? const Color(0xFFF59E0B) : Colors.blue,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: (isAwaitingPayment ? const Color(0xFFF59E0B) : Colors.blue).withValues(alpha: 0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isAwaitingPayment) ...[
                              const HugeIcon(
                                icon: HugeIcons.strokeRoundedWallet02,
                                color: Colors.white,
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                isAwaitingPayment
                                    ? 'my_bookings.action_pay_now'.tr()
                                    : 'my_bookings.action_view_ticket'.tr(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          )
        ],
      ),
      ),
    );
  }

  Widget _buildStatusBadge(String status, bool isDark) {
    Color color;
    String label;
    dynamic icon;

    switch (status) {
      case 'awaiting_payment':
        color = const Color(0xFFF59E0B);
        label = 'order_status.status_awaiting_payment_title'.tr();
        icon = HugeIcons.strokeRoundedWallet02;
        break;
      case 'pending':
        color = const Color(0xFFF59E0B);
        label = 'my_bookings.status_pending'.tr();
        icon = HugeIcons.strokeRoundedTime02;
        break;
      case 'preparing':
      case 'in_progress':
        color = const Color(0xFF8B5CF6);
        label = 'my_bookings.status_preparing'.tr();
        icon = HugeIcons.strokeRoundedHourglass;
        break;
      case 'ready':
        color = const Color(0xFF10B981);
        label = 'my_bookings.status_ready'.tr();
        icon = HugeIcons.strokeRoundedShoppingCart02;
        break;
      case 'completed':
        color = const Color(0xFF10B981);
        label = 'my_bookings.status_completed'.tr();
        icon = HugeIcons.strokeRoundedCheckmarkCircle02;
        break;
      case 'disputed':
        color = const Color(0xFFF97316);
        label = 'my_bookings.status_disputed'.tr();
        icon = HugeIcons.strokeRoundedAlert02;
        break;
      case 'no_show':
        color = const Color(0xFFF97316);
        label = 'my_bookings.status_cancelled'.tr();
        icon = HugeIcons.strokeRoundedCancel01;
        break;
      case 'rejected':
      case 'declined':
      case 'cancelled':
        color = const Color(0xFFEF4444);
        label = 'my_bookings.status_cancelled'.tr();
        icon = HugeIcons.strokeRoundedCancel01;
        break;
      case 'confirmed':
      default:
        color = const Color(0xFF3B82F6);
        label = 'my_bookings.status_confirmed'.tr();
        icon = HugeIcons.strokeRoundedCheckmarkCircle02;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(icon: icon, color: color, size: 12),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniProgressTracker(String status, bool isDark) {
    if (status == 'disputed') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.amber.shade900.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.amber.shade700.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            HugeIcon(icon: HugeIcons.strokeRoundedAlert02, color: Colors.amber.shade400, size: 14),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'my_bookings.dispute_notice'.tr(),
                style: TextStyle(fontSize: 11, color: Colors.amber.shade400, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }

    int activeStep = 0;
    if (status == 'confirmed' || status == 'preparing' || status == 'in_progress') {
      activeStep = 1;
    } else if (status == 'ready' || status == 'completed') {
      activeStep = 2;
    }

    final steps = [
      'my_bookings.step_received'.tr(),
      'my_bookings.step_confirmed'.tr(),
      'my_bookings.step_ready'.tr(),
    ];

    return _buildSegmentedStepper(
      steps: steps,
      activeStep: activeStep,
      accentColor: Colors.blue,
      isDark: isDark,
    );
  }

  Widget _buildHistoryTicket(BuildContext context, Map<String, dynamic> item, bool isDark) {
    final bool isCancelled = const ['cancelled', 'rejected', 'declined', 'no_show'].contains(item["status"]);
    final String serviceName = item['serviceName']?.toString() ?? item['category']?.toString() ?? 'my_bookings.default_service'.tr();

    return GestureDetector(
      onTap: () {
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (_) => BookingTicketScreen(
              shopId: item['shopId'] ?? '',
              shopName: item['title'] ?? 'my_bookings.default_store'.tr(),
              category: item['category'] ?? 'my_bookings.default_service'.tr(),
              shopImage: item['img'] ?? '',
              providerName: item['providerName'] ?? 'my_bookings.default_staff'.tr(),
              date: item['date'] ?? '',
              time: item['time'] ?? '',
              totalPrice: item['totalPrice'] ?? '',
              bookingId: item['id'] ?? '',
              isCancelled: isCancelled,
              status: item['status'] ?? (isCancelled ? 'cancelled' : 'completed'),
              bookingDbId: item['db_id']?.toString(),
              paymentMethod: item['paymentMethod']?.toString(),
              paymentStatus: item['paymentStatus']?.toString(),
            ),
          ),
        );
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.grey[100],
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05)),
        ),
        child: Row(
          children: [
            _buildStoreLogo(item['img'], item['title'] ?? 'my_bookings.default_store'.tr(), size: 54),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    serviceName.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.grey, fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item['title'] ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white70 : Colors.black87,
                      decoration: isCancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    "${item['date']}${item['time'].toString().isNotEmpty ? ' • ${item['time']}' : ''}",
                    style: TextStyle(color: isDark ? Colors.white38 : Colors.grey[600], fontSize: 11),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Builder(
                builder: (_) {
                  final dbId = (item['db_id'] ?? '').toString().trim();
                  final shopId = (item['shopId'] ?? '').toString().trim();
                  final statusLow = (item['status'] ?? '').toString().toLowerCase();
                  final bool isTrulyCompleted = !isCancelled && statusLow == 'completed' && dbId.isNotEmpty && shopId.isNotEmpty;
                  final bool alreadyReviewed = dbId.isNotEmpty && _reviewedBookingIds.contains(dbId);

                  if (isTrulyCompleted && alreadyReviewed) {
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                            color: Color(0xFF10B981),
                            size: 12,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'review.reviewed_badge'.tr(),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  if (isTrulyCompleted) {
                    return GestureDetector(
                      onTap: () async {
                        final bool isStay = item['isStay'] == true;
                        final tx = ReviewableTransaction(
                          kind: isStay ? 'stay' : 'booking',
                          bookingId: dbId,
                          title: serviceName,
                          shortRef: (item['id'] ?? '').toString(),
                        );
                        final ok = await VerifiedReviewSheet.show(
                          context,
                          businessId: shopId,
                          businessName: (item['title'] ?? 'my_bookings.default_store'.tr()).toString(),
                          eligibleItems: [tx],
                        );
                        if (ok && mounted) {
                          setState(() => _reviewedBookingIds.add(dbId));
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const HugeIcon(
                              icon: HugeIcons.strokeRoundedStar,
                              color: Color(0xFFF59E0B),
                              size: 12,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'review.write_review_btn'.tr(),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFF59E0B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isCancelled ? Colors.redAccent.withValues(alpha: 0.1) : (isDark ? Colors.white10 : Colors.grey[300]),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      isCancelled ? 'my_bookings.status_cancelled'.tr() : 'my_bookings.status_completed'.tr(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isCancelled ? Colors.redAccent : (isDark ? Colors.white70 : Colors.black87),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Alias for backwards compatibility
typedef MyRezrvView = MyBookingsView;
