import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import '../explore/business_store_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../utils/stay_profile_config.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/stay_date_range_picker_sheet.dart';
import '../explore/bookings_view.dart';
import '../explore/stay_room_detail_screen.dart';

/// Dedicated Availability-First Universal Search Hub for Stays
/// (Homestay, Hotel, Resort, Chalet, Roomstay, Glamping, Pet Hotel).
/// Flow: Where -> Check-in / Check-out -> Guests -> Real Availability Results -> Pre-filled Booking.
class StayDiscoveryHubScreen extends StatefulWidget {
  final String initialCategoryFilter;

  const StayDiscoveryHubScreen({
    super.key,
    this.initialCategoryFilter = 'all',
  });

  @override
  State<StayDiscoveryHubScreen> createState() => _StayDiscoveryHubScreenState();
}

class _StayDiscoveryHubScreenState extends State<StayDiscoveryHubScreen> {
  final TextEditingController _locationCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  late DateTime _checkIn;
  late int _nights;
  int _guests = 2;
  int _roomsCount = 1;
  String _selectedType = 'all'; // all, homestay, hotel, resort, pet_hotel
  bool _showCalendar = false;
  bool _isLoading = true;
  bool _isSearchCollapsed = false;

  List<_StayUnitCandidate> _allUnits = [];
  List<Map<String, dynamic>> _activeBookings = [];

  DateTime get _checkOut => _checkIn.add(Duration(days: _nights));

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _checkIn = DateTime(now.year, now.month, now.day);
    _nights = 1;
    if (widget.initialCategoryFilter == 'pet_hotel') {
      _selectedType = 'pet_hotel';
    }
    _scrollCtrl.addListener(_onScroll);
    _loadStayInventory();
  }

  void _onScroll() {
    final shouldCollapse = _scrollCtrl.hasClients && _scrollCtrl.offset > 72;
    if (shouldCollapse != _isSearchCollapsed && mounted) {
      setState(() => _isSearchCollapsed = shouldCollapse);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _locationCtrl.dispose();
    super.dispose();
  }

  bool _isStayBusiness(Map<String, dynamic> biz) {
    final cGroup = (biz['category_group'] ?? '').toString().toLowerCase();
    final bType = (biz['business_type'] ?? '').toString().toLowerCase();
    final bMode = (biz['booking_mode'] ?? '').toString().toLowerCase();
    final ind = (biz['business_industry'] ?? '').toString().toLowerCase();
    return cGroup == 'stay' ||
        bMode == 'overnight' ||
        bType == 'homestay' ||
        bType == 'hotel' ||
        bType == 'resort' ||
        bType == 'chalet' ||
        bType == 'roomstay' ||
        bType == 'glamping' ||
        bType == 'pet_hotel' ||
        ind.contains('homestay') ||
        ind.contains('hotel') ||
        ind.contains('resort') ||
        ind.contains('chalet') ||
        ind.contains('penginapan');
  }

  Future<void> _loadStayInventory() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final client = Supabase.instance.client;
      final bizRows = await client
          .from('businesses')
          .select('*')
          .eq('status', 'active');

      final stayBusinesses = (bizRows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where(_isStayBusiness)
          .toList();

      if (stayBusinesses.isEmpty) {
        if (mounted) {
          setState(() {
            _allUnits = [];
            _activeBookings = [];
            _isLoading = false;
          });
        }
        return;
      }

      final bizIds = stayBusinesses.map((b) => b['id'].toString()).toList();
      final Map<String, Map<String, dynamic>> settingsByBiz = {};
      try {
        final settingsRows = await client
            .from('business_settings')
            .select('business_id, operating_hours')
            .inFilter('business_id', bizIds);
        for (final row in (settingsRows as List).whereType<Map>()) {
          final bid = row['business_id']?.toString() ?? '';
          if (bid.isNotEmpty) {
            settingsByBiz[bid] = Map<String, dynamic>.from(row);
          }
        }
      } catch (e) {
        debugPrint('[StayHub] business_settings fallback: $e');
      }

      // Fetch upcoming/active bookings for overlap checking
      final todayIso = DateFormat('yyyy-MM-dd').format(DateTime.now());
      List<Map<String, dynamic>> bookings = [];
      try {
        final bRows = await client
            .from('bookings')
            .select('business_id, staff_id, service_name, booking_date, end_date, duration_nights, status')
            .inFilter('business_id', bizIds)
            .gte('booking_date', todayIso);
        bookings = (bRows as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((b) {
              final st = (b['status'] ?? '').toString().toLowerCase();
              return st != 'cancelled' && st != 'rejected' && st != 'no_show';
            })
            .toList();
      } catch (e) {
        debugPrint('[StayHub] Bookings fetch fallback: $e');
      }

      final List<_StayUnitCandidate> units = [];
      for (final biz in stayBusinesses) {
        final bid = biz['id'].toString();
        final profile = StayProfileConfig.resolve(
              businessType: (biz['business_type'] ?? '').toString(),
              categoryGroup: (biz['category_group'] ?? '').toString(),
              bookingMode: (biz['booking_mode'] ?? '').toString(),
              industry: (biz['business_industry'] ?? '').toString(),
            ) ??
            StayProfileConfig.homestay;

        final oh = settingsByBiz[bid]?['operating_hours'] ?? biz['operating_hours'];
        final rawRooms = (oh is Map && oh['rooms'] is List) ? (oh['rooms'] as List) : const [];

        if (rawRooms.isNotEmpty) {
          for (final r in rawRooms.whereType<Map>()) {
            final room = Map<String, dynamic>.from(r);
            if (room['is_active'] == false) continue;
            units.add(_StayUnitCandidate(
              business: biz,
              room: room,
              profile: profile,
            ));
          }
        }
      }

      if (mounted) {
        setState(() {
          _allUnits = units;
          _activeBookings = bookings;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[StayHub] Error loading stays: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _isUnitAvailable(_StayUnitCandidate item) {
    final bid = item.business['id'].toString();
    final roomId = (item.room['id'] ?? '').toString();
    final roomName = (item.room['name'] ?? '').toString().toLowerCase();
    final int totalUnits = ((item.room['units_count'] as num?)?.toInt() ?? 1).clamp(1, 99);

    int maxBookedOnAnyNight = 0;
    for (int d = 0; d < _nights; d++) {
      final night = _checkIn.add(Duration(days: d));
      int booked = 0;
      for (final b in _activeBookings) {
        if (b['business_id']?.toString() != bid) continue;
        final bStaff = (b['staff_id'] ?? '').toString();
        final bSvc = (b['service_name'] ?? '').toString().toLowerCase();
        final matchesRoom = (roomId.isNotEmpty && bStaff == roomId) ||
            (roomName.isNotEmpty && bSvc.contains(roomName));
        if (!matchesRoom) continue;

        final startDt = DateTime.tryParse((b['booking_date'] ?? '').toString());
        if (startDt == null) continue;
        final pureStart = DateTime(startDt.year, startDt.month, startDt.day);
        final durNights = ((b['duration_nights'] as num?)?.toInt() ?? 1).clamp(1, 30);
        final endDt = DateTime.tryParse((b['end_date'] ?? '').toString()) ??
            pureStart.add(Duration(days: durNights));
        final pureEnd = DateTime(endDt.year, endDt.month, endDt.day);

        if (!night.isBefore(pureStart) && night.isBefore(pureEnd)) {
          booked++;
        }
      }
      if (booked > maxBookedOnAnyNight) maxBookedOnAnyNight = booked;
    }

    return maxBookedOnAnyNight < totalUnits;
  }

  double _totalPriceForStay(Map<String, dynamic> room) {
    final double wkday = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final double wkend = (room['weekend_rate'] as num?)?.toDouble() ?? 0.0;
    if (wkday <= 0) return 0.0;
    double sum = 0.0;
    for (int i = 0; i < _nights; i++) {
      final d = _checkIn.add(Duration(days: i));
      final isWknd = d.weekday == DateTime.friday || d.weekday == DateTime.saturday;
      sum += (isWknd && wkend > 0) ? wkend : wkday;
    }
    return sum;
  }

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  List<(_StayUnitCandidate, bool)> get _filteredResults {
    final q = _locationCtrl.text.trim().toLowerCase();
    final List<(_StayUnitCandidate, bool)> out = [];

    for (final item in _allUnits) {
      // 1. Stay type filter
      if (_selectedType == 'homestay' &&
          item.profile.kind != StayKind.homestay &&
          item.profile.kind != StayKind.roomstay) {
        continue;
      }
      if (_selectedType == 'hotel' && item.profile.kind != StayKind.hotel) {
        continue;
      }
      if (_selectedType == 'resort' &&
          item.profile.kind != StayKind.resort &&
          item.profile.kind != StayKind.chalet &&
          item.profile.kind != StayKind.glamping) {
        continue;
      }
      if (_selectedType == 'pet_hotel' && !item.profile.isPetHotel) {
        continue;
      }

      // 2. Guest capacity filter
      final maxGuests = (item.room['max_guests'] as num?)?.toInt() ?? 2;
      if (maxGuests < _guests) continue;

      // 3. Location / Name query filter
      if (q.isNotEmpty) {
        final hay = [
          item.business['business_name'],
          item.business['business_city'],
          item.business['state'],
          item.business['address_line'],
          item.room['name'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (!hay.contains(q)) continue;
      }

      out.add((item, _isUnitAvailable(item)));
    }

    // Group by business/premise ID (1 card per premise, showing best available unit & lowest price)
    final Map<String, (_StayUnitCandidate, bool)> byBiz = {};
    for (final entry in out) {
      final bid = entry.$1.business['id'].toString();
      final existing = byBiz[bid];
      if (existing == null) {
        byBiz[bid] = entry;
      } else {
        // Prefer available unit, then lower price
        final betterAvail = entry.$2 && !existing.$2;
        final sameAvailCheaper = entry.$2 == existing.$2 &&
            _totalPriceForStay(entry.$1.room) < _totalPriceForStay(existing.$1.room);
        if (betterAvail || sameAvailCheaper) {
          byBiz[bid] = entry;
        }
      }
    }

    final grouped = byBiz.values.toList();
    // Available premises first, then lowest price
    grouped.sort((a, b) {
      if (a.$2 != b.$2) return a.$2 ? -1 : 1;
      return _totalPriceForStay(a.$1.room).compareTo(_totalPriceForStay(b.$1.room));
    });
    return grouped;
  }

  void _openGuestsRoomsSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const blue = Color(0xFF1652F0);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF131624) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'stay_hub.guests_label'.tr(),
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _guests > 1
                          ? () {
                              setState(() => _guests--);
                              setModal(() {});
                            }
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                      color: blue,
                    ),
                    Text('$_guests',
                        style: TextStyle(
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.w800)),
                    IconButton(
                      onPressed: _guests < 20
                          ? () {
                              setState(() => _guests++);
                              setModal(() {});
                            }
                          : null,
                      icon: const Icon(Icons.add_circle_outline),
                      color: blue,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'stay_hub.rooms_label'.tr(),
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _roomsCount > 1
                          ? () {
                              setState(() => _roomsCount--);
                              setModal(() {});
                            }
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                      color: blue,
                    ),
                    Text('$_roomsCount',
                        style: TextStyle(
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.w800)),
                    IconButton(
                      onPressed: _roomsCount < 10
                          ? () {
                              setState(() => _roomsCount++);
                              setModal(() {});
                            }
                          : null,
                      icon: const Icon(Icons.add_circle_outline),
                      color: blue,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: blue,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                    child: Text('common.done'.tr(),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openUnit(_StayUnitCandidate item) {
    final biz = item.business;
    final shopId = biz['id'].toString();
    final shopName = (biz['business_name'] ?? 'Ngam Stay').toString();
    final shopCat =
        (biz['business_type'] ?? biz['business_industry'] ?? 'homestay').toString();
    final shopImg = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((item.room['image_url']?.toString().trim().isNotEmpty == true)
            ? item.room['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString());

    // Buka halaman property dahulu (tarikh carian dibawa bersama);
    // tempahan bermula dari butang "Lihat pilihan" di halaman property.
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BusinessStoreView(
          shop: biz,
          stayCheckIn: _checkIn,
          stayNights: _nights,
          stayGuests: _guests,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF090B14) : Colors.white;
    final surface = isDark ? const Color(0xFF131624) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    const accent = Color(0xFF1652F0);
    const accentDark = Color(0xFF1240C4);
    const accentSoft = Color(0xFF93C5FD);

    final results = _filteredResults;
    final availCount = results.where((e) => e.$2).length;

    final typeChips = [
      ('all', 'stay_hub.filter_all'.tr()),
      ('homestay', 'stay_hub.filter_homestay'.tr()),
      ('hotel', 'stay_hub.filter_hotel'.tr()),
      ('resort', 'stay_hub.filter_resort'.tr()),
      ('pet_hotel', 'stay_hub.filter_pet_hotel'.tr()),
    ];

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: _loadStayInventory,
              color: accent,
              child: CustomScrollView(
                controller: _scrollCtrl,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  // Top spacing below floating sticky header
                  const SliverToBoxAdapter(child: SizedBox(height: 64)),

              // 3D Clay Hero Illustration + Staycation Pill Badge
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                  child: Center(
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: Image.asset(
                            'assets/icons/clay/stay_clay_hero.jpg',
                            height: 205,
                            fit: BoxFit.contain,
                          ),
                        ),
                        Positioned(
                          bottom: -10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF1E2235) : Colors.white,
                              borderRadius: BorderRadius.circular(100),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Text(
                              'stay_hub.hero_badge'.tr(),
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF334155),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Royal Blue Search Card (matching reference design)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1A56F0), Color(0xFF1240D6)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF1652F0).withValues(alpha: 0.28),
                          blurRadius: 22,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'stay_hub.search_heading'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 1. Location Pill + Near me
                        Container(
                          height: 48,
                          padding: const EdgeInsets.only(left: 14, right: 12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.location_on_outlined,
                                color: Color(0xFF334155),
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _locationCtrl,
                                  onChanged: (_) => setState(() {}),
                                  style: const TextStyle(
                                    color: Color(0xFF0F172A),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'stay_hub.where_hint'.tr(),
                                    hintStyle: const TextStyle(
                                      color: Color(0xFF64748B),
                                      fontSize: 13,
                                    ),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  _locationCtrl.clear();
                                  setState(() {});
                                },
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.near_me_outlined,
                                      color: Color(0xFF1652F0),
                                      size: 16,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'stay_hub.near_me'.tr(),
                                      style: const TextStyle(
                                        color: Color(0xFF1652F0),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // 2. Dates Pill + Guests/Rooms Pill
                        Row(
                          children: [
                            Expanded(
                              flex: 6,
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _showCalendar = !_showCalendar);
                                },
                                child: Container(
                                  height: 46,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.calendar_today_outlined,
                                        color: Color(0xFF334155),
                                        size: 16,
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          '${DateFormat('d MMM').format(_checkIn)} - ${DateFormat('d MMM yyyy').format(_checkOut)} ($_nights${'stay_hub.night_short'.tr()})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFF0F172A),
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 5,
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  _openGuestsRoomsSheet();
                                },
                                child: Container(
                                  height: 46,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.people_outline_rounded,
                                        color: Color(0xFF334155),
                                        size: 17,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'stay_hub.guests_rooms_summary'
                                              .tr(args: ['$_guests', '$_roomsCount']),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFF0F172A),
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Expandable Calendar inside card
                        if (_showCalendar) ...[
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              color: isDark ? const Color(0xFF131624) : Colors.white,
                              padding: const EdgeInsets.all(8),
                              child: StayScrollableCalendarCard(
                                checkIn: _checkIn,
                                checkOut: _checkOut,
                                weekdayRate: 0,
                                weekendRate: 0,
                                checkInTime: '15:00',
                                checkOutTime: '12:00',
                                accentColor: accent,
                                accentSecondary: accentDark,
                                accentSoft: accentSoft,
                                onRangeChanged: (res) {
                                  setState(() {
                                    _checkIn = res.checkIn;
                                    _nights = res.nights;
                                    _showCalendar = false;
                                  });
                                },
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),

                        // 3. Find Staycation CTA Pill
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton.icon(
                            onPressed: () {
                              HapticFeedback.mediumImpact();
                              FocusScope.of(context).unfocus();
                              if (_showCalendar) {
                                setState(() => _showCalendar = false);
                              }
                              if (_scrollCtrl.hasClients) {
                                _scrollCtrl.animateTo(
                                  430,
                                  duration: const Duration(milliseconds: 360),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFF1652F0),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(100),
                              ),
                            ),
                            icon: const Icon(Icons.search_rounded, size: 20),
                            label: Text(
                              'stay_hub.find_cta'.tr(),
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Stay Type Filter Chips
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: typeChips.map((chip) {
                        final active = _selectedType == chip.$1;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedType = chip.$1);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? accent
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : Colors.white),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: active ? accent : borderColor,
                                ),
                              ),
                              child: Text(
                                chip.$2,
                                style: TextStyle(
                                  color: active ? Colors.white : textPrimary,
                                  fontSize: 12,
                                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),

              // Results Count Header
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Text(
                    'stay_hub.available_count'.tr(args: ['$availCount']),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),

              // Results List
              if (_isLoading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator(color: accent)),
                )
              else if (results.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                          'assets/icons/clay/stay.png',
                          width: 68,
                          height: 68,
                          fit: BoxFit.contain,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'stay_hub.empty_title'.tr(),
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'stay_hub.empty_desc'.tr(),
                          style: TextStyle(color: textSecondary, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 32),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (ctx, idx) {
                        final (item, isAvail) = results[idx];
                        return _buildStayResultCard(
                          item: item,
                          isAvailable: isAvail,
                          isDark: isDark,
                          surface: surface,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                          borderColor: borderColor,
                        );
                      },
                      childCount: results.length,
                    ),
                  ),
                ),
                ],
              ),
            ),
            // Sticky Floating Top Header + Collapsible Sticky Search Pill
            Positioned(
              top: 10,
              left: 16,
              right: 16,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.of(context).maybePop(),
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF181C2E) : Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.chevron_left_rounded,
                            color: textPrimary,
                            size: 24,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          'stay_hub.title'.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _showCalendar = !_showCalendar);
                          if (_scrollCtrl.hasClients) {
                            _scrollCtrl.animateTo(
                              0,
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        },
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF181C2E) : Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.event_available_outlined,
                            color: textPrimary,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _isSearchCollapsed
                        ? Padding(
                            key: const ValueKey('stay_collapsed_search'),
                            padding: const EdgeInsets.only(top: 8),
                            child: GestureDetector(
                              onTap: () {
                                _scrollCtrl.animateTo(
                                  0,
                                  duration: const Duration(milliseconds: 280),
                                  curve: Curves.easeOutCubic,
                                );
                              },
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(100),
                                child: BackdropFilter(
                                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                                  child: Container(
                                    height: 40,
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF0B0E1A).withValues(alpha: 0.80)
                                          : Colors.white.withValues(alpha: 0.90),
                                      borderRadius: BorderRadius.circular(100),
                                      border: Border.all(
                                        color: isDark
                                            ? Colors.white.withValues(alpha: 0.14)
                                            : Colors.black.withValues(alpha: 0.08),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const HugeIcon(
                                          icon: HugeIcons.strokeRoundedSearch01,
                                          color: accent,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${_locationCtrl.text.trim().isEmpty ? 'stay_hub.filter_all'.tr() : _locationCtrl.text.trim()} • ${DateFormat('d MMM').format(_checkIn)} → ${DateFormat('d MMM').format(_checkOut)} • $_guests',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        HugeIcon(
                                          icon: HugeIcons.strokeRoundedArrowDown01,
                                          color: textSecondary,
                                          size: 16,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(key: ValueKey('stay_expanded_search')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStayResultCard({
    required _StayUnitCandidate item,
    required bool isAvailable,
    required bool isDark,
    required Color surface,
    required Color textPrimary,
    required Color textSecondary,
    required Color borderColor,
  }) {
    final biz = item.business;
    final room = item.room;
    final profile = item.profile;
    final accent = profile.accentColor;

    final String shopName = (biz['business_name'] ?? '').toString().trim();
    final String roomName = shopName.isNotEmpty
        ? shopName
        : (room['name'] ?? 'Penginapan').toString().trim();
    final String city = (biz['business_city'] ?? '').toString().trim();
    final String state = (biz['state'] ?? '').toString().trim();
    final String loc = [city, state].where((e) => e.isNotEmpty).join(', ');
    final String img = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((room['image_url']?.toString().trim().isNotEmpty == true)
            ? room['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString().trim());
    final int maxGuests = (room['max_guests'] as num?)?.toInt() ?? 2;
    final double nightRate = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final double totalRate = _totalPriceForStay(room);
    final Color statusColor =
        isAvailable ? const Color(0xFF10B981) : const Color(0xFFEF4444);

    return GestureDetector(
      onTap: () => _openUnit(item),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hero Image + Availability Pill
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
              child: AspectRatio(
                aspectRatio: 16 / 9.2,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (img.isNotEmpty)
                      NgamNetworkImage(
                        imageUrl: img,
                        cacheWidth: 720,
                        fit: BoxFit.cover,
                      )
                    else
                      Container(
                        color: accent.withValues(alpha: 0.14),
                        child: Center(
                          child: HugeIcon(
                            icon: profile.primaryIcon,
                            color: accent,
                            size: 38,
                          ),
                        ),
                      ),
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A0D18).withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          profile.unitModeTagKey(room['unit_mode']?.toString()).tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          isAvailable
                              ? 'stay_hub.available_badge'.tr()
                              : 'stay_hub.full_badge'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Details Body
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    roomName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedLocation01,
                        size: 13,
                        color: textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          loc.isNotEmpty ? '$shopName • $loc' : shopName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textSecondary, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final int bedrooms = (room['bedrooms'] as num?)?.toInt() ?? 0;
                      final int bathrooms = (room['bathrooms'] as num?)?.toInt() ?? 0;
                      final String bedType = (room['bed_type'] ?? '').toString().trim();
                      final bool privateBath = room['private_bathroom'] != false;
                      final List<String> ams = (room['amenities'] is List)
                          ? (room['amenities'] as List).map((e) => e.toString().toLowerCase()).toList()
                          : const [];
                      final pills = <(dynamic, String)>[
                        if (bedrooms > 0)
                          (HugeIcons.strokeRoundedDoor01, 'stay_booking_extra.spec_bedrooms'.tr(args: ['$bedrooms'])),
                        if (bedType.isNotEmpty)
                          (HugeIcons.strokeRoundedBedDouble, bedType),
                        if (bathrooms > 0)
                          (
                            HugeIcons.strokeRoundedBathtub01,
                            bathrooms > 1
                                ? 'stay_booking_extra.spec_bathrooms'.tr(args: ['$bathrooms'])
                                : (privateBath
                                    ? 'stay_booking_extra.spec_ensuite'.tr()
                                    : 'stay_booking_extra.spec_shared_bath'.tr()),
                          ),
                        if (ams.contains('ac'))
                          (HugeIcons.strokeRoundedSnow, 'stay_booking_extra.spec_ac'.tr()),
                        if (ams.contains('wifi'))
                          (HugeIcons.strokeRoundedWifi01, 'stay_booking_extra.spec_wifi'.tr()),
                        if (ams.contains('parking'))
                          (HugeIcons.strokeRoundedCar01, 'stay_booking_extra.spec_parking'.tr()),
                      ];
                      if (pills.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: pills.map((p) {
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.06)
                                    : Colors.black.withValues(alpha: 0.04),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(
                                    icon: p.$1,
                                    size: 11.5,
                                    color: const Color(0xFFA78BFA),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    p.$2,
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (totalRate > 0)
                            Text(
                              'stay_hub.total_for_nights'.tr(args: [
                                _fmtMoney(totalRate),
                                'booking.nights_unit'.tr(args: ['$_nights']),
                              ]),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w900,
                              ),
                            )
                          else
                            Text(
                              'store.stay_contact_price'.tr(),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          const SizedBox(height: 2),
                          Text(
                            nightRate > 0
                                ? '${'stay_hub.per_night_short'.tr(args: [_fmtMoney(nightRate)])} • ${profile.storeCapacityPillKey.tr(args: ['$maxGuests'])}'
                                : profile.storeCapacityPillKey.tr(args: ['$maxGuests']),
                            style: TextStyle(color: textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [accent, profile.accentSecondary],
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'stay_hub.book_now'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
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
    );
  }
}

class _StayUnitCandidate {
  final Map<String, dynamic> business;
  final Map<String, dynamic> room;
  final StayProfileConfig profile;

  const _StayUnitCandidate({
    required this.business,
    required this.room,
    required this.profile,
  });
}
