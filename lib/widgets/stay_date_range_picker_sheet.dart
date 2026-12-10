import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';

/// Result returned when the user selects a check-in / check-out date range.
class StayDateRangeResult {
  final DateTime checkIn;
  final DateTime checkOut;
  final int nights;

  const StayDateRangeResult({
    required this.checkIn,
    required this.checkOut,
    required this.nights,
  });
}

/// Airbnb-style Compact Scrollable Multi-Month Calendar Card (Ngam Glass Edition).
/// - Fits ~1 month neatly inside a sleek rounded card, with smooth vertical scroll
///   across 6 months right inside the card.
/// - Sticky weekday header (`Mon .. Sun` / `Isn .. Aha`).
/// - Seamless continuous range ribbon with crisp circular end caps (zero neon blur).
/// - Clean faded past dates (no strikethrough) + Trip.com nightly rate under each date.
/// - Integrated Check-in -> Nights -> Check-out footer strip inside the card.
class StayScrollableCalendarCard extends StatefulWidget {
  final DateTime checkIn;
  final DateTime checkOut;
  final double weekdayRate;
  final double weekendRate;
  final String checkInTime;
  final String checkOutTime;
  final Color accentColor;
  final Color accentSecondary;
  final Color accentSoft;
  final bool showAvailabilityBadge;
  final bool isAvailable;
  final int monthsToShow;
  final int maxNights;
  final ValueChanged<StayDateRangeResult> onRangeChanged;

  const StayScrollableCalendarCard({
    super.key,
    required this.checkIn,
    required this.checkOut,
    required this.weekdayRate,
    required this.weekendRate,
    required this.checkInTime,
    required this.checkOutTime,
    required this.accentColor,
    required this.accentSecondary,
    required this.accentSoft,
    required this.onRangeChanged,
    this.showAvailabilityBadge = false,
    this.isAvailable = true,
    this.monthsToShow = 6,
    this.maxNights = 30,
  });

  @override
  State<StayScrollableCalendarCard> createState() =>
      _StayScrollableCalendarCardState();
}

class _StayScrollableCalendarCardState extends State<StayScrollableCalendarCard> {
  late DateTime _today;
  late DateTime _startDate;
  DateTime? _endDate;
  late List<DateTime> _months;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    _syncFromWidget();
    _months = List.generate(
      widget.monthsToShow,
      (i) => DateTime(_today.year, _today.month + i, 1),
    );
  }

  @override
  void didUpdateWidget(covariant StayScrollableCalendarCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.checkIn != widget.checkIn ||
        oldWidget.checkOut != widget.checkOut) {
      if (_endDate != null) {
        _syncFromWidget();
      }
    }
  }

  void _syncFromWidget() {
    _startDate = DateTime(
      widget.checkIn.year,
      widget.checkIn.month,
      widget.checkIn.day,
    );
    if (_startDate.isBefore(_today)) _startDate = _today;
    final out = DateTime(
      widget.checkOut.year,
      widget.checkOut.month,
      widget.checkOut.day,
    );
    _endDate = out.isAfter(_startDate)
        ? out
        : _startDate.add(const Duration(days: 1));
  }

  int get _nightsCount {
    if (_endDate == null) return 0;
    return _endDate!.difference(_startDate).inDays;
  }

  double _rateForDate(DateTime date) {
    final isWeekend =
        date.weekday == DateTime.friday || date.weekday == DateTime.saturday;
    if (isWeekend && widget.weekendRate > 0) return widget.weekendRate;
    return widget.weekdayRate;
  }

  String _fmtCompactPrice(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(0);

  void _onTapDate(DateTime date) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_endDate != null) {
        _startDate = date;
        _endDate = null;
      } else {
        final diff = date.difference(_startDate).inDays;
        if (diff >= 1 && diff <= widget.maxNights) {
          _endDate = date;
          widget.onRangeChanged(
            StayDateRangeResult(
              checkIn: _startDate,
              checkOut: _endDate!,
              nights: diff,
            ),
          );
        } else {
          _startDate = date;
          _endDate = null;
        }
      }
    });
  }

  void _resetSelection() {
    HapticFeedback.lightImpact();
    final nextDay = _today.add(const Duration(days: 1));
    setState(() {
      _startDate = _today;
      _endDate = nextDay;
    });
    widget.onRangeChanged(
      StayDateRangeResult(checkIn: _today, checkOut: nextDay, nights: 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF131624) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.black.withValues(alpha: 0.08);
    final softAccent = isDark ? widget.accentSoft : widget.accentSecondary;

    final locale = context.locale.languageCode;
    final weekdays = locale == 'ms'
        ? const ['I', 'S', 'R', 'K', 'J', 'S', 'A']
        : const ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final bool showPrices = widget.weekdayRate > 0;
    final Color statusColor =
        widget.isAvailable ? const Color(0xFF10B981) : const Color(0xFFEF4444);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.07),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. Card Header: Title + Availability + Reset
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: widget.accentColor.withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCalendar03,
                    size: 16,
                    color: widget.accentColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'booking.stay_dates_title'.tr(),
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        _endDate == null
                            ? 'booking.stay_tap_checkout_hint'.tr()
                            : 'booking.stay_date_range_sub'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _endDate == null ? softAccent : textSecondary,
                          fontSize: 11,
                          fontWeight:
                              _endDate == null ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.showAvailabilityBadge) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.35),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        HugeIcon(
                          icon: widget.isAvailable
                              ? HugeIcons.strokeRoundedCheckmarkCircle02
                              : HugeIcons.strokeRoundedCancelCircle,
                          size: 11.5,
                          color: statusColor,
                        ),
                        const SizedBox(width: 3.5),
                        Text(
                          widget.isAvailable
                              ? 'booking.stay_dates_available'.tr()
                              : 'booking.stay_dates_full_badge'.tr(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                TextButton(
                  onPressed: _resetSelection,
                  style: TextButton.styleFrom(
                    foregroundColor: softAccent,
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'booking.stay_reset_dates'.tr(),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

          // 2. Sticky Weekday Strip inside card (Airbnb style)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: List.generate(7, (i) {
                final isWeekendCol = i == 5 || i == 6;
                return Expanded(
                  child: Center(
                    child: Text(
                      weekdays[i],
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isWeekendCol ? softAccent : textSecondary,
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          Divider(height: 1, color: borderColor),

          // 3. Compact Scrollable Multi-Month Viewport (fits ~1 month cleanly, scroll smoothly for next months)
          SizedBox(
            height: showPrices ? 316 : 292,
            child: ListView.builder(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
              itemCount: _months.length,
              itemBuilder: (ctx, monthIdx) {
                return _buildMonthSection(
                  monthDate: _months[monthIdx],
                  isDark: isDark,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  showPrices: showPrices,
                );
              },
            ),
          ),

          // 4. Compact Check-in -> Nights -> Check-out Footer Strip inside card
          Container(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.03)
                  : const Color(0xFFF8FAFC),
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(25)),
              border: Border(top: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${'booking.stay_checkin_label'.tr()} • ${widget.checkInTime}',
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        DateFormat('EEE, d MMM').format(_startDate),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: widget.accentColor.withValues(alpha: isDark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    _endDate != null
                        ? 'booking.nights_unit'.tr(args: ['$_nightsCount'])
                        : '...',
                    style: TextStyle(
                      color: softAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${'booking.stay_checkout_label'.tr()} • ${widget.checkOutTime}',
                        style: TextStyle(
                          color: textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _endDate != null
                            ? DateFormat('EEE, d MMM').format(_endDate!)
                            : 'booking.stay_tap_checkout_hint'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _endDate != null ? textPrimary : softAccent,
                          fontSize: _endDate != null ? 13.5 : 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMonthSection({
    required DateTime monthDate,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required bool showPrices,
  }) {
    final daysInMonth = DateUtils.getDaysInMonth(monthDate.year, monthDate.month);
    final firstWeekday = DateTime(monthDate.year, monthDate.month, 1).weekday;
    final totalCells = daysInMonth + firstWeekday - 1;
    final monthTitle = DateFormat('MMMM yyyy').format(monthDate);
    final rangeBandColor = widget.accentColor.withValues(alpha: isDark ? 0.24 : 0.14);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 10),
            child: Text(
              monthTitle,
              style: TextStyle(
                color: textPrimary,
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 3,
              crossAxisSpacing: 0,
              mainAxisExtent: showPrices ? 40 : 36,
            ),
            itemBuilder: (ctx, idx) {
              if (idx < firstWeekday - 1) return const SizedBox.shrink();
              final day = idx - (firstWeekday - 1) + 1;
              final col = idx % 7;
              final date = DateTime(monthDate.year, monthDate.month, day);
              final isPast = date.isBefore(_today);
              final isToday = date == _today;
              final hasRange = _endDate != null && _nightsCount >= 1;
              final isStart = date == _startDate;
              final isEnd = hasRange && date == _endDate;
              final isInRange =
                  hasRange && date.isAfter(_startDate) && date.isBefore(_endDate!);
              final isEndpoint = isStart || isEnd;
              final rate = showPrices ? _rateForDate(date) : 0.0;
              final double pillSize = showPrices ? 36 : 34;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isPast ? null : () => _onTapDate(date),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Seamless continuous range ribbon (exact same height as endpoint circle)
                    if (isInRange)
                      Container(
                        height: pillSize,
                        decoration: BoxDecoration(
                          color: rangeBandColor,
                          borderRadius: BorderRadius.horizontal(
                            left: col == 0 ? Radius.circular(pillSize / 2) : Radius.zero,
                            right: col == 6 ? Radius.circular(pillSize / 2) : Radius.zero,
                          ),
                        ),
                      )
                    else if (hasRange && isStart && col < 6)
                      Align(
                        alignment: Alignment.centerRight,
                        child: FractionallySizedBox(
                          widthFactor: 0.5,
                          child: Container(
                            height: pillSize,
                            color: rangeBandColor,
                          ),
                        ),
                      )
                    else if (hasRange && isEnd && col > 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: 0.5,
                          child: Container(
                            height: pillSize,
                            color: rangeBandColor,
                          ),
                        ),
                      ),

                    // Crisp solid circular/pill endpoint (Airbnb style — zero neon blur)
                    Container(
                      width: pillSize,
                      height: pillSize,
                      decoration: BoxDecoration(
                        color: isEndpoint ? widget.accentColor : Colors.transparent,
                        shape: BoxShape.circle,
                        border: !isEndpoint && isToday
                            ? Border.all(
                                color: widget.accentColor.withValues(alpha: 0.55),
                                width: 1.2,
                              )
                            : null,
                      ),
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '$day',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isEndpoint || isInRange || isToday
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: isEndpoint
                                    ? Colors.white
                                    : (isPast
                                        ? (isDark ? Colors.white24 : Colors.black26)
                                        : (isInRange
                                            ? (isDark ? widget.accentSoft : widget.accentSecondary)
                                            : textPrimary)),
                              ),
                            ),
                            if (showPrices && !isPast && rate > 0)
                              Text(
                                _fmtCompactPrice(rate),
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 8.5,
                                  height: 1.05,
                                  fontWeight: isEndpoint ? FontWeight.w700 : FontWeight.w500,
                                  color: isEndpoint
                                      ? Colors.white.withValues(alpha: 0.88)
                                      : textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
