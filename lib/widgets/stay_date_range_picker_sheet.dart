import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';

/// Result returned when the user confirms a check-in / check-out date range.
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

/// Trivago Dark Mode + Trip.com Nightly Price Multi-Month Stay Date Range Picker.
/// - Clean edge-to-edge canvas with sticky weekday bar (`Mon .. Sun`).
/// - Vertical multi-month scroll (6 months) so cross-month stays take 2 taps.
/// - Seamless continuous range ribbon with crisp flat end caps (zero fuzzy glow).
/// - Clean faded past/unavailable dates (no strikethrough).
/// - Optional nightly rate displayed cleanly under each available date (Trip.com style).
class StayDateRangePickerSheet extends StatefulWidget {
  final DateTime initialCheckIn;
  final DateTime initialCheckOut;
  final double weekdayRate;
  final double weekendRate;
  final String checkInTime;
  final String checkOutTime;
  final Color accentColor;
  final Color accentSecondary;
  final Color accentSoft;
  final int monthsToShow;
  final int maxNights;

  const StayDateRangePickerSheet({
    super.key,
    required this.initialCheckIn,
    required this.initialCheckOut,
    required this.weekdayRate,
    required this.weekendRate,
    required this.checkInTime,
    required this.checkOutTime,
    required this.accentColor,
    required this.accentSecondary,
    required this.accentSoft,
    this.monthsToShow = 6,
    this.maxNights = 30,
  });

  static Future<StayDateRangeResult?> show(
    BuildContext context, {
    required DateTime initialCheckIn,
    required DateTime initialCheckOut,
    required double weekdayRate,
    required double weekendRate,
    required String checkInTime,
    required String checkOutTime,
    required Color accentColor,
    required Color accentSecondary,
    required Color accentSoft,
  }) {
    return showModalBottomSheet<StayDateRangeResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      builder: (_) => StayDateRangePickerSheet(
        initialCheckIn: initialCheckIn,
        initialCheckOut: initialCheckOut,
        weekdayRate: weekdayRate,
        weekendRate: weekendRate,
        checkInTime: checkInTime,
        checkOutTime: checkOutTime,
        accentColor: accentColor,
        accentSecondary: accentSecondary,
        accentSoft: accentSoft,
      ),
    );
  }

  @override
  State<StayDateRangePickerSheet> createState() => _StayDateRangePickerSheetState();
}

class _StayDateRangePickerSheetState extends State<StayDateRangePickerSheet> {
  late DateTime _today;
  late DateTime _startDate;
  DateTime? _endDate;
  late List<DateTime> _months;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    _startDate = DateTime(
      widget.initialCheckIn.year,
      widget.initialCheckIn.month,
      widget.initialCheckIn.day,
    );
    if (_startDate.isBefore(_today)) _startDate = _today;

    final initOut = DateTime(
      widget.initialCheckOut.year,
      widget.initialCheckOut.month,
      widget.initialCheckOut.day,
    );
    _endDate = initOut.isAfter(_startDate)
        ? initOut
        : _startDate.add(const Duration(days: 1));

    _months = List.generate(
      widget.monthsToShow,
      (i) => DateTime(_today.year, _today.month + i, 1),
    );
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
        // Start a fresh selection from tapped date
        _startDate = date;
        _endDate = null;
      } else {
        final diff = date.difference(_startDate).inDays;
        if (diff >= 1 && diff <= widget.maxNights) {
          _endDate = date;
        } else {
          // Tapped earlier or same day -> reset start date
          _startDate = date;
          _endDate = null;
        }
      }
    });
  }

  void _resetSelection() {
    HapticFeedback.lightImpact();
    setState(() {
      _startDate = _today;
      _endDate = _today.add(const Duration(days: 1));
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0A0C14) : Colors.white;
    final headerBg = isDark ? const Color(0xFF0E111D) : const Color(0xFFF8FAFC);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);

    final locale = context.locale.languageCode;
    final weekdays = locale == 'ms'
        ? const ['Isn', 'Sel', 'Rab', 'Kha', 'Jum', 'Sab', 'Aha']
        : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final bool showPrices = widget.weekdayRate > 0;
    final bool canConfirm = _endDate != null && _nightsCount >= 1;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.90,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: dividerColor)),
      ),
      child: Column(
        children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(100),
              ),
            ),
          ),

          // Top Bar: Close | Select Dates | Reset
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 14, 10),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: textPrimary,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'booking.stay_dates_title'.tr(),
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _resetSelection,
                  style: TextButton.styleFrom(
                    foregroundColor: isDark ? widget.accentSoft : widget.accentSecondary,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  child: Text(
                    'booking.stay_reset_dates'.tr(),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

          // Sticky Weekday Header (Trivago / Agoda / Trip.com style)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(
                top: BorderSide(color: dividerColor),
                bottom: BorderSide(color: dividerColor),
              ),
            ),
            child: Row(
              children: List.generate(7, (i) {
                final isWeekendCol = i == 5 || i == 6;
                return Expanded(
                  child: Center(
                    child: Text(
                      weekdays[i],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isWeekendCol
                            ? (isDark ? widget.accentSoft : widget.accentColor)
                            : textSecondary,
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),

          // Multi-Month Vertical Scrollable Calendar
          Expanded(
            child: ListView.builder(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 24),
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

          // Price note strip (Trip.com style)
          if (showPrices)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
              decoration: BoxDecoration(
                color: headerBg,
                border: Border(top: BorderSide(color: dividerColor)),
              ),
              child: Text(
                'booking.stay_approx_prices_note'.tr(),
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),

          // Sticky Footer (Trivago + Agoda + Trip.com hybrid)
          Container(
            padding: EdgeInsets.fromLTRB(18, 14, 18, bottomPad > 0 ? bottomPad + 10 : 16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0E111D) : Colors.white,
              border: Border(top: BorderSide(color: dividerColor)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    // Check-in summary
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'booking.stay_checkin_label'.tr(),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            DateFormat('EEE, d MMM').format(_startDate),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowRight02,
                        color: textSecondary,
                        size: 18,
                      ),
                    ),
                    // Check-out summary
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'booking.stay_checkout_label'.tr(),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 11,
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
                              color: _endDate != null
                                  ? textPrimary
                                  : (isDark ? widget.accentSoft : widget.accentColor),
                              fontSize: _endDate != null ? 14.5 : 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: canConfirm
                        ? () {
                            Navigator.of(context).pop(
                              StayDateRangeResult(
                                checkIn: _startDate,
                                checkOut: _endDate!,
                                nights: _nightsCount,
                              ),
                            );
                          }
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: widget.accentColor,
                      disabledBackgroundColor: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.08),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: textSecondary,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      canConfirm
                          ? 'booking.stay_confirm_nights'.tr(
                              args: ['booking.nights_unit'.tr(args: ['$_nightsCount'])],
                            )
                          : 'booking.stay_tap_checkout_hint'.tr(),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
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

  Widget _buildMonthSection({
    required DateTime monthDate,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required bool showPrices,
  }) {
    final daysInMonth = DateUtils.getDaysInMonth(monthDate.year, monthDate.month);
    final firstWeekday = DateTime(monthDate.year, monthDate.month, 1).weekday; // 1=Mon..7=Sun
    final totalCells = daysInMonth + firstWeekday - 1;
    final monthTitle = DateFormat('MMMM yyyy').format(monthDate);
    final rangeBandColor = widget.accentColor.withValues(alpha: isDark ? 0.24 : 0.14);

    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 12),
            child: Text(
              monthTitle,
              style: TextStyle(
                color: textPrimary,
                fontSize: 16,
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
              mainAxisSpacing: 8,
              crossAxisSpacing: 0,
              childAspectRatio: showPrices ? 0.90 : 1.08,
            ),
            itemBuilder: (ctx, idx) {
              if (idx < firstWeekday - 1) return const SizedBox.shrink();
              final day = idx - (firstWeekday - 1) + 1;
              final col = idx % 7; // 0 = Mon, 6 = Sun
              final date = DateTime(monthDate.year, monthDate.month, day);
              final isPast = date.isBefore(_today);
              final isToday = date == _today;
              final hasRange = _endDate != null && _nightsCount >= 1;
              final isStart = date == _startDate;
              final isEnd = hasRange && date == _endDate;
              final isInRange =
                  hasRange && date.isAfter(_startDate) && date.isBefore(_endDate!);
              final isEndpoint = isStart || isEnd;
              final isWeekendDay = col == 5 || col == 6;

              final rate = showPrices ? _rateForDate(date) : 0.0;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isPast ? null : () => _onTapDate(date),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Seamless continuous range ribbon (zero gap, crisp flat style)
                    if (isInRange)
                      Positioned.fill(
                        top: 2,
                        bottom: 2,
                        child: Container(
                          decoration: BoxDecoration(
                            color: rangeBandColor,
                            borderRadius: BorderRadius.horizontal(
                              left: col == 0 ? const Radius.circular(12) : Radius.zero,
                              right: col == 6 ? const Radius.circular(12) : Radius.zero,
                            ),
                          ),
                        ),
                      )
                    else if (hasRange && isStart && col < 6)
                      Positioned(
                        top: 2,
                        bottom: 2,
                        right: 0,
                        left: 16,
                        child: Container(color: rangeBandColor),
                      )
                    else if (hasRange && isEnd && col > 0)
                      Positioned(
                        top: 2,
                        bottom: 2,
                        left: 0,
                        right: 16,
                        child: Container(color: rangeBandColor),
                      ),

                    // Crisp solid endpoint cap (Trivago / Trip.com style — zero neon blur)
                    Container(
                      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                      decoration: BoxDecoration(
                        color: isEndpoint
                            ? widget.accentColor
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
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
                                fontSize: 14,
                                fontWeight: isEndpoint || isInRange || isToday
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: isEndpoint
                                    ? Colors.white
                                    : (isPast
                                        ? (isDark ? Colors.white24 : Colors.black26)
                                        : (isInRange
                                            ? (isDark ? widget.accentSoft : widget.accentSecondary)
                                            : (isWeekendDay
                                                ? (isDark ? widget.accentSoft : widget.accentColor)
                                                : textPrimary))),
                              ),
                            ),
                            if (showPrices && !isPast && rate > 0) ...[
                              const SizedBox(height: 1),
                              Text(
                                _fmtCompactPrice(rate),
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: isEndpoint ? FontWeight.w700 : FontWeight.w500,
                                  color: isEndpoint
                                      ? Colors.white.withValues(alpha: 0.9)
                                      : textSecondary,
                                ),
                              ),
                            ],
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
