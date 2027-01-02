import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import '../../widgets/ngam_skeleton_shimmer.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../widgets/glass_nav_button.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/ngam_network_image.dart';
import '../explore/bookings_view.dart';

/// Dedicated Availability-First Universal Search Hub for Sports & Courts
/// (Futsal, Badminton, Pickleball, Padel, Tennis, Football).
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
  String _selectedSport = 'all'; // all, futsal, badminton, pickleball, padel, tennis, football
  String _selectedTimeSlot = '20:00';
  int _durationHours = 1;
  bool _isLoading = true;
  bool _isSearchCollapsed = false;

  static const List<String> _allTimeSlots = [
    '08:00',
    '09:00',
    '10:00',
    '11:00',
    '12:00',
    '13:00',
    '14:00',
    '15:00',
    '16:00',
    '17:00',
    '18:00',
    '19:00',
    '20:00',
    '21:00',
    '22:00',
    '23:00',
  ];

  List<_CourtCandidate> _allCourts = [];
  List<Map<String, dynamic>> _dateBookings = [];

  bool get _isSelectedDateToday {
    final now = DateTime.now();
    return _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
  }

  List<String> get _visibleTimeSlots {
    if (!_isSelectedDateToday) return _allTimeSlots;
    final now = DateTime.now();
    final nowMins = now.hour * 60 + now.minute;
    final future = _allTimeSlots.where((slot) {
      final mins = _parseTimeToMinutes(slot);
      return mins != null && mins > nowMins;
    }).toList();
    return future;
  }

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

    // Default to next upcoming slot today; if all today's slots passed, advance to tomorrow 09:00.
    final todaySlots = _visibleTimeSlots;
    if (todaySlots.isEmpty && _upcomingDates.length > 1) {
      _selectedDate = _upcomingDates[1];
      _selectedTimeSlot = '20:00';
    } else if (todaySlots.isNotEmpty) {
      final nextHour = (now.hour + 1).clamp(8, 23);
      final candidateSlot = '${nextHour.toString().padLeft(2, '0')}:00';
      _selectedTimeSlot =
          todaySlots.contains(candidateSlot) ? candidateSlot : todaySlots.first;
    } else {
      _selectedTimeSlot = '20:00';
    }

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
    if (bType == 'fitness_gym' ||
        bType == 'yoga_pilates' ||
        bType == 'swimming_academy') {
      return false;
    }
    return cGroup == 'sports' ||
        bType.contains('futsal') ||
        bType.contains('badminton') ||
        bType.contains('pickleball') ||
        bType.contains('padel') ||
        bType.contains('tennis') ||
        bType.contains('court') ||
        ind.contains('sport') ||
        ind.contains('sukan') ||
        ind.contains('futsal') ||
        ind.contains('badminton') ||
        ind.contains('pickleball') ||
        ind.contains('tennis') ||
        ind.contains('tenis') ||
        ind.contains('gelanggang');
  }

  Future<void> _loadCourtsInventory() async {
    if (mounted) setState(() => _isLoading = true);
    const readTimeout = Duration(seconds: 8);
    try {
      final client = Supabase.instance.client;
      final bizRows = await client
          .from('businesses')
          .select('*')
          .eq('status', 'active')
          .eq('is_published', true)
          .timeout(readTimeout);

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

      await Future.wait([
        () async {
          try {
            final settingsRows = await client
                .from('business_settings')
                .select('business_id, operating_hours')
                .inFilter('business_id', bizIds)
                .timeout(readTimeout);
            for (final row in (settingsRows as List).whereType<Map>()) {
              final bid = row['business_id']?.toString() ?? '';
              if (bid.isNotEmpty) {
                settingsByBiz[bid] = Map<String, dynamic>.from(row);
              }
            }
          } catch (e) {
            debugPrint('[SportsHub] business_settings fallback: $e');
          }
        }(),
        _loadBookingsForDate(bizIds: bizIds, clearLoading: false),
      ]);

      final List<_CourtCandidate> courts = [];
      for (final biz in sportsBusinesses) {
        final bid = biz['id'].toString();
        final rawOh = settingsByBiz[bid]?['operating_hours'] ?? biz['operating_hours'];
        final Map<String, dynamic> oh =
            rawOh is Map ? Map<String, dynamic>.from(rawOh) : const {};
        final rawCourts = (oh['courts'] is List) ? (oh['courts'] as List) : const [];

        if (rawCourts.isNotEmpty) {
          for (final c in rawCourts.whereType<Map>()) {
            final court = Map<String, dynamic>.from(c);
            if (court['is_active'] == false) continue;
            courts.add(_CourtCandidate(
              business: biz,
              court: court,
              operatingHours: oh,
            ));
          }
        }
      }

      if (mounted) {
        setState(() {
          _allCourts = courts;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[SportsHub] Error loading courts: $e');
    } finally {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _loadBookingsForDate({
    List<String>? bizIds,
    bool clearLoading = true,
  }) async {
    final ids = bizIds ??
        _allCourts.map((e) => e.business['id'].toString()).toSet().toList();
    if (ids.isEmpty) {
      if (clearLoading && mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final res = await Supabase.instance.client.rpc(
        'get_booked_slots_batch',
        params: {
          'p_business_ids': ids,
          'p_booking_date': dateStr,
        },
      ).timeout(const Duration(seconds: 8));

      final active = (res is List ? res : const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((b) {
            final st = (b['status'] ?? '').toString().toLowerCase();
            return st != 'cancelled' &&
                st != 'rejected' &&
                st != 'no_show' &&
                st != 'completed';
          })
          .toList();

      if (mounted) {
        setState(() {
          _dateBookings = active;
          if (clearLoading) _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[SportsHub] Error loading batch bookings: $e');
      if (clearLoading && mounted) setState(() => _isLoading = false);
    }
  }

  int? _parseTimeToMinutes(String raw) {
    final clean = raw.trim().toUpperCase();
    if (clean.isEmpty) return null;
    final m = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?$').firstMatch(clean);
    if (m == null) return null;
    int h = int.tryParse(m.group(1)!) ?? -1;
    final min = int.tryParse(m.group(2)!) ?? -1;
    final ampm = m.group(3) ?? '';
    if (min < 0 || min > 59) return null;
    if (ampm == 'PM' && h < 12) h += 12;
    if (ampm == 'AM' && h == 12) h = 0;
    if (h < 0 || h > 23) return null;
    return h * 60 + min;
  }

  bool _isStaleHold(Map<String, dynamic> b) {
    if ((b['status'] ?? '').toString().toLowerCase() != 'holding') return false;
    final meta = b['booking_metadata'];
    if (meta is Map) {
      final expStr = meta['payment_expires_at']?.toString().trim() ?? '';
      final expDt = expStr.isNotEmpty ? DateTime.tryParse(expStr) : null;
      if (expDt != null && DateTime.now().toUtc().isAfter(expDt.toUtc())) {
        return true;
      }
    }
    final created = DateTime.tryParse('${b['created_at']}');
    if (created == null) return false;
    return DateTime.now().toUtc().difference(created.toUtc()) >
        const Duration(minutes: 10);
  }

  bool _isVenueOpenForWindow(
    Map<String, dynamic> oh,
    int reqStartMins,
    int reqEndMins,
  ) {
    final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
    // Check special_holidays closure
    final holidays = oh['special_holidays'];
    if (holidays is List) {
      for (final h in holidays.whereType<Map>()) {
        final hDate = (h['date'] ?? '').toString().trim();
        if (hDate.length >= 10 &&
            hDate.substring(0, 10) == dateStr &&
            h['is_closed'] != false) {
          return false;
        }
      }
    }

    int openMins = _parseTimeToMinutes((oh['open_time'] ?? '08:00').toString()) ?? 480;
    int closeMins = _parseTimeToMinutes((oh['close_time'] ?? '23:00').toString()) ?? 1380;

    // Check weekly_schedule for exact weekday open/close
    final weekly = oh['weekly_schedule'];
    if (weekly is List && weekly.isNotEmpty) {
      const enDays = [
        'monday',
        'tuesday',
        'wednesday',
        'thursday',
        'friday',
        'saturday',
        'sunday',
      ];
      const msDays = [
        'isnin',
        'selasa',
        'rabu',
        'khamis',
        'jumaat',
        'sabtu',
        'ahad',
      ];
      final wd = _selectedDate.weekday - 1;
      for (final entry in weekly.whereType<Map>()) {
        final dayLabel = (entry['day'] ?? '').toString().trim().toLowerCase();
        if (dayLabel == enDays[wd] ||
            dayLabel == msDays[wd] ||
            dayLabel.startsWith(enDays[wd].substring(0, 3))) {
          if (entry['isOpen'] == false || entry['is_open'] == false) {
            return false;
          }
          final dayOpen = _parseTimeToMinutes((entry['open'] ?? '').toString());
          final dayClose = _parseTimeToMinutes((entry['close'] ?? '').toString());
          if (dayOpen != null) openMins = dayOpen;
          if (dayClose != null) closeMins = dayClose;
          break;
        }
      }
    }

    final bool wrapsMidnight = closeMins <= openMins && closeMins > 0;
    final int effClose = wrapsMidnight ? closeMins + 1440 : (closeMins == 0 ? 1440 : closeMins);
    final int effReqStart =
        (wrapsMidnight && reqStartMins < closeMins) ? reqStartMins + 1440 : reqStartMins;
    final int effReqEnd = effReqStart + (reqEndMins - reqStartMins);

    return effReqStart >= openMins && effReqEnd <= effClose;
  }

  bool _isCourtOpenForSlot(_CourtCandidate item) {
    final bid = item.business['id'].toString();
    final cid = (item.court['id'] ?? '').toString().trim().toLowerCase();
    final cName = (item.court['name'] ?? '').toString().trim().toLowerCase();
    final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);

    final int? rawReqStart = _parseTimeToMinutes(_selectedTimeSlot);
    if (rawReqStart == null) return false;

    // Skip past slots if selected date is today
    if (_isSelectedDateToday) {
      final now = DateTime.now();
      final nowMins = now.hour * 60 + now.minute;
      if (rawReqStart <= nowMins) return false;
    }

    final int durMins = _durationHours * 60;
    final int rawReqEnd = rawReqStart + durMins;

    // Respect venue's operating hours
    if (!_isVenueOpenForWindow(item.operatingHours, rawReqStart, rawReqEnd)) {
      return false;
    }

    final int openMins =
        _parseTimeToMinutes((item.operatingHours['open_time'] ?? '08:00').toString()) ?? 480;
    final int closeMins =
        _parseTimeToMinutes((item.operatingHours['close_time'] ?? '23:00').toString()) ?? 1380;
    final bool wrapsMidnight = closeMins <= openMins && closeMins > 0;
    final int reqStart =
        (wrapsMidnight && rawReqStart < closeMins) ? rawReqStart + 1440 : rawReqStart;
    final int reqEnd = reqStart + durMins;

    // Respect merchant's manual blocked_slots
    final rawBlocked = item.operatingHours['blocked_slots'];
    if (rawBlocked is List) {
      for (final blk in rawBlocked.whereType<Map>()) {
        final blkDate = (blk['date'] ?? '').toString().trim();
        if (blkDate.length < 10 || blkDate.substring(0, 10) != dateStr) continue;
        final blkCourt = (blk['court_id'] ?? blk['resource_id'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final appliesToCourt =
            blkCourt.isEmpty || blkCourt == 'all' || (cid.isNotEmpty && blkCourt == cid);
        if (!appliesToCourt) continue;
        int blkStart = _parseTimeToMinutes((blk['start_time'] ?? '00:00').toString()) ?? 0;
        int blkEnd = _parseTimeToMinutes((blk['end_time'] ?? '23:59').toString()) ?? 1440;
        if (wrapsMidnight && blkStart < closeMins) blkStart += 1440;
        if (blkEnd <= blkStart) blkEnd += 1440;
        if (reqStart < blkEnd && blkStart < reqEnd) {
          return false;
        }
      }
    }

    // Check booked slots returned by get_booked_slots_batch
    for (final b in _dateBookings) {
      if (b['business_id']?.toString() != bid) continue;
      if (_isStaleHold(b)) continue;
      final rawBDate = (b['booking_date'] ?? '').toString().trim();
      final bDate = rawBDate.length >= 10 ? rawBDate.substring(0, 10) : rawBDate;
      if (bDate != dateStr) continue;

      final meta = b['booking_metadata'] is Map
          ? Map<String, dynamic>.from(b['booking_metadata'] as Map)
          : const <String, dynamic>{};

      final bCourtId = (meta['court_id'] ?? b['staff_id'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      final bCourtName = (meta['court_name'] ?? meta['provider_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();

      final bool matchesCourt = (cid.isNotEmpty && bCourtId == cid) ||
          (bCourtId.isEmpty &&
              cName.isNotEmpty &&
              bCourtName.isNotEmpty &&
              (bCourtName == cName ||
                  bCourtName.contains(cName) ||
                  cName.contains(bCourtName)));
      if (!matchesCourt) continue;

      final bStartRaw = _parseTimeToMinutes((b['booking_time'] ?? '').toString());
      if (bStartRaw == null) continue;
      final int bStart =
          (wrapsMidnight && bStartRaw < closeMins) ? bStartRaw + 1440 : bStartRaw;

      int bDurMins = 60;
      final estMins = (meta['estimated_duration_mins'] as num?)?.toInt() ??
          int.tryParse((meta['estimated_duration_mins'] ?? '').toString());
      final durHrs = (meta['duration_hours'] as num?)?.toDouble() ??
          double.tryParse((meta['duration_hours'] ?? '').toString());
      if (estMins != null && estMins > 0) {
        bDurMins = estMins;
      } else if (durHrs != null && durHrs > 0) {
        bDurMins = (durHrs * 60).round();
      }
      final bufMins = ((meta['buffer_minutes'] as num?)?.toInt() ?? 0).clamp(0, 60);
      final int bEnd = bStart + bDurMins + bufMins;

      if (reqStart < bEnd && bStart < reqEnd) {
        return false;
      }
    }
    return true;
  }

  double _calculateSlotTotal(Map<String, dynamic> court) {
    final double dayRate = (court['hourly_rate'] as num?)?.toDouble() ?? 0.0;
    final double nightRate = (court['night_rate'] as num?)?.toDouble() ?? 0.0;
    final double weekendRate = (court['weekend_rate'] as num?)?.toDouble() ?? 0.0;
    final double weekendNightRate =
        (court['weekend_night_rate'] as num?)?.toDouble() ?? 0.0;
    final int nightStart = (court['night_start_hour'] as num?)?.toInt() ?? 19;
    final bool isWeekend =
        _selectedDate.weekday == DateTime.saturday ||
            _selectedDate.weekday == DateTime.sunday;
    final int startMins = _parseTimeToMinutes(_selectedTimeSlot) ?? 1200;
    final int steps = (_durationHours * 2).clamp(1, 16);
    double sum = 0.0;
    for (int i = 0; i < steps; i++) {
      final hr = ((startMins + i * 30) ~/ 60) % 24;
      final bool isNight = hr >= nightStart || hr < 5;
      double slotRate;
      if (isNight) {
        if (isWeekend && weekendNightRate > 0) {
          slotRate = weekendNightRate;
        } else if (nightRate > 0) {
          slotRate = nightRate;
        } else if (isWeekend && weekendRate > 0) {
          slotRate = weekendRate;
        } else {
          slotRate = dayRate;
        }
      } else {
        slotRate = (isWeekend && weekendRate > 0) ? weekendRate : dayRate;
      }
      sum += slotRate * 0.5;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  List<_VenueGroup> get _filteredResults {
    final q = _searchCtrl.text.trim().toLowerCase();
    final Map<String, List<(_CourtCandidate, bool)>> groupedByBiz = {};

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

      if (_selectedSport != 'all') {
        final bool matchSport = _selectedSport == 'tennis'
            ? (hay.contains('tennis') || hay.contains('tenis'))
            : hay.contains(_selectedSport);
        if (!matchSport) continue;
      }
      if (q.isNotEmpty && !hay.contains(q)) {
        continue;
      }
      final bid = item.business['id'].toString();
      groupedByBiz.putIfAbsent(bid, () => []).add((item, _isCourtOpenForSlot(item)));
    }

    final List<_VenueGroup> out = [];
    for (final entries in groupedByBiz.values) {
      final openEntries = entries.where((e) => e.$2).toList();
      final int openCount = openEntries.length;
      final int totalCount = entries.length;
      final pool = openEntries.isNotEmpty ? openEntries : entries;
      pool.sort((a, b) =>
          _calculateSlotTotal(a.$1.court).compareTo(_calculateSlotTotal(b.$1.court)));
      out.add(_VenueGroup(
        bestCourt: pool.first.$1,
        openCourtsCount: openCount,
        totalCourtsCount: totalCount,
      ));
    }

    out.sort((a, b) {
      if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
      if (a.openCourtsCount != b.openCourtsCount) {
        return b.openCourtsCount.compareTo(a.openCourtsCount);
      }
      return _calculateSlotTotal(a.bestCourt.court)
          .compareTo(_calculateSlotTotal(b.bestCourt.court));
    });
    return out;
  }

  void _bookCourt(_CourtCandidate item) {
    final biz = item.business;
    final shopImg = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((item.court['image_url']?.toString().trim().isNotEmpty == true)
            ? item.court['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString());
    final bestCourtId = (item.court['id'] ?? '').toString().trim();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BookingsView(
          shopId: biz['id'].toString(),
          shopName: (biz['business_name'] ?? 'sports_hub.brand_name'.tr()).toString(),
          category: (biz['business_type'] ?? biz['business_industry'] ?? 'sports').toString(),
          shopImage: shopImg,
          initialCourtId: bestCourtId.isNotEmpty ? bestCourtId : null,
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

    final visibleSlots = _visibleTimeSlots;
    if (visibleSlots.isNotEmpty && !visibleSlots.contains(_selectedTimeSlot)) {
      _selectedTimeSlot = visibleSlots.first;
    }

    final results = _filteredResults;
    final openCourtsTotal =
        results.fold<int>(0, (sum, g) => sum + g.openCourtsCount);

    final sportChips = [
      ('all', 'sports_hub.filter_all'.tr()),
      ('futsal', 'sports_hub.filter_futsal'.tr()),
      ('badminton', 'sports_hub.filter_badminton'.tr()),
      ('pickleball', 'sports_hub.filter_pickleball'.tr()),
      ('padel', 'sports_hub.filter_padel'.tr()),
      ('tennis', 'sports_hub.filter_tennis'.tr()),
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
                                      setState(() {
                                        _selectedDate = d;
                                        final nextSlots = _visibleTimeSlots;
                                        if (nextSlots.isNotEmpty &&
                                            !nextSlots.contains(_selectedTimeSlot)) {
                                          _selectedTimeSlot = nextSlots.first;
                                        }
                                      });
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
                            if (visibleSlots.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.04)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Text(
                                  'booking.no_slots_today'.tr(),
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            else
                              SizedBox(
                                height: 36,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  physics: const BouncingScrollPhysics(),
                                  itemCount: visibleSlots.length,
                                  separatorBuilder: (_, __) => const SizedBox(width: 7),
                                  itemBuilder: (ctx, i) {
                                    final slot = visibleSlots[i];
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
                        'sports_hub.available_count'.tr(args: ['$openCourtsTotal']),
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
                    SliverFillRemaining(
                      hasScrollBody: true,
                      child: NgamSkeletonShimmer.cardList(cardHeight: 130),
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
                            final group = results[idx];
                            return _buildCourtCard(
                              group: group,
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
            // Sticky Floating Top Header + Collapsible 1:1 Liquid Glass Search Pill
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
                              child: GlassContainer(
                                useOwnLayer: true,
                                quality: GlassQuality.standard,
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
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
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
                                        color: Colors.black.withValues(
                                          alpha: isDark ? 0.35 : 0.12,
                                        ),
                                        blurRadius: 24,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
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
                                          '${_searchCtrl.text.trim().isEmpty ? 'sports_hub.filter_all'.tr() : _searchCtrl.text.trim()} • ${DateFormat('d MMM').format(_selectedDate)} $_selectedTimeSlot • ${'booking.hours_unit'.tr(args: ['$_durationHours'])}',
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
    required _VenueGroup group,
    required bool isDark,
    required Color surface,
    required Color textPrimary,
    required Color textSecondary,
    required Color borderColor,
    required Color accent,
    required Color accentDark,
  }) {
    final item = group.bestCourt;
    final bool isOpen = group.isOpen;
    final biz = item.business;
    final court = item.court;
    final String shopName = (biz['business_name'] ?? '').toString().trim();
    final String courtName = shopName.isNotEmpty
        ? shopName
        : (court['name'] ?? 'sports_hub.default_court'.tr()).toString();
    final String city = (biz['business_city'] ?? '').toString().trim();
    final String img = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
        ? biz['business_cover_url'].toString().trim()
        : ((court['image_url']?.toString().trim().isNotEmpty == true)
            ? court['image_url'].toString().trim()
            : (biz['business_logo_url'] ?? '').toString().trim());
    final bool isIndoor = court['is_indoor'] == true;
    final bool hasLed = court['has_led'] == true;
    final double total = _calculateSlotTotal(court);
    final Color statusColor = isOpen ? accent : const Color(0xFFEF4444);
    final String availBadgeText = isOpen
        ? 'sports_hub.courts_free_of_total'.tr(
            args: ['${group.openCourtsCount}', '${group.totalCourtsCount}'],
          )
        : 'sports_hub.booked_badge'.tr();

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
                          availBadgeText,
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
        color: const Color(0xFF0C0C0C).withValues(alpha: 0.72),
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
  final Map<String, dynamic> operatingHours;

  const _CourtCandidate({
    required this.business,
    required this.court,
    this.operatingHours = const {},
  });
}

class _VenueGroup {
  final _CourtCandidate bestCourt;
  final int openCourtsCount;
  final int totalCourtsCount;

  bool get isOpen => openCourtsCount > 0;

  const _VenueGroup({
    required this.bestCourt,
    required this.openCourtsCount,
    required this.totalCourtsCount,
  });
}
