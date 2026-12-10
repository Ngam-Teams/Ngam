import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../explore/bookings_view.dart';

/// Dedicated Availability-First Universal Search Hub for Sports & Courts
/// (Futsal, Badminton, Pickleball, Padel, Football, Tennis).
/// Flow: Sport/Location -> Date -> Start Time & Duration -> Open Courts -> Pre-filled Booking.
class SportsDiscoveryHubScreen extends StatefulWidget {
  final String initialSportFilter;

  const SportsDiscoveryHubScreen({
    super.key,
    this.initialSportFilter = 'all',
  });

  @override
  State<SportsDiscoveryHubScreen> createState() => _SportsDiscoveryHubScreenState();
}

class _SportsDiscoveryHubScreenState extends State<SportsDiscoveryHubScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  late DateTime _selectedDate;
  late List<DateTime> _upcomingDates;
  String _selectedSport = 'all'; // all, futsal, badminton, pickleball, padel, football
  String _selectedTimeSlot = '20:00';
  int _durationHours = 1;
  bool _isLoading = true;
  bool _isSearchCollapsed = false;

  static const List<String> _timeSlots = [
    '8:00',
    '9:00',
    '10:00',
    '11:00',
    '12:00',
    '14:00',
    '15:00',
    '16:00',
    '17:00',
    '19:00',
    '20:00',
    '21:00',
    '22:00',
  ];

  List<_CourtCandidate> _allCourts = [];
  List<Map<String, dynamic>> _dateBookings = [];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _upcomingDates = List.generate(
      14,
      (i) => _selectedDate.add(Duration(days: i)),
    );
    _selectedSport = widget.initialSportFilter;
    // Default to next sensible evening/upcoming slot
    final nextHour = (now.hour + 1).clamp(8, 22);
    final candidateSlot = '$nextHour:00';
    _selectedTimeSlot = _timeSlots.contains(candidateSlot) ? candidateSlot : '20:00';
    _scrollCtrl.addListener(_onScroll);
    _loadCourtsInventory();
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
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isSportsBusiness(Map<String, dynamic> biz) {
    final cGroup = (biz['category_group'] ?? '').toString().toLowerCase();
    final bType = (biz['business_type'] ?? '').toString().toLowerCase();
    final ind = (biz['business_industry'] ?? '').toString().toLowerCase();
    return cGroup == 'sports' ||
        bType.contains('futsal') ||
        bType.contains('badminton') ||
        bType.contains('pickleball') ||
        bType.contains('padel') ||
        bType.contains('court') ||
        ind.contains('sport') ||
        ind.contains('sukan') ||
        ind.contains('futsal') ||
        ind.contains('badminton') ||
        ind.contains('pickleball') ||
        ind.contains('gelanggang');
  }

  Future<void> _loadCourtsInventory() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final client = Supabase.instance.client;
      final bizRows = await client
          .from('businesses')
          .select('*')
          .eq('status', 'active');

      final sportsBusinesses = (bizRows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where(_isSportsBusiness)
          .toList();

      if (sportsBusinesses.isEmpty) {
        if (mounted) {
          setState(() {
            _allCourts = [];
            _dateBookings = [];
            _isLoading = false;
          });
        }
        return;
      }

      final bizIds = sportsBusinesses.map((b) => b['id'].toString()).toList();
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
        debugPrint('[SportsHub] business_settings fallback: $e');
      }

      final List<_CourtCandidate> courts = [];
      for (final biz in sportsBusinesses) {
        final bid = biz['id'].toString();
        final oh = settingsByBiz[bid]?['operating_hours'] ?? biz['operating_hours'];
        final rawCourts =
            (oh is Map && oh['courts'] is List) ? (oh['courts'] as List) : const [];

        if (rawCourts.isNotEmpty) {
          for (final c in rawCourts.whereType<Map>()) {
            final court = Map<String, dynamic>.from(c);
            if (court['is_active'] == false) continue;
            courts.add(_CourtCandidate(business: biz, court: court));
          }
        } else {
          courts.add(_CourtCandidate(
            business: biz,
            court: {
              'id': 'default_$bid',
              'name': (biz['business_name'] ?? 'Court').toString(),
              'hourly_rate': 0,
              'night_rate': 0,
              'night_start_hour': 19,
              'is_indoor': true,
              'has_led': true,
              'image_url': biz['business_cover_url'] ?? biz['business_logo_url'] ?? '',
            },
          ));
        }
      }

      if (mounted) {
        setState(() {
          _allCourts = courts;
        });
      }
      await _loadBookingsForDate(bizIds);
    } catch (e) {
      debugPrint('[SportsHub] Error loading courts: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadBookingsForDate([List<String>? bizIds]) async {
    final ids = bizIds ??
        _allCourts.map((e) => e.business['id'].toString()).toSet().toList();
    if (ids.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final rows = await Supabase.instance.client
          .from('bookings')
          .select('business_id, staff_id, service_name, booking_date, booking_time, duration_hours, status')
          .inFilter('business_id', ids)
          .eq('booking_date', dateStr);

      final active = (rows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((b) {
            final st = (b['status'] ?? '').toString().toLowerCase();
            return st != 'cancelled' && st != 'rejected' && st != 'no_show';
          })
          .toList();

      if (mounted) {
        setState(() {
          _dateBookings = active;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[SportsHub] Error loading bookings: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  int _parseStartHour(String slot) {
    final parts = slot.split(':');
    return int.tryParse(parts.first) ?? 20;
  }

  bool _isCourtOpenForSlot(_CourtCandidate item) {
    final bid = item.business['id'].toString();
    final cid = (item.court['id'] ?? '').toString();
    final cName = (item.court['name'] ?? '').toString().toLowerCase();

    final int reqStart = _parseStartHour(_selectedTimeSlot);
    final int reqEnd = reqStart + _durationHours;

    for (final b in _dateBookings) {
      if (b['business_id']?.toString() != bid) continue;
      final bStaff = (b['staff_id'] ?? '').toString();
      final bSvc = (b['service_name'] ?? '').toString().toLowerCase();
      final matchesCourt =
          (cid.isNotEmpty && bStaff == cid) || (cName.isNotEmpty && bSvc.contains(cName));
      if (!matchesCourt) continue;

      final bTime = (b['booking_time'] ?? '').toString();
      final bStart = _parseStartHour(bTime);
      final bDur = ((b['duration_hours'] as num?)?.toInt() ?? 1).clamp(1, 6);
      final bEnd = bStart + bDur;

      // Overlap check: [reqStart, reqEnd) overlaps [bStart, bEnd)
      if (reqStart < bEnd && bStart < reqEnd) {
        return false;
      }
    }
    return true;
  }

  double _calculateSlotTotal(Map<String, dynamic> court) {
    final double dayRate = (court['hourly_rate'] as num?)?.toDouble() ?? 0.0;
    final double nightRate = (court['night_rate'] as num?)?.toDouble() ?? dayRate;
    final int nightStart = (court['night_start_hour'] as num?)?.toInt() ?? 19;
    final int startHr = _parseStartHour(_selectedTimeSlot);
    double sum = 0.0;
    for (int i = 0; i < _durationHours; i++) {
      final hr = (startHr + i) % 24;
      final bool isNight = hr >= nightStart || hr < 5;
      sum += (isNight && nightRate > 0) ? nightRate : dayRate;
    }
    return sum;
  }

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  List<(_CourtCandidate, bool)> get _filteredResults {
    final q = _searchCtrl.text.trim().toLowerCase();
    final List<(_CourtCandidate, bool)> out = [];

    for (final item in _allCourts) {
      final hay = [
        item.business['business_name'],
        item.business['business_industry'],
        item.business['business_type'],
        item.business['business_city'],
        item.business['state'],
        item.court['name'],
        item.court['sport_type'],
        item.court['surface'],
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');

      if (_selectedSport != 'all' && !hay.contains(_selectedSport)) {
        continue;
      }
      if (q.isNotEmpty && !hay.contains(q)) {
        continue;
      }
      out.add((item, _isCourtOpenForSlot(item)));
    }

    // Group by business/venue ID (1 card per premise, showing open status & lowest price)
    final Map<String, (_CourtCandidate, bool)> byBiz = {};
    for (final entry in out) {
      final bid = entry.$1.business['id'].toString();
      final existing = byBiz[bid];
      if (existing == null) {
        byBiz[bid] = entry;
      } else {
        final betterOpen = entry.$2 && !existing.$2;
        final sameOpenCheaper = entry.$2 == existing.$2 &&
            _calculateSlotTotal(entry.$1.court) < _calculateSlotTotal(existing.$1.court);
        if (betterOpen || sameOpenCheaper) {
          byBiz[bid] = entry;
        }
      }
    }

    final grouped = byBiz.values.toList();
    grouped.sort((a, b) {
      if (a.$2 != b.$2) return a.$2 ? -1 : 1;
      return _calculateSlotTotal(a.$1.court).compareTo(_calculateSlotTotal(b.$1.court));
    });
    return grouped;
  }

  void _bookCourt(_CourtCandidate item) {
    final biz = item.business;
    final shopImg = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((item.court['image_url']?.toString().trim().isNotEmpty == true)
            ? item.court['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString());

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BookingsView(
          shopId: biz['id'].toString(),
          shopName: (biz['business_name'] ?? 'Ngam Sports').toString(),
          category: (biz['business_type'] ?? biz['business_industry'] ?? 'sports').toString(),
          shopImage: shopImg,
          initialCheckIn: _selectedDate,
          initialTimeSlot: _selectedTimeSlot,
          initialDurationHours: _durationHours,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF090B14) : const Color(0xFFF7F8FC);
    final surface = isDark ? const Color(0xFF131624) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    const accent = Color(0xFF10B981);
    const accentDark = Color(0xFF059669);

    final results = _filteredResults;
    final openCount = results.where((e) => e.$2).length;

    final sportChips = [
      ('all', 'sports_hub.filter_all'.tr()),
      ('futsal', 'sports_hub.filter_futsal'.tr()),
      ('badminton', 'sports_hub.filter_badminton'.tr()),
      ('pickleball', 'sports_hub.filter_pickleball'.tr()),
      ('padel', 'sports_hub.filter_padel'.tr()),
      ('football', 'sports_hub.filter_football'.tr()),
    ];

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: _loadCourtsInventory,
              color: accent,
              child: CustomScrollView(
                controller: _scrollCtrl,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  // Top spacing below floating sticky header
                  const SliverToBoxAdapter(child: SizedBox(height: 64)),

              // Universal Sports Search Capsule (Venue + Date Strip + Time + Duration)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: accent.withValues(alpha: isDark ? 0.28 : 0.18),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Search venue / city
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                          decoration: InputDecoration(
                            hintText: 'sports_hub.where_hint'.tr(),
                            hintStyle: TextStyle(color: textSecondary, fontSize: 13),
                            prefixIcon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedSearch01,
                                color: accent,
                                size: 18,
                              ),
                            ),
                            filled: true,
                            fillColor: isDark
                                ? Colors.white.withValues(alpha: 0.05)
                                : const Color(0xFFF1F5F9),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 14-day horizontal date strip
                        SizedBox(
                          height: 60,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            itemCount: _upcomingDates.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 7),
                            itemBuilder: (ctx, i) {
                              final d = _upcomingDates[i];
                              final selected = d == _selectedDate;
                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedDate = d);
                                  _loadBookingsForDate();
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: 50,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? accent
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.05)
                                            : const Color(0xFFF1F5F9)),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        DateFormat('EEE').format(d),
                                        style: TextStyle(
                                          color: selected
                                              ? Colors.white.withValues(alpha: 0.9)
                                              : textSecondary,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${d.day}',
                                        style: TextStyle(
                                          color: selected ? Colors.white : textPrimary,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Time Slot + Duration Row
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'sports_hub.time_slot_label'.tr(),
                              style: TextStyle(
                                color: textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Row(
                              children: [1, 2, 3].map((hrs) {
                                final active = _durationHours == hrs;
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _durationHours = hrs);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? accent.withValues(alpha: 0.2)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: active ? accent : borderColor,
                                        ),
                                      ),
                                      child: Text(
                                        'booking.hours_unit'.tr(args: ['$hrs']),
                                        style: TextStyle(
                                          color: active ? accent : textSecondary,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 36,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            itemCount: _timeSlots.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 7),
                            itemBuilder: (ctx, i) {
                              final slot = _timeSlots[i];
                              final selected = slot == _selectedTimeSlot;
                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedTimeSlot = slot);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? accent
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.05)
                                            : const Color(0xFFF1F5F9)),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Text(
                                    slot,
                                    style: TextStyle(
                                      color: selected ? Colors.white : textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Sport Type Filter Chips
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: sportChips.map((chip) {
                        final active = _selectedSport == chip.$1;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedSport = chip.$1);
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

              // Open Courts Count
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Text(
                    'sports_hub.available_count'.tr(args: ['$openCount']),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),

              // Results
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
                          'assets/icons/clay/sports.png',
                          width: 68,
                          height: 68,
                          fit: BoxFit.contain,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'sports_hub.empty_title'.tr(),
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'sports_hub.empty_desc'.tr(),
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
                        final (item, isOpen) = results[idx];
                        return _buildCourtCard(
                          item: item,
                          isOpen: isOpen,
                          isDark: isDark,
                          surface: surface,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                          borderColor: borderColor,
                          accent: accent,
                          accentDark: accentDark,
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
                      GlassNavButton.back(
                        context: context,
                        isDark: isDark,
                        size: 44,
                        iconSize: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GlassTitlePill(
                          title: 'sports_hub.title'.tr(),
                          subtitle: 'sports_hub.subtitle'.tr(),
                          isDark: isDark,
                          centerTitle: false,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          leading: Image.asset(
                            'assets/icons/clay/sports.png',
                            width: 30,
                            height: 30,
                            fit: BoxFit.contain,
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
                            key: const ValueKey('sports_collapsed_search'),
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
                                            '${_searchCtrl.text.trim().isEmpty ? 'sports_hub.filter_all'.tr() : _searchCtrl.text.trim()} • ${DateFormat('d MMM').format(_selectedDate)} $_selectedTimeSlot • ${_durationHours}h',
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
                        : const SizedBox.shrink(key: ValueKey('sports_expanded_search')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCourtCard({
    required _CourtCandidate item,
    required bool isOpen,
    required bool isDark,
    required Color surface,
    required Color textPrimary,
    required Color textSecondary,
    required Color borderColor,
    required Color accent,
    required Color accentDark,
  }) {
    final biz = item.business;
    final court = item.court;
    final String shopName = (biz['business_name'] ?? '').toString().trim();
    final String courtName = shopName.isNotEmpty
        ? shopName
        : (court['name'] ?? 'Court').toString();
    final String city = (biz['business_city'] ?? '').toString().trim();
    final String img = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((court['image_url']?.toString().trim().isNotEmpty == true)
            ? court['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString().trim());
    final bool isIndoor = court['is_indoor'] == true;
    final bool hasLed = court['has_led'] != false;
    final double total = _calculateSlotTotal(court);
    final Color statusColor = isOpen ? accent : const Color(0xFFEF4444);

    return GestureDetector(
      onTap: () => _bookCourt(item),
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
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
              child: AspectRatio(
                aspectRatio: 16 / 8.8,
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
                          child: Image.asset(
                            'assets/icons/clay/sports.png',
                            width: 48,
                            height: 48,
                          ),
                        ),
                      ),
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Row(
                        children: [
                          _heroTag(isIndoor
                              ? 'sports_hub.indoor_badge'.tr()
                              : 'sports_hub.outdoor_badge'.tr()),
                          if (hasLed) ...[
                            const SizedBox(width: 6),
                            _heroTag('sports_hub.led_badge'.tr()),
                          ],
                        ],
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
                          isOpen
                              ? 'sports_hub.available_badge'.tr()
                              : 'sports_hub.booked_badge'.tr(),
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
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    courtName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    city.isNotEmpty ? '$shopName • $city' : shopName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            total > 0
                                ? 'sports_hub.total_for_hours'.tr(args: [
                                    _fmtMoney(total),
                                    'booking.hours_unit'.tr(args: ['$_durationHours']),
                                  ])
                                : 'store.stay_contact_price'.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${DateFormat('EEE, d MMM').format(_selectedDate)} • $_selectedTimeSlot',
                            style: TextStyle(color: textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [accent, accentDark]),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'sports_hub.book_court'.tr(),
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

  Widget _heroTag(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0D18).withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _CourtCandidate {
  final Map<String, dynamic> business;
  final Map<String, dynamic> court;

  const _CourtCandidate({
    required this.business,
    required this.court,
  });
}
