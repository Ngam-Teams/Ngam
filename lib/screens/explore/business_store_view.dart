import '../../widgets/liquid_glass_compat.dart';
import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../widgets/stable_masonry.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ngam/widgets/glass_box.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:shimmer/shimmer.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../../models/product_model.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../services/saved_service.dart';
import '../../services/store_cart_service.dart';
import 'business_products_view.dart';
import 'bookings_view.dart';
import 'court_detail_screen.dart';
import 'product_detail_screen.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/stay_display_helper.dart';
import 'store_cart_view.dart';
import 'store_info_view.dart';
import 'store_reviews_view.dart';
import 'stay_room_detail_screen.dart';
import '../shared/my_queue_ticket_screen.dart';
import '../../services/chat_service.dart';
import '../../services/store_membership_service.dart';
import '../../services/verified_review_service.dart';
import '../../utils/stay_availability_helper.dart';
import '../../utils/stay_profile_config.dart';
import '../../widgets/property_reviews_section.dart';
import '../../widgets/stay_date_range_picker_sheet.dart';
import '../../widgets/promo_claim_sheet.dart';
import '../shared/chat_screen.dart';

// ============================================================
// BusinessStoreView — Main store landing page
// Shows business logo, welcome, status, categories, products
// Glassmorphism matching Ngam default style
// ============================================================

enum _StoreStatus { open, closingSoon, closed, holiday }

class BusinessStoreView extends StatefulWidget {
  final Map<String, dynamic> shop;
  final String? tableNumber;
  final String? promoCode;
  final bool autoShowPromoPopup;
  final DateTime? stayCheckIn;
  final int? stayNights;
  final int? stayGuests;
  final int? initialRoomsCount;

  const BusinessStoreView({
    super.key,
    required this.shop,
    this.tableNumber,
    this.promoCode,
    this.autoShowPromoPopup = true,
    this.stayCheckIn,
    this.stayNights,
    this.stayGuests,
    this.initialRoomsCount,
  });

  @override
  State<BusinessStoreView> createState() => _BusinessStoreViewState();
}

class _BusinessStoreViewState extends State<BusinessStoreView>
    with TickerProviderStateMixin {
  StreamSubscription? _productSub;
  Timer? _statusTicker;

  static final Map<String, Map<String, dynamic>> _settingsCache = {};

  List<ProductModel> _allProducts = [];
  List<ProductModel> _filteredProducts = [];
  bool _isLoading = true;
  bool _isSettingsLoaded = false;
  String _selectedCategory = 'All items';

  int? _syncedOpenHour;
  int? _syncedOpenMinute;
  int? _syncedCloseHour;
  int? _syncedCloseMinute;
  String? _syncedCoverUrl;
  String? _syncedLogoUrl;
  String? _syncedName;
  Map<String, dynamic>? _syncedOperatingHours;
  bool? _syncedIsOpen;
  List<Map<String, dynamic>> _syncedWeeklySchedule = [];
  List<Map<String, dynamic>> _syncedSpecialHolidays = [];
  String? _activeHolidayName;
  String? _syncedIndustry;
  String? _syncedBusinessType;
  List<Map<String, dynamic>> _bookableStaff = [];
  Map<String, dynamic>? _queueSummary;

  static const Set<String> _sportsCourtTypes = {
    'futsal_court',
    'badminton_court',
    'pickleball_court',
    'sports_complex',
  };

  bool get _isSportsCourtStore {
    final bType = (_syncedBusinessType ??
            _effectiveOperatingHours?['business_type']?.toString() ??
            widget.shop['business_type']?.toString() ??
            '')
        .toLowerCase()
        .trim();
    if (_sportsCourtTypes.contains(bType)) return true;
    if (_activeCourts.isNotEmpty) return true;
    final blob =
        '${(_syncedName ?? widget.shop['name']?.toString() ?? '')} $_shopCategory'
            .toLowerCase();
    return blob.contains('futsal') ||
        blob.contains('badminton') ||
        blob.contains('pickleball') ||
        blob.contains('padel') ||
        blob.contains('gelanggang');
  }

  List<List<dynamic>> _sportIconForType([String? explicitSport]) {
    final s = (explicitSport ??
            _syncedBusinessType ??
            _effectiveOperatingHours?['business_type']?.toString() ??
            widget.shop['business_type']?.toString() ??
            _shopCategory)
        .toLowerCase();
    if (s.contains('badminton') ||
        s.contains('pickleball') ||
        s.contains('padel') ||
        s.contains('tennis') ||
        s.contains('squash')) {
      return HugeIcons.strokeRoundedBadminton;
    }
    if (s.contains('complex') || s.contains('arena')) {
      return HugeIcons.strokeRoundedChampion;
    }
    return HugeIcons.strokeRoundedFootballPitch;
  }

  List<ProductModel> get _serviceProducts =>
      _allProducts.where((p) => p.isService).toList();

  List<ProductModel> get _retailProducts =>
      _allProducts.where((p) => p.isProduct).toList();

  bool get _shouldShowCartIcon {
    if (_retailProducts.isNotEmpty) return true;
    if (_activeRooms.isNotEmpty || _activeCourts.isNotEmpty || _serviceProducts.isNotEmpty) {
      return false;
    }
    return _enableOrder;
  }

  Future<void> _loadPublicStaffAndQueue() async {
    final bid = _shopId.trim();
    if (bid.isEmpty) return;
    try {
      final results = await Future.wait([
        Supabase.instance.client
            .rpc('get_public_bookable_staff', params: {'p_business_id': bid})
            .catchError((_) => const []),
        Supabase.instance.client
            .rpc('get_public_queue_summary', params: {'p_business_id': bid})
            .catchError((_) => null),
      ]);
      if (!mounted) return;
      final staffRaw = results[0];
      final queueRaw = results[1];
      setState(() {
        if (staffRaw is List) {
          _bookableStaff = staffRaw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((s) => (s['name']?.toString().trim().isNotEmpty ?? false))
              .toList();
        }
        if (queueRaw is Map) {
          _queueSummary = Map<String, dynamic>.from(queueRaw);
        }
      });
    } catch (e) {
      debugPrint('[BusinessStoreView] staff/queue summary load error: $e');
    }
  }

  StayProfileConfig? get _stayProfile {
    if (_isSportsCourtStore) return null;
    return StayProfileConfig.resolve(
      businessType: (_syncedBusinessType ??
              _effectiveOperatingHours?['business_type'] ??
              widget.shop['business_type'])
          ?.toString(),
      categoryGroup: (_effectiveOperatingHours?['category_group'] ??
              widget.shop['category_group'])
          ?.toString(),
      bookingMode: (_effectiveOperatingHours?['booking_mode'] ??
              widget.shop['booking_mode'])
          ?.toString(),
      category: _shopCategory,
      industry: widget.shop['business_industry']?.toString(),
      hasRooms: _activeRooms.isNotEmpty,
    );
  }

  List<Map<String, dynamic>> get _activeCourts {
    final raw = _effectiveOperatingHours?['courts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((c) => c['is_active'] != false && (c['name'] ?? '').toString().trim().isNotEmpty)
        .toList();
  }

  List<Map<String, dynamic>> get _activeRooms {
    final raw = _effectiveOperatingHours?['rooms'];
    if (raw is! List) return const [];
    final list = raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((r) => r['is_active'] != false && (r['name'] ?? '').toString().trim().isNotEmpty)
        .toList();
    if (_stayCheckIn != null) {
      // Susun ikut kesesuaian: bilik tersedia pada tarikh carian dahulu (susunan asal dikekalkan)
      final avail = list.where(_isRoomAvailableForStayDates).toList();
      final unavail = list.where((r) => !_isRoomAvailableForStayDates(r)).toList();
      return [...avail, ...unavail];
    }
    return list;
  }

  // ── Ketersediaan bilik untuk tarikh carian (dibawa dari Stay Hub atau dipilih terus) ──
  List<Map<String, dynamic>> _stayBookings = [];
  bool _stayBookingsLoaded = false;
  DateTime? _stayCheckIn;
  int _stayNights = 1;
  int _stayGuests = 2;
  int _stayRoomsCount = 1;

  Future<void> _loadStayBookings() async {
    final bid = widget.shop['id']?.toString();
    if (bid == null || bid.isEmpty) return;
    try {
      final rows = await Supabase.instance.client.rpc(
        'get_booked_slots',
        params: {'p_business_id': bid},
      );
      final list = (rows as List? ?? const [])
          .whereType<Map>()
          .map((e) {
            final row = Map<String, dynamic>.from(e);
            final rawMeta = row['booking_metadata'];
            final meta = rawMeta is Map
                ? Map<String, dynamic>.from(rawMeta)
                : <String, dynamic>{};
            if ((meta['room_id'] ?? '').toString().trim().isEmpty &&
                (row['staff_id'] ?? '').toString().trim().isNotEmpty) {
              meta['room_id'] = row['staff_id'].toString().trim();
            }
            return {
              ...row,
              'booking_metadata': meta,
            };
          })
          .toList();
      if (mounted) {
        setState(() {
          _stayBookings = list;
          _stayBookingsLoaded = true;
        });
      }
    } catch (e) {
      debugPrint('[Store] stay bookings fetch failed: $e');
    }
  }

  int _remainingUnitsForStayDates(Map<String, dynamic> room) {
    final ci = _stayCheckIn;
    if (ci == null) return StayAvailabilityHelper.effectiveUnitsCount(room);
    return StayAvailabilityHelper.remainingUnitsForRange(
      room,
      ci,
      _stayNights,
      _stayBookings,
    );
  }

  bool _isRoomAvailableForStayDates(Map<String, dynamic> room) {
    return _remainingUnitsForStayDates(room) >= _stayRoomsCount;
  }

  bool _isAllStayRoomsUnavailableOnNight(DateTime date) {
    final rooms = _activeRooms;
    if (rooms.isEmpty) return false;
    return rooms.every(
      (r) => StayAvailabilityHelper.remainingUnitsForNight(r, date, _stayBookings) <= 0,
    );
  }

  Widget _buildAvailabilityWrapped(Map<String, dynamic> room, bool isDark, Color tp, Color ts) {
    final card = _buildStoreStayRoomCard(room, isDark, tp, ts);
    if (_stayCheckIn == null || _isRoomAvailableForStayDates(room)) return card;
    return Stack(
      children: [
        Opacity(opacity: 0.42, child: card),
        Positioned(
          top: 10,
          left: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Text(
              'stay_booking_extra.unavailable_for_dates'.tr(),
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openStayDatePicker() async {
    if (!_stayBookingsLoaded) {
      await _loadStayBookings();
      if (!mounted) return;
    }
    final profile = _stayProfile ?? StayProfileConfig.homestay;
    final now = DateTime.now();
    final initIn = _stayCheckIn ?? DateTime(now.year, now.month, now.day);
    final initOut = StayAvailabilityHelper.addDays(initIn, _stayNights);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        decoration: BoxDecoration(
          color: Theme.of(ctx).brightness == Brightness.dark
              ? const Color(0xFF131624)
              : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: StayScrollableCalendarCard(
            checkIn: initIn,
            checkOut: initOut,
            weekdayRate: 0,
            weekendRate: 0,
            checkInTime: '15:00',
            checkOutTime: '12:00',
            accentColor: profile.accentColor,
            accentSecondary: profile.accentSecondary,
            accentSoft: profile.accentSoft,
            showAvailabilityBadge: false,
            isDateDisabled: _isAllStayRoomsUnavailableOnNight,
            onRangeChanged: (res) {
              Navigator.of(ctx).pop();
              setState(() {
                _stayCheckIn = res.checkIn;
                _stayNights = res.nights;
              });
              _loadStayBookings();
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStayStickyBottomBar(bool isDark, Color tp, Color ts) {
    final profile = _stayProfile ?? StayProfileConfig.homestay;
    final accent = profile.accentColor;
    final accentDark = profile.accentSecondary;
    final hasDates = _stayCheckIn != null;
    final localeStr = context.locale.toString();
    String f(DateTime d) => DateFormat('d MMM', localeStr).format(d);
    final firstAvail = _activeRooms.where(_isRoomAvailableForStayDates).toList();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        6,
        16,
        14 + MediaQuery.of(context).padding.bottom,
      ),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: GlassContainer(
            useOwnLayer: true,
            quality: GlassQuality.standard,
            shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
            settings: LiquidGlassSettings(
              thickness: 0.1,
              blur: 2.0,
              refractiveIndex: 1.0,
              glassColor: Colors.transparent,
              lightAngle: 45.0,
              lightIntensity: isDark ? 0.1 : 0.2,
              ambientStrength: 1.0,
              saturation: 1.0,
              chromaticAberration: 0.0,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(50),
                border: Border.all(
                  color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
                child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: _openStayDatePicker,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasDates
                        ? '${f(_stayCheckIn!)} – ${f(StayAvailabilityHelper.addDays(_stayCheckIn!, _stayNights))}'
                        : 'stay_booking_extra.ask_dates_title'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tp,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        hasDates
                            ? '${'stay_hub.guests_short'.tr(args: ['$_stayGuests'])} • '
                            : '',
                        style: TextStyle(color: ts, fontSize: 12),
                      ),
                      Flexible(
                        child: Text(
                          hasDates
                              ? 'stay_booking_extra.change_dates'.tr()
                              : 'stay_booking_extra.ask_dates_sub'.tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: hasDates ? accent : ts,
                            fontSize: 12,
                            fontWeight: hasDates ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: hasDates
                ? () => _openBookings(
                      initialRoomId: firstAvail.isNotEmpty
                          ? (firstAvail.first['id'] ?? '').toString()
                          : null,
                    )
                : _openStayDatePicker,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [accent, accentDark]),
                borderRadius: BorderRadius.circular(100),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: hasDates
                        ? HugeIcons.strokeRoundedCalendarCheckIn01
                        : HugeIcons.strokeRoundedCalendar03,
                    color: Colors.white,
                    size: 17,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    hasDates
                        ? 'stay_booking_extra.see_options_cta'.tr()
                        : 'stay_booking_extra.pick_dates_cta'.tr(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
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

  Widget _buildStayDatesBanner(bool isDark, Color tp, Color ts) {
    final accent = (_stayProfile ?? StayProfileConfig.homestay).accentColor;
    if (_stayCheckIn == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.12 : 0.07),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: 0.30)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  HugeIcon(icon: HugeIcons.strokeRoundedCalendar03, color: accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('stay_booking_extra.ask_dates_title'.tr(),
                            style: TextStyle(color: tp, fontSize: 13.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text('stay_booking_extra.ask_dates_sub'.tr(),
                            style: TextStyle(color: ts, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: _openStayDatePicker,
                child: Container(
                  width: double.infinity,
                  height: 42,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const HugeIcon(icon: HugeIcons.strokeRoundedCalendar03, color: Colors.white, size: 16),
                      const SizedBox(width: 8),
                      Text('stay_booking_extra.pick_dates_cta'.tr(),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final ci = _stayCheckIn!;
    final co = StayAvailabilityHelper.addDays(ci, _stayNights);
    final localeStr = context.locale.toString();
    String f(DateTime d) => DateFormat('d MMM', localeStr).format(d);
    final firstAvail = _activeRooms.where(_isRoomAvailableForStayDates).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                HugeIcon(icon: HugeIcons.strokeRoundedCalendar03, color: accent, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'stay_booking_extra.your_dates'.tr(args: [f(ci), f(co), '$_stayGuests']),
                    style: TextStyle(color: tp, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                GestureDetector(
                  onTap: _openStayDatePicker,
                  child: Text(
                    'stay_booking_extra.change_dates'.tr(),
                    style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () => _openBookings(
                initialRoomId: firstAvail.isNotEmpty ? (firstAvail.first['id'] ?? '').toString() : null,
              ),
              child: Container(
                width: double.infinity,
                height: 42,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('stay_booking_extra.see_options_cta'.tr(),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                    const SizedBox(width: 6),
                    const HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: Colors.white, size: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _shopCategory {
    if (_syncedIndustry != null && _syncedIndustry!.trim().isNotEmpty) {
      return _syncedIndustry!.trim();
    }
    final c = (widget.shop['business_industry'] ?? widget.shop['category'])?.toString().trim();
    if (c != null && c.isNotEmpty) return c;
    return 'SERVICE';
  }

  String get _shopName {
    if (_syncedName != null && _syncedName!.trim().isNotEmpty) {
      return _syncedName!.trim();
    }
    final n = (widget.shop['business_name'] ?? widget.shop['name'])?.toString().trim();
    if (n != null && n.isNotEmpty) return n;
    return 'Store';
  }

  int get _openHour => _syncedOpenHour ?? widget.shop['openHour'] ?? 9;
  int get _openMinute => _syncedOpenMinute ?? widget.shop['openMinute'] ?? 0;
  int get _closeHour => _syncedCloseHour ?? widget.shop['closeHour'] ?? 22;
  int get _closeMinute => _syncedCloseMinute ?? widget.shop['closeMinute'] ?? 0;

  String get _logoUrl {
    if (_syncedLogoUrl != null && _syncedLogoUrl!.trim().isNotEmpty) {
      final s = _syncedLogoUrl!.trim();
      if (!s.contains('photo-1503951914875-452162b0f3f1')) return s;
    }
    final l = (widget.shop['business_logo_url'] ?? widget.shop['logo_url'] ?? widget.shop['image'])?.toString().trim();
    if (l != null && l.isNotEmpty) {
      if (!l.contains('photo-1503951914875-452162b0f3f1')) return l;
    }
    return '';
  }

  String get _coverUrl {
    final logo = _logoUrl.trim();

    // 1. Check synced cover from Supabase 'businesses.business_cover_url'
    if (_syncedCoverUrl != null && _syncedCoverUrl!.trim().isNotEmpty) {
      final s = _syncedCoverUrl!.trim();
      // Strict guard: NEVER display logo as cover!
      if (!s.contains('photo-1503951914875-452162b0f3f1') && (logo.isEmpty || s != logo)) {
        return s;
      }
    }

    // 2. Check widget.shop passed data (strictly prioritize 'business_cover_url' over legacy 'cover')
    final c = (widget.shop['business_cover_url'] ?? widget.shop['cover'])?.toString().trim();
    if (c != null && c.isNotEmpty) {
      // Strict guard: NEVER display logo as cover!
      if (!c.contains('photo-1503951914875-452162b0f3f1') && (logo.isEmpty || c != logo)) {
        return c;
      }
    }

    // Never enlarge or fall back to the logo! Always return empty string to use clean cover fallback.
    return '';
  }

  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;

  String get _shopId => (widget.shop['id'] ??
          widget.shop['business_id'] ??
          widget.shop['shopId'] ??
          widget.shop['shop_id'] ??
          '')
      .toString();

  List<CartItem> get _cart => StoreCartService.itemsForShop(_shopId);

  int get _cartItemCount => StoreCartService.countForShop(_shopId);

  void _addToCart(
    ProductModel product, {
    String? selectedOption,
    String? itemNote,
    double optionExtraPrice = 0.0,
  }) {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(
        context,
        'Sila log masuk untuk membeli produk & barangan.',
        isError: true,
      );
      Navigator.pushNamed(context, '/login');
      return;
    }

    final shopMetaPayload = {
      ...widget.shop,
      'id': _shopId,
      'name': _shopName,
      'business_name': _shopName,
      if (_syncedIndustry != null) 'business_industry': _syncedIndustry,
      if (_syncedOperatingHours != null) 'operating_hours': _syncedOperatingHours,
    };

    StoreCartService.addItem(
      _shopId,
      product,
      quantity: 1,
      selectedOption: selectedOption,
      itemNote: itemNote,
      optionExtraPrice: optionExtraPrice,
      shopMeta: shopMetaPayload,
    );
    showGlassToast(context, 'Ditambah "${product.name}" ke dalam troli!');
  }

  void _buyNow(ProductModel product) {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(
        context,
        'Sila log masuk untuk membuat pesanan & membeli.',
        isError: true,
      );
      Navigator.pushNamed(context, '/login');
      return;
    }

    final index = _cart.indexWhere((c) => c.product.id == product.id);
    if (index < 0) {
      StoreCartService.addItem(
        _shopId,
        product,
        quantity: 1,
        shopMeta: {
          ...widget.shop,
          'id': _shopId,
          'name': _shopName,
          'business_name': _shopName,
        },
      );
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreCartView(
          shop: {
            ...widget.shop,
            'name': _shopName,
            'business_name': _shopName,
            if (_syncedIndustry != null) 'business_industry': _syncedIndustry,
            if (_syncedOperatingHours != null)
              'operating_hours': _syncedOperatingHours,
          },
          cartItems: _cart,
          tableNumber: widget.tableNumber,
          promoCode: widget.promoCode,
          isStoreOpen: _status == _StoreStatus.open || _status == _StoreStatus.closingSoon,
          storeStatusText: _statusText,
          isHoliday: _status == _StoreStatus.holiday,
          onUpdateQuantity: (prod, delta) =>
              StoreCartService.updateQuantity(_shopId, prod, delta),
          onClearCart: () => StoreCartService.clearShop(_shopId),
        ),
      ),
    );
  }

  // ── Status Helpers ───────────────────────────────────────────

  _StoreStatus get _status {
    final now = DateTime.now();

    // 1. Check special holidays
    final todayDateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    for (final h in _syncedSpecialHolidays) {
      final hDate = h['date']?.toString();
      final bool isClosed = h['isClosed'] == true || h['is_closed'] == true;
      if (hDate == todayDateStr && isClosed) {
        _activeHolidayName = h['name']?.toString() ?? 'Cuti Perayaan';
        return _StoreStatus.holiday;
      }
    }

    // 2. Check if business is manually marked closed or in rush mode
    if (_syncedIsOpen == false) {
      return _StoreStatus.closed;
    }
    if (_syncedOperatingHours?['is_rush_mode'] == true) {
      return _StoreStatus.closed;
    }

    // 3. Check weekly schedule for current day
    const dayNames = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    final todayName = dayNames[now.weekday - 1];

    if (_syncedWeeklySchedule.isNotEmpty) {
      final todayItem = _syncedWeeklySchedule.firstWhere(
        (s) => s['day']?.toString().toLowerCase() == todayName.toLowerCase(),
        orElse: () => <String, dynamic>{},
      );

      if (todayItem.isNotEmpty) {
        final bool isOpenToday =
            todayItem['isOpen'] != false && todayItem['is_open'] != false;
        if (!isOpenToday) {
          return _StoreStatus.closed;
        }

        final openStr = todayItem['open']?.toString();
        final closeStr = todayItem['close']?.toString();
        int? openH, openM, closeH, closeM;
        if (openStr != null && openStr.contains(':')) {
          final p = openStr.split(':');
          openH = int.tryParse(p[0]);
          openM = int.tryParse(p[1]);
        }
        if (closeStr != null && closeStr.contains(':')) {
          final p = closeStr.split(':');
          closeH = int.tryParse(p[0]);
          closeM = int.tryParse(p[1]);
        }

        if (openH != null && openM != null && closeH != null && closeM != null) {
          DateTime open = DateTime(now.year, now.month, now.day, openH, openM);
          DateTime close = DateTime(now.year, now.month, now.day, closeH, closeM);

          if (close.isBefore(open)) {
            if (now.isAfter(open)) {
              close = close.add(const Duration(days: 1));
            } else {
              open = open.subtract(const Duration(days: 1));
            }
          }

          if (now.isBefore(open) || now.isAfter(close)) return _StoreStatus.closed;
          if (close.difference(now).inMinutes <= 30) return _StoreStatus.closingSoon;
          return _StoreStatus.open;
        }
      }
    }

    // 4. Fallback to default openHour / closeHour
    final int openH = _openHour;
    final int openM = _openMinute;
    final int closeH = _closeHour;
    final int closeM = _closeMinute;

    DateTime open = DateTime(now.year, now.month, now.day, openH, openM);
    DateTime close = DateTime(now.year, now.month, now.day, closeH, closeM);

    if (close.isBefore(open)) {
      if (now.isAfter(open)) {
        close = close.add(const Duration(days: 1));
      } else {
        open = open.subtract(const Duration(days: 1));
      }
    }

    if (now.isBefore(open) || now.isAfter(close)) return _StoreStatus.closed;
    if (close.difference(now).inMinutes <= 30) return _StoreStatus.closingSoon;
    return _StoreStatus.open;
  }

  String _formatTime(int h, int m) {
    final period = h >= 12 ? 'PM' : 'AM';
    int hour = h % 12;
    if (hour == 0) hour = 12;
    return '${hour.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $period';
  }

  String get _statusText {
    final st = _status;
    final now = DateTime.now();
    const dayNames = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    final todayName = dayNames[now.weekday - 1];

    int effectiveOpenH = _openHour;
    int effectiveOpenM = _openMinute;
    int effectiveCloseH = _closeHour;
    int effectiveCloseM = _closeMinute;

    if (_syncedWeeklySchedule.isNotEmpty) {
      final todayItem = _syncedWeeklySchedule.firstWhere(
        (s) => s['day']?.toString().toLowerCase() == todayName.toLowerCase(),
        orElse: () => <String, dynamic>{},
      );
      if (todayItem.isNotEmpty) {
        final openStr = todayItem['open']?.toString();
        final closeStr = todayItem['close']?.toString();
        if (openStr != null && openStr.contains(':')) {
          final p = openStr.split(':');
          final h = int.tryParse(p[0]);
          final m = int.tryParse(p[1]);
          if (h != null && m != null) {
            effectiveOpenH = h;
            effectiveOpenM = m;
          }
        }
        if (closeStr != null && closeStr.contains(':')) {
          final p = closeStr.split(':');
          final h = int.tryParse(p[0]);
          final m = int.tryParse(p[1]);
          if (h != null && m != null) {
            effectiveCloseH = h;
            effectiveCloseM = m;
          }
        }
      }
    }

    final closeStr = _formatTime(effectiveCloseH, effectiveCloseM);
    final openStr = _formatTime(effectiveOpenH, effectiveOpenM);

    if (_syncedOperatingHours?['is_rush_mode'] == true) {
      return 'Tutup Sementara (Rush Hour)';
    }
    if (_syncedIsOpen == false) {
      return 'Tutup Sementara';
    }

    switch (st) {
      case _StoreStatus.open:
        return 'Open Now · Closes $closeStr';
      case _StoreStatus.closingSoon:
        return 'Closing Soon · $closeStr';
      case _StoreStatus.closed:
        return 'Closed · Opens $openStr';
      case _StoreStatus.holiday:
        return 'Holiday · ${_activeHolidayName ?? "Store Holiday"}';
    }
  }

  Color get _statusColor {
    switch (_status) {
      case _StoreStatus.open:
        return Colors.blue;
      case _StoreStatus.closingSoon:
        return Colors.orange;
      case _StoreStatus.closed:
        return Colors.red;
      case _StoreStatus.holiday:
        return Colors.purpleAccent;
    }
  }

  dynamic get _statusIcon {
    switch (_status) {
      case _StoreStatus.open:
        return HugeIcons.strokeRoundedStore01;
      case _StoreStatus.closingSoon:
        return HugeIcons.strokeRoundedTime02;
      case _StoreStatus.closed:
        return HugeIcons.strokeRoundedUnavailable;
      case _StoreStatus.holiday:
        return HugeIcons.strokeRoundedCalendar03;
    }
  }

  List<String> get _categories {
    final cats = _allProducts
        .map((e) => e.category)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    cats.sort();
    return ['All items', ...cats];
  }

  // ── Lifecycle ────────────────────────────────────────────────

  bool _isStoreMember = false;
  bool _isJoiningMember = false;

  Future<void> _checkStoreMembership() async {
    final bizId = _shopId.trim();
    if (bizId.isEmpty) return;
    final member = await StoreMembershipService.isMember(bizId);
    if (mounted) {
      setState(() => _isStoreMember = member);
    }
  }

  Future<void> _handleJoinStoreMembership() async {
    if (_isJoiningMember) return;
    if (_isStoreMember) {
      showGlassToast(context, 'Anda sudah menjadi ahli $_shopName!');
      return;
    }
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(context, 'Sila log masuk terlebih dahulu untuk sertai ahli.', isError: true);
      return;
    }
    final bizId = _shopId.trim();
    if (bizId.isEmpty) return;
    setState(() => _isJoiningMember = true);
    final ok = await StoreMembershipService.joinMembership(
      businessId: bizId,
      businessName: _shopName,
    );
    if (!mounted) return;
    setState(() {
      _isJoiningMember = false;
      if (ok) _isStoreMember = true;
    });
    if (ok) {
      showGlassToast(context, 'Tahniah! Anda kini ahli $_shopName.');
    } else {
      final err = StoreMembershipService.lastError;
      showGlassToast(
        context,
        err != null && err.isNotEmpty
            ? 'Gagal mendaftar keahlian: $err'
            : 'Gagal mendaftar keahlian. Sila cuba lagi.',
        isError: true,
      );
    }
  }

  BusinessReviewSummary _reviewSummary = const BusinessReviewSummary();

  Future<void> _loadReviewSummary() async {
    final sid = _shopId.trim();
    if (sid.isEmpty) return;
    final summary = await VerifiedReviewService.fetchBusinessSummary(sid);
    if (mounted) {
      setState(() => _reviewSummary = summary);
    }
  }

  void _openStoreReviews() {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => StoreReviewsView(
              shop: {
                ...widget.shop,
                'id': _shopId,
                'business_name': _shopName,
              },
            ),
          ),
        )
        .then((_) {
      if (mounted) _loadReviewSummary();
    });
  }

  Widget _buildHeaderRatingPill({bool onDarkHero = false}) {
    final double avg = _reviewSummary.totalReviews > 0
        ? _reviewSummary.averageRating
        : ((widget.shop['rating_average'] ??
                    widget.shop['rating'] ??
                    widget.shop['_avg_rating']) as num?)
                ?.toDouble() ??
            0.0;
    final int count = _reviewSummary.totalReviews > 0
        ? _reviewSummary.totalReviews
        : ((widget.shop['total_reviews'] ??
                    widget.shop['review_count'] ??
                    widget.shop['_review_count'] ??
                    widget.shop['reviews']) as num?)
                ?.toInt() ??
            0;

    final accent = _stayProfile?.accentColor ?? const Color(0xFF4F46E5);
    return GestureDetector(
      onTap: _openStoreReviews,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: onDarkHero
              ? Colors.black.withValues(alpha: 0.48)
              : accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: onDarkHero
                ? Colors.white.withValues(alpha: 0.22)
                : accent.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const HugeIcon(
              icon: HugeIcons.strokeRoundedStar,
              color: Color(0xFFF59E0B),
              size: 13,
            ),
            const SizedBox(width: 4),
            Text(
              avg > 0
                  ? (count > 0
                      ? '${avg.toStringAsFixed(1)} ($count)'
                      : avg.toStringAsFixed(1))
                  : 'review.new_listing_badge'.tr(),
              style: TextStyle(
                color: onDarkHero ? Colors.white : accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    _stayCheckIn = widget.stayCheckIn;
    _stayNights = (widget.stayNights ?? 1).clamp(1, 30);
    _stayGuests = (widget.stayGuests ?? 2).clamp(1, 30);
    _stayRoomsCount = (widget.initialRoomsCount ?? 1).clamp(1, 20);
    _initStream();
    _loadReviewSummary();
    _loadPublicStaffAndQueue();
    if (_stayCheckIn != null || _stayProfile != null) {
      _loadStayBookings();
    }
    _startStatusTicker();
    _checkStoreMembership();
    final promo = widget.promoCode?.trim() ?? '';
    if (promo.isNotEmpty && widget.autoShowPromoPopup) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        PromoClaimSheet.show(
          context,
          promoCode: promo,
          shop: widget.shop,
        );
      });
    }
  }

  @override
  void dispose() {
    _statusTicker?.cancel();
    _productSub?.cancel();
    _fadeCtrl.dispose();
    super.dispose();
  }

  void _startStatusTicker() {
    _statusTicker?.cancel();
    final now = DateTime.now();
    final delayToNextMinute = Duration(
      seconds: 60 - now.second,
      milliseconds: 1000 - now.millisecond,
    );

    _statusTicker = Timer(delayToNextMinute, () {
      if (!mounted) return;
      setState(() {});
      _statusTicker = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() {});
      });
    });
  }

  void _initStream() {
    final shopId = widget.shop['id']?.toString();
    if (shopId == null || shopId.isEmpty) {
      if (mounted) {
        setState(() {
          _allProducts = [];
          _filterProducts();
          _isLoading = false;
          _isSettingsLoaded = true;
        });
        _fadeCtrl.forward();
      }
      return;
    }

    // Hydrate from passed operating_hours or in-memory cache immediately so repeat visits never flash
    final passedOh = widget.shop['operating_hours'];
    if (passedOh is Map && passedOh.isNotEmpty) {
      _syncedOperatingHours = Map<String, dynamic>.from(passedOh);
      _isSettingsLoaded = true;
    } else if (_settingsCache.containsKey(shopId)) {
      _syncedOperatingHours = Map<String, dynamic>.from(_settingsCache[shopId]!);
      _isSettingsLoaded = true;
    }

    //  SYNC COVER & OPERATING HOURS FROM SUPABASE
    _syncBusinessDetails(shopId);

    _productSub?.cancel();
    _productSub = Supabase.instance.client
        .from('business_products')
        .stream(primaryKey: ['id'])
        .eq('shop_id', shopId)
        .order('created_at', ascending: false)
        .listen(
      (data) {
        final activeProducts = data
            .where((item) =>
                item['is_active'] == true || item['is_active'] == null)
            .map((json) => ProductModel.fromJson(json))
            .toList();

        if (mounted) {
          setState(() {
            _allProducts = activeProducts;
            _filterProducts();
            _isLoading = false;
          });
          _fadeCtrl.forward();
        }
      },
      onError: (err) {
        debugPrint('Error streaming products for shop $shopId: $err');
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
          _fadeCtrl.forward();
        }
      },
    );
  }

  Future<void> _syncBusinessDetails(String shopId) async {
    try {
      final results = await Future.wait([
        Supabase.instance.client
            .from('businesses')
            .select()
            .eq('id', shopId)
            .maybeSingle(),
        Supabase.instance.client
            .from('business_settings')
            .select('operating_hours')
            .eq('business_id', shopId)
            .maybeSingle(),
      ]);

      final biz = results[0];
      final settings = results[1];

      if (biz != null && mounted) {
        final cover = biz['business_cover_url'] as String?;
        if (cover != null && cover.trim().isNotEmpty) {
          _syncedCoverUrl = cover.trim();
        }
        final logo = biz['business_logo_url'] as String?;
        if (logo != null && logo.trim().isNotEmpty) {
          _syncedLogoUrl = logo.trim();
        }
        final name = biz['business_name'] as String?;
        if (name != null && name.trim().isNotEmpty) {
          _syncedName = name.trim();
        }
        if (biz['is_open'] != null) {
          _syncedIsOpen = biz['is_open'] == true;
        }
        if (biz['business_industry'] != null && biz['business_industry'].toString().trim().isNotEmpty) {
          _syncedIndustry = biz['business_industry'].toString().trim();
        }
        if (biz['business_type'] != null && biz['business_type'].toString().trim().isNotEmpty) {
          _syncedBusinessType = biz['business_type'].toString().trim();
        }
      }

      if (settings != null && settings['operating_hours'] is Map && mounted) {
        final op = Map<String, dynamic>.from(settings['operating_hours'] as Map);
        _syncedOperatingHours = op;
        _settingsCache[shopId] = op;
        final openStr = op['open_time'] as String?;
        final closeStr = op['close_time'] as String?;

        if (openStr != null && openStr.contains(':')) {
          final p = openStr.split(':');
          _syncedOpenHour = int.tryParse(p[0]);
          _syncedOpenMinute = int.tryParse(p[1]);
        }
        if (closeStr != null && closeStr.contains(':')) {
          final p = closeStr.split(':');
          _syncedCloseHour = int.tryParse(p[0]);
          _syncedCloseMinute = int.tryParse(p[1]);
        }

        final weekly = op['weekly_schedule'] as List?;
        if (weekly != null) {
          _syncedWeeklySchedule =
              weekly.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }

        final holidays = op['special_holidays'] as List?;
        if (holidays != null) {
          _syncedSpecialHolidays =
              holidays.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      }
    } catch (e) {
      debugPrint('Error syncing business details: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSettingsLoaded = true;
        });
        if (!_stayBookingsLoaded && (_stayProfile != null || _activeRooms.isNotEmpty)) {
          _loadStayBookings();
        }
      }
    }
  }

  void _filterProducts() {
    _filteredProducts = _retailProducts.where((p) {
      return _selectedCategory == 'All items' ||
          p.category == _selectedCategory;
    }).toList();
  }

  // ── Glass Helpers ────────────────────────────────────────────

  LiquidGlassSettings _glassSettings(bool isDark, {double blur = 2.0}) {
    return isDark
        ? LiquidGlassSettings(
            thickness: 0.1,
            blur: blur,
            refractiveIndex: 1.0,
            glassColor: Colors.transparent,
            lightAngle: 45.0,
            lightIntensity: 0.1,
            ambientStrength: 1.0,
            saturation: 1.0,
            chromaticAberration: 0.0,
          )
        : LiquidGlassSettings(
            thickness: 0.1,
            blur: blur,
            refractiveIndex: 1.0,
            glassColor: Colors.transparent,
            lightAngle: 45.0,
            lightIntensity: 0.2,
            ambientStrength: 1.0,
            saturation: 1.0,
            chromaticAberration: 0.0,
          );
  }

  Widget _glassBox({
    required bool isDark,
    required Widget child,
    double radius = 16.0,
    EdgeInsetsGeometry? padding,
    Color? overrideColor,
    Color? overrideBorder,
    double blur = 4.0,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: _glassSettings(isDark, blur: blur),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: overrideColor ??
              (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white
                  .withValues(alpha: 0.4)),
          border: Border.all(
            color: overrideBorder ??
                Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.1 : 0.02),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  Widget _liquidGlassBox({
    required bool isDark,
    required Widget child,
    double radius = 22,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: child,
    );
  }



  // ── Service Modes & Action Handlers ──────────────────────────

  Map<String, dynamic>? get _effectiveOperatingHours {
    if (_syncedOperatingHours != null) return _syncedOperatingHours;
    final raw = widget.shop['operating_hours'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  bool get _enableWalkIn {
    final oh = _effectiveOperatingHours;
    if (oh == null) return true;
    if (oh['enable_walkin'] is bool) return oh['enable_walkin'] as bool;
    if (oh['service_modes'] is List) {
      return (oh['service_modes'] as List).map((e) => e.toString()).contains('walkin');
    }
    return true;
  }

  bool get _enableBooking {
    final oh = _effectiveOperatingHours;
    if (oh == null) return true;
    if (oh['enable_booking'] is bool) return oh['enable_booking'] as bool;
    if (oh['service_modes'] is List) {
      return (oh['service_modes'] as List).map((e) => e.toString()).contains('booking');
    }
    return true;
  }

  bool get _enableOrder {
    final oh = _effectiveOperatingHours;
    if (oh == null) return true;
    if (oh['enable_order'] is bool) return oh['enable_order'] as bool;
    if (oh['service_modes'] is List) {
      return (oh['service_modes'] as List).map((e) => e.toString()).contains('order');
    }
    return true;
  }

  bool get _enableMembership {
    final oh = _effectiveOperatingHours;
    if (oh == null) return false;
    return oh['enable_membership'] == true;
  }

  void _openWalkInQueue() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MyQueueTicketScreen(
          initialBusinessId: widget.shop['id']?.toString(),
          initialShop: {
            ...widget.shop,
            'name': _shopName,
            'business_name': _shopName,
            if (_syncedOperatingHours != null)
              'operating_hours': _syncedOperatingHours,
          },
          allowDirectJoin: true,
        ),
      ),
    );
  }

  void _openBookings({
    String? initialCourtId,
    String? initialRoomId,
    String? initialServiceId,
    String? initialServiceName,
    String? initialStaffId,
  }) {
    final resolvedBookingCategory = _stayProfile?.id ??
        ((_syncedBusinessType ?? '').trim().isNotEmpty
            ? _syncedBusinessType!.trim()
            : _shopCategory);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BookingsView(
          shopId: widget.shop['id']?.toString() ?? '1',
          shopName: _shopName,
          category: resolvedBookingCategory,
          shopImage: _coverUrl.isNotEmpty ? _coverUrl : (_logoUrl.isNotEmpty ? _logoUrl : (widget.shop['image'] ?? '')),
          initialCourtId: initialCourtId,
          initialRoomId: initialRoomId,
          initialServiceId: initialServiceId,
          initialServiceName: initialServiceName,
          initialStaffId: initialStaffId,
          initialCheckIn: _stayCheckIn,
          initialNights: _stayNights,
          initialPax: _stayGuests,
        ),
      ),
    );
  }

  String? get _liveQueueBadgeText {
    final q = _queueSummary;
    if (q == null) return null;
    final waiting = (q['waiting_count'] as num?)?.toInt() ?? 0;
    final estMins = (q['estimated_wait_mins'] as num?)?.toInt() ?? 0;
    if (waiting <= 0) return null;
    return 'store.live_queue_badge'.tr(args: ['$waiting', '$estMins']);
  }

  void _openStoreInfo() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreInfoView(shop: {
          ...widget.shop,
          'name': _shopName,
          'business_name': _shopName,
          'openHour': _openHour,
          'openMinute': _openMinute,
          'closeHour': _closeHour,
          'closeMinute': _closeMinute,
          'cover': _coverUrl,
          'operating_hours': _syncedOperatingHours ?? widget.shop['operating_hours'],
        }),
      ),
    );
  }

  Future<void> _openShopChat() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      if (mounted) {
        showGlassToast(context, 'chat.login_required'.tr(), isError: true);
      }
      return;
    }

    final businessId = widget.shop['id']?.toString() ?? '';
    if (businessId.isEmpty) return;

    try {
      final conv = await ChatService.getOrCreateBusinessConversation(
        businessId,
        contextType: 'general',
      );
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatThreadScreen(conversation: conv),
        ),
      );
    } catch (e) {
      debugPrint('[BusinessStoreView] _openShopChat failed: $e');
      if (mounted) {
        final detail = e.toString().replaceFirst('Exception: ', '').trim();
        showGlassToast(
          context,
          detail.isNotEmpty ? '${'chat.open_chat_failed'.tr()}: $detail' : 'chat.open_chat_failed'.tr(),
          isError: true,
        );
      }
    }
  }

  // ── Shared UI Helpers ────────────────────────────────────────

  Widget _buildWalkInEmptyStateCard(bool isDark, Color textPrimary, Color textSecondary) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: _glassBox(
        isDark: isDark,
        radius: 28,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF10B981).withValues(alpha: 0.14),
                border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                  width: 1.5,
                ),
              ),
              child: const Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedTicket01,
                  color: Color(0xFF10B981),
                  size: 30,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'store.walkin_hero_title'.tr(),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'store.walkin_hero_desc'.tr(),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textSecondary,
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _openWalkInQueue,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedTicket01,
                  color: Colors.white,
                  size: 20,
                ),
                label: Text(
                  'store.walkin_take_queue'.tr(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionShimmer(bool isDark) {
    return Shimmer.fromColors(
      baseColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : Colors.black.withValues(alpha: 0.06),
      highlightColor: isDark
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.black.withValues(alpha: 0.12),
      child: Container(
        height: 44,
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
  }

  Widget _buildBookingEmptyStateCard(bool isDark, Color textPrimary, Color textSecondary) {
    final bool isSports = _isSportsCourtStore;
    final stayProfile = _stayProfile;
    final bool isStay = !isSports && stayProfile != null;
    final Color accent = isSports
        ? const Color(0xFF10B981)
        : (isStay ? stayProfile.accentColor : const Color(0xFF3B82F6));
    final Color accentDark = isSports
        ? const Color(0xFF059669)
        : (isStay ? stayProfile.accentSecondary : const Color(0xFF2563EB));
    final dynamic heroIcon = isSports
        ? _sportIconForType()
        : (isStay
            ? stayProfile.primaryIcon
            : HugeIcons.strokeRoundedCalendar03);

    Widget featurePill(dynamic icon, String label) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.09),
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: accent.withValues(alpha: 0.32),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: icon, color: accent, size: 13),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: isDark ? Colors.white.withValues(alpha: 0.9) : accentDark,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: _glassBox(
        isDark: isDark,
        radius: 28,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: 0.14),
                border: Border.all(
                  color: accent.withValues(alpha: 0.38),
                  width: 1.5,
                ),
              ),
              child: Center(
                child: HugeIcon(
                  icon: heroIcon,
                  color: accent,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isSports
                  ? 'store.booking_futsal_hero_title'.tr()
                  : (isStay
                      ? stayProfile.storeHeroTitleKey.tr()
                      : 'store.booking_hero_title'.tr()),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isSports
                  ? 'store.booking_futsal_hero_desc'.tr()
                  : (isStay
                      ? stayProfile.storeHeroDescKey.tr()
                      : 'store.booking_hero_desc'.tr()),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textSecondary,
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: isSports
                  ? [
                      featurePill(HugeIcons.strokeRoundedClock01, 'store.booking_pill_multi_hour'.tr()),
                      featurePill(HugeIcons.strokeRoundedSparkles, 'store.booking_pill_night_led'.tr()),
                      featurePill(HugeIcons.strokeRoundedCheckmarkCircle02, 'store.booking_pill_instant'.tr()),
                    ]
                  : [
                      featurePill(HugeIcons.strokeRoundedCalendar03, 'store.booking_pill_live_slots'.tr()),
                      featurePill(HugeIcons.strokeRoundedCheckmarkCircle02, 'store.booking_pill_instant'.tr()),
                    ],
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _openBookings,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: HugeIcon(
                  icon: heroIcon,
                  color: Colors.white,
                  size: 20,
                ),
                label: Text(
                  isSports
                      ? 'store.booking_futsal_cta_btn'.tr()
                      : (isStay
                          ? stayProfile.storeHeroCtaKey.tr()
                          : 'store.booking_cta_btn'.tr()),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtCourtMoney(num v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  Widget _buildStoreCourtCard(
    Map<String, dynamic> court,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    const emerald = Color(0xFF10B981);
    const emeraldDark = Color(0xFF059669);
    final String courtId = (court['id'] ?? court['name'] ?? '').toString();
    final String name = (court['name'] ?? '').toString().trim();
    final String surface = (court['surface'] ?? '').toString().trim();
    final String sportType = (court['sport_type'] ?? '').toString().trim();
    final double dayRate = (court['hourly_rate'] as num?)?.toDouble() ??
        (court['day_rate'] as num?)?.toDouble() ??
        0.0;
    final double nightRate = (court['night_rate'] as num?)?.toDouble() ?? 0.0;
    final int nightStart = (court['night_start_hour'] as num?)?.toInt() ?? 19;
    final int maxPlayers = (court['max_players'] as num?)?.toInt() ?? 10;
    final bool isIndoor = court['is_indoor'] == true;
    final bool hasLed = court['has_led'] == true || court['has_lighting'] == true;
    final String courtImg = (court['image_url'] ?? '').toString().trim();
    final sportIcon = _sportIconForType(sportType.isNotEmpty ? sportType : null);

    Widget tagPill(String label, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isDark ? 0.14 : 0.1),
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isDark ? color : color.withValues(alpha: 0.95),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );

    void openCourtDetails() {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CourtDetailScreen(
            courtId: courtId,
            courtData: court,
            shop: {
              ...widget.shop,
              'id': _shopId,
              'name': _shopName,
              'business_name': _shopName,
              'cover': _coverUrl,
              if (_syncedOperatingHours != null) 'operating_hours': _syncedOperatingHours,
            },
            categoryLabel: sportType.isNotEmpty ? sportType : _shopCategory,
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: openCourtDetails,
      child: _glassBox(
        isDark: isDark,
        radius: 22,
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        emerald.withValues(alpha: 0.24),
                        emeraldDark.withValues(alpha: 0.12),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: emerald.withValues(alpha: 0.4)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: courtImg.isNotEmpty
                      ? NgamNetworkImage(
                          imageUrl: courtImg,
                          width: 52,
                          height: 52,
                          cacheWidth: 200,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => Center(
                            child: HugeIcon(
                              icon: sportIcon,
                              color: emerald,
                              size: 22,
                            ),
                          ),
                        )
                      : Center(
                          child: HugeIcon(
                            icon: sportIcon,
                            color: emerald,
                            size: 22,
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (surface.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          surface,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textSecondary, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => _openBookings(initialCourtId: courtId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [emerald, emeraldDark]),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      'store.court_book_btn'.tr(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (sportType.isNotEmpty) tagPill(sportType.toUpperCase(), emerald),
                tagPill('booking.players_unit'.tr(args: ['$maxPlayers']), const Color(0xFF38BDF8)),
                if (isIndoor) tagPill('store.indoor_tag'.tr(), const Color(0xFFA78BFA)),
                if (hasLed) tagPill('LED', const Color(0xFFFBBF24)),
              ],
            ),
            if (dayRate > 0) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'RM${_fmtCourtMoney(dayRate)}',
                    style: const TextStyle(
                      color: emerald,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'store.court_per_hour'.tr(),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (nightRate > 0) ...[
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.16 : 0.12),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.38),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const HugeIcon(icon: HugeIcons.strokeRoundedMoon02, size: 11, color: Color(0xFFFBBF24)),
                          const SizedBox(width: 4),
                          Text(
                            'RM${_fmtCourtMoney(nightRate)} • $nightStart:00+',
                            style: TextStyle(
                              color: isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBookableStaffCarousel(bool isDark, Color textPrimary, Color textSecondary) {
    if (_bookableStaff.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const HugeIcon(icon: HugeIcons.strokeRoundedUserGroup, color: Color(0xFF42A5F5), size: 16),
            const SizedBox(width: 7),
            Text(
              'store.staff_carousel_title'.tr(),
              style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 112,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: _bookableStaff.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final s = _bookableStaff[index];
              final staffId = (s['id'] ?? '').toString();
              final name = (s['name'] ?? '').toString().trim();
              final designation = (s['designation'] ?? '').toString().trim();
              final avatarUrl = (s['avatar_url'] ?? '').toString().trim();
              final onLeave = s['is_on_leave'] == true;
              final initials = name.isNotEmpty
                  ? name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join()
                  : '?';

              return GestureDetector(
                onTap: onLeave ? null : () => _openBookings(initialStaffId: staffId),
                child: Opacity(
                  opacity: onLeave ? 0.5 : 1.0,
                  child: _glassBox(
                    isDark: isDark,
                    radius: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: SizedBox(
                      width: 96,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF42A5F5).withValues(alpha: 0.16),
                              border: Border.all(color: const Color(0xFF42A5F5).withValues(alpha: 0.4)),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: avatarUrl.isNotEmpty
                                ? NgamNetworkImage(
                                    imageUrl: avatarUrl,
                                    width: 44,
                                    height: 44,
                                    cacheWidth: 160,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_) => Center(
                                      child: Text(initials, style: const TextStyle(color: Color(0xFF42A5F5), fontWeight: FontWeight.w800)),
                                    ),
                                  )
                                : Center(
                                    child: Text(initials, style: const TextStyle(color: Color(0xFF42A5F5), fontWeight: FontWeight.w800)),
                                  ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          if (onLeave)
                            Text(
                              'store.staff_on_leave'.tr(),
                              maxLines: 1,
                              style: const TextStyle(color: Colors.amber, fontSize: 10, fontWeight: FontWeight.w600),
                            )
                          else if (designation.isNotEmpty)
                            Text(
                              designation,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: textSecondary, fontSize: 10.5),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildStoreServiceCard(
    ProductModel service,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    const accent = Color(0xFF3B82F6);
    double minPrice = service.price;
    if (service.variants.isNotEmpty) {
      final vPrices = service.variants
          .map((v) => service.variantEffectivePrice(v))
          .where((p) => p > 0)
          .toList();
      if (vPrices.isNotEmpty) {
        vPrices.sort();
        minPrice = vPrices.first;
      }
    }
    final priceText = service.variants.isNotEmpty
        ? 'store.price_from'.tr(args: ['RM ${_fmtCourtMoney(minPrice)}'])
        : 'RM ${_fmtCourtMoney(minPrice)}';

    return GestureDetector(
      onTap: () => _openBookings(
        initialServiceId: service.id,
        initialServiceName: service.name,
      ),
      child: _glassBox(
        isDark: isDark,
        radius: 20,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            if (service.imageUrl.isNotEmpty) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: NgamNetworkImage(
                  imageUrl: service.imageUrl,
                  width: 58,
                  height: 58,
                  cacheWidth: 200,
                  fit: BoxFit.cover,
                  errorBuilder: (_) => Container(
                    width: 58,
                    height: 58,
                    color: accent.withValues(alpha: 0.14),
                    child: const Center(child: HugeIcon(icon: HugeIcons.strokeRoundedScissor, color: accent, size: 22)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    service.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textPrimary, fontSize: 14.5, fontWeight: FontWeight.w800),
                  ),
                  if (service.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      service.description.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 12, height: 1.3),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        priceText,
                        style: const TextStyle(color: accent, fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: isDark ? 0.16 : 0.1),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          '${service.durationMinutes}m',
                          style: const TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (service.depositAmount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.16 : 0.1),
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'store.service_deposit_tag'.tr(args: ['RM${_fmtCourtMoney(service.depositAmount)}']),
                            style: const TextStyle(color: Color(0xFF10B981), fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF3B82F6), Color(0xFF2563EB)]),
                borderRadius: BorderRadius.circular(100),
              ),
              child: Text(
                'store.court_book_btn'.tr(),
                style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStoreStayRoomCard(
    Map<String, dynamic> room,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    final stayProfile = _stayProfile ??
        StayProfileConfig.fromKindId(room['stay_kind']?.toString()) ??
        StayProfileConfig.homestay;
    final String roomId = (room['id'] ?? room['name'] ?? '').toString();
    final String unitMode = (room['unit_mode'] ?? 'room').toString();
    final String bedType = (room['bed_type'] ?? '').toString().trim();
    final double nightRate = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final int maxGuests = (room['max_guests'] as num?)?.toInt() ?? 2;
    final int bedrooms = (room['bedrooms'] as num?)?.toInt() ?? 0;
    final int bathrooms = (room['bathrooms'] as num?)?.toInt() ?? 0;
    final oh = _syncedOperatingHours ?? widget.shop['operating_hours'];
    final gallery = (oh is Map && oh['property_gallery'] is List)
        ? (oh['property_gallery'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    final String roomImg = StayDisplayHelper.resolvePrimaryImage(
      room: room,
      shopCoverUrl: widget.shop['business_cover_url']?.toString(),
      propertyGallery: gallery,
      shopLogoUrl: widget.shop['business_logo_url']?.toString(),
    );
    final String name = StayDisplayHelper.resolveUnitDisplayTitle(
      room: room,
      businessName: _shopName,
      activeRoomTypesCount: _activeRooms.length,
      wholeUnitLabel: stayProfile.unitModeTagKey(unitMode).tr(),
      bedroomsLabel: bedrooms > 0
          ? 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms'])
          : null,
    );
    final modeIcon = stayProfile.unitModeIcon(unitMode);

    final List<String> metaParts = [
      stayProfile.storeCapacityPillKey.tr(args: ['$maxGuests']),
      if (stayProfile.showBedroomsAndBathrooms && unitMode == 'whole_unit' && bedrooms > 0)
        'store.stay_bedrooms_pill'.tr(args: ['$bedrooms']),
      if (stayProfile.showBedroomsAndBathrooms && bathrooms > 0)
        'store.stay_bathrooms_pill'.tr(args: ['$bathrooms']),
      if (bedType.isNotEmpty) bedType,
    ];

    return GestureDetector(
      onTap: () {
        final policies = (oh is Map && oh['stay_policies'] is Map)
            ? Map<String, dynamic>.from(oh['stay_policies'] as Map)
            : null;
        final petPols = (oh is Map && oh['pet_policies'] is Map)
            ? Map<String, dynamic>.from(oh['pet_policies'] as Map)
            : null;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => StayRoomDetailScreen(
              room: room,
              shopName: _shopName,
              stayProfile: stayProfile,
              businessId: _shopId,
              shop: widget.shop,
              propertyGallery: gallery,
              stayPolicies: policies,
              petPolicies: petPols,
              checkIn: _stayCheckIn,
              nights: _stayNights,
              guests: _stayGuests,
              roomsCount: _stayRoomsCount,
              remainingUnits:
                  _stayCheckIn != null ? _remainingUnitsForStayDates(room) : null,
              activeRoomTypesCount: _activeRooms.length,
              onBookNow: () => _openBookings(initialRoomId: roomId),
            ),
          ),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.07),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Clean 16:10 Hero Image (Airbnb / Booking.com style)
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (roomImg.isNotEmpty)
                    NgamNetworkImage(
                      imageUrl: roomImg,
                      cacheWidth: 600,
                      fit: BoxFit.cover,
                      errorBuilder: (_) => Container(
                        color: isDark ? const Color(0xFF1B1F30) : const Color(0xFFF1F5F9),
                        child: Center(
                          child: HugeIcon(icon: modeIcon, color: textSecondary, size: 32),
                        ),
                      ),
                    )
                  else
                    Container(
                      color: isDark ? const Color(0xFF1B1F30) : const Color(0xFFF1F5F9),
                      child: Center(
                        child: HugeIcon(icon: modeIcon, color: textSecondary, size: 32),
                      ),
                    ),
                  // Single subtle monochrome unit-type badge
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: Text(
                        stayProfile.unitModeTagKey(unitMode).tr(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Clean Minimal Info Body
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (nightRate > 0) ...[
                        Text(
                          'RM${_fmtCourtMoney(nightRate)}',
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'store.stay_per_night'.tr(),
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'store.view_details'.tr(),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 2),
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedArrowRight01,
                            color: textSecondary,
                            size: 15,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionButton({
    required dynamic icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
    required bool isDark,
    required Color textPrimary,
    String? badge,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: _glassBox(
        isDark: isDark,
        radius: 16,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                HugeIcon(icon: icon, color: color, size: 15),
                const SizedBox(width: 4),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (badge != null && badge.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                badge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTableBadge() {
    if (widget.tableNumber == null || widget.tableNumber!.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF00E676).withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF00E676),
          width: 1.2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const HugeIcon(icon: HugeIcons.strokeRoundedDesk01, color: Color(0xFF00E676), size: 14),
          const SizedBox(width: 5),
          Text(
            'store.table_dine_in_badge'.tr(args: [widget.tableNumber!]),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(bool isDark, Color textPrimary) {
    return Row(
      children: [
        Expanded(
          child: GlassContainer(
            useOwnLayer: true,
            quality: GlassQuality.standard,
            shape: LiquidRoundedSuperellipse(borderRadius: 26),
            settings: _glassSettings(isDark),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.white.withValues(alpha: 0.28),
              ),
              child: Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedSearch01,
                    color: isDark ? Colors.white54 : const Color(0xFF3A3A3C).withValues(alpha: 0.5),
                    size: 19,
                    strokeWidth: 2.0,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      textInputAction: TextInputAction.search,
                      onSubmitted: (val) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => BusinessProductsView(
                              shopId: widget.shop['id']?.toString() ?? 'unknown',
                              shopName: _shopName,
                              shop: widget.shop,
                              initialSearchQuery: val,
                              onAddToCart: _addToCart,
                              onBuyNow: _buyNow,
                            ),
                          ),
                        );
                      },
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                      cursorColor: textPrimary,
                      decoration: InputDecoration(
                        hintText: 'Search products...',
                        hintStyle: TextStyle(
                          color: isDark
                              ? Colors.white38
                              : const Color(0xFF3A3A3C).withValues(alpha: 0.45),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                        ),
                        border: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        filled: false,
                        fillColor: Colors.transparent,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        GestureDetector(
          onTap: _openStoreInfo,
          child: _liquidGlassBox(
            isDark: isDark,
            radius: 100,
            child: SizedBox(
              width: 50,
              height: 50,
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedMoreHorizontal,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 22,
                  strokeWidth: 2.0,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryChips(bool isDark) {
    return SizedBox(
      height: 38,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: _categories.length,
        itemBuilder: (context, index) {
          final cat = _categories[index];
          final isSelected = _selectedCategory == cat;
          return GestureDetector(
            onTap: () {
              setState(() {
                _selectedCategory = cat;
                _filterProducts();
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              margin: const EdgeInsets.only(right: 10),
              child: isSelected
                  ? _liquidGlassBox(
                      isDark: isDark,
                      radius: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      child: Text(
                        cat,
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF1C1C1E),
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        cat,
                        style: TextStyle(
                          color: isDark
                              ? Colors.white54
                              : const Color(0xFF3A3A3C).withValues(alpha: 0.55),
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildProductsArea(
    bool isDark,
    Color textPrimary,
    Color textSecondary, {
    required double rightWidth,
  }) {
    if (_isLoading || !_isSettingsLoaded) {
      return Shimmer.fromColors(
        baseColor: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.05),
        highlightColor: isDark
            ? Colors.white.withValues(alpha: 0.1)
            : Colors.black.withValues(alpha: 0.1),
        child: MasonryGridView.count(
          crossAxisCount: rightWidth > 650 ? 3 : 2,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          itemCount: 6,
          itemBuilder: (context, index) {
            final double height = index.isEven ? 200.0 : 250.0;
            return Container(
              height: height,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
            );
          },
        ),
      );
    }

    if (_filteredProducts.isEmpty) {
      if ((_serviceProducts.isNotEmpty || _bookableStaff.isNotEmpty) &&
          _selectedCategory == 'All items') {
        return ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            if (_bookableStaff.isNotEmpty) ...[
              _buildBookableStaffCarousel(isDark, textPrimary, textSecondary),
              const SizedBox(height: 18),
            ],
            if (_serviceProducts.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedSparkles,
                      color: Color(0xFF6366F1),
                      size: 16,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'store.services_section_title'.tr(),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              ..._serviceProducts.map(
                (svc) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildStoreServiceCard(
                    svc,
                    isDark,
                    textPrimary,
                    textSecondary,
                  ),
                ),
              ),
            ],
          ],
        );
      }
      if (_activeCourts.isNotEmpty && _selectedCategory == 'All items') {
        return ListView.separated(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 40),
          itemCount: _activeCourts.length,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (context, index) => _buildStoreCourtCard(
            _activeCourts[index],
            isDark,
            textPrimary,
            textSecondary,
          ),
        );
      }
      if (_activeRooms.isNotEmpty && _selectedCategory == 'All items') {
        if (_activeRooms.length == 1) {
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 96),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: _buildAvailabilityWrapped(
                  _activeRooms.first,
                  isDark,
                  textPrimary,
                  textSecondary,
                ),
              ),
            ),
          );
        }
        return MasonryGridView.count(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 96),
          crossAxisCount: rightWidth >= 660 ? 2 : 1,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          itemCount: _activeRooms.length,
          itemBuilder: (context, index) => _buildAvailabilityWrapped(
            _activeRooms[index],
            isDark,
            textPrimary,
            textSecondary,
          ),
        );
      }
      if (_enableBooking && !_enableWalkIn && _selectedCategory == 'All items') {
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: _buildBookingEmptyStateCard(isDark, textPrimary, textSecondary),
          ),
        );
      }
      if (_enableWalkIn && _selectedCategory == 'All items') {
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: _buildWalkInEmptyStateCard(isDark, textPrimary, textSecondary),
          ),
        );
      }
      if (_enableBooking && _selectedCategory == 'All items') {
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: _buildBookingEmptyStateCard(isDark, textPrimary, textSecondary),
          ),
        );
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedShoppingCart02,
              color: isDark ? Colors.white24 : Colors.black26,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              'store.no_products_available'.tr(),
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black54,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (_selectedCategory != 'All items') ...[
              const SizedBox(height: 10),
              TextButton(
                onPressed: () {
                  setState(() {
                    _selectedCategory = 'All items';
                    _filterProducts();
                  });
                },
                child: Text('store.view_all_items'.tr()),
              ),
            ],
          ],
        ),
      );
    }

    return MasonryGridView.count(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 40),
      crossAxisCount: rightWidth > 750 ? 3 : 2,
      mainAxisSpacing: 14,
      crossAxisSpacing: 14,
      itemCount: _filteredProducts.length,
      itemBuilder: (context, index) {
        return FadeTransition(
          opacity: _fadeAnim,
          child: _buildProductCard(
            _filteredProducts[index],
            isDark,
            textPrimary,
            textSecondary,
            index,
          ),
        );
      },
    );
  }

  Widget _buildStoreSidebarCard(bool isDark, Color textPrimary, Color textSecondary) {
    final address = (widget.shop['address'] ?? widget.shop['address_line'] ?? '').toString();
    final hasLocation = address.isNotEmpty;
    final phone = (widget.shop['phone'] ?? widget.shop['contact'] ?? '').toString();

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white.withValues(alpha: 0.4),
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. Cover Banner with Logo Avatar overlay
            SizedBox(
              height: 160,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _coverUrl.isNotEmpty
                      ? NgamNetworkImage(
                          imageUrl: _coverUrl,
                          cacheWidth: 900,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => _buildCoverFallback(isDark),
                        )
                      : _buildCoverFallback(isDark),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.2),
                          Colors.black.withValues(alpha: 0.8),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 14,
                    left: 16,
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: _logoUrl.isNotEmpty
                            ? NgamNetworkImage(
                                imageUrl: _logoUrl,
                                cacheWidth: 240,
                                fit: BoxFit.cover,
                                errorBuilder: (_) => _logoFallback(isDark),
                              )
                            : _logoFallback(isDark),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 2. Info Body
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'store.welcome_to'.tr(),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _shopName,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                    ),
                  ),
                  Builder(
                    builder: (_) {
                      final catLabel = NgamCategoryCatalog.formatShopLabel(
                        widget.shop,
                      ).trim();
                      final displayCat = catLabel.isNotEmpty
                          ? catLabel
                          : (widget.shop['category'] ?? '').toString().trim();
                      if (displayCat.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          displayCat.toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFF42A5F5),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),

                  // Status Badge + Star Rating Pill
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      GestureDetector(
                        onTap: _openStoreInfo,
                        child: _buildStatusBadge(isDark),
                      ),
                      _buildHeaderRatingPill(),
                    ],
                  ),

                  if (widget.tableNumber != null && widget.tableNumber!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildTableBadge(),
                  ],

                  const SizedBox(height: 16),
                  Divider(color: isDark ? Colors.white12 : Colors.black12, height: 1),
                  const SizedBox(height: 16),

                  // Quick Action Buttons (Walk-In, Booking & Membership)
                  if (!_isSettingsLoaded)
                    _buildQuickActionShimmer(isDark)
                  else if (_enableWalkIn || _enableBooking || _enableMembership)
                    Row(
                      children: [
                        if (_enableWalkIn) ...[
                          Expanded(
                            child: _buildQuickActionButton(
                              icon: HugeIcons.strokeRoundedTicket01,
                              label: 'store.walkin_queue_btn'.tr(),
                              badge: _liveQueueBadgeText,
                              color: const Color(0xFF10B981),
                              onTap: _openWalkInQueue,
                              isDark: isDark,
                              textPrimary: textPrimary,
                            ),
                          ),
                          if ((_enableBooking && _stayProfile == null) || _enableMembership)
                            const SizedBox(width: 8),
                        ],
                        if (_enableBooking && _stayProfile == null) ...[
                          Expanded(
                            child: _buildQuickActionButton(
                              icon: _isSportsCourtStore
                                  ? _sportIconForType()
                                  : (_stayProfile?.primaryIcon ??
                                      HugeIcons.strokeRoundedCalendar03),
                              label: 'store.book_slot_btn'.tr(),
                              color: _isSportsCourtStore
                                  ? const Color(0xFF10B981)
                                  : (_stayProfile?.accentColor ?? Colors.blue),
                              onTap: _openBookings,
                              isDark: isDark,
                              textPrimary: textPrimary,
                            ),
                          ),
                          if (_enableMembership) const SizedBox(width: 8),
                        ],
                        if (_enableMembership)
                          Expanded(
                            child: _buildQuickActionButton(
                              icon: _isStoreMember
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedCrown02,
                              label: _isStoreMember
                                  ? 'store.member_active'.tr()
                                  : (_isJoiningMember
                                      ? 'store.member_joining'.tr()
                                      : 'store.join_member'.tr()),
                              color: _isStoreMember
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFFF59E0B),
                              onTap: _handleJoinStoreMembership,
                              isDark: isDark,
                              textPrimary: textPrimary,
                            ),
                          ),
                      ],
                    ),

                  // Quick metadata summary (Hours, Location, Phone)
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedClock01,
                              color: isDark ? Colors.white60 : Colors.black54,
                              size: 15,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'store.hours_label'.tr(args: [
                                  _formatTime(_openHour, _openMinute),
                                  _formatTime(_closeHour, _closeMinute),
                                ]),
                                style: TextStyle(
                                  color: textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (hasLocation) ...[
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedLocation01,
                                color: isDark ? Colors.white60 : Colors.black54,
                                size: 15,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  address,
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (phone.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedCall02,
                                color: isDark ? Colors.white60 : Colors.black54,
                                size: 15,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  phone,
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileHeroHeader(bool isDark, Color textPrimary, Color textSecondary) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            Positioned.fill(
              child: _coverUrl.isNotEmpty
                  ? NgamNetworkImage(
                      imageUrl: _coverUrl,
                      cacheWidth: 900,
                      fit: BoxFit.cover,
                      errorBuilder: (_) => _buildCoverFallback(isDark),
                    )
                  : _buildCoverFallback(isDark),
            ),
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.25),
                      Colors.black.withValues(alpha: 0.78),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.35),
                    width: 1.0,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: _logoUrl.isNotEmpty
                          ? NgamNetworkImage(
                              imageUrl: _logoUrl,
                              cacheWidth: 240,
                              fit: BoxFit.cover,
                              errorBuilder: (_) => _logoFallback(isDark),
                            )
                          : _logoFallback(isDark),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'store.welcome_to'.tr(),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            shadows: const [Shadow(color: Colors.black54, blurRadius: 4)],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _shopName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                            shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (widget.tableNumber != null && widget.tableNumber!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          _buildTableBadge(),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            GestureDetector(
                              onTap: _openStoreInfo,
                              child: _buildStatusBadge(isDark),
                            ),
                            _buildHeaderRatingPill(onDarkHero: true),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideLayout(
    BuildContext context,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
    BoxConstraints constraints,
  ) {
    final double sidebarWidth = constraints.maxWidth < 950 ? 330.0 : 380.0;
    final double rightWidth = constraints.maxWidth - sidebarWidth - 60.0;
    final bool isBookingOnlyStore = _isSettingsLoaded &&
        !_isLoading &&
        _allProducts.isEmpty &&
        (_activeRooms.isNotEmpty || _activeCourts.isNotEmpty);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 75, 20, 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── LEFT SIDEBAR: Store Profile, Business Details & Customer Reviews ──
          SizedBox(
            width: sidebarWidth,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.only(
                bottom: _activeRooms.isNotEmpty ? 96 : 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStoreSidebarCard(isDark, textPrimary, textSecondary),
                  const SizedBox(height: 16),
                  PropertyReviewsSection(
                    businessId: _shopId,
                    businessName: _shopName,
                    shop: widget.shop,
                    accentColor:
                        _stayProfile?.accentColor ?? const Color(0xFF007AFF),
                    useGlassStyle: true,
                    onReviewSubmitted: _loadReviewSummary,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 24),

          // ── RIGHT CONTENT: Search/Categories (if retail/F&B) & Units/Products ──
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isBookingOnlyStore) ...[
                  _buildSearchBar(isDark, textPrimary),
                  const SizedBox(height: 16),
                  _buildCategoryChips(isDark),
                  const SizedBox(height: 16),
                ],
                Expanded(
                  child: _buildProductsArea(
                    isDark,
                    textPrimary,
                    textSecondary,
                    rightWidth: rightWidth,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(
    BuildContext context,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        // 1. Header with cover, logo, name, status, 3 action buttons, search, category chips
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 75, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMobileHeroHeader(isDark, textPrimary, textSecondary),
                const SizedBox(height: 16),
                // Quick action buttons (Walk-In, Booking & Membership)
                if (!_isSettingsLoaded) ...[
                  _buildQuickActionShimmer(isDark),
                  const SizedBox(height: 16),
                ] else if (_enableWalkIn || _enableBooking || _enableMembership) ...[
                  Row(
                    children: [
                      if (_enableWalkIn) ...[
                        Expanded(
                          child: _buildQuickActionButton(
                            icon: HugeIcons.strokeRoundedTicket01,
                            label: 'store.walkin_queue_btn'.tr(),
                            badge: _liveQueueBadgeText,
                            color: const Color(0xFF10B981),
                            onTap: _openWalkInQueue,
                            isDark: isDark,
                            textPrimary: textPrimary,
                          ),
                        ),
                        if ((_enableBooking && _stayProfile == null) || _enableMembership)
                          const SizedBox(width: 8),
                      ],
                      if (_enableBooking && _stayProfile == null) ...[
                        Expanded(
                          child: _buildQuickActionButton(
                            icon: _isSportsCourtStore
                                ? _sportIconForType()
                                : (_stayProfile?.primaryIcon ??
                                    HugeIcons.strokeRoundedCalendar03),
                            label: 'store.book_slot_btn'.tr(),
                            color: _isSportsCourtStore
                                ? const Color(0xFF10B981)
                                : (_stayProfile?.accentColor ?? Colors.blue),
                            onTap: _openBookings,
                            isDark: isDark,
                            textPrimary: textPrimary,
                          ),
                        ),
                        if (_enableMembership) const SizedBox(width: 8),
                      ],
                      if (_enableMembership)
                        Expanded(
                          child: _buildQuickActionButton(
                            icon: _isStoreMember
                                ? HugeIcons.strokeRoundedCheckmarkCircle02
                                : HugeIcons.strokeRoundedCrown02,
                            label: _isStoreMember
                                ? 'store.member_active'.tr()
                                : (_isJoiningMember
                                    ? 'store.member_joining'.tr()
                                    : 'store.join_member'.tr()),
                            color: _isStoreMember
                                ? const Color(0xFF10B981)
                                : const Color(0xFFF59E0B),
                            onTap: _handleJoinStoreMembership,
                            isDark: isDark,
                            textPrimary: textPrimary,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ] else
                  const SizedBox(height: 4),
                if (_isSettingsLoaded && (_retailProducts.isNotEmpty || _enableOrder)) ...[
                  // Search Bar
                  _buildSearchBar(isDark, textPrimary),
                  const SizedBox(height: 20),
                  // Category Chips
                  _buildCategoryChips(isDark),
                  const SizedBox(height: 20),
                ],
              ],
            ),
          ),
        ),

        // 1a. Bookable Staff Carousel (Barbershop / Salon / Spa / Grooming)
        if (_isSettingsLoaded && !_isLoading && _bookableStaff.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: _buildBookableStaffCarousel(isDark, textPrimary, textSecondary),
            ),
          ),

        // 1a-ii. Bookable Services Menu (Direct booking cards)
        if (_isSettingsLoaded && !_isLoading && _serviceProducts.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              (_filteredProducts.isEmpty && _activeCourts.isEmpty && _activeRooms.isEmpty) ? 100 : 20,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedSparkles,
                            color: Color(0xFF6366F1),
                            size: 16,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            'store.services_section_title'.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final svc = _serviceProducts[index - 1];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildStoreServiceCard(svc, isDark, textPrimary, textSecondary),
                  );
                },
                childCount: _serviceProducts.length + 1,
              ),
            ),
          ),

        // 1b. Scrollable Sports Court Cards (directly from database)
        if (_isSettingsLoaded && !_isLoading && _activeCourts.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              (_filteredProducts.isEmpty && _activeRooms.isEmpty) ? 100 : 20,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: _sportIconForType(),
                            color: const Color(0xFF10B981),
                            size: 16,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            'store.courts_section_title'.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final court = _activeCourts[index - 1];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildStoreCourtCard(court, isDark, textPrimary, textSecondary),
                  );
                },
                childCount: _activeCourts.length + 1,
              ),
            ),
          ),

        // 1c. Scrollable Stay Rooms / Cabins / Homestay Unit Cards (directly from database)
        if (_isSettingsLoaded && !_isLoading && _activeRooms.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, _filteredProducts.isEmpty ? 100 : 20),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  if (index == 0) {
                    final stayProfile = _stayProfile ?? StayProfileConfig.homestay;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: stayProfile.primaryIcon,
                            color: stayProfile.accentColor,
                            size: 16,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            stayProfile.storeSectionTitleKey.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final room = _activeRooms[index - 1];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildAvailabilityWrapped(room, isDark, textPrimary, textSecondary),
                  );
                },
                childCount: _activeRooms.length + 1,
              ),
            ),
          ),

        // 2. Product Grid or Empty State
        if (_isLoading || !_isSettingsLoaded)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
            sliver: SliverStableMasonry(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childCount: 6,
              itemBuilder: (context, index) {
                final double height = index.isEven ? 200.0 : 250.0;
                return Shimmer.fromColors(
                  baseColor: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.05),
                  highlightColor: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.black.withValues(alpha: 0.1),
                  child: Container(
                    height: height,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                );
              },
            ),
          )
        else if (_filteredProducts.isEmpty &&
            _activeCourts.isEmpty &&
            _activeRooms.isEmpty &&
            _serviceProducts.isEmpty &&
            _bookableStaff.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
                child: (_enableBooking && !_enableWalkIn && _selectedCategory == 'All items')
                    ? _buildBookingEmptyStateCard(isDark, textPrimary, textSecondary)
                    : (_enableWalkIn && _selectedCategory == 'All items')
                        ? _buildWalkInEmptyStateCard(isDark, textPrimary, textSecondary)
                        : (_enableBooking && _selectedCategory == 'All items')
                            ? _buildBookingEmptyStateCard(isDark, textPrimary, textSecondary)
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(
                                    icon: HugeIcons.strokeRoundedShoppingCart02,
                                    color: isDark ? Colors.white24 : Colors.black26,
                                    size: 48,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'store.no_products_available'.tr(),
                                    style: TextStyle(
                                      color: isDark ? Colors.white54 : Colors.black54,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
              ),
            ),
          )
        else if (_filteredProducts.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
            sliver: SliverStableMasonry(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childCount: _filteredProducts.length,
              itemBuilder: (context, index) {
                return FadeTransition(
                  opacity: _fadeAnim,
                  child: _buildProductCard(
                    _filteredProducts[index],
                    isDark,
                    textPrimary,
                    textSecondary,
                    index,
                  ),
                );
              },
            ),
          ),

        // 3. Verified Guest Reviews Section (Booking.com / Airbnb style at bottom of Stay / Store view)
        if (_isSettingsLoaded && !_isLoading && _shopId.trim().isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
            sliver: SliverToBoxAdapter(
              child: PropertyReviewsSection(
                businessId: _shopId,
                businessName: _shopName,
                shop: widget.shop,
                accentColor: _stayProfile?.accentColor ?? const Color(0xFF4F46E5),
                onReviewSubmitted: _loadReviewSummary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildNavbarGlassShell({
    required bool isDark,
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
      settings: LiquidGlassSettings(
        thickness: 0.1,
        blur: 2.0,
        refractiveIndex: 1.0,
        glassColor: Colors.transparent,
        lightAngle: 45.0,
        lightIntensity: isDark ? 0.1 : 0.2,
        ambientStrength: 1.0,
        saturation: 1.0,
        chromaticAberration: 0.0,
      ),
      child: Container(
        height: 42.0,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(50),
          border: Border.all(
            color: Colors.white.withValues(
              alpha: isDark ? 0.15 : 0.4,
            ),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: isDark ? 0.2 : 0.05,
              ),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  Widget _buildNavbarGlassIconTap({
    required bool isDark,
    required Widget iconWidget,
    required VoidCallback onTap,
    double width = 36.0,
    Widget? badge,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(50),
        splashColor: isDark ? Colors.white12 : Colors.black12,
        highlightColor: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
        child: SizedBox(
          width: width,
          height: 42.0,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                iconWidget,
                if (badge != null)
                  Positioned(
                    top: -6,
                    right: -6,
                    child: badge,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingTopBar(bool isDark) {
    final Color iconColor = isDark ? Colors.white : const Color(0xFF0F172A);
    return ValueListenableBuilder<List<CartItem>>(
      valueListenable: StoreCartService.notifierForShop(_shopId),
      builder: (context, cartItems, _) {
        final int cartCount =
            cartItems.fold(0, (sum, item) => sum + item.quantity);
        return ValueListenableBuilder<List<Map<String, dynamic>>>(
          valueListenable: SavedService.savedShopsNotifier,
          builder: (context, _, __) {
            final bool isSaved = SavedService.isShopSaved(_shopId);
            return Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Compact Circular Back Button (1:1 Product Details)
                      _buildNavbarGlassShell(
                        isDark: isDark,
                        child: _buildNavbarGlassIconTap(
                          isDark: isDark,
                          width: 42.0,
                          iconWidget: HugeIcon(
                            icon: HugeIcons.strokeRoundedArrowLeft01,
                            color: iconColor,
                            size: 20,
                          ),
                          onTap: () => GlassNavButton.safeNavBack(
                            context,
                            fallbackRoute: '/customer-home',
                          ),
                        ),
                      ),
                      // Compact Bookmark + Chat + Cart Pill (1:1 Product Details)
                      _buildNavbarGlassShell(
                        isDark: isDark,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildNavbarGlassIconTap(
                              isDark: isDark,
                              width: 36.0,
                              iconWidget: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 300),
                                transitionBuilder: (child, anim) =>
                                    ScaleTransition(scale: anim, child: child),
                                child: isSaved
                                    ? const HugeIcon(
                                        icon: HugeIcons.strokeRoundedBookmarkCheck01,
                                        key: ValueKey(true),
                                        color: Color(0xFFFBBF24),
                                        size: 20,
                                      )
                                    : HugeIcon(
                                        icon: HugeIcons.strokeRoundedBookmark02,
                                        key: const ValueKey(false),
                                        color: iconColor,
                                        size: 20,
                                      ),
                              ),
                              onTap: () async {
                                final shopData = {
                                  'id': _shopId,
                                  'shopId': _shopId,
                                  'name': _shopName,
                                  'category': _shopCategory,
                                  'image': _logoUrl.isNotEmpty ? _logoUrl : _coverUrl,
                                  'rating': widget.shop['rating'] ?? 5.0,
                                  'location':
                                      widget.shop['address'] ?? widget.shop['location'] ?? '',
                                  ...widget.shop,
                                };
                                final nowSaved =
                                    await SavedService.toggleSaveShop(shopData);
                                if (context.mounted) {
                                  showGlassToast(
                                    context,
                                    nowSaved
                                        ? 'store.saved_to_collection'.tr()
                                        : 'store.removed_from_saved'.tr(),
                                    icon: HugeIcons.strokeRoundedBookmark02,
                                  );
                                }
                              },
                            ),
                            _buildNavbarGlassIconTap(
                              isDark: isDark,
                              width: 36.0,
                              iconWidget: HugeIcon(
                                icon: HugeIcons.strokeRoundedChatting01,
                                color: iconColor,
                                size: 20,
                              ),
                              onTap: _openShopChat,
                            ),
                            if (_shouldShowCartIcon)
                              _buildNavbarGlassIconTap(
                                isDark: isDark,
                                width: 36.0,
                                iconWidget: HugeIcon(
                                  icon: HugeIcons.strokeRoundedShoppingCart02,
                                  color: iconColor,
                                  size: 20,
                                ),
                              badge: cartCount > 0
                                  ? Container(
                                      padding: const EdgeInsets.all(3),
                                      decoration: const BoxDecoration(
                                        color: Colors.blue,
                                        shape: BoxShape.circle,
                                      ),
                                      constraints: const BoxConstraints(
                                        minWidth: 16,
                                        minHeight: 16,
                                      ),
                                      child: Text(
                                        '$cartCount',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    )
                                  : null,
                              onTap: () {
                                final user = Supabase.instance.client.auth.currentUser;
                                if (user == null) {
                                  showGlassToast(
                                    context,
                                    'store.login_required_cart'.tr(),
                                    isError: true,
                                  );
                                  Navigator.pushNamed(context, '/login');
                                  return;
                                }
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => StoreCartView(
                                      shop: {
                                        ...widget.shop,
                                        'name': _shopName,
                                        'business_name': _shopName,
                                        if (_syncedIndustry != null)
                                          'business_industry': _syncedIndustry,
                                        if (_syncedOperatingHours != null)
                                          'operating_hours': _syncedOperatingHours,
                                      },
                                      cartItems: cartItems,
                                      tableNumber: widget.tableNumber,
                                      promoCode: widget.promoCode,
                                      isStoreOpen: _status == _StoreStatus.open ||
                                          _status == _StoreStatus.closingSoon,
                                      storeStatusText: _statusText,
                                      isHoliday: _status == _StoreStatus.holiday,
                                      onUpdateQuantity: (product, delta) =>
                                          StoreCartService.updateQuantity(
                                              _shopId, product, delta),
                                      onClearCart: () =>
                                          StoreCartService.clearShop(_shopId),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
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

  // ── Build ────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final Color textSecondary = isDark
        ? Colors.white60
        : const Color(0xFF3A3A3C).withValues(alpha: 0.7);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        bottomNavigationBar: (_isSettingsLoaded && !_isLoading && _activeRooms.isNotEmpty)
            ? _buildStayStickyBottomBar(isDark, textPrimary, textSecondary)
            : null,
        body: SizedBox.expand(
          child: SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 768;

                return Stack(
                  children: [
                    if (isWide)
                      _buildWideLayout(context, isDark, textPrimary, textSecondary, constraints)
                    else
                      _buildMobileLayout(context, isDark, textPrimary, textSecondary),

                    // Floating top bar
                    _buildFloatingTopBar(isDark),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // ── Sub-widgets ──────────────────────────────────────────────

  Widget _logoFallback(bool isDark) {
    final name = _shopName.trim();
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'N';

    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF2A2B3D),
            Color(0xFF1E1E1E),
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 26,
        ),
      ),
    );
  }

  Widget _buildCoverFallback(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E1E1E), const Color(0xFF0F1216)]
              : [const Color(0xFF2563EB), const Color(0xFF1E40AF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedStore01,
          color: Colors.white.withValues(alpha: 0.15),
          size: 64,
        ),
      ),
    );
  }

  Widget _buildStatusBadge(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _statusColor.withValues(alpha: 0.7),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: _statusIcon,
            color: _statusColor,
            size: 11,
            strokeWidth: 2.5,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _statusText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
          const SizedBox(width: 2),
          const HugeIcon(
            icon: HugeIcons.strokeRoundedArrowRight01,
            color: Colors.white70,
            size: 14,
          ),
        ],
      ),
    );
  }

  Widget _buildProductCard(
    ProductModel product,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
    int index,
  ) {
    return GestureDetector(
      onTap: () => _showProductDetail(product, isDark),
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        shape: LiquidRoundedSuperellipse(borderRadius: 24),
        settings: _glassSettings(isDark),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.white.withValues(alpha: 0.28),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.7),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.06),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      // Guardrail Nisbah Masonry (Pinterest-Safe):
                      // Min height: 4:3 nisbah landskap (width * 0.75) — elak kad jadi leper
                      // Max height: 2:3 nisbah tall portrait (width * 1.5) — elak kad merosakkan grid
                      final minH = width * 0.75;
                      final maxH = width * 1.5;

                      return ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: minH,
                          maxHeight: maxH,
                        ),
                        child: SizedBox(
                          width: double.infinity,
                          child: product.imageUrl.isNotEmpty
                              ? NgamNetworkImage(
                                  imageUrl: product.imageUrl,
                                  cacheWidth: 600,
                                  fit: BoxFit.cover,
                                  preserveTransparentCutout: true,
                                  placeholderBuilder: (_) =>
                                      _imageLoadingPlaceholder(isDark, minH),
                                  errorBuilder: (_) =>
                                      _imageFallback(isDark, minH),
                                )
                              : _imageFallback(isDark, minH),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  product.name,
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                if (product.category.isNotEmpty)
                  Text(
                    product.category,
                    style: TextStyle(
                      color: Colors.blue.withValues(alpha: 0.8),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          product.formattedMinPrice,
                          maxLines: 1,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _imageFallback(bool isDark, [double? height]) {
    return Container(
      height: height ?? 140,
      width: double.infinity,
      color: isDark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.blue.withValues(alpha: 0.06),
      child: Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedImage01,
          color: isDark ? Colors.white24 : Colors.black26,
          size: 32,
        ),
      ),
    );
  }

  Widget _imageLoadingPlaceholder(bool isDark, [double? height]) {
    return Container(
      height: height ?? 140,
      width: double.infinity,
      color: isDark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.black.withValues(alpha: 0.04),
      child: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(
              isDark ? Colors.white24 : Colors.black26,
            ),
          ),
        ),
      ),
    );
  }

  void _showProductDetail(ProductModel product, bool isDark) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductDetailScreen(
          product: product,
          shop: {
            ...widget.shop,
            if (_syncedName != null) 'name': _syncedName,
            if (_syncedCoverUrl != null) 'cover': _syncedCoverUrl,
            if (_syncedLogoUrl != null) 'logo_url': _syncedLogoUrl,
            if (_syncedIsOpen != null) 'is_open': _syncedIsOpen,
            if (_syncedIndustry != null) 'business_industry': _syncedIndustry,
          },
          tableNumber: widget.tableNumber,
          promoCode: widget.promoCode,
          onAddToCart: _addToCart,
          onBuyNow: _buyNow,
        ),
      ),
    );
  }
}

