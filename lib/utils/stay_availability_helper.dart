/// ============================================================================
/// StayAvailabilityHelper
/// Single source of truth for Stay/Overnight room availability, blocked dates,
/// multi-unit capacity, weekend pricing, physical unit allocation, and
/// security deposit resolution across:
/// - StayDiscoveryHubScreen / StayResultsScreen
/// - BusinessStoreView
/// - StayRoomDetailScreen
/// - BookingsView
/// ============================================================================
class StayAvailabilityHelper {
  const StayAvailabilityHelper._();

  /// Returns the effective bookable units count for a room.
  /// If `unit_list` exists and is non-empty, counts only units NOT in
  /// `maintenance`, `cleaning`, or `inactive`. Otherwise falls back to
  /// `units_count` (minimum 1).
  static int effectiveUnitsCount(Map<String, dynamic> room) {
    final rawUnits = room['unit_list'];
    if (rawUnits is List && rawUnits.isNotEmpty) {
      int avail = 0;
      for (final u in rawUnits) {
        if (u is Map) {
          final st = (u['status'] ?? 'available').toString().trim().toLowerCase();
          if (st != 'maintenance' && st != 'cleaning' && st != 'inactive') {
            avail++;
          }
        } else {
          avail++;
        }
      }
      return avail;
    }
    final rawCount = room['units_count'];
    final parsed = rawCount is num
        ? rawCount.toInt()
        : int.tryParse(rawCount?.toString() ?? '') ?? 1;
    return parsed < 1 ? 1 : parsed;
  }

  /// Parses YYYY-MM-DD (or ISO timestamp) into a local date-only [DateTime].
  static DateTime? parseDateOnly(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.length < 10) return null;
    final p = DateTime.tryParse(s.substring(0, 10));
    if (p == null) return null;
    return DateTime(p.year, p.month, p.day);
  }

  /// DST-safe date stepping by [days].
  static DateTime addDays(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  /// Formats a [DateTime] as `YYYY-MM-DD`.
  static String formatIsoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Counts merchant-blocked units for a specific [night] using strict
  /// half-open `[start, end)` semantics (same-day check-out `end` is free;
  /// single-day block where `start == end` blocks that single date).
  static int blockedUnitsForNight(
    Map<String, dynamic> room,
    DateTime night, {
    int? totalUnitsOverride,
  }) {
    final totalUnits = totalUnitsOverride ?? effectiveUnitsCount(room);
    if (totalUnits <= 0) return 0;

    final rawBlocked = room['blocked_dates'];
    if (rawBlocked is! List || rawBlocked.isEmpty) return 0;

    final target = DateTime(night.year, night.month, night.day);
    int blocked = 0;

    for (final entry in rawBlocked) {
      if (entry is! Map) continue;
      final start = parseDateOnly(entry['start'] ?? entry['from']);
      final end = parseDateOnly(entry['end'] ?? entry['to'] ?? entry['start'] ?? entry['from']);
      if (start == null || end == null) continue;

      final bool matches = (start == end && target == start) ||
          (end.isAfter(start) && !target.isBefore(start) && target.isBefore(end));
      if (!matches) continue;

      final rawU = entry['units'] ?? entry['units_blocked'];
      final u = rawU is num
          ? rawU.toInt()
          : (int.tryParse(rawU?.toString() ?? '') ?? totalUnits);
      blocked += u < 1 ? totalUnits : u;
    }

    return blocked;
  }

  /// Checks whether a booking row [b] is an active (non-expired, non-cancelled)
  /// stay booking matching [room] on [night], and returns how many units it consumes.
  static int bookingUnitsForNight(
    Map<String, dynamic> room,
    DateTime night,
    List<Map<String, dynamic>> bookings, {
    String? excludeBookingId,
  }) {
    if (bookings.isEmpty) return 0;
    final target = DateTime(night.year, night.month, night.day);
    final roomId = (room['id'] ?? '').toString().trim().toLowerCase();
    final roomName = (room['name'] ?? '').toString().trim().toLowerCase();
    final rawBlocked = room['blocked_dates'];
    final hasBlockedDates = rawBlocked is List && rawBlocked.isNotEmpty;
    final nowUtc = DateTime.now().toUtc();

    int totalBooked = 0;

    for (final b in bookings) {
      if (excludeBookingId != null &&
          excludeBookingId.isNotEmpty &&
          (b['id']?.toString() ?? '') == excludeBookingId) {
        continue;
      }

      final st = (b['status'] ?? '').toString().trim().toLowerCase();
      if (st == 'cancelled' ||
          st == 'rejected' ||
          st == 'no_show' ||
          st == 'completed') {
        continue;
      }

      final rawMeta = b['booking_metadata'];
      final meta = rawMeta is Map
          ? Map<String, dynamic>.from(rawMeta)
          : const <String, dynamic>{};

      // Deduplicate legacy manual_block rows when blocked_dates already tracks them
      final source = (meta['source'] ?? '').toString().trim().toLowerCase();
      if (source == 'manual_block' && hasBlockedDates) {
        continue;
      }

      // Skip expired unpaid 'holding' bookings (respecting payment_expires_at!)
      if (st == 'holding') {
        final payStatus =
            (meta['payment_status'] ?? '').toString().trim().toLowerCase();
        if (payStatus != 'paid') {
          final expStr = (meta['payment_expires_at'] ?? '').toString().trim();
          DateTime? expiresAt =
              expStr.isNotEmpty ? DateTime.tryParse(expStr)?.toUtc() : null;
          if (expiresAt == null) {
            final createdStr = (b['created_at'] ?? '').toString().trim();
            final created =
                createdStr.isNotEmpty ? DateTime.tryParse(createdStr)?.toUtc() : null;
            if (created != null) {
              expiresAt = created.add(const Duration(minutes: 10));
            }
          }
          if (expiresAt != null && expiresAt.isBefore(nowUtc)) {
            continue;
          }
        }
      }

      // Strict room match: exact room_id first, exact lowercased room_name fallback,
      // or whole-property manual_block (no room_id & no room_name)
      final bRoomId = (meta['room_id'] ?? '').toString().trim().toLowerCase();
      final bRoomName =
          (meta['room_name'] ?? b['service_name'] ?? '').toString().trim().toLowerCase();

      bool matchesRoom = false;
      if (bRoomId.isNotEmpty) {
        matchesRoom = roomId.isNotEmpty && bRoomId == roomId;
      } else if (bRoomName.isNotEmpty) {
        matchesRoom = roomName.isNotEmpty && bRoomName == roomName;
      } else if (source == 'manual_block') {
        matchesRoom = true;
      }

      if (!matchesRoom) continue;

      // Determine stay interval [start, end)
      final start = parseDateOnly(meta['check_in_date'] ?? b['booking_date']);
      if (start == null) continue;

      DateTime? end = parseDateOnly(meta['check_out_date']);
      if (end == null || !end.isAfter(start)) {
        final rawNights = meta['nights_count'];
        final nights = rawNights is num
            ? rawNights.toInt()
            : int.tryParse(rawNights?.toString() ?? '') ?? 1;
        end = addDays(start, nights < 1 ? 1 : nights);
      }

      if (!target.isBefore(start) && target.isBefore(end)) {
        final rawRc = meta['rooms_count'];
        final rc = rawRc is num
            ? rawRc.toInt()
            : int.tryParse(rawRc?.toString() ?? '') ?? 1;
        totalBooked += rc < 1 ? 1 : rc;
      }
    }

    return totalBooked;
  }

  /// Remaining bookable units for [room] on a single [night].
  static int remainingUnitsForNight(
    Map<String, dynamic> room,
    DateTime night,
    List<Map<String, dynamic>> bookings, {
    String? excludeBookingId,
  }) {
    final total = effectiveUnitsCount(room);
    if (total <= 0) return 0;
    final blocked = blockedUnitsForNight(room, night, totalUnitsOverride: total);
    final booked = bookingUnitsForNight(
      room,
      night,
      bookings,
      excludeBookingId: excludeBookingId,
    );
    final rem = total - blocked - booked;
    return rem < 0 ? 0 : rem;
  }

  /// Minimum remaining bookable units across every night in `[checkIn, checkIn + nights)`.
  static int remainingUnitsForRange(
    Map<String, dynamic> room,
    DateTime checkIn,
    int nights,
    List<Map<String, dynamic>> bookings, {
    String? excludeBookingId,
  }) {
    final total = effectiveUnitsCount(room);
    if (total <= 0) return 0;
    final safeNights = nights < 1 ? 1 : nights;
    int minRem = total;
    for (int i = 0; i < safeNights; i++) {
      final d = addDays(checkIn, i);
      final rem = remainingUnitsForNight(
        room,
        d,
        bookings,
        excludeBookingId: excludeBookingId,
      );
      if (rem < minRem) minRem = rem;
      if (minRem <= 0) return 0;
    }
    return minRem;
  }

  /// Authoritative Stay subtotal calculation:
  /// Fri (`DateTime.friday`) & Sat (`DateTime.saturday`) use `weekend_rate`
  /// when > 0, otherwise `night_rate`, multiplied by [roomsCount].
  static double calculateStayTotal(
    Map<String, dynamic> room,
    DateTime checkIn,
    int nights, {
    int roomsCount = 1,
  }) {
    final safeNights = nights < 1 ? 1 : nights;
    final safeRooms = roomsCount < 1 ? 1 : roomsCount;
    final nightRate = _parseDouble(room['night_rate']);
    final weekendRate = _parseDouble(room['weekend_rate']);
    double total = 0.0;
    for (int i = 0; i < safeNights; i++) {
      final d = addDays(checkIn, i);
      final isWeekend =
          d.weekday == DateTime.friday || d.weekday == DateTime.saturday;
      total += (isWeekend && weekendRate > 0) ? weekendRate : nightRate;
    }
    return double.parse((total * safeRooms).toStringAsFixed(2));
  }

  /// Unified Security Deposit resolution:
  /// Prefers room-level `room['security_deposit']`, falls back to
  /// property-level `stayPolicies['security_deposit']`.
  static double resolveSecurityDeposit(
    Map<String, dynamic>? room,
    Map<String, dynamic>? stayPolicies,
  ) {
    final roomDep = _parseDouble(room?['security_deposit']);
    if (roomDep > 0) return roomDep;
    return _parseDouble(stayPolicies?['security_deposit']);
  }

  /// Selects up to [roomsCount] available physical units from `room['unit_list']`
  /// that are NOT in maintenance/cleaning AND NOT already assigned to any
  /// overlapping active booking on `[checkIn, checkIn + nights)`.
  static List<Map<String, dynamic>> selectAvailablePhysicalUnits(
    Map<String, dynamic> room,
    DateTime checkIn,
    int nights,
    int roomsCount,
    List<Map<String, dynamic>> bookings, {
    String? excludeBookingId,
  }) {
    final rawUnits = room['unit_list'];
    if (rawUnits is! List || rawUnits.isEmpty) return const [];

    final safeNights = nights < 1 ? 1 : nights;
    final safeRooms = roomsCount < 1 ? 1 : roomsCount;
    final roomId = (room['id'] ?? '').toString().trim().toLowerCase();
    final roomName = (room['name'] ?? '').toString().trim().toLowerCase();
    final rangeStart = DateTime(checkIn.year, checkIn.month, checkIn.day);
    final rangeEnd = addDays(rangeStart, safeNights);

    // Gather unit_nos already occupied by overlapping bookings
    final Set<String> occupiedUnitNos = {};
    for (final b in bookings) {
      if (excludeBookingId != null &&
          excludeBookingId.isNotEmpty &&
          (b['id']?.toString() ?? '') == excludeBookingId) {
        continue;
      }
      final st = (b['status'] ?? '').toString().trim().toLowerCase();
      if (st == 'cancelled' ||
          st == 'rejected' ||
          st == 'no_show' ||
          st == 'completed') {
        continue;
      }
      final rawMeta = b['booking_metadata'];
      if (rawMeta is! Map) continue;
      final meta = Map<String, dynamic>.from(rawMeta);
      final bRoomId = (meta['room_id'] ?? '').toString().trim().toLowerCase();
      final bRoomName =
          (meta['room_name'] ?? b['service_name'] ?? '').toString().trim().toLowerCase();
      final sameRoom = (bRoomId.isNotEmpty && bRoomId == roomId) ||
          (bRoomId.isEmpty && bRoomName.isNotEmpty && bRoomName == roomName);
      if (!sameRoom) continue;

      final bStart = parseDateOnly(meta['check_in_date'] ?? b['booking_date']);
      if (bStart == null) continue;
      DateTime? bEnd = parseDateOnly(meta['check_out_date']);
      if (bEnd == null || !bEnd.isAfter(bStart)) {
        final n = int.tryParse(meta['nights_count']?.toString() ?? '') ?? 1;
        bEnd = addDays(bStart, n < 1 ? 1 : n);
      }

      // Overlap check for [rangeStart, rangeEnd) vs [bStart, bEnd)
      if (rangeStart.isBefore(bEnd) && bStart.isBefore(rangeEnd)) {
        final assigned = meta['assigned_units'];
        if (assigned is List) {
          for (final a in assigned) {
            final uno = a is Map
                ? (a['unit_no'] ?? '').toString().trim().toLowerCase()
                : a.toString().trim().toLowerCase();
            if (uno.isNotEmpty) occupiedUnitNos.add(uno);
          }
        }
        final singleNo = (meta['checkin_room_no'] ?? '').toString().trim().toLowerCase();
        if (singleNo.isNotEmpty) occupiedUnitNos.add(singleNo);
      }
    }

    final available = <Map<String, dynamic>>[];
    for (final u in rawUnits) {
      if (u is! Map) continue;
      final map = Map<String, dynamic>.from(u);
      final st = (map['status'] ?? 'available').toString().trim().toLowerCase();
      if (st == 'maintenance' || st == 'cleaning' || st == 'inactive') continue;
      final uno = (map['unit_no'] ?? '').toString().trim().toLowerCase();
      if (uno.isNotEmpty && occupiedUnitNos.contains(uno)) continue;
      available.add(map);
      if (available.length >= safeRooms) break;
    }

    return available;
  }

  static double _parseDouble(dynamic raw) {
    if (raw == null) return 0.0;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString().trim()) ?? 0.0;
  }
}
