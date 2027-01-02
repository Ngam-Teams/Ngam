import 'dart:async';
import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'order_status_tracker_screen.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/ngam_switch.dart';
import 'qr_scanner_screen.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ngam/widgets/glass_box.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/product_model.dart';
import '../../services/chip_payment_service.dart';
import '../../services/easyparcel_customer_service.dart';
import '../../services/ngam_coins_service.dart';
import '../../services/store_membership_service.dart';
import '../../services/voucher_service.dart';
import '../../utils/business_industry_helper.dart';
import '../../utils/ngam_ref.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/hold_repeat_button.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/customer_payment_modal.dart';
import '../../widgets/ngam_coins_checkout_card.dart';
import '../../widgets/voucher_selection_sheet.dart';

// ============================================================
// CartItem Model
// ============================================================
class CartItem {
  final ProductModel product;
  int quantity;
  String? selectedOption;
  String? itemNote;
  double optionExtraPrice;
  int packQty;

  CartItem({
    required this.product,
    this.quantity = 1,
    this.selectedOption,
    this.itemNote,
    this.optionExtraPrice = 0.0,
    this.packQty = 1,
  });

  double get unitPriceWithOption => product.price + optionExtraPrice;
  double get totalPrice => unitPriceWithOption * quantity;

  String get formattedProductName {
    final parts = <String>[];
    if (selectedOption != null && selectedOption!.trim().isNotEmpty) {
      parts.add(selectedOption!.trim());
    }
    if (itemNote != null && itemNote!.trim().isNotEmpty) {
      parts.add(itemNote!.trim());
    }
    if (parts.isEmpty) return product.name;
    return '${product.name} (${parts.join(' • ')})';
  }
}

// ============================================================
// StoreCartView — Shopping Cart & Checkout Screen
// ============================================================
class StoreCartView extends StatefulWidget {
  final Map<String, dynamic> shop;
  final List<CartItem> cartItems;
  final String? tableNumber;
  final String? promoCode;
  final bool isStoreOpen;
  final String? storeStatusText;
  final bool isHoliday;
  final Function(ProductModel product, int delta)? onUpdateQuantity;
  final VoidCallback? onClearCart;

  const StoreCartView({
    super.key,
    required this.shop,
    required this.cartItems,
    this.tableNumber,
    this.promoCode,
    this.isStoreOpen = true,
    this.storeStatusText,
    this.isHoliday = false,
    this.onUpdateQuantity,
    this.onClearCart,
  });

  @override
  State<StoreCartView> createState() => _StoreCartViewState();
}

class _StoreCartViewState extends State<StoreCartView> {
  late List<CartItem> _items;
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _voucherController = TextEditingController();
  final TextEditingController _tableController = TextEditingController();
  int _fulfillmentMode = 0; // 0: Self-Pickup, 1: Dine-in (F&B), 3: Delivery
  final bool _bungkusChooseTime = true; // Always Choose Date & Time (no immediate "Now" option)
  bool _userPickedFulfillment = false;
  String _selectedPickupTime = '30 minit lagi';
  String _selectedPickupDate = 'Hari Ini';
  DateTime? _customSelectedDate;
  TimeOfDay? _customSelectedTime;
  final TextEditingController _deliveryAddressController = TextEditingController();
  bool _voucherApplied = false;
  bool _isApplyingVoucher = false;
  bool _userDismissedVoucher = false;
  double _discountAmount = 0.0;
  Map<String, dynamic>? _voucher;
  bool _useNgamCoins = false;
  bool _isProcessing = false;
  bool _checkoutInFlight = false;
  String? _activeDraftOrderId;
  String? _activeDraftSignature;
  bool _isPreOrder = false;
  String _selectedPaymentMethod =
      ChipPaymentService.onlinePaymentEnabled ? 'duitnow' : 'cash'; // 'duitnow', 'fpx_card', 'cash'
  String? _syncedShopName;
  String? _syncedBusinessIndustry;
  Map<String, dynamic>? _syncedOperatingHours;

  // Shopee-style EasyParcel Live Courier Selection State
  Timer? _epRateDebounce;
  bool _epChecked = false;
  bool _epEnabled = false;
  bool _epLoadingRates = false;
  bool _epNeedsPostcode = false;
  bool _epShowAllCouriers = false;
  String _epCheckoutMode = 'customer_choice';
  String _epSortMode = 'recommended'; // 'recommended' | 'cheapest' | 'fastest'
  String? _epRateError;
  String _lastQueriedPostcode = '';
  List<CustomerCourierRate> _epRates = [];
  CustomerCourierRate? _selectedCourier;

  StoreOrderContext get _orderContext {
    final granularType = (_effectiveOperatingHours?['business_type'] ??
            widget.shop['business_type'])
        ?.toString();
    final industry = (_syncedBusinessIndustry ??
            widget.shop['business_industry'])
        ?.toString();
    final category =
        (widget.shop['category'] ?? widget.shop['type'])?.toString();
    return BusinessIndustryHelper.resolve(
      granularType: granularType,
      industry: industry,
      category: category,
      shopName: _shopName,
      hasTableNumber:
          widget.tableNumber != null && widget.tableNumber!.trim().isNotEmpty,
    );
  }

  bool get _isFnbBusiness => _orderContext == StoreOrderContext.fnb;

  String? get _effectiveTableNumber {
    final t = _tableController.text.trim();
    return t.isNotEmpty ? t : null;
  }

  Map<String, dynamic>? get _effectiveOperatingHours {
    if (_syncedOperatingHours != null) return _syncedOperatingHours;
    final raw = widget.shop['operating_hours'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  String get _shopName {
    if (_syncedShopName != null && _syncedShopName!.trim().isNotEmpty) {
      return _syncedShopName!.trim();
    }
    for (final key in ['business_name', 'trading_name', 'shop_name', 'name', 'title']) {
      final val = widget.shop[key]?.toString().trim() ?? '';
      if (val.isNotEmpty &&
          val.toLowerCase() != 'kedai ngam' &&
          val.toLowerCase() != 'store' &&
          val.toLowerCase() != 'kedai') {
        return val;
      }
    }
    final fallback = (widget.shop['business_name'] ?? widget.shop['name'])?.toString().trim() ?? '';
    return fallback.isNotEmpty ? fallback : 'Kedai Pilihan';
  }

  void _reconcileFulfillmentForIndustry() {
    if (!_isFnbBusiness && _fulfillmentMode == 1) {
      _fulfillmentMode = 0;
    }
    if (_fulfillmentMode == 2) {
      _fulfillmentMode = 0;
    }
  }

  String get _resolvedShopId =>
      (widget.shop['id'] ?? widget.shop['business_id'] ?? widget.shop['shop_id'] ?? '').toString().trim();

  Future<void> _syncShopDetails() async {
    final shopId = _resolvedShopId;
    if (shopId.length < 20) return;

    try {
      final row = await Supabase.instance.client
          .from('businesses')
          .select('business_name, business_industry')
          .eq('id', shopId)
          .maybeSingle();
      if (row != null && mounted) {
        final fetchedName = row['business_name']?.toString().trim() ?? '';
        final fetchedIndustry = row['business_industry']?.toString().trim() ?? '';
        final current = _shopName;
        final shouldUpdateName = fetchedName.isNotEmpty &&
            (current == 'Kedai Pilihan' || current == 'Kedai Ngam' || current == 'Store');
        final shouldUpdateIndustry = fetchedIndustry.isNotEmpty &&
            _syncedBusinessIndustry != fetchedIndustry;
        if (shouldUpdateName || shouldUpdateIndustry) {
          setState(() {
            if (shouldUpdateName) _syncedShopName = fetchedName;
            if (shouldUpdateIndustry) _syncedBusinessIndustry = fetchedIndustry;
            _reconcileFulfillmentForIndustry();
          });
        }
      }
    } catch (_) {}

    try {
      final settings = await Supabase.instance.client
          .from('business_settings')
          .select('operating_hours')
          .eq('business_id', shopId)
          .maybeSingle();
      if (settings != null && settings['operating_hours'] is Map && mounted) {
        final opMap = Map<String, dynamic>.from(settings['operating_hours'] as Map);
        final shippingOn = opMap['shipping_enabled'] == true;
        if (shippingOn) {
          EasyParcelCustomerService.cacheShippingEnabled(shopId, true);
        }
        setState(() {
          _syncedOperatingHours = opMap;
          if (shippingOn) {
            _epEnabled = true;
            if (!_isFnbBusiness && !_userPickedFulfillment) {
              _fulfillmentMode = 3;
            }
          }
          _reconcileFulfillmentForIndustry();
          _syncDefaultSlotForSelectedDate();
        });
      }
    } catch (_) {}
  }

  DateTime get _selectedDateObject {
    final now = DateTime.now();
    if (_selectedPickupDate == 'Hari Ini') {
      return DateTime(now.year, now.month, now.day);
    }
    if (_selectedPickupDate == 'Esok') {
      final tmr = now.add(const Duration(days: 1));
      return DateTime(tmr.year, tmr.month, tmr.day);
    }
    if (_customSelectedDate != null) {
      return DateTime(_customSelectedDate!.year, _customSelectedDate!.month, _customSelectedDate!.day);
    }
    return DateTime(now.year, now.month, now.day);
  }

  TimeOfDay _parseTimeOfDay(String? str, TimeOfDay fallback) {
    if (str == null || !str.contains(':')) return fallback;
    final parts = str.split(':');
    final h = int.tryParse(parts[0].trim()) ?? fallback.hour;
    final m = parts.length > 1 ? (int.tryParse(parts[1].trim().split(' ').first) ?? fallback.minute) : fallback.minute;
    return TimeOfDay(hour: h.clamp(0, 23), minute: m.clamp(0, 59));
  }

  String _formatTimeOfDay(TimeOfDay t) {
    final period = t.hour >= 12 ? 'PM' : 'AM';
    int h = t.hour % 12;
    if (h == 0) h = 12;
    return '${h.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $period';
  }

  ({bool isOpen, TimeOfDay openTime, TimeOfDay closeTime, String? closedReason}) _getScheduleForDate(DateTime date) {
    final oh = _effectiveOperatingHours;
    TimeOfDay defaultOpen = TimeOfDay(
      hour: (widget.shop['openHour'] as num?)?.toInt() ?? 9,
      minute: (widget.shop['openMinute'] as num?)?.toInt() ?? 0,
    );
    TimeOfDay defaultClose = TimeOfDay(
      hour: (widget.shop['closeHour'] as num?)?.toInt() ?? 22,
      minute: (widget.shop['closeMinute'] as num?)?.toInt() ?? 0,
    );

    if (oh != null) {
      defaultOpen = _parseTimeOfDay(oh['open_time']?.toString(), defaultOpen);
      defaultClose = _parseTimeOfDay(oh['close_time']?.toString(), defaultClose);

      final specialHolidays = oh['special_holidays'];
      if (specialHolidays is List) {
        final dateStr =
            '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        for (final h in specialHolidays) {
          if (h is Map && h['date']?.toString().trim() == dateStr) {
            final bool isClosed = h['isClosed'] != false && h['is_closed'] != false;
            if (isClosed) {
              return (
                isOpen: false,
                openTime: defaultOpen,
                closeTime: defaultClose,
                closedReason: h['name']?.toString() ?? 'Cuti Umum / Cuti Kedai',
              );
            }
          }
        }
      }

      final weekly = oh['weekly_schedule'];
      if (weekly is List && weekly.isNotEmpty) {
        const daysEn = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
        final targetDay = daysEn[date.weekday - 1];
        Map<String, dynamic>? dayEntry;
        for (final item in weekly) {
          if (item is Map) {
            final dName = (item['day'] ?? item['name'] ?? '').toString().trim().toLowerCase();
            final dIdx = (item['day_index'] ?? item['weekday']) as num?;
            if (dName == targetDay || dName.startsWith(targetDay.substring(0, 3)) || (dIdx != null && dIdx.toInt() == date.weekday - 1)) {
              dayEntry = Map<String, dynamic>.from(item);
              break;
            }
          }
        }
        if (dayEntry != null) {
          final bool dayOpen = dayEntry['is_open'] != false && dayEntry['isOpen'] != false && dayEntry['is_closed'] != true;
          final oTime = _parseTimeOfDay((dayEntry['open_time'] ?? dayEntry['openTime'])?.toString(), defaultOpen);
          final cTime = _parseTimeOfDay((dayEntry['close_time'] ?? dayEntry['closeTime'])?.toString(), defaultClose);
          if (!dayOpen) {
            return (
              isOpen: false,
              openTime: oTime,
              closeTime: cTime,
              closedReason: 'Hari Tutup Rasmi',
            );
          }
          return (isOpen: true, openTime: oTime, closeTime: cTime, closedReason: null);
        }
      }
    }

    return (isOpen: true, openTime: defaultOpen, closeTime: defaultClose, closedReason: null);
  }

  List<String> _getAvailableSlotsForDate(DateTime date, {bool isBungkus = false}) {
    final sched = _getScheduleForDate(date);
    if (!sched.isOpen) return [];

    final now = DateTime.now();
    final bool isToday = date.year == now.year && date.month == now.month && date.day == now.day;

    final int openMins = sched.openTime.hour * 60 + sched.openTime.minute;
    int closeMins = sched.closeTime.hour * 60 + sched.closeTime.minute;
    if (closeMins <= openMins) closeMins += 24 * 60;

    if (isToday) {
      final int nowMins = now.hour * 60 + now.minute;
      if (nowMins + 15 >= closeMins) {
        return [];
      }
      final slots = <String>[];
      const offsets = [
        (mins: 30, label: '30 minit lagi'),
        (mins: 45, label: '45 minit lagi'),
        (mins: 60, label: '1 jam lagi'),
        (mins: 90, label: '1 jam 30 min'),
        (mins: 120, label: '2 jam lagi'),
      ];
      for (final off in offsets) {
        final target = nowMins + off.mins;
        if (target >= openMins && target <= closeMins - 5) {
          slots.add(off.label);
        }
      }
      // If store opens later today, generate slots starting from openMins + 30 min prep buffer
      if (nowMins < openMins) {
        for (int m = openMins + 30; m <= closeMins - 15 && slots.length < 6; m += 60) {
          final h = (m ~/ 60) % 24;
          final min = m % 60;
          slots.add(_formatTimeOfDay(TimeOfDay(hour: h, minute: min)));
        }
      }
      return slots;
    } else {
      final slots = <String>[];
      for (int m = openMins + 30; m <= closeMins - 15 && slots.length < 8; m += 60) {
        final h = (m ~/ 60) % 24;
        final min = m % 60;
        slots.add(_formatTimeOfDay(TimeOfDay(hour: h, minute: min)));
      }
      return slots;
    }
  }

  void _syncDefaultSlotForSelectedDate() {
    final date = _selectedDateObject;
    final slots = _getAvailableSlotsForDate(date, isBungkus: _fulfillmentMode == 0);
    if (slots.isNotEmpty) {
      if (!slots.contains(_selectedPickupTime)) {
        _selectedPickupTime = slots.first;
      }
    } else if (_fulfillmentMode == 0 && _selectedPickupDate == 'Hari Ini') {
      // Auto-switch to Tomorrow if today's operating hours already ended
      _selectedPickupDate = 'Esok';
      final tmrSlots = _getAvailableSlotsForDate(DateTime.now().add(const Duration(days: 1)));
      if (tmrSlots.isNotEmpty) {
        _selectedPickupTime = tmrSlots.first;
      }
    }
  }

  Future<void> _scanTableQr() async {
    final scanned = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QRScannerScreen()),
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) return;

    final raw = scanned.trim();
    String? extracted;
    final uri = Uri.tryParse(raw);
    if (uri != null && (uri.queryParameters.containsKey('table') || uri.queryParameters.containsKey('meja'))) {
      extracted = uri.queryParameters['table'] ?? uri.queryParameters['meja'];
    } else if (raw.toUpperCase().startsWith('MEJA:') || raw.toUpperCase().startsWith('TABLE:')) {
      extracted = raw.split(':').last.trim();
    } else if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      extracted = raw;
    }

    if (extracted != null && extracted.trim().isNotEmpty) {
      setState(() {
        _tableController.text = extracted!.trim();
      });
      showGlassToast(context, 'cart.table_linked_toast'.tr(args: [extracted.trim()]));
    } else {
      showGlassToast(context, 'cart.table_qr_invalid'.tr(), isError: true);
    }
  }

  Future<void> _showWheelDatePicker(bool isDark, Color textPrimary) async {
    final now = DateTime.now();
    final minDate = DateTime(now.year, now.month, now.day);
    final maxDate = minDate.add(const Duration(days: 30));
    DateTime tempDate = _customSelectedDate ?? minDate;
    if (tempDate.isBefore(minDate)) tempDate = minDate;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      elevation: 0,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        child: SizedBox(
          height: 330,
          child: Stack(
            children: [
              Positioned.fill(
                child: GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 32.0),
                  settings: LiquidGlassSettings(
                    thickness: 0.1,
                    blur: 20.0,
                    glassColor: Colors.transparent,
                    lightAngle: 45.0,
                    lightIntensity: 0.1,
                    ambientStrength: 1.0,
                    saturation: 1.0,
                    chromaticAberration: 0.0,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.black.withValues(alpha: 0.30)
                          : Colors.white.withValues(alpha: 0.45),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                      border: Border(
                        top: BorderSide(
                          color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.65),
                          width: 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Column(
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
                            setState(() {
                              _customSelectedDate = minDate;
                              _selectedPickupDate = 'Hari Ini';
                              _syncDefaultSlotForSelectedDate();
                            });
                            Navigator.pop(ctx);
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
                            setState(() {
                              _customSelectedDate = tempDate;
                              if (tempDate.year == minDate.year && tempDate.month == minDate.month && tempDate.day == minDate.day) {
                                _selectedPickupDate = 'Hari Ini';
                              } else {
                                final tmr = minDate.add(const Duration(days: 1));
                                if (tempDate.year == tmr.year && tempDate.month == tmr.month && tempDate.day == tmr.day) {
                                  _selectedPickupDate = 'Esok';
                                } else {
                                  _selectedPickupDate = '${tempDate.day}/${tempDate.month}/${tempDate.year}';
                                }
                              }
                              _syncDefaultSlotForSelectedDate();
                            });
                            Navigator.pop(ctx);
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
                          dateTimePickerTextStyle: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w600),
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
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showWheelTimePicker(bool isDark, Color textPrimary) async {
    final targetDate = _fulfillmentMode == 0 ? DateTime.now() : _selectedDateObject;
    final sched = _getScheduleForDate(targetDate);
    if (!sched.isOpen) {
      showGlassToast(
        context,
        'cart.closed_on_selected_date'.tr(args: [sched.closedReason ?? 'Tutup']),
        isError: true,
      );
      return;
    }

    final now = DateTime.now();
    final bool isToday = targetDate.year == now.year && targetDate.month == now.month && targetDate.day == now.day;
    final int openMins = sched.openTime.hour * 60 + sched.openTime.minute;
    int closeMins = sched.closeTime.hour * 60 + sched.closeTime.minute;
    if (closeMins <= openMins) closeMins += 24 * 60;

    // Safe preparation period: minimum +15 minutes from now (rounded up to 5-min step)
    const int safePrepBufferMins = 15;
    int earliestMins = openMins + safePrepBufferMins;
    if (isToday) {
      final int nowWithBuffer = now.hour * 60 + now.minute + safePrepBufferMins;
      final int roundedUp = ((nowWithBuffer + 4) ~/ 5) * 5;
      if (roundedUp > earliestMins) {
        earliestMins = roundedUp;
      }
    }
    final int latestMins = closeMins - 10;

    final List<TimeOfDay> validTimes = [];
    for (int m = earliestMins; m <= latestMins; m += 5) {
      final h = (m ~/ 60) % 24;
      final min = m % 60;
      validTimes.add(TimeOfDay(hour: h, minute: min));
    }

    final hoursStr = '${_formatTimeOfDay(sched.openTime)} – ${_formatTimeOfDay(sched.closeTime)}';
    if (validTimes.isEmpty) {
      showGlassToast(
        context,
        'cart.invalid_time_outside_hours'.tr(args: [hoursStr]),
        isError: true,
      );
      return;
    }

    TimeOfDay initialTime = validTimes.first;
    if (_customSelectedTime != null) {
      final idx = validTimes.indexWhere(
        (t) => t.hour == _customSelectedTime!.hour && t.minute == _customSelectedTime!.minute,
      );
      if (idx != -1) initialTime = validTimes[idx];
    }

    final bool hasAm = validTimes.any((t) => t.hour < 12);
    final bool hasPm = validTimes.any((t) => t.hour >= 12);
    final List<bool> periods = [
      if (hasAm) false,
      if (hasPm) true,
    ];

    List<int> hoursForPeriod(bool isPm) {
      final set = <int>{};
      for (final t in validTimes) {
        if ((t.hour >= 12) == isPm) {
          set.add(t.hour);
        }
      }
      return set.toList()..sort();
    }

    List<int> minutesForHour(int hour24) {
      final set = <int>{};
      for (final t in validTimes) {
        if (t.hour == hour24) {
          set.add(t.minute);
        }
      }
      return set.toList()..sort();
    }

    int closestValue(List<int> list, int target) {
      return list.reduce((a, b) => (a - target).abs() <= (b - target).abs() ? a : b);
    }

    bool selectedIsPm = initialTime.hour >= 12;
    int selectedHour24 = initialTime.hour;
    int selectedMinute = initialTime.minute;

    List<int> currentHours = hoursForPeriod(selectedIsPm);
    List<int> currentMinutes = minutesForHour(selectedHour24);

    final List<FixedExtentScrollController> controllersToDispose = [];
    FixedExtentScrollController makeController(int initialItem) {
      final controller = FixedExtentScrollController(initialItem: initialItem);
      controllersToDispose.add(controller);
      return controller;
    }

    FixedExtentScrollController hourController = makeController(
      currentHours.indexOf(selectedHour24).clamp(0, currentHours.length - 1),
    );
    FixedExtentScrollController minuteController = makeController(
      currentMinutes.indexOf(selectedMinute).clamp(0, currentMinutes.length - 1),
    );
    final FixedExtentScrollController periodController = makeController(
      periods.indexOf(selectedIsPm).clamp(0, periods.length - 1),
    );

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      elevation: 0,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          child: SizedBox(
            height: 350,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GlassContainer(
                    useOwnLayer: true,
                    quality: GlassQuality.standard,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 32.0),
                    settings: LiquidGlassSettings(
                      thickness: 0.1,
                      blur: 20.0,
                      glassColor: Colors.transparent,
                      lightAngle: 45.0,
                      lightIntensity: 0.1,
                      ambientStrength: 1.0,
                      saturation: 1.0,
                      chromaticAberration: 0.0,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.black.withValues(alpha: 0.30)
                            : Colors.white.withValues(alpha: 0.45),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.65),
                            width: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Column(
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
                          const SizedBox(width: 64),
                          Column(
                            children: [
                              Text(
                                'cart.select_time_title'.tr(),
                                style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                hoursStr,
                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          TextButton(
                            onPressed: () {
                              final picked = TimeOfDay(hour: selectedHour24, minute: selectedMinute);
                              setState(() {
                                _customSelectedTime = picked;
                                _selectedPickupTime = _formatTimeOfDay(picked);
                              });
                              Navigator.pop(ctx);
                            },
                            child: Text(
                              'cart.picker_done'.tr(),
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Center(
                              child: Text(
                                'cart.picker_hour'.tr(),
                                style: TextStyle(
                                  color: textPrimary.withValues(alpha: 0.45),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            flex: 3,
                            child: Center(
                              child: Text(
                                'cart.picker_minute'.tr(),
                                style: TextStyle(
                                  color: textPrimary.withValues(alpha: 0.45),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 3,
                            child: Center(
                              child: Text(
                                'cart.picker_period'.tr(),
                                style: TextStyle(
                                  color: textPrimary.withValues(alpha: 0.45),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(ctx).copyWith(
                          dragDevices: {
                            PointerDeviceKind.touch,
                            PointerDeviceKind.mouse,
                            PointerDeviceKind.trackpad,
                          },
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            IgnorePointer(
                              child: Container(
                                height: 44,
                                margin: const EdgeInsets.symmetric(horizontal: 24),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFF38BDF8).withValues(alpha: 0.35),
                                    width: 1.0,
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 28),
                              child: Row(
                                children: [
                                  // 1. Hours Wheel
                                  Expanded(
                                    flex: 3,
                                    child: CupertinoPicker(
                                      key: ValueKey('hr_${currentHours.first}_${currentHours.last}_${currentHours.length}'),
                                      scrollController: hourController,
                                      itemExtent: 42,
                                      magnification: 1.12,
                                      squeeze: 1.1,
                                      useMagnifier: true,
                                      selectionOverlay: const SizedBox.shrink(),
                                      onSelectedItemChanged: (idx) {
                                        if (idx < 0 || idx >= currentHours.length) return;
                                        final newHour24 = currentHours[idx];
                                        if (newHour24 == selectedHour24) return;
                                        final nextMinutes = minutesForHour(newHour24);
                                        final minutesChanged = nextMinutes.length != currentMinutes.length ||
                                            nextMinutes.first != currentMinutes.first ||
                                            nextMinutes.last != currentMinutes.last;
                                        final nextMinute = nextMinutes.contains(selectedMinute)
                                            ? selectedMinute
                                            : closestValue(nextMinutes, selectedMinute);
                                        setModalState(() {
                                          selectedHour24 = newHour24;
                                          selectedMinute = nextMinute;
                                          if (minutesChanged) {
                                            currentMinutes = nextMinutes;
                                            minuteController = makeController(
                                              currentMinutes.indexOf(selectedMinute).clamp(0, currentMinutes.length - 1),
                                            );
                                          }
                                        });
                                      },
                                      children: currentHours.map((h24) {
                                        final h12 = (h24 % 12) == 0 ? 12 : (h24 % 12);
                                        return Center(
                                          child: Text(
                                            h12.toString().padLeft(2, '0'),
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 14,
                                    child: Center(
                                      child: Text(
                                        ':',
                                        style: TextStyle(
                                          color: textPrimary.withValues(alpha: 0.85),
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 2. Minutes Wheel
                                  Expanded(
                                    flex: 3,
                                    child: CupertinoPicker(
                                      key: ValueKey('min_${currentMinutes.first}_${currentMinutes.last}_${currentMinutes.length}'),
                                      scrollController: minuteController,
                                      itemExtent: 42,
                                      magnification: 1.12,
                                      squeeze: 1.1,
                                      useMagnifier: true,
                                      selectionOverlay: const SizedBox.shrink(),
                                      onSelectedItemChanged: (idx) {
                                        if (idx < 0 || idx >= currentMinutes.length) return;
                                        selectedMinute = currentMinutes[idx];
                                      },
                                      children: currentMinutes.map((m) {
                                        return Center(
                                          child: Text(
                                            m.toString().padLeft(2, '0'),
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                  // 3. AM / PM Wheel
                                  Expanded(
                                    flex: 3,
                                    child: CupertinoPicker(
                                      scrollController: periodController,
                                      itemExtent: 42,
                                      magnification: 1.12,
                                      squeeze: 1.1,
                                      useMagnifier: true,
                                      selectionOverlay: const SizedBox.shrink(),
                                      onSelectedItemChanged: (idx) {
                                        if (idx < 0 || idx >= periods.length) return;
                                        final newIsPm = periods[idx];
                                        if (newIsPm == selectedIsPm) return;
                                        final nextHours = hoursForPeriod(newIsPm);
                                        final desiredHour24 = (selectedHour24 % 12) + (newIsPm ? 12 : 0);
                                        final nextHour24 = nextHours.contains(desiredHour24)
                                            ? desiredHour24
                                            : closestValue(nextHours, desiredHour24);
                                        final nextMinutes = minutesForHour(nextHour24);
                                        final nextMinute = nextMinutes.contains(selectedMinute)
                                            ? selectedMinute
                                            : closestValue(nextMinutes, selectedMinute);
                                        final hoursChanged = nextHours.length != currentHours.length ||
                                            nextHours.first != currentHours.first ||
                                            nextHours.last != currentHours.last;
                                        final minutesChanged = nextMinutes.length != currentMinutes.length ||
                                            nextMinutes.first != currentMinutes.first ||
                                            nextMinutes.last != currentMinutes.last;
                                        setModalState(() {
                                          selectedIsPm = newIsPm;
                                          selectedHour24 = nextHour24;
                                          selectedMinute = nextMinute;
                                          if (hoursChanged) {
                                            currentHours = nextHours;
                                            hourController = makeController(
                                              currentHours.indexOf(selectedHour24).clamp(0, currentHours.length - 1),
                                            );
                                          }
                                          if (minutesChanged) {
                                            currentMinutes = nextMinutes;
                                            minuteController = makeController(
                                              currentMinutes.indexOf(selectedMinute).clamp(0, currentMinutes.length - 1),
                                            );
                                          }
                                        });
                                      },
                                      children: periods.map((isPm) {
                                        return Center(
                                          child: Text(
                                            isPm ? 'PM' : 'AM',
                                            style: const TextStyle(
                                              color: Color(0xFF38BDF8),
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.6,
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                ],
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
        ),
      ),
    );
    for (final c in controllersToDispose) {
      c.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    NgamCoinsService.init();
    _items = widget.cartItems
        .map((c) => CartItem(
              product: c.product,
              quantity: c.quantity,
              selectedOption: c.selectedOption,
              itemNote: c.itemNote,
              optionExtraPrice: c.optionExtraPrice,
            ))
        .toList();
    // Synchronously check cached / shop shipping flags so Delivery tab renders immediately on frame 1 (no pop-in!)
    final cachedShipping = EasyParcelCustomerService.getCachedShippingEnabled(_resolvedShopId);
    final shopShippingFlag = _effectiveOperatingHours?['shipping_enabled'] == true ||
        widget.shop['supports_delivery'] == true ||
        widget.shop['enable_delivery'] == true ||
        widget.shop['is_delivery_enabled'] == true ||
        cachedShipping == true;
    if (shopShippingFlag) {
      _epEnabled = true;
    }

    if (_isFnbBusiness && widget.tableNumber != null && widget.tableNumber!.isNotEmpty) {
      _tableController.text = widget.tableNumber!;
      _fulfillmentMode = 1; // Dine-in (F&B only)
    } else if (shopShippingFlag && !_isFnbBusiness) {
      // Only default to Delivery when the store explicitly enables shipping
      _fulfillmentMode = 3;
    } else {
      _fulfillmentMode = 0; // Self-Pickup (scheduled time)
    }
    _syncDefaultSlotForSelectedDate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (Supabase.instance.client.auth.currentUser == null && mounted) {
        showGlassToast(context, 'Sila log masuk untuk membuat pesanan & membeli.', isError: true);
        Navigator.pushReplacementNamed(context, '/login');
        return;
      }
      if (widget.promoCode != null && widget.promoCode!.isNotEmpty) {
        _voucherController.text = widget.promoCode!;
        _applyVoucher();
      } else {
        _autoApplyBestVoucher();
      }
      _syncShopDetails();
      _initDeliveryAndCouriers();
    });
    _deliveryAddressController.addListener(_onDeliveryAddressChanged);
  }

  Future<void> _initDeliveryAndCouriers() async {
    await _loadSavedDeliveryAddress();
    if (mounted) {
      await _fetchEasyParcelRates(force: true);
    }
  }

  Future<void> _loadSavedDeliveryAddress() async {
    if (_deliveryAddressController.text.trim().isNotEmpty) return;
    final saved = await EasyParcelCustomerService.fetchMySavedAddress();
    if (saved != null && saved.isNotEmpty && mounted && _deliveryAddressController.text.trim().isEmpty) {
      _deliveryAddressController.text = saved;
    }
  }

  void _onDeliveryAddressChanged() {
    if (_fulfillmentMode != 3) return;
    final pc = EasyParcelCustomerService.extractPostcode(_deliveryAddressController.text);
    if (pc == _lastQueriedPostcode && _epChecked) return;
    _epRateDebounce?.cancel();
    _epRateDebounce = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _fulfillmentMode == 3) {
        _fetchEasyParcelRates();
      }
    });
  }

  double get _totalWeightKg {
    final sum = _items.fold<double>(
      0.0,
      (s, i) => s + ((i.product.weightKg > 0 ? i.product.weightKg : 0.5) * i.quantity),
    );
    return sum.clamp(0.1, 50.0);
  }

  static const bool _ngamShippingFeatureEnabled = false;

  Future<void> _fetchEasyParcelRates({bool force = false}) async {
    if (!_ngamShippingFeatureEnabled) {
      if (mounted) {
        setState(() {
          _epChecked = true;
          _epLoadingRates = false;
          _epEnabled = false;
          _epRates = const [];
          _selectedCourier = null;
        });
      }
      return;
    }
    final shopId = _resolvedShopId;
    if (shopId.length < 20) return;

    final addr = _deliveryAddressController.text.trim();
    final pc = EasyParcelCustomerService.extractPostcode(addr);
    final mirroredEnabled = _effectiveOperatingHours?['shipping_enabled'] == true;
    if (!force && _epChecked && !_epEnabled && !mirroredEnabled) return;
    if (!force && pc == _lastQueriedPostcode && _epRates.isNotEmpty) return;

    setState(() {
      _epLoadingRates = true;
      _epRateError = null;
    });

    final result = await EasyParcelCustomerService.checkCourierRates(
      businessId: shopId,
      deliveryAddress: addr,
      parcelValue: _subtotal > 0 ? _subtotal : 50.0,
      weightKg: _totalWeightKg,
    );

    if (!mounted) return;
    setState(() {
      _epChecked = true;
      _epLoadingRates = false;
      _epEnabled = result.easyparcelEnabled || (_effectiveOperatingHours?['shipping_enabled'] == true);
      _epNeedsPostcode = result.needsPostcode;
      _epCheckoutMode = result.checkoutMode;
      _epRateError = result.error;
      _epRates = result.rates;
      _lastQueriedPostcode = pc;
      if (!_epEnabled && _fulfillmentMode == 3 &&
          widget.shop['supports_delivery'] != true &&
          widget.shop['enable_delivery'] != true &&
          widget.shop['is_delivery_enabled'] != true) {
        // Store does not support delivery — gracefully fall back to Self-Pickup
        _fulfillmentMode = 0;
        _syncDefaultSlotForSelectedDate();
      }
      if (result.rates.isNotEmpty) {
        final prevId = _selectedCourier?.serviceId;
        final match = result.rates.where((r) => r.serviceId == prevId).toList();
        _selectedCourier = match.isNotEmpty ? match.first : result.rates.first;
      } else {
        _selectedCourier = null;
      }
    });
  }

  @override
  void dispose() {
    _epRateDebounce?.cancel();
    _deliveryAddressController.removeListener(_onDeliveryAddressChanged);
    _notesController.dispose();
    _voucherController.dispose();
    _tableController.dispose();
    _deliveryAddressController.dispose();
    super.dispose();
  }

  double get _subtotal =>
      _items.fold(0.0, (sum, item) => sum + item.totalPrice);

  double get _deliveryFee {
    if (_fulfillmentMode != 3) return 0.00;
    if (_epEnabled && _selectedCourier != null) {
      return _selectedCourier!.price;
    }
    return _subtotal >= 50.0 ? 0.0 : 5.00;
  }

  NgamCoinsCalculation get _coinCalc =>
      NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: NgamCoinsService.balanceNotifier.value,
        orderSubtotal: _subtotal,
        payableAfterVoucher: (_subtotal - _discountAmount).clamp(0.0, 999999.0),
      );

  int get _coinsToUse => _useNgamCoins ? _coinCalc.redeemableCoins : 0;

  double get _coinDiscountAmount => _useNgamCoins ? _coinCalc.discountRm : 0.0;

  double get _total =>
      (_subtotal + _deliveryFee - _discountAmount - _coinDiscountAmount)
          .clamp(0.0, 999999.0);

  String? get _shopCategory =>
      (_syncedBusinessIndustry ??
              _effectiveOperatingHours?['business_type'] ??
              widget.shop['business_industry'] ??
              widget.shop['category'] ??
              widget.shop['type'])
          ?.toString();



  /// Cari dan auto-apply baucar terbaik untuk troli semasa
  Future<void> _autoApplyBestVoucher() async {
    if (_userDismissedVoucher || _voucherApplied || _items.isEmpty) return;
    try {
      final best = await VoucherService.getBestAutoVoucher(
        businessId: widget.shop['id']?.toString(),
        subtotal: _subtotal,
        category: _shopCategory,
      );
      if (best != null && mounted && !_userDismissedVoucher && !_voucherApplied) {
        final d = (best['calculated_discount'] as num?)?.toDouble() ??
            VoucherService.computeDiscount(best, _subtotal);
        if (d > 0) {
          setState(() {
            _voucher = best;
            _voucherApplied = true;
            _discountAmount = d;
            _voucherController.text = (best['code'] ?? '').toString();
          });
         showGlassToast(context,'Baucar ${best['code']} (Jimat RM ${d.toStringAsFixed(2)}) auto-digunakan!');
        }
      }
    } catch (e) {
      debugPrint('[StoreCartView] Auto-apply voucher error: $e');
    }
  }

  /// Buka sheet pilihan baucar
  Future<void> _openVoucherPicker() async {
    final selected = await VoucherSelectionSheet.show(
      context: context,
      businessId: widget.shop['id']?.toString(),
      subtotal: _subtotal,
      currentVoucherCode: _voucher?['code']?.toString(),
      category: _shopCategory,
    );

    if (selected == null) return;
    if (selected['clear'] == true) {
      setState(() {
        _voucher = null;
        _voucherApplied = false;
        _discountAmount = 0.0;
        _userDismissedVoucher = true;
        _voucherController.clear();
      });
      if (mounted) showGlassToast(context, 'Baucar telah dibatalkan');
      return;
    }

    final d = (selected['calculated_discount'] as num?)?.toDouble() ??
        VoucherService.computeDiscount(selected, _subtotal);
    if (!mounted) return;
    setState(() {
      _voucher = selected;
      _voucherApplied = true;
      _discountAmount = d;
      _userDismissedVoucher = false;
      _voucherController.text = (selected['code'] ?? '').toString();
    });
    showGlassToast(context, 'Baucar ${selected['code']} digunakan! Jimat RM ${d.toStringAsFixed(2)}');
  }

  /// Validates the promo code against available vouchers.
  Future<void> _applyVoucher() async {
    final code = _voucherController.text.trim();
    if (code.isEmpty || _isApplyingVoucher) return;

    setState(() => _isApplyingVoucher = true);
    final res = await VoucherService.validateAndApplyCode(
      code: code,
      businessId: widget.shop['id']?.toString(),
      subtotal: _subtotal,
      category: _shopCategory,
    );

    if (!mounted) return;
    setState(() => _isApplyingVoucher = false);

    if (res['success'] == true && res['voucher'] != null) {
      final v = Map<String, dynamic>.from(res['voucher'] as Map);
      final d = (v['calculated_discount'] as num?)?.toDouble() ??
          VoucherService.computeDiscount(v, _subtotal);
      setState(() {
        _voucher = v;
        _voucherApplied = true;
        _discountAmount = d;
        _userDismissedVoucher = false;
      });
      showGlassToast(context, 'Promo digunakan! Diskaun RM ${d.toStringAsFixed(2)}.');
    } else {
      setState(() {
        _voucher = null;
        _voucherApplied = false;
        _discountAmount = 0.0;
      });
      final errMsg = (res['message'] ?? 'Kod promo tidak sah.').toString();
      if (errMsg.toLowerCase().contains('ahli') &&
          Supabase.instance.client.auth.currentUser != null &&
          (widget.shop['id']?.toString().isNotEmpty ?? false)) {
        _showJoinMemberForVoucherDialog();
      } else {
        showGlassToast(context, errMsg, isError: true);
      }
    }
  }

  Future<void> _showJoinMemberForVoucherDialog() async {
    final bizId = widget.shop['id']?.toString() ?? '';
    if (bizId.isEmpty) return;
    final joined = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.25),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28.0),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0C0C0C).withValues(alpha: 0.40),
                    borderRadius: BorderRadius.circular(28.0),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 1.0),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.30),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                            ),
                            child: const HugeIcon(
                              icon: HugeIcons.strokeRoundedCrown02,
                              color: Color(0xFFF59E0B),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              'Baucar Eksklusif Ahli',
                              style: TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Baucar ini khas untuk ahli $_shopName. Daftar ahli secara percuma dengan 1 klik untuk terus gunakan baucar ini!',
                        style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.45),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white70,
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              child: Text('common.cancel'.tr(), style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFF59E0B),
                                foregroundColor: Colors.black,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: Text('cart.join_to_apply'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (joined != true || !mounted) return;
    final ok = await StoreMembershipService.joinMembership(
      businessId: bizId,
      businessName: _shopName,
    );
    if (!mounted) return;
    if (ok) {
      showGlassToast(context, 'Tahniah! Anda kini ahli $_shopName.');
      await _applyVoucher();
    } else {
      showGlassToast(context, 'Gagal mendaftar keahlian. Sila cuba lagi.', isError: true);
    }
  }

  /// Re-evaluates the applied voucher after the cart changes.
  void _refreshVoucher() {
    if (_total < 10.0 && _selectedPaymentMethod == 'fpx_card') {
      _selectedPaymentMethod = 'duitnow';
    }
    if (_voucher == null) {
      if (!_userDismissedVoucher && _items.isNotEmpty) {
        _autoApplyBestVoucher();
      }
      return;
    }
    final status = VoucherService.checkVoucherEligibility(
      _voucher!,
      businessId: widget.shop['id']?.toString(),
      subtotal: _subtotal,
      category: _shopCategory,
    );
    if (status['isEligible'] != true) {
      _voucher = null;
      _voucherApplied = false;
      _discountAmount = 0.0;
      showGlassToast(context, status['reason'] ?? 'Baucar tidak lagi layak untuk troli semasa.', isError: true);
      if (!_userDismissedVoucher) {
        _autoApplyBestVoucher();
      }
    } else {
      _discountAmount = (status['discountAmount'] as num?)?.toDouble() ??
          VoucherService.computeDiscount(_voucher!, _subtotal);
    }
  }

  void _updateQuantity(CartItem item, int delta) {
    if (delta > 0 &&
        item.product.isProduct &&
        item.product.trackInventory &&
        item.quantity + delta > item.product.stock) {
      showGlassToast(
        context,
        'cart.max_stock_reached'.tr(args: ['${item.product.stock}']),
        isError: true,
      );
      return;
    }
    setState(() {
      item.quantity += delta;
      if (item.quantity <= 0) {
        _items.remove(item);
      }
      _refreshVoucher();
    });
    widget.onUpdateQuantity?.call(item.product, delta);
  }

  LiquidGlassSettings _glassSettings(bool isDark, {double blur = 2.0}) {
    return LiquidGlassSettings(
      thickness: 0.1,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: isDark ? 0.1 : 0.2,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    );
  }

  Widget _liquidGlassBox({
    required bool isDark,
    required Widget child,
    double radius = 20,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: _glassSettings(isDark),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.4),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.5),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  String _buildCartSignature(String finalNotes) {
    final itemSig = _items
        .map((i) => '${i.product.id}:${i.quantity}:${i.unitPriceWithOption.toStringAsFixed(2)}:${i.formattedProductName}')
        .join('|');
    return '${widget.shop['id']}|${_total.toStringAsFixed(2)}|$_selectedPaymentMethod|$_fulfillmentMode|$finalNotes|$itemSig';
  }

  void _handleCheckout() async {
    if (_items.isEmpty || _checkoutInFlight || _isProcessing) return;

    // Kunci segerak (synchronous) sebelum sebarang operasi async supaya klik berganda tidak boleh cipta 2 pesanan
    _checkoutInFlight = true;
    setState(() => _isProcessing = true);

    try {
      var user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        // Try anonymous sign-in for seamless table dine-in ordering
        try {
          final authRes = await Supabase.instance.client.auth.signInAnonymously();
          user = authRes.user;
        } catch (anonErr) {
          debugPrint('Anonymous sign-in unavailable: $anonErr');
        }
      }

      if (user == null) {
        if (!mounted) return;
        showGlassToast(context, 'Sila log masuk untuk menghantar pesanan.', isError: true);
        Navigator.pushNamed(context, '/login');
        return;
      }

      if (!widget.isStoreOpen && !_isPreOrder) {
        if (!mounted) return;
        showGlassToast(context, 'Kedai sedang tutup. Sila aktifkan pilihan Pesanan Awal (Pre-Order) untuk teruskan.', isError: true);
        return;
      }

      if (_fulfillmentMode == 3 && _deliveryAddressController.text.trim().isEmpty) {
        if (!mounted) return;
        showGlassToast(context, 'cart.delivery_address_required'.tr(), isError: true);
        return;
      }

      if (_fulfillmentMode == 3 && _epEnabled && _selectedCourier == null) {
        if (!mounted) return;
        showGlassToast(context, 'easyparcel.checkout_select_courier_err'.tr(), isError: true);
        return;
      }

      if (!ChipPaymentService.onlinePaymentEnabled && _selectedPaymentMethod != 'cash') {
        _selectedPaymentMethod = 'cash';
      }

      if (_selectedPaymentMethod == 'fpx_card' && _total < 10.0) {
        if (!mounted) return;
        setState(() => _selectedPaymentMethod =
            ChipPaymentService.onlinePaymentEnabled ? 'duitnow' : 'cash');
        showGlassToast(context, 'cart.fpx_min_spend_error'.tr(), isError: true);
        return;
      }

      // Semak stok sebenar (live) di pangkalan data sebelum cipta pesanan supaya tidak terlebih jual
      try {
        final Map<String, int> requestedByProduct = {};
        final Map<String, String> nameByProduct = {};
        for (final item in _items) {
          final pid = item.product.id.trim();
          if (pid.isEmpty) continue;
          requestedByProduct[pid] = (requestedByProduct[pid] ?? 0) + item.quantity;
          nameByProduct[pid] = item.product.name;
        }
        if (requestedByProduct.isNotEmpty) {
          final prodRows = await Supabase.instance.client
              .from('business_products')
              .select('id, name, stock, track_inventory, item_type')
              .inFilter('id', requestedByProduct.keys.toList());
          for (final row in (prodRows as List)) {
            final pid = row['id']?.toString() ?? '';
            final itemType = (row['item_type'] ?? 'product').toString().toLowerCase();
            final trackInv = (row['track_inventory'] as bool?) ?? true;
            if (itemType == 'service' || !trackInv) continue;
            final liveStock = (row['stock'] as num?)?.toInt() ?? 0;
            final reqQty = requestedByProduct[pid] ?? 0;
            final prodName = (row['name']?.toString().trim().isNotEmpty == true)
                ? row['name'].toString().trim()
                : (nameByProduct[pid] ?? 'Produk');
            if (liveStock <= 0) {
              if (!mounted) return;
              showGlassToast(
                context,
                'cart.out_of_stock_error'.tr(args: [prodName]),
                isError: true,
              );
              return;
            }
            if (reqQty > liveStock) {
              if (!mounted) return;
              showGlassToast(
                context,
                'cart.insufficient_stock_error'.tr(args: [prodName, liveStock.toString()]),
                isError: true,
              );
              return;
            }
          }
        }
      } catch (stockCheckErr) {
        debugPrint('[StoreCartView] Live stock check warning: $stockCheckErr');
      }

      final String rawName = (user.userMetadata?['full_name'] as String?) ??
          (user.userMetadata?['name'] as String?) ??
          (user.email?.split('@').first) ??
          '';

      final String? activeTable = _isFnbBusiness ? _effectiveTableNumber : null;
      final String customerName = rawName.isNotEmpty
          ? rawName
          : (activeTable != null
              ? 'Pelanggan Meja #$activeTable'
              : 'Pelanggan Walk-In');

      final String tablePrefix = activeTable != null
          ? '[Meja #$activeTable] '
          : '';

      final String deliveryAddress = _deliveryAddressController.text.trim();
      final String courierTag = (_fulfillmentMode == 3 && _selectedCourier != null)
          ? '[Kurier: ${_selectedCourier!.courierName} | Service: ${_selectedCourier!.serviceId} | Pos: RM${_selectedCourier!.price.toStringAsFixed(2)}] '
          : '';
      final String scheduleInfo = _fulfillmentMode == 3
          ? (_selectedCourier != null
              ? 'Courier: ${_selectedCourier!.courierName}${deliveryAddress.isNotEmpty ? " (Alamat: $deliveryAddress)" : ""}'
              : 'Delivery: $_selectedPickupDate, $_selectedPickupTime${deliveryAddress.isNotEmpty ? " (Alamat: $deliveryAddress)" : ""}')
          : (_isFnbBusiness && _fulfillmentMode == 1
              ? 'Dine In'
              : 'Self-Pickup: $_selectedPickupDate, $_selectedPickupTime');

      final String fulfillmentLabel = scheduleInfo;

      final String source = (_isFnbBusiness && (activeTable != null || _fulfillmentMode == 1))
          ? 'table'
          : (_fulfillmentMode == 3
              ? 'delivery'
              : (_isPreOrder || _fulfillmentMode == 2 ? 'pre_order' : 'online'));

      final String voucherNote = (_voucherApplied && _voucher != null)
          ? '[PROMO ${_voucher!['code']} -RM${_discountAmount.toStringAsFixed(2)}] '
          : '';
      final int coinsUsed = _coinsToUse;
      final double coinDiscountRm = _coinDiscountAmount;
      final String coinsNote = (coinsUsed > 0 && coinDiscountRm > 0)
          ? '[COINS -$coinsUsed / -RM${coinDiscountRm.toStringAsFixed(2)}] '
          : '';

      final String finalNotes = '$tablePrefix[$fulfillmentLabel] $courierTag$voucherNote$coinsNote${_notesController.text.trim()}'.trim();

      final String customerPhone = (user.phone?.isNotEmpty == true)
          ? user.phone!
          : ((user.userMetadata?['phone'] as String?) ??
              (user.userMetadata?['phone_number'] as String?) ??
              '');

      final String cartSig = _buildCartSignature(finalNotes);
      String? reusedOrderId;

      // ANTI-DOUBLE-PAYMENT: Semak draf pesanan terdahulu sebelum cipta pesanan baharu
      if (_activeDraftOrderId != null) {
        try {
          final prevRow = await Supabase.instance.client
              .from('orders')
              .select('id, status, payment_status')
              .eq('id', _activeDraftOrderId!)
              .maybeSingle();
          if (prevRow != null) {
            final prevPayStatus = prevRow['payment_status']?.toString().toLowerCase() ?? '';
            final prevStatus = prevRow['status']?.toString().toLowerCase() ?? '';
            if (prevPayStatus == 'paid') {
              // Pesanan draf sudah pun dibayar (contohnya melalui tab CHIP berlainan)!
              // Jangan cipta pesanan kedua — terus bersihkan troli dan buka penjejak pesanan.
              final paidId = _activeDraftOrderId!;
              _activeDraftOrderId = null;
              _activeDraftSignature = null;
              widget.onClearCart?.call();
              if (!mounted) return;
              showGlassToast(context, 'payment_modal.already_paid_detected'.tr());
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (_) => OrderStatusTrackerScreen(
                    orderId: paidId,
                    shopName: _shopName,
                    totalAmount: _total,
                    pickupTime: (_fulfillmentMode == 2 || _fulfillmentMode == 3)
                        ? '$_selectedPickupDate, $_selectedPickupTime'
                        : (_fulfillmentMode == 1
                            ? 'cart.dine_in_pickup_label'.tr()
                            : (_bungkusChooseTime ? 'Hari Ini, $_selectedPickupTime' : _selectedPickupTime)),
                    fulfillmentType: fulfillmentLabel,
                    items: _items.map((i) => {'name': i.formattedProductName, 'qty': i.quantity, 'price': i.totalPrice}).toList(),
                  ),
                ),
              );
              return;
            }
            if (prevStatus == 'pending' && _activeDraftSignature == cartSig) {
              reusedOrderId = _activeDraftOrderId;
            }
          }
        } catch (_) {}
      }

      late final String orderId;
      if (reusedOrderId != null) {
        orderId = reusedOrderId;
      } else {
        final double combinedDiscountRm = _discountAmount + coinDiscountRm;
        final int discountCents = (combinedDiscountRm * 100).round().clamp(0, 99999999);
        final int coinDiscountCents = (coinDiscountRm * 100).round().clamp(0, 99999999);
        final baseOrderData = {
          'business_id': widget.shop['id'],
          'owner_user_id': user.id,
          'customer_name': customerName,
          if (customerPhone.isNotEmpty) 'customer_phone': customerPhone,
          'total': _total,
          if (discountCents > 0) 'discount_cents': discountCents,
          if (coinsUsed > 0) 'coins_used': coinsUsed,
          if (coinDiscountCents > 0) 'coin_discount_cents': coinDiscountCents,
          if (_fulfillmentMode == 3 && _deliveryFee > 0) 'shipping_fee': _deliveryFee,
          if (_fulfillmentMode == 3 && _selectedCourier != null) ...{
            'courier_name': _selectedCourier!.courierName,
            'shipping_service_id': _selectedCourier!.serviceId,
            if (_selectedCourier!.courierId.isNotEmpty)
              'shipping_courier_id': _selectedCourier!.courierId,
          },
          'status': 'pending',
          'source': source,
          'notes': finalNotes,
          'payment_method': _total <= 0 ? 'voucher' : _selectedPaymentMethod,
          'payment_status': _total <= 0
              ? 'paid'
              : (_selectedPaymentMethod == 'cash' ? 'unpaid' : 'pending'),
        };

        Map<String, dynamic> orderRes;
        try {
          orderRes = await Supabase.instance.client
              .from('orders')
              .insert(baseOrderData)
              .select('id')
              .single();
        } catch (insertErr) {
          debugPrint('[StoreCartView] Insert failed ($insertErr), retrying with source=online while preserving discount & shipping...');
          try {
            // Fallback 1: Kekalkan discount_cents & semua kolum kurier, cuma tukar source -> 'online'
            final sourceFallback = Map<String, dynamic>.from(baseOrderData)
              ..remove('coins_used')
              ..remove('coin_discount_cents')
              ..['source'] = 'online';
            orderRes = await Supabase.instance.client
                .from('orders')
                .insert(sourceFallback)
                .select('id')
                .single();
          } catch (shippingColErr) {
            debugPrint('[StoreCartView] Fallback 1 failed ($shippingColErr), retrying without optional shipping columns (keeping discount_cents)...');
            try {
              // Fallback 2: Buang kolum kurier & coins baharu sahaja, TETAP kekalkan discount_cents
              final noShippingFallback = Map<String, dynamic>.from(baseOrderData)
                ..remove('coins_used')
                ..remove('coin_discount_cents')
                ..remove('shipping_fee')
                ..remove('courier_name')
                ..remove('shipping_service_id')
                ..remove('shipping_courier_id')
                ..['source'] = 'online';
              orderRes = await Supabase.instance.client
                  .from('orders')
                  .insert(noShippingFallback)
                  .select('id')
                  .single();
            } catch (sourceErr) {
              debugPrint('[StoreCartView] Fallback 2 failed ($sourceErr), minimal insert with discount_cents...');
              orderRes = await Supabase.instance.client
                  .from('orders')
                  .insert({
                    'business_id': widget.shop['id'],
                    'owner_user_id': user.id,
                    'customer_name': customerName,
                    'total': _total,
                    if (discountCents > 0) 'discount_cents': discountCents,
                    'status': 'pending',
                    'source': 'online',
                    'notes': finalNotes,
                  })
                  .select('id')
                  .single();
            }
          }
        }

        orderId = orderRes['id'].toString();
        _activeDraftOrderId = orderId;
        _activeDraftSignature = cartSig;

        // Items MUST be saved with the order. If they fail, withdraw the order so
        // the merchant never receives an empty/unpreparable order.
        try {
          final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          final itemsData = _items
              .map((item) {
                    final rawPid = item.product.id.trim();
                    final isValidUuid = uuidRegex.hasMatch(rawPid);
                    return <String, dynamic>{
                      'order_id': orderId,
                      if (isValidUuid) 'product_id': rawPid,
                      'product_name': item.formattedProductName,
                      'quantity': item.quantity,
                      'pack_qty': item.packQty < 1 ? 1 : item.packQty,
                      'unit_price': item.unitPriceWithOption,
                      'subtotal': item.totalPrice,
                    };
                  })
              .toList();
          try {
            await Supabase.instance.client.from('order_items').insert(itemsData);
          } catch (_) {
            final legacyItems = itemsData
                .map((m) => Map<String, dynamic>.from(m)..remove('pack_qty'))
                .toList();
            await Supabase.instance.client.from('order_items').insert(legacyItems);
          }
        } catch (itemErr) {
          debugPrint('order_items insert failed, cancelling order #$orderId: $itemErr');
          _activeDraftOrderId = null;
          _activeDraftSignature = null;
          await _cancelOrder(orderId);
          throw Exception('Item pesanan gagal disimpan. Sila cuba lagi.');
        }

        // Tolak stok inventori SEGERA sebaik sahaja pesanan dicipta (tempoh tahanan 1 jam).
        // Jika pembayaran gagal / dibatalkan / tamat tempoh 1 jam, stok dipulangkan semula secara automatik.
        try {
          await Supabase.instance.client.rpc(
            'deduct_order_stock',
            params: {'p_order_id': orderId},
          );
        } catch (e) {
          debugPrint('[StoreCartView] immediate deduct_order_stock RPC warning: $e');
        }
      }

      if (!mounted) return;
      // Kekalkan _checkoutInFlight = true sepanjang modal pembayaran dibuka supaya tidak boleh dicetus dua kali!
      setState(() => _isProcessing = false);

      String resolvedPaymentMethod = _total <= 0 ? 'voucher' : _selectedPaymentMethod;

      // Jika Bayar di Kaunter (Tunai), terus hantar pesanan ke kedai tanpa buka modal pembayaran kedua!
      if (_selectedPaymentMethod != 'cash' && _total > 0) {
        bool paid = await CustomerPaymentModal.show(
          context: context,
          amount: _total,
          orderTitle: 'Pesanan #${NgamRef.order(orderId)} - $_shopName',
          shopName: _shopName,
          orderId: orderId,
          items: _items
              .map((i) => {
                    'name': i.formattedProductName,
                    'qty': i.quantity,
                    'price': i.totalPrice,
                  })
              .toList(),
          customerName: customerName,
          customerEmail: user.email,
          customerPhone: customerPhone,
          voucherCode: (_voucherApplied && _voucher != null) ? _voucher!['code']?.toString() : null,
          discountAmount: ((_voucherApplied ? _discountAmount : 0.0) + coinDiscountRm) > 0
              ? ((_voucherApplied ? _discountAmount : 0.0) + coinDiscountRm)
              : null,
          initialMethod: _selectedPaymentMethod,
          holdDurationSeconds: 3600,
          onPaymentSuccess: (method, txRef) async {
            if (method.trim().isNotEmpty) {
              resolvedPaymentMethod = method.trim();
            }
            final isSwitchedToCash = resolvedPaymentMethod.toLowerCase().contains('cash') ||
                resolvedPaymentMethod.toLowerCase().contains('tunai');
            final nextPayStatus = isSwitchedToCash ? 'unpaid' : 'paid';
            final nextPayMethod = isSwitchedToCash ? 'cash' : resolvedPaymentMethod;
            try {
              await Supabase.instance.client
                  .from('orders')
                  .update({
                    'payment_status': nextPayStatus,
                    'payment_method': nextPayMethod,
                  })
                  .eq('id', orderId);
            } catch (_) {
              try {
                await Supabase.instance.client
                    .from('orders')
                    .update({'payment_status': nextPayStatus})
                    .eq('id', orderId);
              } catch (_) {}
            }
          },
        );

        if (!mounted) return;

        // Semak semula status di Supabase
        if (!paid) {
          try {
            final checkRow = await Supabase.instance.client
                .from('orders')
                .select('payment_status')
                .eq('id', orderId)
                .maybeSingle();
            if (checkRow?['payment_status']?.toString().toLowerCase() == 'paid') {
              paid = true;
            }
          } catch (_) {}
        }

        if (paid) {
          final isSwitchedToCash = resolvedPaymentMethod.toLowerCase().contains('cash') ||
              resolvedPaymentMethod.toLowerCase().contains('tunai');
          final nextPayStatus = isSwitchedToCash ? 'unpaid' : 'paid';
          final nextPayMethod = isSwitchedToCash ? 'cash' : resolvedPaymentMethod;
          try {
            await Supabase.instance.client
                .from('orders')
                .update({
                  'payment_status': nextPayStatus,
                  'payment_method': nextPayMethod,
                })
                .eq('id', orderId);
          } catch (_) {
            try {
              await Supabase.instance.client
                  .from('orders')
                  .update({'payment_status': nextPayStatus})
                  .eq('id', orderId);
            } catch (_) {}
          }
        } else {
          // Gaya Shopee & TikTok Shop:
          // JANGAN batalkan pesanan secara automatik! Kekalkan pesanan sebagai 'pending' (Menunggu Pembayaran)
          // supaya pelanggan boleh klik "Bayar Sekarang", "Tukar Kaedah Bayaran", atau "Batalkan" (dengan sebab)
          // pada skrin Penjejak Pesanan sebelum tamat tempoh 15 minit.
          if (mounted) {
            showGlassToast(context, 'order_status.order_saved_awaiting_payment'.tr());
          }
        }
      }

      _activeDraftOrderId = null;
      _activeDraftSignature = null;

      // Rekod penebusan baucar supaya kuota tidak boleh diguna tanpa had
      if (_voucherApplied && _voucher != null) {
        await VoucherService.recordVoucherRedemption(
          voucher: _voucher!,
          discountAmount: _discountAmount,
          orderSubtotal: _subtotal,
          businessId: widget.shop['id']?.toString(),
          orderId: orderId,
          customerPhone: customerPhone,
        );
      }

      // Tolak Ngam Coins secara atomik (idempoten mengikut orderId)
      if (coinsUsed > 0 && coinDiscountRm > 0) {
        await NgamCoinsService.redeemForCheckout(
          referenceKey: 'spend:order:$orderId',
          coinsToUse: coinsUsed,
          subtotalRm: _subtotal,
          orderId: orderId,
          businessId: widget.shop['id']?.toString(),
          title: _shopName,
        );
      }

      // Tolak stok inventori secara atomik & idempoten melalui RPC SECURITY DEFINER (bebas sekatan RLS)
      try {
        await Supabase.instance.client.rpc(
          'deduct_order_stock',
          params: {'p_order_id': orderId},
        );
      } catch (e) {
        debugPrint('[StoreCartView] deduct_order_stock RPC warning: $e');
      }

      widget.onClearCart?.call();
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => OrderStatusTrackerScreen(
            orderId: orderId,
            shopName: _shopName,
            totalAmount: _total,
            paymentMethod: resolvedPaymentMethod,
            pickupTime: (_fulfillmentMode == 2 || _fulfillmentMode == 3)
                ? '$_selectedPickupDate, $_selectedPickupTime'
                : (_fulfillmentMode == 1
                    ? 'cart.dine_in_pickup_label'.tr()
                    : (_bungkusChooseTime ? 'Hari Ini, $_selectedPickupTime' : _selectedPickupTime)),
            fulfillmentType: fulfillmentLabel,
            items: _items.map((i) => {'name': i.formattedProductName, 'qty': i.quantity, 'price': i.totalPrice}).toList(),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showGlassToast(context, 'Pesanan gagal dihantar: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    } finally {
      _checkoutInFlight = false;
      if (mounted && _isProcessing) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _editItemOptionDialog(CartItem item, bool isDark) async {
    final List<String> options = switch (_orderContext) {
      StoreOrderContext.fnb => [
          'cart.opt_standard'.tr(),
          'cart.opt_less_sweet'.tr(),
          'cart.opt_extra_spicy'.tr(),
          'cart.opt_less_ice'.tr(),
          'cart.opt_large_extra'.tr(),
          'cart.opt_add_cheese'.tr(),
        ],
      StoreOrderContext.service => [
          'cart.opt_standard'.tr(),
          'cart.opt_with_bag'.tr(),
          'cart.opt_seal_check'.tr(),
          'cart.opt_collect_with_appt'.tr(),
        ],
      StoreOrderContext.retail => [
          'cart.opt_standard'.tr(),
          'cart.opt_with_bag'.tr(),
          'cart.opt_gift_wrap'.tr(),
          'cart.opt_seal_check'.tr(),
        ],
    };
    String selectedOpt = item.selectedOption ?? '';
    final noteCtrl = TextEditingController(text: item.itemNote ?? '');

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          padding: EdgeInsets.fromLTRB(22, 22, 22, MediaQuery.of(ctx).viewInsets.bottom + 22),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF161B22) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'cart.item_option_title'.tr(args: [item.product.name]),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: options.map((opt) {
                  final isSel = selectedOpt == opt;
                  return GestureDetector(
                    onTap: () => setModal(() => selectedOpt = isSel ? '' : opt),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: isSel ? Colors.blue : (isDark ? Colors.white10 : Colors.grey.shade100),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        opt,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isSel ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: noteCtrl,
                style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 13),
                decoration: InputDecoration(
                  hintText: _isFnbBusiness
                      ? 'cart.item_note_hint_fnb'.tr()
                      : 'cart.item_note_hint_product'.tr(),
                  hintStyle: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
                  filled: false,
                  fillColor: Colors.transparent,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: isDark ? Colors.white12 : Colors.black12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Colors.blue),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    setState(() {
                      item.selectedOption = selectedOpt.isEmpty ? null : selectedOpt;
                      item.itemNote = noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim();
                      item.optionExtraPrice = selectedOpt.contains('+RM2.00') ? 2.0 : 0.0;
                      _refreshVoucher();
                    });
                    Navigator.pop(ctx);
                  },
                  child: Text('cart.save_options'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Customers may only move their own pending orders to 'cancelled' (RLS).
  Future<void> _cancelOrder(String orderId) async {
    try {
      await Supabase.instance.client
          .from('orders')
          .update({'status': 'cancelled'})
          .eq('id', orderId);
    } catch (e) {
      debugPrint('[StoreCartView] cancel order failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF3A3A3C).withValues(alpha: 0.7);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // ── Body ──────────────────────────────────────────────
                Expanded(
                  child: _items.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _liquidGlassBox(
                                  isDark: isDark,
                                  radius: 100,
                                  padding: const EdgeInsets.all(24),
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedShoppingCart02,
                                    color: isDark ? Colors.white30 : Colors.black26,
                                    size: 48,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  'global_cart.empty_title'.tr(),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'global_cart.empty_shop_desc'.tr(args: [_shopName]),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 14,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 24),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                            onPressed: () => Navigator.pop(context),
                            icon: const HugeIcon(icon: HugeIcons.strokeRoundedStore01, size: 18),
                            label: Text('cart.browse_products'.tr(), style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                  )
                  : ListView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 68, 20, 12),
                      children: [
                        if (!widget.isStoreOpen) ...[
                          _buildClosedStoreBanner(isDark, textPrimary, textSecondary),
                          const SizedBox(height: 16),
                        ],

                        if (_isFnbBusiness && _effectiveTableNumber != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  const Color(0xFF00E676).withValues(alpha: 0.18),
                                  const Color(0xFF00B0FF).withValues(alpha: 0.12),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFF00E676).withValues(alpha: 0.45)),
                            ),
                            child: Row(
                              children: [
                                const HugeIcon(icon: HugeIcons.strokeRoundedDesk01, color: Color(0xFF00E676), size: 24),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'cart.table_dine_in_banner_title'.tr(args: [_effectiveTableNumber!]),
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'cart.table_dine_in_banner_sub'.tr(),
                                        style: TextStyle(
                                          color: textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Seksyen Pilihan Kaedah Pengambilan & Waktu Ambil (Fulfillment & Pickup Time)
                        _buildFulfillmentCard(isDark, textPrimary, textSecondary),
                        const SizedBox(height: 18),

                        // Item List
                        ..._items.map((item) => Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _liquidGlassBox(
                                isDark: isDark,
                                radius: 18,
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: SizedBox(
                                        width: 64,
                                        height: 64,
                                        child: item.product.imageUrl.isNotEmpty
                                            ? NgamNetworkImage(
                                                imageUrl: item.product.imageUrl,
                                                cacheWidth: 240,
                                                fit: BoxFit.cover,
                                                preserveTransparentCutout: true,
                                                errorBuilder: (_) => Container(
                                                  color: Colors.blue.withValues(alpha: 0.1),
                                                  child: const HugeIcon(icon: HugeIcons.strokeRoundedShoppingCart02, color: Colors.blue),
                                                ),
                                              )
                                            : Container(
                                                color: Colors.blue.withValues(alpha: 0.1),
                                                child: const HugeIcon(icon: HugeIcons.strokeRoundedShoppingCart02, color: Colors.blue),
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.product.name,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'RM ${item.unitPriceWithOption.toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              color: Colors.blue,
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          GestureDetector(
                                            onTap: () => _editItemOptionDialog(item, isDark),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: Colors.blue.withValues(alpha: 0.1),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                (item.selectedOption?.isNotEmpty == true || item.itemNote?.isNotEmpty == true)
                                                    ? '${item.selectedOption ?? ''}${item.selectedOption != null && item.itemNote != null ? ' • ' : ''}${item.itemNote ?? ''}'
                                                    : 'cart.item_option_btn'.tr(),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.blue,
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Stepper
                                    Row(
                                      children: [
                                        HoldRepeatButton(
                                          enabled: true,
                                          onStep: () => _updateQuantity(item, -1),
                                          child: Container(
                                            width: 30,
                                            height: 30,
                                            decoration: BoxDecoration(
                                              color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                                              shape: BoxShape.circle,
                                            ),
                                            child: Center(
                                              child: HugeIcon(icon: HugeIcons.strokeRoundedMinusSign, size: 16, color: textPrimary),
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          child: Text(
                                            '${item.quantity}',
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                            ),
                                          ),
                                        ),
                                        Builder(
                                          builder: (_) {
                                            final bool atStockLimit =
                                                item.product.isProduct &&
                                                    item.product.trackInventory &&
                                                    item.quantity >= item.product.stock;
                                            return HoldRepeatButton(
                                              enabled: !atStockLimit,
                                              onStep: () => _updateQuantity(item, 1),
                                              onDisabledTap: () => _updateQuantity(item, 1),
                                              child: Container(
                                                width: 30,
                                                height: 30,
                                                decoration: BoxDecoration(
                                                  color: atStockLimit
                                                      ? (isDark
                                                          ? Colors.white.withValues(alpha: 0.08)
                                                          : Colors.black.withValues(alpha: 0.08))
                                                      : Colors.blue,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Center(
                                                  child: HugeIcon(
                                                    icon: HugeIcons.strokeRoundedAdd01,
                                                    size: 16,
                                                    color: atStockLimit
                                                        ? (isDark ? Colors.white30 : Colors.black26)
                                                        : Colors.white,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            )),

                        const SizedBox(height: 12),

                        // Special instructions textfield
                        _liquidGlassBox(
                          isDark: isDark,
                          radius: 14,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: TextField(
                            controller: _notesController,
                            style: TextStyle(color: textPrimary, fontSize: 12.5),
                            decoration: InputDecoration(
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 4),
                              hintText: 'cart.notes_hint'.tr(),
                              hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
                              filled: false,
                              fillColor: Colors.transparent,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                              prefixIcon: UnconstrainedBox(child: HugeIcon(icon: HugeIcons.strokeRoundedTaskEdit01, color: textSecondary, size: 17)),
                            ),
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Interactive Voucher Section
                        _buildVoucherSection(isDark, textPrimary, textSecondary),

                        const SizedBox(height: 12),

                        // Shopee-style Ngam Coins Redemption Toggle
                        NgamCoinsCheckoutCard(
                          isDark: isDark,
                          orderSubtotal: _subtotal,
                          payableAfterVoucher:
                              (_subtotal - _discountAmount).clamp(0.0, 999999.0),
                          enabled: _useNgamCoins,
                          onChanged: (val) => setState(() => _useNgamCoins = val),
                        ),

                        const SizedBox(height: 18),

                        // Seksyen Pilihan Kaedah Pembayaran (Payment Method Selection)
                        _buildPaymentMethodSection(isDark, textPrimary, textSecondary),

                        const SizedBox(height: 20),

                        // Bill Summary
                        _liquidGlassBox(
                          isDark: isDark,
                          radius: 20,
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Payment Summary',
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 12),
                              _summaryRow('Subtotal', 'RM ${_subtotal.toStringAsFixed(2)}', textSecondary, textPrimary),
                              if (_fulfillmentMode == 3) ...[
                                const SizedBox(height: 8),
                                _summaryRow(
                                  _selectedCourier != null
                                      ? 'easyparcel.checkout_shipping_fee'.tr(args: [_selectedCourier!.courierName])
                                      : 'easyparcel.checkout_delivery_fee_label'.tr(),
                                  _deliveryFee == 0 ? 'easyparcel.free_label'.tr() : 'RM ${_deliveryFee.toStringAsFixed(2)}',
                                  textSecondary,
                                  _deliveryFee == 0 ? Colors.green : textPrimary,
                                ),
                              ],

                              if (_voucherApplied) ...[
                                const SizedBox(height: 8),
                                _summaryRow('Diskaun${_voucher != null ? ' (${_voucher!['code']})' : ''}', '-RM ${_discountAmount.toStringAsFixed(2)}', Colors.green, Colors.green),
                              ],
                              if (_coinsToUse > 0 && _coinDiscountAmount > 0) ...[
                                const SizedBox(height: 8),
                                _summaryRow(
                                  'coins.checkout_summary_label'.tr(args: ['$_coinsToUse']),
                                  '-RM ${_coinDiscountAmount.toStringAsFixed(2)}',
                                  const Color(0xFFF59E0B),
                                  const Color(0xFFF59E0B),
                                ),
                              ],
                              Divider(color: isDark ? Colors.white12 : Colors.black12, height: 24),
                              _summaryRow(
                                'Total Amount',
                                'RM ${_total.toStringAsFixed(2)}',
                                textPrimary,
                                Colors.blue,
                                isBold: true,
                                fontSize: 18,
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 30),
                      ],
                    ),
            ),

            // ── Bottom Checkout Bar ─────────────────────────────────
            if (_items.isNotEmpty)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF14171C) : Colors.white,
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, -3)),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('cart.total_price'.tr(), style: TextStyle(color: textSecondary, fontSize: 11)),
                          Text(
                            'RM ${_total.toStringAsFixed(2)}',
                            style: const TextStyle(
                              color: Colors.blue,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: !widget.isStoreOpen && !_isPreOrder
                                ? Colors.grey.shade700
                                : (_isPreOrder ? Colors.deepPurpleAccent : Colors.blue),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            elevation: 4,
                          ),
                          onPressed: (_isProcessing || _checkoutInFlight)
                              ? null
                              : (!widget.isStoreOpen && !_isPreOrder
                                  ? () => showGlassToast(context, 'Kedai sedang tutup. Sila aktifkan pilihan Pesanan Awal (Pre-Order) di atas.', isError: true)
                                  : _handleCheckout),
                          child: (_isProcessing || _checkoutInFlight)
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                                )
                              : Text(
                                  !widget.isStoreOpen && !_isPreOrder
                                      ? 'Kedai Tutup · Aktifkan Pre-Order'
                                      : (_isPreOrder ? 'Hantar Pre-Order' : 'Hantar Pesanan'),
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
            FloatingTopBar(
              isDark: isDark,
              fallbackRoute: '/customer-home',
              title: 'cart.title'.tr(),
              subtitle: _shopName,
              actions: _items.isNotEmpty
                  ? [
                      GlassNavButton(
                        icon: HugeIcons.strokeRoundedDelete02,
                        iconColor: Colors.redAccent,
                        isDark: isDark,
                        size: 42,
                        iconSize: 20,
                        onTap: () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (dlgCtx) => AlertDialog(
                              backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              title: Text(
                                'cart.clear_cart_title'.tr(),
                                style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                              content: Text(
                                'cart.clear_cart_confirm'.tr(),
                                style: TextStyle(color: isDark ? Colors.white70 : Colors.black54, fontSize: 13.5),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dlgCtx, false),
                                  child: Text('common.cancel'.tr(), style: TextStyle(color: isDark ? Colors.white54 : Colors.black54)),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.redAccent,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: () => Navigator.pop(dlgCtx, true),
                                  child: Text('cart.clear_action'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          );
                          if (confirmed == true && mounted) {
                            setState(() => _items.clear());
                            widget.onClearCart?.call();
                          }
                        },
                      ),
                    ]
                  : null,
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildClosedStoreBanner(bool isDark, Color textPrimary, Color textSecondary) {
    return _liquidGlassBox(
      isDark: isDark,
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: (widget.isHoliday ? Colors.purpleAccent : Colors.orangeAccent).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: HugeIcon(
                  icon: widget.isHoliday ? HugeIcons.strokeRoundedCalendar03 : HugeIcons.strokeRoundedTime02,
                  color: widget.isHoliday ? Colors.purpleAccent : Colors.orangeAccent,
                  size: 20,
                  strokeWidth: 2.2,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.isHoliday ? 'Kedai Sedang Bercuti' : 'Kedai Sedang Ditutup',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      widget.storeStatusText ?? 'Di luar waktu operasi rasmi',
                      style: TextStyle(
                        color: widget.isHoliday ? Colors.purpleAccent : Colors.orangeAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            widget.isHoliday
                ? 'Pihak kedai sedang cuti hari ini. Anda boleh membuat Pesanan Awal (Pre-Order) di bawah supaya kedai memproses pesanan sebaik sahaja dibuka semula.'
                : 'Kedai kini berada di luar waktu operasi. Anda boleh mengaktifkan mod Pesanan Awal (Pre-Order) untuk membolehkan kedai memproses pesanan sebaik sahaja dibuka.',
            style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _isPreOrder
                    ? Colors.deepPurpleAccent.withValues(alpha: 0.5)
                    : (isDark ? Colors.white12 : Colors.black12),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedCalendar02,
                      color: _isPreOrder ? Colors.deepPurpleAccent : textSecondary,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pilihan Pesanan Awal (Pre-Order)',
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          _isPreOrder ? 'Mod Pre-Order Aktif' : 'Tandakan untuk teruskan pesanan',
                          style: TextStyle(
                            color: _isPreOrder ? Colors.greenAccent : textSecondary,
                            fontSize: 11,
                            fontWeight: _isPreOrder ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                NgamSwitch(
                  value: _isPreOrder,
                  activeColor: Colors.deepPurpleAccent,
                  onChanged: (val) {
                    setState(() => _isPreOrder = val);
                    if (val) {
                      showGlassToast(context, 'Mod Pre-Order diaktifkan! Anda boleh membuat pesanan sekarang.');
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVoucherSection(bool isDark, Color textPrimary, Color textSecondary) {
    if (_voucherApplied && _voucher != null) {
      final code = (_voucher!['code'] ?? '').toString().toUpperCase();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.12 : 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFF10B981).withValues(alpha: 0.4),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const HugeIcon(
                icon: HugeIcons.strokeRoundedTicket01,
                color: Color(0xFF10B981),
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        code,
                        style: const TextStyle(
                          color: Color(0xFF10B981),
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Digunakan',
                          style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Jimat RM ${_discountAmount.toStringAsFixed(2)} untuk pesanan ini',
                    style: TextStyle(
                      color: isDark ? Colors.white70 : const Color(0xFF334155),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.blue,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _openVoucherPicker,
              child: Text('common.change'.tr(), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              onTap: () {
                setState(() {
                  _voucher = null;
                  _voucherApplied = false;
                  _discountAmount = 0.0;
                  _userDismissedVoucher = true;
                  _voucherController.clear();
                });
                showGlassToast(context, 'Baucar dibatalkan');
              },
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.06),
                  shape: BoxShape.circle,
                ),
                child: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 14, color: Colors.grey),
              ),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: _openVoucherPicker,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.08),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const HugeIcon(
                icon: HugeIcons.strokeRoundedDiscount01,
                color: Colors.blue,
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Baucar & Kod Diskaun',
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    'Pilih baucar atau masukkan kod promo',
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Pilih Baucar',
                    style: TextStyle(
                      color: Colors.blue,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(width: 4),
                  HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: Colors.blue, size: 12),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value, Color labelColor, Color valueColor, {bool isBold = false, double fontSize = 14}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: labelColor,
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: fontSize,
            fontWeight: isBold ? FontWeight.w900 : FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildFulfillmentCard(bool isDark, Color textPrimary, Color textSecondary) {
    // Show Delivery tab immediately from frame 1 (no pop-in delay!) when enabled or pending check for retail stores
    final cachedShipping = EasyParcelCustomerService.getCachedShippingEnabled(_resolvedShopId);
    final bool supportsDelivery = _epEnabled ||
        _effectiveOperatingHours?['shipping_enabled'] == true ||
        widget.shop['supports_delivery'] == true ||
        widget.shop['enable_delivery'] == true ||
        widget.shop['is_delivery_enabled'] == true ||
        (!_epChecked && !_isFnbBusiness && cachedShipping != false);

    return _liquidGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const HugeIcon(icon: HugeIcons.strokeRoundedClock01, color: Color(0xFF00E5FF), size: 20),
              const SizedBox(width: 8),
              Text(
                'cart.fulfillment_section_title'.tr(),
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Shopee-style Fulfillment Tabs:
          // Retail: [ Delivery | Self-Pickup ]  |  F&B: [ Self-Pickup | Dine-In | Delivery ]
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                if (!_isFnbBusiness && supportsDelivery)
                  _buildFulfillmentTab(3, 'cart.delivery_tab'.tr(), HugeIcons.strokeRoundedDeliveryTruck01, isDark, textPrimary, textSecondary),
                _buildFulfillmentTab(0, 'cart.pickup_tab'.tr(), HugeIcons.strokeRoundedStore01, isDark, textPrimary, textSecondary),
                if (_isFnbBusiness)
                  _buildFulfillmentTab(1, 'cart.dine_in_tab'.tr(), HugeIcons.strokeRoundedDesk01, isDark, textPrimary, textSecondary),
                if (_isFnbBusiness && supportsDelivery)
                  _buildFulfillmentTab(3, 'cart.delivery_tab'.tr(), HugeIcons.strokeRoundedDeliveryTruck01, isDark, textPrimary, textSecondary),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Details depending on fulfillment mode
          if (_isFnbBusiness && _fulfillmentMode == 1) ...[
            // Dine In Table + Dedicated Transparent Table No. Field + QR Scan Button
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00B0FF).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF00B0FF).withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const HugeIcon(icon: HugeIcons.strokeRoundedDesk01, color: Color(0xFF00B0FF), size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _effectiveTableNumber != null
                              ? 'cart.dine_in_table_info'.tr(args: [_effectiveTableNumber!])
                              : 'cart.dine_in_store_info'.tr(),
                          style: TextStyle(fontSize: 12, color: textPrimary, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                  ),
                  child: TextField(
                    controller: _tableController,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      filled: false,
                      fillColor: Colors.transparent,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: 'cart.table_no_hint'.tr(),
                      hintStyle: TextStyle(color: textSecondary, fontSize: 12.5, fontWeight: FontWeight.normal),
                      prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                      prefixIcon: const UnconstrainedBox(
                        child: HugeIcon(icon: HugeIcons.strokeRoundedDesk01, color: Color(0xFF00B0FF), size: 17),
                      ),
                      suffixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                      suffixIcon: Tooltip(
                        message: 'cart.scan_table_qr_tooltip'.tr(),
                        child: GestureDetector(
                          onTap: _scanTableQr,
                          behavior: HitTestBehavior.opaque,
                          child: const UnconstrainedBox(
                            child: Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: HugeIcon(icon: HugeIcons.strokeRoundedQrCode01, color: Color(0xFF00B0FF), size: 19),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            // Pre-Order & Delivery: Date & Time Picker synced with Operating Hours
            Builder(
              builder: (context) {
                final targetDate = _selectedDateObject;
                final sched = _getScheduleForDate(targetDate);
                final hoursStr = '${_formatTimeOfDay(sched.openTime)} – ${_formatTimeOfDay(sched.closeTime)}';
                final slots = _getAvailableSlotsForDate(targetDate);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_fulfillmentMode == 3) ...[
                      // Delivery Address field (transparent & compact)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                        ),
                        child: TextField(
                          controller: _deliveryAddressController,
                          style: TextStyle(color: textPrimary, fontSize: 12.5),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            filled: false,
                            fillColor: Colors.transparent,
                            prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                            prefixIcon: const UnconstrainedBox(
                              child: HugeIcon(icon: HugeIcons.strokeRoundedLocation01, color: Color(0xFF00E5FF), size: 17),
                            ),
                            hintText: 'easyparcel.checkout_address_hint'.tr(),
                            hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                      if (_epLoadingRates || _epEnabled)
                        _buildEasyParcelCourierPicker(isDark, textPrimary, textSecondary),
                    ],

                    if (!(_fulfillmentMode == 3 && _epEnabled)) ...[
                    // Date Selector (Hari Ini / Esok / Pilih Tarikh)
                    Row(
                      children: [
                        _buildDatePill('Hari Ini', isDark, textPrimary, textSecondary),
                        const SizedBox(width: 8),
                        _buildDatePill('Esok', isDark, textPrimary, textSecondary),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => _showWheelDatePicker(isDark, textPrimary),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                  ? Colors.deepPurpleAccent.withValues(alpha: 0.18)
                                  : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04)),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                    ? Colors.deepPurpleAccent
                                    : Colors.transparent,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedCalendar03,
                                  color: (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                      ? Colors.deepPurpleAccent
                                      : textSecondary,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                      ? _selectedPickupDate
                                      : 'Pilih Tarikh',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                        ? FontWeight.bold
                                        : FontWeight.w500,
                                    color: (_selectedPickupDate != 'Hari Ini' && _selectedPickupDate != 'Esok')
                                        ? Colors.deepPurpleAccent
                                        : textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'cart.operating_hours_label'.tr(args: [hoursStr]),
                      style: TextStyle(fontSize: 11, color: textSecondary, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),

                    if (!sched.isOpen || slots.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          children: [
                            const HugeIcon(icon: HugeIcons.strokeRoundedAlert02, color: Colors.orangeAccent, size: 17),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                !sched.isOpen
                                    ? 'cart.closed_on_selected_date'.tr(args: [sched.closedReason ?? 'Tutup'])
                                    : 'cart.no_slots_today_closed'.tr(args: [hoursStr]),
                                style: TextStyle(fontSize: 12, color: textPrimary, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _fulfillmentMode == 3 ? 'Pilih Waktu Hantar:' : 'Pilih Slot Masa Ambil:',
                            style: TextStyle(fontSize: 12, color: textSecondary, fontWeight: FontWeight.w600),
                          ),
                          // Custom Wheel Time Picker Button
                          GestureDetector(
                            onTap: () => _showWheelTimePicker(isDark, textPrimary),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF).withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.4), width: 0.8),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(icon: HugeIcons.strokeRoundedClock01, color: Color(0xFF00E5FF), size: 13),
                                  SizedBox(width: 4),
                                  Text(
                                    'Masa Khusus',
                                    style: TextStyle(fontSize: 11, color: Color(0xFF00E5FF), fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ...slots.map((slot) {
                            final bool isSel = _selectedPickupTime == slot;
                            return GestureDetector(
                              onTap: () => setState(() => _selectedPickupTime = slot),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                decoration: BoxDecoration(
                                  color: isSel
                                      ? const Color(0xFF00E5FF).withValues(alpha: 0.18)
                                      : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04)),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSel ? const Color(0xFF00E5FF) : Colors.transparent,
                                    width: 1.2,
                                  ),
                                ),
                                child: Text(
                                  slot,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                                    color: isSel ? const Color(0xFF00E5FF) : textPrimary,
                                  ),
                                ),
                              ),
                            );
                          }),
                          if (!slots.contains(_selectedPickupTime))
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF).withValues(alpha: 0.22),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFF00E5FF), width: 1.2),
                              ),
                              child: Text(
                                _selectedPickupTime,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF00E5FF),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    ],
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  List<CustomerCourierRate> get _sortedEpRates {
    final list = List<CustomerCourierRate>.from(_epRates);
    if (_epSortMode == 'cheapest') {
      list.sort((a, b) => a.price.compareTo(b.price));
    } else if (_epSortMode == 'fastest') {
      list.sort((a, b) {
        final cmp = a.estimatedDays.compareTo(b.estimatedDays);
        return cmp != 0 ? cmp : a.price.compareTo(b.price);
      });
    } else {
      // 'recommended': store preferred first, then cheapest
      list.sort((a, b) {
        if (a.isPreferred != b.isPreferred) return a.isPreferred ? -1 : 1;
        return a.price.compareTo(b.price);
      });
    }
    return list;
  }

  Widget _buildEasyParcelCourierPicker(bool isDark, Color textPrimary, Color textSecondary) {
    const epPink = Color(0xFFEC008C);
    final sortedRates = _sortedEpRates;
    final visibleRates = _epShowAllCouriers ? sortedRates : sortedRates.take(4).toList();
    final isAutoBest = _epCheckoutMode == 'auto_best';

    double? minPrice;
    int? minDays;
    if (sortedRates.length > 1) {
      minPrice = sortedRates.map((r) => r.price).reduce((a, b) => a < b ? a : b);
      minDays = sortedRates.map((r) => r.estimatedDays).reduce((a, b) => a < b ? a : b);
    }

    Widget sortChip(String id, String label, List<List<dynamic>> icon) {
      final active = _epSortMode == id;
      return GestureDetector(
        onTap: () => setState(() => _epSortMode = id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? epPink.withValues(alpha: isDark ? 0.24 : 0.14)
                : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04)),
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: active ? epPink.withValues(alpha: 0.75) : (isDark ? Colors.white12 : Colors.black12),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(icon: icon, size: 12, color: active ? epPink : textSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: active ? (isDark ? const Color(0xFFF472B6) : epPink) : textSecondary,
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget microBadge(String text, Color color, {List<List<dynamic>>? icon}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.18 : 0.12),
          borderRadius: BorderRadius.circular(100),
          border: Border.all(color: color.withValues(alpha: 0.45), width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              HugeIcon(icon: icon, size: 10, color: color),
              const SizedBox(width: 3),
            ],
            Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.025),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: epPink.withValues(alpha: isDark ? 0.35 : 0.22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: epPink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const HugeIcon(icon: HugeIcons.strokeRoundedDeliveryTruck01, color: epPink, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'easyparcel.checkout_courier_title'.tr(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: epPink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  '${_totalWeightKg.toStringAsFixed(_totalWeightKg % 1 == 0 ? 0 : 2)} kg',
                  style: const TextStyle(color: epPink, fontSize: 10, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                onTap: _epLoadingRates ? null : () => _fetchEasyParcelRates(force: true),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: HugeIcon(icon: HugeIcons.strokeRoundedRefresh, size: 16, color: textSecondary),
                ),
              ),
            ],
          ),
          if (!isAutoBest && !_epLoadingRates && sortedRates.length > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  sortChip('recommended', 'easyparcel.sort_recommended'.tr(), HugeIcons.strokeRoundedSparkles),
                  const SizedBox(width: 6),
                  sortChip('cheapest', 'easyparcel.sort_cheapest'.tr(), HugeIcons.strokeRoundedPiggyBank),
                  const SizedBox(width: 6),
                  sortChip('fastest', 'easyparcel.sort_fastest'.tr(), HugeIcons.strokeRoundedFlash),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (_epLoadingRates)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2, color: epPink),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'easyparcel.checkout_loading_rates'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 12),
                    ),
                  ),
                ],
              ),
            )
          else if (_epNeedsPostcode)
            Text(
              'easyparcel.checkout_enter_postcode_hint'.tr(),
              style: TextStyle(color: Colors.amber.shade400, fontSize: 12),
            )
          else if (_epRateError != null && sortedRates.isEmpty)
            Text(
              _epRateError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            )
          else if (sortedRates.isEmpty)
            Text(
              'easyparcel.checkout_no_couriers'.tr(),
              style: TextStyle(color: textSecondary, fontSize: 12),
            )
          else ...[
            ...visibleRates.map((rate) {
              final isSelected = _selectedCourier?.serviceId == rate.serviceId;
              final isCheapest = minPrice != null && (rate.price - minPrice).abs() < 0.005;
              final isFastest = minDays != null && rate.estimatedDays == minDays && !isCheapest;

              return GestureDetector(
                onTap: () => setState(() => _selectedCourier = rate),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? epPink.withValues(alpha: isDark ? 0.16 : 0.08)
                        : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? epPink
                          : (isDark ? Colors.white12 : Colors.black12),
                      width: isSelected ? 1.4 : 1.0,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      HugeIcon(icon: isSelected ? HugeIcons.strokeRoundedCheckmarkCircle02 : HugeIcons.strokeRoundedCircle,
                        color: isSelected ? epPink : textSecondary,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 34,
                        height: 34,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
                        ),
                        child: rate.courierLogo.isNotEmpty
                            ? NgamNetworkImage(
                                imageUrl: rate.courierLogo,
                                cacheWidth: 200,
                                fit: BoxFit.contain,
                                errorBuilder: (_) => const HugeIcon(icon: HugeIcons.strokeRoundedDeliveryTruck01,
                                  size: 18,
                                  color: epPink,
                                ),
                              )
                            : const HugeIcon(icon: HugeIcons.strokeRoundedDeliveryTruck01,
                                size: 18,
                                color: epPink,
                              ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              rate.courierName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rate.delivery,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSecondary, fontSize: 11),
                            ),
                            if (rate.isPreferred || isAutoBest || isCheapest || isFastest) ...[
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  if (isAutoBest)
                                    microBadge(
                                      'easyparcel.badge_auto_selected'.tr(),
                                      const Color(0xFF38BDF8),
                                      icon: HugeIcons.strokeRoundedCheckmarkBadge01,
                                    )
                                  else if (rate.isPreferred)
                                    microBadge(
                                      'easyparcel.badge_store_pick'.tr(),
                                      const Color(0xFFF59E0B),
                                      icon: HugeIcons.strokeRoundedStar,
                                    ),
                                  if (!isAutoBest && isCheapest)
                                    microBadge(
                                      'easyparcel.badge_cheapest'.tr(),
                                      const Color(0xFF10B981),
                                    ),
                                  if (!isAutoBest && isFastest)
                                    microBadge(
                                      'easyparcel.badge_fastest'.tr(),
                                      const Color(0xFF38BDF8),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.10),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          'RM ${rate.price.toStringAsFixed(2)}',
                          style: const TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
            if (!isAutoBest && sortedRates.length > 4)
              GestureDetector(
                onTap: () => setState(() => _epShowAllCouriers = !_epShowAllCouriers),
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          _epShowAllCouriers
                              ? 'easyparcel.checkout_show_less'.tr()
                              : 'easyparcel.checkout_show_more'.tr(args: [sortedRates.length.toString()]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: epPink,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      HugeIcon(icon: _epShowAllCouriers ? HugeIcons.strokeRoundedArrowUp01 : HugeIcons.strokeRoundedArrowDown01,
                        color: epPink,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildFulfillmentTab(int index, String label, dynamic icon, bool isDark, Color textPrimary, Color textSecondary) {
    final bool isSelected = _fulfillmentMode == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _userPickedFulfillment = true;
            _fulfillmentMode = index;
            _isPreOrder = false;
            if (index == 0 || index == 3) {
              _syncDefaultSlotForSelectedDate();
            }
          });
          if (index == 3) {
            _fetchEasyParcelRates();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? Colors.white.withValues(alpha: 0.16) : Colors.white)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: isSelected
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6)]
                : [],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HugeIcon(
                icon: icon,
                color: isSelected ? const Color(0xFF00E5FF) : textSecondary,
                size: 15,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    color: isSelected ? textPrimary : textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDatePill(String label, bool isDark, Color textPrimary, Color textSecondary) {
    final bool isSel = _selectedPickupDate == label;
    return GestureDetector(
      onTap: () => setState(() {
        _selectedPickupDate = label;
        _syncDefaultSlotForSelectedDate();
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSel
              ? Colors.deepPurpleAccent.withValues(alpha: 0.18)
              : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSel ? Colors.deepPurpleAccent : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
            color: isSel ? Colors.deepPurpleAccent : textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildPaymentMethodSection(bool isDark, Color textPrimary, Color textSecondary) {
    final bool onlineEnabled = ChipPaymentService.onlinePaymentEnabled;
    final bool isFpxEligible = _total >= 10.0;
    if (!onlineEnabled && _selectedPaymentMethod != 'cash') {
      _selectedPaymentMethod = 'cash';
    } else if (onlineEnabled && !isFpxEligible && _selectedPaymentMethod == 'fpx_card') {
      _selectedPaymentMethod = 'duitnow';
    }
    if (_total <= 0) {
      return _liquidGlassBox(
        isDark: isDark,
        radius: 20,
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const HugeIcon(
                icon: HugeIcons.strokeRoundedTicket02,
                color: Color(0xFF10B981),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'cart.free_voucher_title'.tr(),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'cart.free_voucher_sub'.tr(),
                    style: TextStyle(fontSize: 12, color: textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return _liquidGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const HugeIcon(icon: HugeIcons.strokeRoundedWallet01, color: Color(0xFF00E5FF), size: 20),
              const SizedBox(width: 8),
              Text(
                'cart.payment_method_section_title'.tr(),
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (onlineEnabled) ...[
            // Option 1: DuitNow QR (Disyorkan)
            _buildPaymentChoiceTile(
              value: 'duitnow',
              title: 'payment_modal.duitnow_title'.tr(),
              subtitle: 'cart.pay_duitnow_sub'.tr(),
              icon: HugeIcons.strokeRoundedQrCode,
              iconColor: const Color(0xFFED0058),
              badge: 'cart.pay_recommended_badge'.tr(),
              badgeColor: const Color(0xFFED0058),
              isDark: isDark,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            ),
            const SizedBox(height: 10),

            // Option 2: DuitNow Online Banking & Kad (Had Minima RM 10.00)
            _buildPaymentChoiceTile(
              value: 'fpx_card',
              title: 'payment_modal.fpx_title'.tr(),
              subtitle: isFpxEligible
                  ? 'cart.pay_fpx_sub'.tr()
                  : 'cart.fpx_min_spend_subtitle'.tr(),
              icon: HugeIcons.strokeRoundedCreditCard,
              iconColor: isFpxEligible ? const Color(0xFF00B0FF) : Colors.grey,
              badge: isFpxEligible ? null : 'cart.fpx_min_spend_badge'.tr(),
              badgeColor: Colors.amber.shade800,
              isEnabled: isFpxEligible,
              isDark: isDark,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            ),
            const SizedBox(height: 10),
          ],

          // Option 3: Tunai di Kaunter / COD
          _buildPaymentChoiceTile(
            value: 'cash',
            title: _fulfillmentMode == 3
                ? 'cart.pay_cod_title'.tr()
                : 'cart.pay_counter_title'.tr(),
            subtitle: _fulfillmentMode == 3
                ? 'cart.pay_cod_sub'.tr()
                : 'cart.pay_counter_sub'.tr(),
            icon: HugeIcons.strokeRoundedCash01,
            iconColor: const Color(0xFF10B981),
            badge: !onlineEnabled ? 'cart.pay_recommended_badge'.tr() : null,
            badgeColor: !onlineEnabled ? const Color(0xFF10B981) : null,
            isDark: isDark,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentChoiceTile({
    required String value,
    required String title,
    required String subtitle,
    required dynamic icon,
    required Color iconColor,
    String? badge,
    Color? badgeColor,
    bool isEnabled = true,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final bool isSelected = _selectedPaymentMethod == value;
    return GestureDetector(
      onTap: () {
        if (!isEnabled) {
          HapticFeedback.heavyImpact();
          showGlassToast(context, 'cart.fpx_min_spend_error'.tr(), isError: true);
          return;
        }
        HapticFeedback.selectionClick();
        setState(() => _selectedPaymentMethod = value);
      },
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: isEnabled ? 1.0 : 0.45,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF00E5FF).withValues(alpha: isDark ? 0.12 : 0.08)
              : (isDark ? Colors.white.withValues(alpha: 0.03) : Colors.black.withValues(alpha: 0.02)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFF00E5FF) : (isDark ? Colors.white12 : Colors.black12),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: HugeIcon(icon: icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                            color: textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: (badgeColor ?? const Color(0xFFED0058)).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: (badgeColor ?? const Color(0xFFED0058)).withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            badge,
                            style: TextStyle(
                              color: badgeColor ?? const Color(0xFFED0058),
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: textSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!isEnabled)
              HugeIcon(icon: HugeIcons.strokeRoundedLockPassword,
                size: 18,
                color: isDark ? Colors.white38 : Colors.black38,
              )
            else
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? const Color(0xFF00E5FF) : Colors.grey.shade500,
                    width: 2,
                  ),
                  color: isSelected ? const Color(0xFF00E5FF) : Colors.transparent,
                ),
                child: isSelected
                    ? const Center(
                        child: HugeIcon(icon: HugeIcons.strokeRoundedTick01, size: 13, color: Colors.black),
                      )
                    : null,
              ),
          ],
        ),
      ),
      ),
    );
  }

}
