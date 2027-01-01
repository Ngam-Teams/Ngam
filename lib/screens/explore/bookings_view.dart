import '../../widgets/liquid_glass_compat.dart';
import 'package:easy_localization/easy_localization.dart';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../widgets/glass_nav_button.dart';
import 'package:flutter/services.dart'; //  REQUIRED for TextInputFormatter
import 'package:hugeicons/hugeicons.dart';
//  REQUIRED for LiquidGlassSettings
import 'booking_ticket_screen.dart';
import '../../models/user_data.dart';
import '../../models/user_model.dart';
import 'package:ngam/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/booking_notification_service.dart'; //  ADD THIS LINE
import '../../services/chip_payment_service.dart';
import '../../widgets/glass_toast.dart'; //  ADD THIS TO YOUR IMPORTS
import '../../services/voucher_service.dart';
import '../../services/ngam_coins_service.dart';
import '../../widgets/voucher_selection_sheet.dart';
import '../../widgets/ngam_coins_checkout_card.dart';
import '../../widgets/customer_payment_modal.dart';
import '../../widgets/hold_repeat_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/ngam_switch.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/stay_display_helper.dart';
import '../../utils/ngam_ref.dart';
import '../../utils/ngam_surface_tokens.dart';
import '../../utils/stay_availability_helper.dart';
import '../../utils/stay_profile_config.dart';
import '../../models/pet_stay_intake.dart';
import '../../widgets/pet_profile_summary_card.dart';
import '../../widgets/pet_stay_intake_form.dart';
import '../../widgets/stay_date_range_picker_sheet.dart';
import '../../widgets/stay_photo_tour_gallery.dart';
import 'stay_room_detail_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';

enum BookingType {
  service,
  barber,
  dining,
  hospitality,
  petHotel,
  petService,
  automotive,
  health,
  facility,
  beauty,
  retail,
}

class BookingsView extends StatefulWidget {
  final String shopId; //  ADD THIS
  final String shopName;
  final String category;
  final String shopImage;
  final String? initialServiceId;
  final String? initialServiceName;
  final String? initialStaffId;
  final String? initialCourtId;
  final String? initialRoomId;
  final DateTime? initialCheckIn;
  final int? initialNights;
  final int? initialPax;
  final int? initialRoomsCount;
  final String? initialTimeSlot;
  final int? initialDurationHours;

  const BookingsView({
    super.key,
    required this.shopId, //  ADD THIS
    this.shopName = "Zul Barber Shop",
    this.category = "Barber",
    this.shopImage = "https://images.unsplash.com/photo-1517248135467-4c7edcad34c4?q=80&w=400",
    this.initialServiceId,
    this.initialServiceName,
    this.initialStaffId,
    this.initialCourtId,
    this.initialRoomId,
    this.initialCheckIn,
    this.initialNights,
    this.initialPax,
    this.initialRoomsCount,
    this.initialTimeSlot,
    this.initialDurationHours,
  });

  @override
  State<BookingsView> createState() => _BookingsViewState();
}

class _BookingsViewState extends State<BookingsView> {
  List<Map<String, dynamic>> _activeBookings = [];

  late final TextEditingController _customerNameCtrl;
  late final TextEditingController _customerPhoneCtrl;
  late final TextEditingController _bookingNotesCtrl;
  String? _customerNameError;
  String? _customerPhoneError;

  int _selectedDateIndex = 0; // Keep this!
  DateTime _selectedCalendarDate = DateTime.now(); //  ADD THIS FOR THE CALENDAR
  int _selectedTimeIndex = -1;

  final Set<int> _selectedServices = {0};
  final Set<int> _selectedAddons = {};
  bool _hasAllergies = false;

  // Dynamic schedule, holidays, blocked slots, buffers & policy settings
  Map<String, dynamic> _weeklySchedule = {};
  Set<String> _specialHolidays = {};
  List<Map<String, dynamic>> _blockedSlots = [];
  int _slotIntervalMins = 60;
  int _bufferMinutes = 0;
  int _cancellationCutoffHours = 24;
  int _openHour = 9;
  int _openMinute = 0;
  int _closeHour = 22;
  int _closeMinute = 0;

  // Sports courts matrix, equipment rentals & 30m/1.5h duration
  int _facilityDurationMins = 60;
  bool _showCourtMatrixView = false;
  final Map<String, Map<String, dynamic>> _rawCourtsMap = {};
  final Map<String, int> _selectedEquipmentQuantities = {};

  // Service variants, modifiers & deposit payment plan
  final Map<String, Map<String, dynamic>> _rawServiceProducts = {};
  final Map<int, String> _selectedServiceVariants = {};
  final Map<int, Set<String>> _selectedServiceModifiers = {};
  bool _payDepositOnly = false;

  // Niche intake state (Automotive, Muslimah Salon, Spa)
  String _automotiveVehicleType = 'Sedan';
  String _muslimahHairLength = 'Medium';
  bool _muslimahPrivateRoom = true;
  String _spaTherapistGender = 'Any';
  String _spaPressure = 'Medium';
  final Set<String> _spaFocusAreas = {};

  int _selectedPaymentIndex = 0;
  Map<String, dynamic>? _selectedVoucher;
  double _voucherDiscount = 0.0;
  bool _userDismissedVoucher = false;
  bool _useNgamCoins = false;

  int _frontCardIndex = 0;
  int _currentStep = 0;
  bool _isSubmitted = false;
  //  We save the ID here so the success screen can use it
  String _generatedBookingId = "";

  late BookingType _bookingType;
  String _loadedBusinessType = '';
  String _loadedCategoryGroup = '';
  String _loadedBookingMode = '';
  int _facilityDurationHours = 1;
  bool get _isOvernightBooking =>
      _bookingType == BookingType.hospitality || _bookingType == BookingType.petHotel;
  StayProfileConfig? get _stayProfile {
    if (!_isOvernightBooking) return null;
    if (_bookingType == BookingType.petHotel) return StayProfileConfig.petHotel;
    return StayProfileConfig.resolve(
          businessType: _loadedBusinessType,
          categoryGroup: _loadedCategoryGroup,
          bookingMode: _loadedBookingMode,
          category: _shopCategory,
          industry: widget.category,
          hasRooms: true,
        ) ??
        StayProfileConfig.homestay;
  }
  bool get _isFacilityBooking => _bookingType == BookingType.facility;
  bool get _isFutsalBooking {
    if (!_isFacilityBooking) return false;
    if (_loadedBusinessType == 'futsal_court') return true;
    final combined =
        '${_resolvedShopName.toLowerCase()} ${_shopCategory.toLowerCase()} ${widget.category.toLowerCase()}';
    return combined.contains('futsal') ||
        combined.contains('bola') ||
        combined.contains('padang') ||
        combined.contains('turf');
  }

  Color get _accentPrimary => _isFacilityBooking
      ? const Color(0xFF10B981)
      : (_stayProfile?.accentColor ?? const Color(0xFF3B82F6));
  Color get _accentSecondary => _isFacilityBooking
      ? const Color(0xFF059669)
      : (_stayProfile?.accentSecondary ?? const Color(0xFF2563EB));

  int? _parseTimeToMinutes(String t) {
    final p = t.split(':');
    if (p.length < 2) return null;
    final h = int.tryParse(p[0].trim());
    final m = int.tryParse(p[1].trim());
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  String _formatEndTime(String startTime, int durationMins) {
    final startMins = _parseTimeToMinutes(startTime);
    if (startMins == null) return startTime;
    final endTotal = (startMins + durationMins) % (24 * 60);
    final endH = endTotal ~/ 60;
    final endM = endTotal % 60;
    return '${endH.toString().padLeft(2, '0')}:${endM.toString().padLeft(2, '0')}';
  }


  DateTime get _checkOutDate =>
      _selectedCalendarDate.add(Duration(days: _nightsCount.clamp(1, 30)));

  String get _stayCheckInTime {
    final t = (_selectedRoomMap?['check_in_time'] ?? '').trim();
    return t.isNotEmpty ? t : '15:00';
  }

  String get _stayCheckOutTime {
    final t = (_selectedRoomMap?['check_out_time'] ?? '').trim();
    return t.isNotEmpty ? t : '12:00';
  }

  String get _effectiveTargetTime {
    if (_isOvernightBooking) return _stayCheckInTime;
    if (_selectedTimeIndex >= 0 && _selectedTimeIndex < _times.length) {
      return _times[_selectedTimeIndex];
    }
    return '';
  }

  String _fmtShortDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]}';
  }

  String _fmtDayShortDate(DateTime d) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${days[d.weekday - 1]}, ${_fmtShortDate(d)}';
  }

  String get _selectedTimeRangeLabel {
    if (_isOvernightBooking) {
      return '$_stayCheckInTime – $_stayCheckOutTime';
    }
    if (_selectedTimeIndex < 0 || _selectedTimeIndex >= _times.length) return '';
    final start = _times[_selectedTimeIndex];
    final durMins = _effectiveSlotDurationMins;
    if (durMins <= 0) return start;
    return '$start – ${_formatEndTime(start, durMins)}';
  }

  bool _isSlotIncludedInSelectedRange(int index) {
    if (!_isFacilityBooking || _selectedTimeIndex < 0 || _selectedTimeIndex >= _times.length) {
      return false;
    }
    if (index == _selectedTimeIndex) return false;
    final durMins = _facilityDurationMins;
    final stepMins = _activeCourtSlotIntervalMins;
    if (durMins <= stepMins) return false;
    final startMins = _parseTimeToMinutes(_times[_selectedTimeIndex]);
    final slotMins = _parseTimeToMinutes(_times[index]);
    if (startMins == null || slotMins == null) return false;
    final diff = slotMins >= startMins ? slotMins - startMins : (slotMins + 24 * 60) - startMins;
    return diff > 0 && diff < durMins;
  }

  bool _isNightSlot(String time) {
    final mins = _parseTimeToMinutes(time);
    if (mins == null) return false;
    final int nightStart = int.tryParse(_selectedCourtMap?['night_start_hour'] ?? '') ?? 19;
    final h = mins ~/ 60;
    return h >= nightStart || h < 5;
  }

  bool _dbCourtsLoaded = false;
  bool _dbRoomsLoaded = false;
  String _openTimeLabel = '09:00';
  String _closeTimeLabel = '22:00';

  bool get _isTimeFirstFacilityMode =>
      _isFacilityBooking &&
      (widget.initialCourtId == null || widget.initialCourtId!.trim().isEmpty);

  Map<String, String>? get _selectedCourtMap {
    if (!_isFacilityBooking || _staffs.isEmpty) return null;
    final idx = _frontCardIndex.clamp(0, _staffs.length - 1);
    return _staffs[idx];
  }

  bool get _hasDbCourtPricing {
    final c = _selectedCourtMap;
    if (c == null) return false;
    final rate = double.tryParse(c['hourly_rate'] ?? '') ?? 0.0;
    return rate > 0;
  }

  Map<String, String>? get _selectedRoomMap {
    if (!_isOvernightBooking || _staffs.isEmpty) return null;
    final idx = _frontCardIndex.clamp(0, _staffs.length - 1);
    return _staffs[idx];
  }

  bool get _hasDbRoomPricing {
    final r = _selectedRoomMap;
    if (r == null) return false;
    final rate = double.tryParse(r['night_rate'] ?? '') ?? 0.0;
    return rate > 0;
  }

  /// Calculates total stay price across `_nightsCount` starting at `_selectedCalendarDate`,
  /// using weekend rate for Friday/Saturday nights when configured.
  double _calculateRoomTotalForIndex(int roomIdx) {
    if (roomIdx < 0 || roomIdx >= _staffs.length) return 0.0;
    final r = _staffs[roomIdx];
    final double weekdayRate = double.tryParse(r['night_rate'] ?? '') ?? 0.0;
    final double weekendRate = double.tryParse(r['weekend_rate'] ?? '') ?? 0.0;
    if (weekdayRate <= 0) return 0.0;

    final int nights = _nightsCount.clamp(1, 30);
    if (weekendRate <= 0) {
      return double.parse((weekdayRate * nights).toStringAsFixed(2));
    }

    double sum = 0.0;
    for (int offset = 0; offset < nights; offset++) {
      final nightDate = _selectedCalendarDate.add(Duration(days: offset));
      final bool isWeekend = nightDate.weekday == DateTime.friday ||
          nightDate.weekday == DateTime.saturday;
      sum += isWeekend ? weekendRate : weekdayRate;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  double _calculateSelectedRoomTotal() {
    if (!_isOvernightBooking || _staffs.isEmpty) return 0.0;
    final perRoom = _calculateRoomTotalForIndex(_frontCardIndex.clamp(0, _staffs.length - 1));
    return double.parse((perRoom * _stayRoomsCount.clamp(1, 20)).toStringAsFixed(2));
  }

  /// Calculates exact court rental total in 30-min blocks across _facilityDurationMins
  /// (supports 1h, 1.5h, 2h, 3h), applying Weekend rate & per-court Night LED rate.
  double _calculateCourtTotalForIndex(int courtIdx) {
    if (courtIdx < 0 || courtIdx >= _staffs.length) return 0.0;
    final c = _staffs[courtIdx];
    final double dayRate = double.tryParse(c['hourly_rate'] ?? '') ?? 0.0;
    final double nightRate = double.tryParse(c['night_rate'] ?? '') ?? 0.0;
    final double weekendRate = double.tryParse(c['weekend_rate'] ?? '') ?? 0.0;
    final int nightStart = int.tryParse(c['night_start_hour'] ?? '') ?? 19;
    if (dayRate <= 0) return 0.0;

    final bool isWeekend = _selectedCalendarDate.weekday == DateTime.saturday ||
        _selectedCalendarDate.weekday == DateTime.sunday;
    final double effDayRate = (isWeekend && weekendRate > 0) ? weekendRate : dayRate;
    final int blocks = (_facilityDurationMins / 30).round().clamp(1, 16);

    if (nightRate <= 0 || _selectedTimeIndex < 0 || _selectedTimeIndex >= _times.length) {
      return double.parse((effDayRate * (blocks / 2.0)).toStringAsFixed(2));
    }

    final startMins = _parseTimeToMinutes(_times[_selectedTimeIndex]);
    if (startMins == null) {
      return double.parse((effDayRate * (blocks / 2.0)).toStringAsFixed(2));
    }

    double sum = 0.0;
    for (int i = 0; i < blocks; i++) {
      final int hr = ((startMins + i * 30) ~/ 60) % 24;
      final bool isNight = hr >= nightStart || hr < 5;
      sum += (isNight ? nightRate : effDayRate) * 0.5;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  /// Calculates exact court rental total across _facilityDurationMins.
  double _calculateSelectedCourtTotal() {
    if (!_isFacilityBooking || _staffs.isEmpty) return 0.0;
    return _calculateCourtTotalForIndex(_frontCardIndex.clamp(0, _staffs.length - 1));
  }
  List<Map<String, String>> _staffs = [];
  // Data mentah homestay untuk skrin butiran bilik & galeri harta
  final Map<String, Map<String, dynamic>> _rawStayRooms = {};
  List<Map<String, dynamic>> _stayPropertyGallery = [];
  Map<String, dynamic>? _stayPoliciesRaw;
  Map<String, dynamic>? _petPoliciesRaw;
  final List<Map<String, String>> _dates = [];
  final List<String> _times = ["08:00", "09:00", "10:00", "11:00", "12:00", "14:00", "15:00", "16:00", "17:00", "19:00", "20:00"];
  List<Map<String, String>> _servicesList = [];
  List<Map<String, String>> _addonsList = [];

  BookingType _detectBookingType([
    String? overrideCategory,
    String? overrideName,
    String? businessType,
    String? categoryGroup,
    String? bookingMode,
  ]) {
    final cat = (overrideCategory ?? widget.category).toLowerCase().trim();
    final name = (overrideName ?? widget.shopName).toLowerCase().trim();
    final bType = (businessType ?? '').toLowerCase().trim();
    final cGroup = (categoryGroup ?? '').toLowerCase().trim();
    final bMode = (bookingMode ?? '').toLowerCase().trim();

    // 0. 3-LAYER TAXONOMY PRIORITY (Exact business_type & category_group + booking_mode)
    if (bType == 'pet_hotel' ||
        (cGroup == 'pets' && bMode == 'overnight')) {
      return BookingType.petHotel;
    }
    if (bType == 'pet_grooming' || bType == 'pet_clinic') {
      return BookingType.petService;
    }
    if (bType == 'pet_cafe') {
      return BookingType.dining;
    }
    if (bType == 'pet_shop') {
      return BookingType.retail;
    }
    if (cGroup == 'stay' ||
        bType == 'hotel' ||
        bType == 'homestay' ||
        bType == 'chalet' ||
        bType == 'roomstay' ||
        bType == 'resort' ||
        bType == 'glamping' ||
        bMode == 'overnight') {
      return BookingType.hospitality;
    }
    if (bType == 'kedai_makan' || cGroup == 'fnb') {
      return BookingType.dining;
    }
    if (bType == 'barbershop') {
      return BookingType.barber;
    }
    if (cGroup == 'beauty') {
      return BookingType.beauty;
    }
    if (cGroup == 'automotive') {
      return BookingType.automotive;
    }
    if (cGroup == 'health') {
      return BookingType.health;
    }
    if (bType == 'fitness_gym' ||
        bType == 'yoga_pilates' ||
        bType == 'swimming_academy') {
      return BookingType.service;
    }
    if (cGroup == 'sports') {
      return BookingType.facility;
    }
    if (cGroup == 'retail') {
      return BookingType.retail;
    }

    // 0b. PET HOTEL / CAT BOARDING HEURISTIC (must check BEFORE generic 'hotel')
    final combined = '$cat $name $bType $cGroup';
    final hasPetWord = combined.contains('kucing') ||
        combined.contains('cat ') ||
        combined.endsWith('cat') ||
        combined.contains('meow') ||
        combined.contains('pet') ||
        combined.contains('haiwan') ||
        combined.contains('vet') ||
        combined.contains('bulus');
    if (hasPetWord) {
      if (combined.contains('hotel') ||
          combined.contains('asrama') ||
          combined.contains('boarding') ||
          combined.contains('inap') ||
          combined.contains('stay')) {
        return BookingType.petHotel;
      }
      if (combined.contains('groom') ||
          combined.contains('mandi') ||
          combined.contains('spa') ||
          combined.contains('klinik') ||
          combined.contains('clinic') ||
          combined.contains('vet')) {
        return BookingType.petService;
      }
    }

    // 1. HOSPITALITY / HOTEL / RESORT / HOMESTAY / CHALET / ROOMSTAY / PENGINAPAN
    if (cat.contains('hotel') ||
        cat.contains('resort') ||
        cat.contains('homestay') ||
        cat.contains('roomstay') ||
        cat.contains('chalet') ||
        cat.contains('motel') ||
        cat.contains('lodge') ||
        cat.contains('villa') ||
        cat.contains('vila') ||
        cat.contains('stay') ||
        cat.contains('penginapan') ||
        cat.contains('bilik') ||
        cat.contains('guesthouse') ||
        cat.contains('hostel') ||
        cat.contains('glamping') ||
        cat.contains('airbnb') ||
        cat.contains('dorm') ||
        name.contains('hotel') ||
        name.contains('resort') ||
        name.contains('homestay') ||
        name.contains('roomstay') ||
        name.contains('chalet') ||
        name.contains('motel') ||
        name.contains('villa') ||
        name.contains('vila') ||
        name.contains('lodge') ||
        name.contains('stay') ||
        name.contains('glamping') ||
        name.contains('guesthouse') ||
        name.contains('hostel')) {
      return BookingType.hospitality;
    }

    // 2. DINING / KEDAI MAKAN / RESTORAN / F&B
    if (cat == 'fnb' ||
        cat.contains('fnb') ||
        cat.contains('f&b') ||
        cat.contains('food') ||
        cat.contains('makan') ||
        cat.contains('restaurant') ||
        cat.contains('restoran') ||
        cat.contains('cafe') ||
        cat.contains('kafe') ||
        cat.contains('dining') ||
        cat.contains('coffee') ||
        cat.contains('kopi') ||
        cat.contains('kopitiam') ||
        cat.contains('warung') ||
        cat.contains('dapur') ||
        cat.contains('bistro') ||
        cat.contains('kitchen') ||
        cat.contains('bakery') ||
        cat.contains('pastry') ||
        cat.contains('burger') ||
        cat.contains('steamboat') ||
        cat.contains('satay') ||
        cat.contains('sate') ||
        cat.contains('nasi') ||
        cat.contains('mee') ||
        cat.contains('ayam') ||
        cat.contains('seafood') ||
        cat.contains('mamak') ||
        cat.contains('tomyam') ||
        cat.contains('beverage') ||
        cat.contains('minuman') ||
        cat.contains('dessert') ||
        name.contains('cafe') ||
        name.contains('kafe') ||
        name.contains('restoran') ||
        name.contains('restaurant') ||
        name.contains('coffee') ||
        name.contains('kopi') ||
        name.contains('kopitiam') ||
        name.contains('bistro') ||
        name.contains('kitchen') ||
        name.contains('dapur') ||
        name.contains('warung') ||
        name.contains('burger') ||
        name.contains('steamboat') ||
        name.contains('nasi') ||
        name.contains('mee') ||
        name.contains('ayam') ||
        name.contains('satay') ||
        name.contains('sate') ||
        name.contains('seafood') ||
        name.contains('bakery') ||
        name.contains('roti') ||
        name.contains('mamak') ||
        name.contains('tomyam') ||
        name.contains('makan') ||
        name.contains('cendol') ||
        name.contains('laksa')) {
      return BookingType.dining;
    }

    // 3. BARBER / SALON LELAKI / GUNTING RAMBUT
    if (cat.contains('barber') ||
        cat.contains('gunting rambut') ||
        cat.contains('fade') ||
        cat.contains('pomade') ||
        cat.contains('salon lelaki') ||
        name.contains('barber') ||
        name.contains('gunting rambut') ||
        name.contains('barbershop') ||
        name.contains('fade') ||
        name.contains('pomade')) {
      return BookingType.barber;
    }

    // 4. FACILITY / COURT / SUKAN (exclude gym/yoga/swimming which use class/service booking)
    if (cat.contains('court') ||
        cat.contains('gelanggang') ||
        cat.contains('futsal') ||
        cat.contains('badminton') ||
        cat.contains('pickleball') ||
        cat.contains('padel') ||
        cat.contains('tennis') ||
        cat.contains('squash') ||
        cat.contains('padang') ||
        cat.contains('arena') ||
        name.contains('futsal') ||
        name.contains('badminton') ||
        name.contains('pickleball') ||
        name.contains('padel') ||
        name.contains('tennis') ||
        name.contains('court') ||
        name.contains('gelanggang') ||
        name.contains('arena') ||
        name.contains('padang')) {
      return BookingType.facility;
    }

    // 5. AUTOMOTIVE / BENGKEL
    if (cat.contains('workshop') ||
        cat.contains('auto') ||
        cat.contains('car') ||
        cat.contains('motor') ||
        cat.contains('bengkel') ||
        cat.contains('wash') ||
        cat.contains('cucian') ||
        cat.contains('tyre') ||
        cat.contains('tayar') ||
        cat.contains('garage') ||
        cat.contains('detailing') ||
        name.contains('auto') ||
        name.contains('car wash') ||
        name.contains('cucian') ||
        name.contains('bengkel') ||
        name.contains('tyre') ||
        name.contains('tayar') ||
        name.contains('motor') ||
        name.contains('garage') ||
        name.contains('detailing')) {
      return BookingType.automotive;
    }

    // 6. HEALTH / KLINIK / PERUBATAN
    if (cat.contains('health') ||
        cat.contains('clinic') ||
        cat.contains('klinik') ||
        cat.contains('dental') ||
        cat.contains('gigi') ||
        cat.contains('perubatan') ||
        cat.contains('farmasi') ||
        cat.contains('pharmacy') ||
        cat.contains('poliklinik') ||
        cat.contains('doktor') ||
        cat.contains('fisioterapi') ||
        name.contains('clinic') ||
        name.contains('klinik') ||
        name.contains('dental') ||
        name.contains('gigi') ||
        name.contains('poliklinik') ||
        name.contains('farmasi') ||
        name.contains('dr.')) {
      return BookingType.health;
    }

    // 7. BEAUTY / SALON / SPA / ESTETIKA
    if (cat.contains('salon') ||
        cat.contains('spa') ||
        cat.contains('facial') ||
        cat.contains('massage') ||
        cat.contains('urut') ||
        cat.contains('reflexology') ||
        cat.contains('refleksologi') ||
        cat.contains('nail') ||
        cat.contains('kuku') ||
        cat.contains('beauty') ||
        cat.contains('kecantikan') ||
        cat.contains('waxing') ||
        cat.contains('lash') ||
        cat.contains('bulu mata') ||
        cat.contains('estetik') ||
        cat.contains('aesthetic') ||
        cat.contains('makeup') ||
        cat.contains('mekap') ||
        cat.contains('andam') ||
        cat.contains('muslimah') ||
        name.contains('salon') ||
        name.contains('spa') ||
        name.contains('facial') ||
        name.contains('massage') ||
        name.contains('urut') ||
        name.contains('reflexology') ||
        name.contains('refleksologi') ||
        name.contains('nail') ||
        name.contains('beauty') ||
        name.contains('kecantikan') ||
        name.contains('lash') ||
        name.contains('aesthetic') ||
        name.contains('makeup') ||
        name.contains('muslimah')) {
      return BookingType.beauty;
    }

    // 8. RETAIL / SHOPPING / BUTIK / KEDAI RUNCIT
    if (cat.contains('retail') ||
        cat.contains('runcit') ||
        cat.contains('pasar') ||
        cat.contains('market') ||
        cat.contains('grocery') ||
        cat.contains('butik') ||
        cat.contains('boutique') ||
        cat.contains('fashion') ||
        cat.contains('fesyen') ||
        cat.contains('baju') ||
        cat.contains('pakaian') ||
        cat.contains('kasut') ||
        cat.contains('tudung') ||
        cat.contains('jubah') ||
        cat.contains('perfume') ||
        cat.contains('minyak wangi') ||
        cat.contains('aksesori') ||
        cat.contains('bundle') ||
        cat.contains('perabot') ||
        cat.contains('buku') ||
        cat.contains('florist') ||
        cat.contains('bunga') ||
        cat.contains('shopping') ||
        name.contains('butik') ||
        name.contains('boutique') ||
        name.contains('fashion') ||
        name.contains('fesyen') ||
        name.contains('tudung') ||
        name.contains('jubah') ||
        name.contains('perfume') ||
        name.contains('florist') ||
        name.contains('bundle') ||
        name.contains('shopping')) {
      return BookingType.retail;
    }

    // 9. SERVICE / KHIDMAT AM & JURUTEKNIK
    return BookingType.service;
  }

  void _initCategoryTemplate() {
    _bookingType = _detectBookingType();

    List<Map<String, String>> defaultAnyStaff() => [
          {
            "id": "any",
            "name": 'booking.any_available_staff'.tr(),
            "specialty": 'booking.fastest_available_slot'.tr(),
            "rating": "",
            "image": "",
            "is_on_leave": "false",
          },
        ];

    switch (_bookingType) {
      case BookingType.dining:
        _staffs = defaultAnyStaff();
        _servicesList = [];
        _addonsList = [];
        break;

      case BookingType.hospitality:
      case BookingType.petHotel:
        // 100% database-driven: rooms/cabins come from business_settings.operating_hours['rooms'],
        // and optional add-on services come from business_products. No hardcoded dummy data.
        _staffs = [];
        _servicesList = [];
        _addonsList = [];
        break;

      case BookingType.facility:
        if (_times.length <= 11 && !_times.contains('22:00')) {
          _times.addAll(['21:00', '22:00', '23:00']);
        }
        if (_isFutsalBooking && _paxCount == 2) {
          _paxCount = 10;
        }
        // 100% database-driven: courts come from business_settings.operating_hours['courts'],
        // and equipment add-ons come from court['equipment_addons'].
        _staffs = [];
        _servicesList = [];
        _addonsList = [];
        break;

      case BookingType.petService:
      case BookingType.barber:
      case BookingType.automotive:
      case BookingType.health:
      case BookingType.beauty:
      case BookingType.retail:
      case BookingType.service:
        // Real staff come from RPC get_public_bookable_staff; real services from business_products.
        _staffs = defaultAnyStaff();
        _servicesList = [];
        _addonsList = [];
        break;
    }
  }

  late final List<Map<String, dynamic>> _paymentMethods = [
    if (ChipPaymentService.onlinePaymentEnabled) ...[
      {
        "nameKey": "booking.pay_duitnow_qr_title",
        "subtitleKey": "booking.pay_duitnow_qr_sub",
        "icon": HugeIcons.strokeRoundedQrCode,
        "type": "duitnow",
        "badgeKey": "booking.pay_recommended_badge",
      },
      {
        "nameKey": "booking.pay_fpx_title",
        "subtitleKey": "booking.pay_fpx_sub",
        "icon": HugeIcons.strokeRoundedBank,
        "type": "fpx",
      },
      {
        "nameKey": "booking.pay_card_title",
        "subtitleKey": "booking.pay_card_sub",
        "icon": HugeIcons.strokeRoundedCreditCard,
        "type": "card",
      },
    ],
    {
      "nameKey": "booking.pay_counter_title",
      "subtitleKey": "booking.pay_counter_sub",
      "icon": HugeIcons.strokeRoundedCash01,
      "type": "cash",
      if (!ChipPaymentService.onlinePaymentEnabled)
        "badgeKey": "booking.pay_recommended_badge",
    },
  ];

  String _lastPaymentStatus = 'unpaid';
  String _lastPaymentMethod = 'Bayar di Kedai (Tunai)';
  int _paxCount = 2;
  int _nightsCount = 1;
  DateTime? _incompleteStayStart;
  int _stayAdults = 2;
  int _stayChildren = 0;
  int _stayRoomsCount = 1;
  String _stayEta = '15:00';
  final Set<String> _staySpecialRequests = {};
  final TextEditingController _industryDetailCtrl = TextEditingController();
  final List<PetProfileEntry> _petProfiles = [PetProfileEntry()];
  final TextEditingController _petEmergencyPhoneCtrl = TextEditingController();
  final TextEditingController _petPreferredVetCtrl = TextEditingController();
  bool _petPolicyAgreed = false;
  final TextEditingController _stayVehiclePlateCtrl = TextEditingController();
  bool _stayHouseRulesAgreed = false;

  bool get _hasConfiguredHumanHouseRules {
    if (_bookingType != BookingType.hospitality || _stayPoliciesRaw == null) {
      return false;
    }
    final p = _stayPoliciesRaw!;
    final rules = (p['house_rules'] ?? '').toString().trim();
    final quiet = (p['quiet_hours'] ?? '').toString().trim();
    return rules.isNotEmpty ||
        quiet.isNotEmpty ||
        p['no_smoking'] == true ||
        p['no_parties'] == true;
  }

  List<String>? get _resolvedPetAcceptedSpecies {
    final roomId = _selectedRoomMap?['id'] ?? '';
    final rawRoom = roomId.isNotEmpty ? _rawStayRooms[roomId] : null;
    final rawRoomSp = rawRoom?['accepted_species'];
    if (rawRoomSp is List && rawRoomSp.isNotEmpty) {
      final list = rawRoomSp
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      if (list.isNotEmpty) return list;
    }
    final rawPolSp = _petPoliciesRaw?['accepted_species'];
    if (rawPolSp is List && rawPolSp.isNotEmpty) {
      final list = rawPolSp
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      if (list.isNotEmpty) return list;
    }
    return null;
  }

  void _syncPetProfilesToCount(int targetCount) {
    final safeCount = targetCount.clamp(1, 20);
    final allowed = _resolvedPetAcceptedSpecies;
    final defaultSpecies = (allowed != null && allowed.isNotEmpty)
        ? allowed.first
        : 'cat';
    while (_petProfiles.length < safeCount) {
      _petProfiles.add(PetProfileEntry(species: defaultSpecies));
    }
    if (_petProfiles.length > safeCount && safeCount >= 1) {
      // Only shrink trailing untouched profiles so user work is never lost
      while (_petProfiles.length > safeCount) {
        final last = _petProfiles.last;
        if (last.name.trim().isEmpty && last.breed.trim().isEmpty) {
          _petProfiles.removeLast();
        } else {
          break;
        }
      }
    }
    if (_petEmergencyPhoneCtrl.text.trim().isEmpty &&
        _customerPhoneCtrl.text.trim().isNotEmpty) {
      _petEmergencyPhoneCtrl.text = _customerPhoneCtrl.text.trim();
    }
  }

  String? _validatePetIntake() {
    if (_bookingType != BookingType.petHotel && _bookingType != BookingType.petService) {
      return null;
    }
    if (_petProfiles.isEmpty) {
      return 'pet_stay.err_name_required'.tr(args: ['1']);
    }
    final reqVacc = _petPoliciesRaw?['require_vaccination'] == true;
    final reqNeut = _petPoliciesRaw?['require_neutered'] == true;
    final allowed = _resolvedPetAcceptedSpecies;
    for (int i = 0; i < _petProfiles.length; i++) {
      final err = _petProfiles[i].validate(
        i,
        requireVaccination: reqVacc,
        requireNeutered: reqNeut,
        acceptedSpecies: allowed,
      );
      if (err != null) return err;
    }
    if (!_isValidPhone(_petEmergencyPhoneCtrl.text.trim())) {
      return 'pet_stay.err_emergency_phone_required'.tr();
    }
    if (!_petPolicyAgreed) {
      return 'pet_stay.err_policy_agree_required'.tr();
    }
    return null;
  }

  StreamSubscription<List<Map<String, dynamic>>>? _timeStream;
  String? _holdingRecordId;

  bool _isOverlapPgError(PostgrestException e) {
    final msg = e.message.toLowerCase();
    return e.code == '23505' ||
        e.code == '23P01' ||
        msg.contains('overlap') ||
        msg.contains('already booked') ||
        msg.contains('duplicate');
  }

  String _padTime(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length < 2) return raw.trim();
    final h = int.tryParse(parts[0].trim());
    final m = int.tryParse(parts[1].trim());
    if (h == null || m == null) return raw.trim();
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  double _parseMoney(String s) =>
      double.tryParse(RegExp(r'[0-9]+(\.[0-9]+)?').firstMatch(s)?.group(0) ?? '') ?? 0.0;

  String _fmtMoney(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  String _formatDurationLabel(int mins) {
    if (mins % 60 == 0) {
      return 'booking.hours_unit'.tr(args: ['${mins ~/ 60}']);
    }
    final hrs = mins / 60.0;
    return 'booking.hours_unit'.tr(args: [hrs.toStringAsFixed(1)]);
  }

  bool get _isMuslimahSalon {
    if (_bookingType != BookingType.beauty) return false;
    final combined =
        '$_loadedBusinessType $_shopCategory ${widget.category} $_resolvedShopName'.toLowerCase();
    return _loadedBusinessType == 'muslimah_salon' || combined.contains('muslimah');
  }

  bool get _isSpaOrMassage {
    if (_bookingType != BookingType.beauty) return false;
    final combined =
        '$_loadedBusinessType $_shopCategory ${widget.category} $_resolvedShopName'.toLowerCase();
    return _loadedBusinessType == 'spa_massage' ||
        combined.contains('spa') ||
        combined.contains('urut') ||
        combined.contains('massage') ||
        combined.contains('reflexology');
  }

  int get _activeCourtSlotIntervalMins {
    final c = _selectedCourtMap;
    final courtInt = int.tryParse(c?['slot_interval_minutes'] ?? '') ?? 0;
    if (courtInt == 30 || courtInt == 60) return courtInt;
    return _slotIntervalMins == 30 ? 30 : 60;
  }

  List<int> get _courtDurationOptionsMins =>
      _activeCourtSlotIntervalMins == 30 ? const [60, 90, 120, 180] : const [60, 120, 180, 240];

  int get _effectiveSlotDurationMins {
    if (_isFacilityBooking) return _facilityDurationMins.clamp(30, 480);
    if (_totalTime > 0) return _totalTime.clamp(15, 480);
    return _slotIntervalMins.clamp(15, 120);
  }

  List<Map<String, dynamic>> get _activeCourtEquipmentList {
    if (!_isFacilityBooking) return const [];
    final selId = _selectedCourtMap?['id'] ?? '';
    final rawCourt = selId.isNotEmpty ? _rawCourtsMap[selId] : null;
    final rawEq = rawCourt?['equipment_addons'];
    if (rawEq is List && rawEq.isNotEmpty) {
      return rawEq.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    // Fallback: collect unique equipment across venue courts
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final c in _rawCourtsMap.values) {
      if (c['equipment_addons'] is List) {
        for (final item in (c['equipment_addons'] as List)) {
          if (item is! Map) continue;
          final m = Map<String, dynamic>.from(item);
          final name = (m['name'] ?? '').toString().trim();
          if (name.isNotEmpty && seen.add(name.toLowerCase())) out.add(m);
        }
      }
    }
    return out;
  }

  List<Map<String, dynamic>> _selectedEquipmentLines() {
    if (!_isFacilityBooking || _selectedEquipmentQuantities.isEmpty) return const [];
    final equipByName = <String, Map<String, dynamic>>{};
    for (final eq in _activeCourtEquipmentList) {
      final n = (eq['name'] ?? '').toString().trim();
      if (n.isNotEmpty) equipByName[n] = eq;
    }
    final double durHours = _facilityDurationMins / 60.0;
    final lines = <Map<String, dynamic>>[];
    _selectedEquipmentQuantities.forEach((name, qty) {
      if (qty <= 0) return;
      final eq = equipByName[name];
      if (eq == null) return;
      final double unitPrice = (eq['price'] as num?)?.toDouble() ?? 0.0;
      final String billing = (eq['billing'] ?? 'per_booking').toString();
      final double mult = billing == 'per_hour' ? durHours : 1.0;
      final double sub = double.parse((unitPrice * qty * mult).toStringAsFixed(2));
      lines.add({
        'name': name,
        'qty': qty,
        'unit_price': unitPrice,
        'billing': billing,
        'subtotal': sub,
      });
    });
    return lines;
  }

  double get _equipmentTotalRm {
    double sum = 0.0;
    for (final line in _selectedEquipmentLines()) {
      sum += (line['subtotal'] as num?)?.toDouble() ?? 0.0;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  List<Map<String, dynamic>> _extractProductVariants(Map<String, dynamic> raw) {
    final v = raw['variants'];
    if (v is List) {
      return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).where((e) => (e['name'] ?? '').toString().trim().isNotEmpty).toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> _extractProductModifiers(Map<String, dynamic> raw) {
    final m = raw['modifiers'];
    if (m is List) {
      return m.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).where((e) => (e['name'] ?? '').toString().trim().isNotEmpty).toList();
    }
    return const [];
  }

  void _autoSelectDefaultVariantForService(int idx, List<Map<String, dynamic>> variants) {
    if (variants.isEmpty) return;
    if (_selectedServiceVariants[idx] != null) return;
    if (_bookingType == BookingType.automotive && _automotiveVehicleType.isNotEmpty) {
      final match = variants.where((v) =>
          (v['name'] ?? '').toString().toLowerCase().contains(_automotiveVehicleType.toLowerCase()));
      if (match.isNotEmpty) {
        _selectedServiceVariants[idx] = match.first['name'].toString();
        return;
      }
    }
    _selectedServiceVariants[idx] = variants.first['name'].toString();
  }

  double _effectiveServiceUnitPrice(int idx) {
    if (idx < 0 || idx >= _servicesList.length) return 0.0;
    double price = _parseMoney(_servicesList[idx]['price'] ?? '');
    final id = _servicesList[idx]['id'] ?? '';
    final raw = _rawServiceProducts[id];
    if (raw != null) {
      final chosenVar = _selectedServiceVariants[idx];
      if (chosenVar != null) {
        for (final v in _extractProductVariants(raw)) {
          if ((v['name'] ?? '').toString() == chosenVar) {
            final vp = (v['price'] as num?)?.toDouble() ?? 0.0;
            if (vp > 0) price = vp;
            break;
          }
        }
      }
      final chosenMods = _selectedServiceModifiers[idx] ?? const <String>{};
      if (chosenMods.isNotEmpty) {
        for (final m in _extractProductModifiers(raw)) {
          if (chosenMods.contains((m['name'] ?? '').toString())) {
            price += (m['price'] as num?)?.toDouble() ?? 0.0;
          }
        }
      }
    }
    return double.parse(price.toStringAsFixed(2));
  }

  int _effectiveServiceDurationMins(int idx) {
    if (idx < 0 || idx >= _servicesList.length) return 0;
    int dur = int.tryParse((_servicesList[idx]['time'] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final id = _servicesList[idx]['id'] ?? '';
    final raw = _rawServiceProducts[id];
    if (raw != null) {
      final chosenMods = _selectedServiceModifiers[idx] ?? const <String>{};
      if (chosenMods.isNotEmpty) {
        for (final m in _extractProductModifiers(raw)) {
          if (chosenMods.contains((m['name'] ?? '').toString())) {
            dur += (m['duration_minutes'] as num?)?.toInt() ?? 0;
          }
        }
      }
    }
    return dur;
  }

  List<Map<String, dynamic>> _buildSelectedServicesMetadata() {
    final out = <Map<String, dynamic>>[];
    for (final i in _selectedServices) {
      if (i < 0 || i >= _servicesList.length) continue;
      final s = _servicesList[i];
      out.add({
        'service_id': s['id'] ?? '',
        'name': s['name'] ?? '',
        if ((_selectedServiceVariants[i] ?? '').isNotEmpty)
          'variant_name': _selectedServiceVariants[i],
        if ((_selectedServiceModifiers[i] ?? const <String>{}).isNotEmpty)
          'modifiers': _selectedServiceModifiers[i]!.toList(),
        'price': _effectiveServiceUnitPrice(i),
        'duration_mins': _effectiveServiceDurationMins(i),
        'deposit_rm': double.tryParse(s['deposit_amount'] ?? '') ?? 0.0,
      });
    }
    return out;
  }

  double get _requiredDepositAmount {
    if (_isOvernightBooking) return 0.0;
    double dep = 0.0;
    for (final i in _selectedServices) {
      if (i < 0 || i >= _servicesList.length) continue;
      dep += double.tryParse(_servicesList[i]['deposit_amount'] ?? '') ?? 0.0;
    }
    return double.parse(dep.toStringAsFixed(2));
  }

  bool get _canPayDepositOnline =>
      ChipPaymentService.onlinePaymentEnabled &&
      _requiredDepositAmount > 0 &&
      _requiredDepositAmount < _totalPrice;

  bool get _isDepositModeActive {
    if (!_canPayDepositOnline || !_payDepositOnly) return false;
    final pType = _selectedPaymentIndex < _paymentMethods.length
        ? (_paymentMethods[_selectedPaymentIndex]['type'] ?? '').toString()
        : '';
    return pType != 'cash';
  }

  double get _payableNowAmount =>
      _isDepositModeActive ? _requiredDepositAmount : _totalPrice;

  bool _isDateClosedOrHoliday(DateTime date) {
    final iso = StayAvailabilityHelper.formatIsoDate(date);
    if (_specialHolidays.contains(iso)) return true;
    if (_weeklySchedule.isNotEmpty) {
      const keys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
      const fullKeys = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
      final entry = _weeklySchedule[keys[date.weekday - 1]] ??
          _weeklySchedule[fullKeys[date.weekday - 1]];
      if (entry is Map && (entry['is_closed'] == true || entry['closed'] == true)) {
        return true;
      }
    }
    return false;
  }

  void _rebuildTimesForSelectedDate() {
    int openMins = _openHour * 60 + _openMinute;
    int closeMins = _closeHour * 60 + _closeMinute;
    int? breakStartMins;
    int? breakEndMins;

    if (_weeklySchedule.isNotEmpty) {
      const keys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
      const fullKeys = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
      final wd = _selectedCalendarDate.weekday - 1;
      final entry = _weeklySchedule[keys[wd]] ?? _weeklySchedule[fullKeys[wd]];
      if (entry is Map) {
        if (entry['is_closed'] == true || entry['closed'] == true) {
          _times.clear();
          return;
        }
        final dOpen = _parseTimeToMinutes((entry['open'] ?? entry['open_time'] ?? '').toString());
        final dClose = _parseTimeToMinutes((entry['close'] ?? entry['close_time'] ?? '').toString());
        if (dOpen != null) openMins = dOpen;
        if (dClose != null) closeMins = dClose;
        breakStartMins = _parseTimeToMinutes((entry['break_start'] ?? '').toString());
        breakEndMins = _parseTimeToMinutes((entry['break_end'] ?? '').toString());
      }
    }

    _openTimeLabel = '${(openMins ~/ 60).toString().padLeft(2, '0')}:${(openMins % 60).toString().padLeft(2, '0')}';
    _closeTimeLabel = '${(closeMins ~/ 60).toString().padLeft(2, '0')}:${(closeMins % 60).toString().padLeft(2, '0')}';

    final int step = _isFacilityBooking ? _activeCourtSlotIntervalMins : _slotIntervalMins.clamp(15, 60);
    final int effClose = closeMins <= openMins ? closeMins + 24 * 60 : closeMins;
    final List<String> generated = [];
    for (int m = openMins; m < effClose; m += step) {
      final int wrapped = m % (24 * 60);
      if (breakStartMins != null &&
          breakEndMins != null &&
          wrapped >= breakStartMins &&
          wrapped < breakEndMins) {
        continue;
      }
      final hh = (wrapped ~/ 60).toString().padLeft(2, '0');
      final mm = (wrapped % 60).toString().padLeft(2, '0');
      generated.add('$hh:$mm');
    }

    if (generated.isNotEmpty) {
      _times
        ..clear()
        ..addAll(generated);
    }
  }

  int _serviceMultiplier(int serviceIdx) {
    if (_isOvernightBooking && !_hasDbRoomPricing) return _nightsCount;
    if (_isFacilityBooking && serviceIdx >= 0 && serviceIdx < _servicesList.length) {
      final dur = int.tryParse((_servicesList[serviceIdx]["time"] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 60;
      if (dur <= 60) return _facilityDurationHours;
    }
    return 1;
  }

  double get _subtotal {
    double total = 0;
    if (_isFacilityBooking && _hasDbCourtPricing) {
      total += _calculateSelectedCourtTotal();
    }
    if (_isFacilityBooking) {
      total += _equipmentTotalRm;
    }
    if (_isOvernightBooking && _hasDbRoomPricing) {
      total += _calculateSelectedRoomTotal();
    }
    for (int i in _selectedServices) {
      if (i >= 0 && i < _servicesList.length) {
        total += _effectiveServiceUnitPrice(i) * _serviceMultiplier(i);
      }
    }
    for (int i in _selectedAddons) {
      if (i >= 0 && i < _addonsList.length) {
        total += _parseMoney(_addonsList[i]["price"] ?? '');
      }
    }
    return double.parse(total.toStringAsFixed(2));
  }

  NgamCoinsCalculation get _coinCalc =>
      NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: NgamCoinsService.balanceNotifier.value,
        orderSubtotal: _subtotal,
        payableAfterVoucher: (_subtotal - _voucherDiscount).clamp(0.0, 999999.0),
      );

  int get _coinsToUse => _useNgamCoins ? _coinCalc.redeemableCoins : 0;

  double get _coinDiscountAmount => _useNgamCoins ? _coinCalc.discountRm : 0.0;

  double get _totalPrice {
    final sub = _subtotal;
    final total =
        (sub - _voucherDiscount - _coinDiscountAmount).clamp(0.0, 999999.0);
    return double.parse(total.toStringAsFixed(2));
  }

  String get _totalPriceLabel => _fmtMoney(_totalPrice);

  int get _totalTime {
    int time = 0;
    for (int i in _selectedServices) {
      if (i >= 0 && i < _servicesList.length) {
        final dur = _effectiveServiceDurationMins(i);
        time += dur * (_isFacilityBooking && dur <= 60 ? _facilityDurationHours : 1);
      }
    }
    for (int i in _selectedAddons) {
      if (i >= 0 && i < _addonsList.length) {
        time += int.tryParse((_addonsList[i]["time"] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      }
    }
    if (_isFacilityBooking && time < _facilityDurationMins) {
      return _facilityDurationMins;
    }
    return time;
  }

  String get _pageTitle {
    if (_isSubmitted) return 'booking.complete_title'.tr();
    switch (_bookingType) {
      case BookingType.dining:
        if (_currentStep == 0) return 'booking.select_table'.tr();
        if (_currentStep == 1) return 'booking.step1_dining'.tr();
        return 'booking.step2_dining'.tr();
      case BookingType.hospitality:
        if (_currentStep == 0) return 'booking.select_room'.tr();
        if (_currentStep == 1) return 'booking.step1_stay'.tr();
        return 'booking.step2_stay'.tr();
      case BookingType.petHotel:
        if (_currentStep == 0) return "booking.pet_hotel_step_0".tr();
        if (_currentStep == 1) return "booking.pet_hotel_step_1".tr();
        return "booking.pet_hotel_step_2".tr();
      case BookingType.petService:
        if (_currentStep == 0) return "booking.pet_service_step_0".tr();
        if (_currentStep == 1) return "booking.pet_service_step_1".tr();
        return "booking.pet_service_step_2".tr();
      case BookingType.barber:
        if (_currentStep == 0) return 'booking.select_barber'.tr();
        if (_currentStep == 1) return 'booking.step1_barber'.tr();
        return 'booking.step2_barber'.tr();
      case BookingType.automotive:
        if (_currentStep == 0) return 'booking.select_station'.tr();
        if (_currentStep == 1) return 'booking.step1_automotive'.tr();
        return 'booking.step2_automotive'.tr();
      case BookingType.health:
        if (_currentStep == 0) return 'booking.select_doctor'.tr();
        if (_currentStep == 1) return 'booking.step1_health'.tr();
        return 'booking.step2_health'.tr();
      case BookingType.facility:
        if (_isFutsalBooking) {
          if (_currentStep == 0) return "booking.futsal_step_0".tr();
          if (_currentStep == 1) return "booking.futsal_step_1".tr();
          return "booking.futsal_step_2".tr();
        }
        if (_currentStep == 0) return 'booking.select_court'.tr();
        if (_currentStep == 1) return 'booking.step1_court'.tr();
        return 'booking.step2_court'.tr();
      case BookingType.beauty:
        if (_currentStep == 0) return 'booking.select_therapist'.tr();
        if (_currentStep == 1) return 'booking.step1_beauty'.tr();
        return 'booking.step2_beauty'.tr();
      case BookingType.retail:
        if (_currentStep == 0) return 'booking.select_session'.tr();
        if (_currentStep == 1) return 'booking.step1_retail'.tr();
        return 'booking.step2_retail'.tr();
      case BookingType.service:
        if (_currentStep == 0) return 'booking.select_specialist'.tr();
        if (_currentStep == 1) return 'booking.step1_service'.tr();
        return 'booking.step2_service'.tr();
    }
  }

  String get _mainServiceTitle {
    switch (_bookingType) {
      case BookingType.dining: return 'booking.service_title_dining'.tr();
      case BookingType.hospitality: return 'booking.service_title_stay'.tr();
      case BookingType.petHotel: return "booking.pet_hotel_service_title".tr();
      case BookingType.petService: return "booking.pet_service_service_title".tr();
      case BookingType.barber: return 'booking.service_title_barber'.tr();
      case BookingType.automotive: return 'booking.service_title_automotive'.tr();
      case BookingType.health: return 'booking.service_title_health'.tr();
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_service_title".tr()
            : 'booking.service_title_court'.tr();
      case BookingType.beauty: return 'booking.service_title_beauty'.tr();
      case BookingType.retail: return 'booking.service_title_retail'.tr();
      case BookingType.service: return 'booking.service_title_general'.tr();
    }
  }

  String get _addonsTitle {
    switch (_bookingType) {
      case BookingType.dining: return 'booking.addons_title_dining'.tr();
      case BookingType.hospitality: return 'booking.addons_title_stay'.tr();
      case BookingType.petHotel: return "booking.pet_hotel_addons_title".tr();
      case BookingType.petService: return "booking.pet_service_addons_title".tr();
      case BookingType.barber: return 'booking.addons_title_barber'.tr();
      case BookingType.automotive: return 'booking.addons_title_automotive'.tr();
      case BookingType.health: return 'booking.addons_title_health'.tr();
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_addons_title".tr()
            : 'booking.addons_title_court'.tr();
      case BookingType.beauty: return 'booking.addons_title_beauty'.tr();
      case BookingType.retail: return 'booking.addons_title_retail'.tr();
      case BookingType.service: return 'booking.addons_title_general'.tr();
    }
  }

  String get _healthToggleTitle {
    switch (_bookingType) {
      case BookingType.dining: return 'booking.toggle_title_dining'.tr();
      case BookingType.hospitality: return 'booking.toggle_title_stay'.tr();
      case BookingType.petHotel: return "booking.pet_hotel_toggle_title".tr();
      case BookingType.petService: return "booking.pet_service_toggle_title".tr();
      case BookingType.barber: return 'booking.toggle_title_barber'.tr();
      case BookingType.automotive: return 'booking.toggle_title_automotive'.tr();
      case BookingType.health: return 'booking.toggle_title_health'.tr();
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_toggle_title".tr()
            : 'booking.toggle_title_court'.tr();
      case BookingType.beauty: return 'booking.toggle_title_beauty'.tr();
      case BookingType.retail: return 'booking.toggle_title_retail'.tr();
      case BookingType.service: return 'booking.toggle_title_general'.tr();
    }
  }

  String get _healthToggleSubtitle {
    switch (_bookingType) {
      case BookingType.dining: return 'booking.toggle_sub_dining'.tr();
      case BookingType.hospitality: return 'booking.toggle_sub_stay'.tr();
      case BookingType.petHotel: return "booking.pet_hotel_toggle_sub".tr();
      case BookingType.petService: return "booking.pet_service_toggle_sub".tr();
      case BookingType.barber: return 'booking.toggle_sub_barber'.tr();
      case BookingType.automotive: return 'booking.toggle_sub_automotive'.tr();
      case BookingType.health: return 'booking.toggle_sub_health'.tr();
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_toggle_sub".tr()
            : 'booking.toggle_sub_court'.tr();
      case BookingType.beauty: return 'booking.toggle_sub_beauty'.tr();
      case BookingType.retail: return 'booking.toggle_sub_retail'.tr();
      case BookingType.service: return 'booking.toggle_sub_general'.tr();
    }
  }

  String get _providerSummaryLabel {
    switch (_bookingType) {
      case BookingType.dining: return 'booking.provider_dining'.tr();
      case BookingType.hospitality: return 'booking.provider_stay'.tr();
      case BookingType.petHotel: return "booking.pet_hotel_provider_label".tr();
      case BookingType.petService: return "booking.pet_service_provider_label".tr();
      case BookingType.barber: return 'booking.provider_barber'.tr();
      case BookingType.automotive: return 'booking.provider_automotive'.tr();
      case BookingType.health: return 'booking.provider_health'.tr();
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_provider_label".tr()
            : 'booking.provider_court'.tr();
      case BookingType.beauty: return 'booking.provider_beauty'.tr();
      case BookingType.retail: return 'booking.provider_retail'.tr();
      case BookingType.service: return 'booking.provider_general'.tr();
    }
  }

  dynamic get _providerSummaryIcon {
    switch (_bookingType) {
      case BookingType.dining:
        return HugeIcons.strokeRoundedRestaurant01;
      case BookingType.hospitality:
        return HugeIcons.strokeRoundedBedDouble;
      case BookingType.petHotel:
        return HugeIcons.strokeRoundedHome01;
      case BookingType.petService:
        return HugeIcons.strokeRoundedSparkles;
      case BookingType.barber:
        return HugeIcons.strokeRoundedScissor;
      case BookingType.automotive:
        return HugeIcons.strokeRoundedCar01;
      case BookingType.health:
        return HugeIcons.strokeRoundedHospital02;
      case BookingType.facility:
        return _isFutsalBooking
            ? HugeIcons.strokeRoundedFootballPitch
            : HugeIcons.strokeRoundedBadminton;
      case BookingType.beauty:
        return HugeIcons.strokeRoundedSparkles;
      case BookingType.retail:
        return HugeIcons.strokeRoundedShoppingCart02;
      case BookingType.service:
        return HugeIcons.strokeRoundedWrench01;
    }
  }

  // ─── Playtomic / Fresha / Niche UI Builders ───────────────────────────────

  Widget _buildServiceFirstQuickBar(bool isDark) {
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedSparkles,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'booking.quick_service_title'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      'booking.quick_service_sub'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              if (_selectedServices.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.12),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    '${_totalTime}m • RM$_totalPriceLabel',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _accentPrimary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: _servicesList.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final s = _servicesList[idx];
                final bool selected = _selectedServices.contains(idx);
                return GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      if (selected) {
                        if (_selectedServices.length > 1) {
                          _selectedServices.remove(idx);
                          _selectedServiceVariants.remove(idx);
                          _selectedServiceModifiers.remove(idx);
                        }
                      } else {
                        _selectedServices.add(idx);
                        final rawP = _rawServiceProducts[s['id'] ?? ''];
                        if (rawP != null) {
                          _autoSelectDefaultVariantForService(idx, _extractProductVariants(rawP));
                        }
                      }
                      if (_selectedTimeIndex >= 0 &&
                          _selectedTimeIndex < _times.length &&
                          !_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
                        _selectedTimeIndex = -1;
                        _selectedTime = '';
                      }
                    });
                    _refreshBookingVoucher();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: selected
                          ? _accentPrimary
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.black.withValues(alpha: 0.04)),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: selected
                            ? _accentPrimary
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.08)),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${s['name']} · ${s['time']}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                            color: selected
                                ? Colors.white
                                : (isDark ? Colors.white70 : const Color(0xFF334155)),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCourtAvailabilityMatrix(bool isDark) {
    final visibleTimes = _times.where((t) {
      for (int c = 0; c < _staffs.length; c++) {
        if (_canFitDurationFrom(t, _selectedDateIndex, courtIndex: c)) return true;
      }
      return false;
    }).toList();
    if (visibleTimes.isEmpty) {
      return Text(
        'booking.no_slots_today'.tr(),
        style: TextStyle(
          fontSize: 12.5,
          color: isDark ? Colors.white60 : const Color(0xFF64748B),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(width: 96),
              ...visibleTimes.map((t) => SizedBox(
                    width: 62,
                    child: Center(
                      child: Text(
                        t,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white70 : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  )),
            ],
          ),
          const SizedBox(height: 8),
          ...List.generate(_staffs.length, (cIdx) {
            final court = _staffs[cIdx];
            return Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      court['name'] ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  ...visibleTimes.map((t) {
                    final tIdx = _times.indexOf(t);
                    final bool free = _canFitDurationFrom(t, _selectedDateIndex, courtIndex: cIdx);
                    final bool isSel = _frontCardIndex == cIdx && _selectedTimeIndex == tIdx;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: GestureDetector(
                        onTap: !free
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _frontCardIndex = cIdx;
                                  _selectedTimeIndex = tIdx;
                                  _selectedTime = t;
                                  final mp = int.tryParse(court['max_players'] ?? '');
                                  if (mp != null && mp > 0) _paxCount = mp.clamp(1, 30);
                                });
                              },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 56,
                          height: 32,
                          decoration: BoxDecoration(
                            color: isSel
                                ? _accentPrimary
                                : (free
                                    ? _accentPrimary.withValues(alpha: isDark ? 0.16 : 0.11)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.03)
                                        : Colors.black.withValues(alpha: 0.04))),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: isSel
                                  ? _accentPrimary
                                  : (free
                                      ? _accentPrimary.withValues(alpha: 0.45)
                                      : Colors.transparent),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              isSel
                                  ? '✓'
                                  : (free ? 'booking.matrix_free'.tr() : '—'),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: isSel
                                    ? Colors.white
                                    : (free
                                        ? (isDark ? const Color(0xFF6EE7B7) : _accentSecondary)
                                        : (isDark ? Colors.white24 : Colors.black26)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildEquipmentRentalCard(bool isDark, List<Map<String, dynamic>> equipList) {
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: HugeIcon(
                  icon: _providerSummaryIcon,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'booking.equipment_rental_title'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      'booking.equipment_rental_sub'.tr(),
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...equipList.map((eq) {
            final name = (eq['name'] ?? '').toString().trim();
            final double price = (eq['price'] as num?)?.toDouble() ?? 0.0;
            final String billing = (eq['billing'] ?? 'per_booking').toString();
            final int qty = _selectedEquipmentQuantities[name] ?? 0;
            final String rateTag = billing == 'per_hour'
                ? 'RM${_fmtMoney(price)}/${'booking.per_hour_short'.tr()}'
                : 'RM${_fmtMoney(price)}/${'booking.per_booking_short'.tr()}';
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          rateTag,
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: qty <= 0
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  if (qty <= 1) {
                                    _selectedEquipmentQuantities.remove(name);
                                  } else {
                                    _selectedEquipmentQuantities[name] = qty - 1;
                                  }
                                });
                                _refreshBookingVoucher();
                              },
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: qty > 0 ? 0.1 : 0.04)
                                : Colors.black.withValues(alpha: qty > 0 ? 0.07 : 0.03),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedRemove01,
                              size: 14,
                              color: qty > 0
                                  ? (isDark ? Colors.white : const Color(0xFF0F172A))
                                  : (isDark ? Colors.white24 : Colors.black26),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 28,
                        child: Center(
                          child: Text(
                            '$qty',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: qty >= 10
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedEquipmentQuantities[name] = qty + 1);
                                _refreshBookingVoucher();
                              },
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: _accentPrimary.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedAdd01,
                              size: 14,
                              color: _accentPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildCourtPriceBreakdownCard(bool isDark) {
    final c = _selectedCourtMap;
    if (c == null) return const SizedBox.shrink();
    final double dayRate = double.tryParse(c['hourly_rate'] ?? '') ?? 0.0;
    final double nightRate = double.tryParse(c['night_rate'] ?? '') ?? 0.0;
    final double weekendRate = double.tryParse(c['weekend_rate'] ?? '') ?? 0.0;
    final int nightStart = int.tryParse(c['night_start_hour'] ?? '') ?? 19;
    final bool isWeekend = _selectedCalendarDate.weekday == DateTime.saturday ||
        _selectedCalendarDate.weekday == DateTime.sunday;
    final int startMins = (_selectedTimeIndex >= 0 && _selectedTimeIndex < _times.length)
        ? (_parseTimeToMinutes(_times[_selectedTimeIndex]) ?? 9 * 60)
        : 9 * 60;
    final int blocks = (_facilityDurationMins / 30).round().clamp(1, 16);
    int dayBlocks = 0;
    int nightBlocks = 0;
    for (int i = 0; i < blocks; i++) {
      final int hr = ((startMins + i * 30) ~/ 60) % 24;
      final bool isNight = nightRate > 0 && (hr >= nightStart || hr < 5);
      if (isNight) {
        nightBlocks++;
      } else {
        dayBlocks++;
      }
    }
    final double baseDayRate = (isWeekend && weekendRate > 0) ? weekendRate : dayRate;
    return _buildGlassBox(
      isDark: isDark,
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'booking.rate_breakdown_title'.tr(),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          if (dayBlocks > 0)
            _buildReceiptRow(
              '${isWeekend && weekendRate > 0 ? 'booking.weekend_rate_label'.tr() : 'booking.day_rate_label'.tr()} (${_formatDurationLabel(dayBlocks * 30)} × RM${_fmtMoney(baseDayRate)}/hr)',
              'RM${_fmtMoney(baseDayRate * (dayBlocks / 2.0))}',
              isDark,
            ),
          if (nightBlocks > 0)
            _buildReceiptRow(
              '${'booking.night_rate_label'.tr()} (${_formatDurationLabel(nightBlocks * 30)} × RM${_fmtMoney(nightRate)}/hr)',
              'RM${_fmtMoney(nightRate * (nightBlocks / 2.0))}',
              isDark,
            ),
        ],
      ),
    );
  }

  Widget _buildPaymentPlanCard(bool isDark) {
    final double dep = _requiredDepositAmount;
    final double bal = (_totalPrice - dep).clamp(0.0, 999999.0);
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'booking.payment_plan_title'.tr(),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _payDepositOnly = true;
                      if (_selectedPaymentIndex < _paymentMethods.length &&
                          _paymentMethods[_selectedPaymentIndex]['type'] == 'cash') {
                        _selectedPaymentIndex = 0;
                      }
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _payDepositOnly
                          ? _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.12)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.04)
                              : Colors.black.withValues(alpha: 0.03)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _payDepositOnly ? _accentPrimary : Colors.transparent,
                        width: 1.3,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'booking.pay_deposit_option'.tr(args: ['RM${_fmtMoney(dep)}']),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'booking.balance_later_sub'.tr(args: ['RM${_fmtMoney(bal)}']),
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _payDepositOnly = false);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: !_payDepositOnly
                          ? _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.12)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.04)
                              : Colors.black.withValues(alpha: 0.03)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: !_payDepositOnly ? _accentPrimary : Colors.transparent,
                        width: 1.3,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'booking.pay_full_option'.tr(args: ['RM$_totalPriceLabel']),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'booking.pay_full_option_sub'.tr(),
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAutomotiveIntakeCard(bool isDark) {
    const vehicleTypes = ['Sedan', 'Hatchback', 'SUV', 'MPV', '4x4', 'Motorcycle'];
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(icon: HugeIcons.strokeRoundedCar01, size: 17, color: _accentPrimary),
              const SizedBox(width: 8),
              Text(
                'booking.automotive_intake_title'.tr(),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: vehicleTypes.map((vt) {
              final bool sel = _automotiveVehicleType == vt;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _automotiveVehicleType = vt;
                    for (final idx in _selectedServices) {
                      final rawP = _rawServiceProducts[_servicesList[idx]['id'] ?? ''];
                      if (rawP == null) continue;
                      final variants = _extractProductVariants(rawP);
                      for (final v in variants) {
                        if ((v['name'] ?? '').toString().toLowerCase().contains(vt.toLowerCase())) {
                          _selectedServiceVariants[idx] = v['name'].toString();
                          break;
                        }
                      }
                    }
                  });
                  _refreshBookingVoucher();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? _accentPrimary
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    vt,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: sel
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF334155)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          _buildPremiumInput(
            isDark: isDark,
            label: 'booking.vehicle_label'.tr(),
            hint: 'booking.vehicle_hint'.tr(),
            icon: HugeIcons.strokeRoundedCar01,
            controller: _industryDetailCtrl,
            keyboardType: TextInputType.text,
          ),
        ],
      ),
    );
  }

  Widget _buildMuslimahSalonIntakeCard(bool isDark) {
    const hairLengths = ['Short', 'Shoulder', 'Long', 'Extra Long'];
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFEC4899).withValues(alpha: isDark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedShield01,
                  size: 14,
                  color: Color(0xFFEC4899),
                ),
                const SizedBox(width: 6),
                Text(
                  'booking.muslimah_privacy_badge'.tr(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? const Color(0xFFF9A8D4) : const Color(0xFFBE185D),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'booking.hair_length_label'.tr(),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: hairLengths.map((hl) {
              final bool sel = _muslimahHairLength == hl;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _muslimahHairLength = hl);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? _accentPrimary
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    hl,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: sel
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF334155)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'booking.private_room_request'.tr(),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : const Color(0xFF334155),
                  ),
                ),
              ),
              NgamSwitch(
                value: _muslimahPrivateRoom,
                activeColor: _accentPrimary,
                onChanged: (v) => setState(() => _muslimahPrivateRoom = v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSpaIntakeCard(bool isDark) {
    const genders = ['Any', 'Female', 'Male'];
    const pressures = ['Light', 'Medium', 'Firm'];
    const focusOpts = ['Neck', 'Back', 'Shoulders', 'Legs', 'Full Body'];
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(icon: HugeIcons.strokeRoundedSparkles, size: 17, color: _accentPrimary),
              const SizedBox(width: 8),
              Text(
                'booking.spa_preferences_title'.tr(),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'booking.therapist_gender_label'.tr(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            children: genders.map((g) {
              final bool sel = _spaTherapistGender == g;
              return GestureDetector(
                onTap: () => setState(() => _spaTherapistGender = g),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? _accentPrimary
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    g,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: sel
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF334155)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Text(
            'booking.massage_pressure_label'.tr(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            children: pressures.map((p) {
              final bool sel = _spaPressure == p;
              return GestureDetector(
                onTap: () => setState(() => _spaPressure = p),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? _accentPrimary
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    p,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: sel
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF334155)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Text(
            'booking.focus_areas_label'.tr(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: focusOpts.map((area) {
              final bool sel = _spaFocusAreas.contains(area);
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    if (sel) {
                      _spaFocusAreas.remove(area);
                    } else {
                      _spaFocusAreas.add(area);
                    }
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? _accentPrimary.withValues(alpha: isDark ? 0.25 : 0.16)
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: sel ? _accentPrimary : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    area,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: sel
                          ? _accentPrimary
                          : (isDark ? Colors.white70 : const Color(0xFF334155)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  /// A 'holding' row past `payment_expires_at` or older than 10 minutes is abandoned/expired.
  bool _isStaleHold(Map<String, dynamic> b) {
    if (b['status'] != 'holding') return false;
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
    return DateTime.now().toUtc().difference(created.toUtc()) > const Duration(minutes: 10);
  }

  bool _rowTakesSlot(Map<String, dynamic> b, String targetDate, String timeStr,
      bool isSpecificStaff, String selectedStaffId, String selectedStaffName,
      {int? checkDurationMins, int? checkNights}) {
    final status = (b['status'] ?? '').toString().toLowerCase().trim();
    if (const ['cancelled', 'rejected', 'declined', 'no_show'].contains(status)) return false;
    if (_isStaleHold(b)) return false;
    final String rawBDate = b['booking_date']?.toString().trim() ?? '';
    final String bDate = rawBDate.length >= 10 ? rawBDate.substring(0, 10) : rawBDate;
    final String bTime = _padTime(b['booking_time']?.toString().trim() ?? '');
    final metaMap = (b['booking_metadata'] is Map)
        ? Map<String, dynamic>.from(b['booking_metadata'] as Map)
        : <String, dynamic>{};

    if (_isOvernightBooking && bDate.isNotEmpty) {
      final startDt = DateTime.tryParse(targetDate);
      final bStartDt = DateTime.tryParse(bDate);
      if (startDt != null && bStartDt != null) {
        final int nightsToCheck = checkNights ?? (_nightsCount > 0 ? _nightsCount : 1);
        final myEndDt = startDt.add(Duration(days: nightsToCheck > 0 ? nightsToCheck : 1));
        final int bNights = (metaMap['nights_count'] as num?)?.toInt() ?? 1;
        final String bCheckOutStr = (metaMap['check_out_date'] ?? '').toString();
        final bEndDt = DateTime.tryParse(bCheckOutStr) ??
            bStartDt.add(Duration(days: bNights > 0 ? bNights : 1));
        if (!(startDt.isBefore(bEndDt) && myEndDt.isAfter(bStartDt))) return false;
      } else if (bDate != targetDate) {
        return false;
      }
    } else if (bDate != targetDate) {
      return false;
    }

    int? normVenueMins(String t) {
      final raw = _parseTimeToMinutes(t);
      if (raw == null) return null;
      final openTotal = _openHour * 60 + _openMinute;
      final closeTotal = _closeHour * 60 + _closeMinute;
      if (closeTotal <= openTotal && raw < openTotal) {
        return raw + 24 * 60; // post-midnight wrap
      }
      return raw;
    }

    final int? slotMins = normVenueMins(timeStr);
    final int? bookedStartMins = normVenueMins(bTime);
    if (!_isOvernightBooking) {
      if (slotMins == null || bookedStartMins == null) {
        if (bTime != _padTime(timeStr)) return false;
      } else {
        int bookedDur = (metaMap['estimated_duration_mins'] as num?)?.toInt() ?? 0;
        if (bookedDur <= 0) {
          final durHrs = (metaMap['duration_hours'] as num?)?.toDouble() ?? 0.0;
          if (durHrs > 0) {
            bookedDur = (durHrs * 60).round();
          } else {
            bookedDur = _isFacilityBooking ? 60 : _slotIntervalMins;
          }
        }
        final int rowBuf = (metaMap['buffer_minutes'] as num?)?.toInt() ??
            (_isFacilityBooking ? 0 : _bufferMinutes);
        final int effectiveBookedDur = (bookedDur + rowBuf).clamp(15, 720);
        final int myDur = (checkDurationMins ?? _effectiveSlotDurationMins).clamp(15, 720);
        final int bookedEndMins = bookedStartMins + effectiveBookedDur;
        final int slotEndMins = slotMins + myDur;
        final bool overlaps = slotMins < bookedEndMins && slotEndMins > bookedStartMins;
        if (!overlaps) return false;
      }
    }

    if (isSpecificStaff) {
      final String bStaffId = (b['staff_id'] ?? metaMap['room_id'] ?? metaMap['court_id'] ?? metaMap['staff_id'] ?? '').toString().trim();
      final String bProviderName = (metaMap['provider_name'] ?? '').toString().trim();
      final String lowerProvider = bProviderName.toLowerCase();
      final String lowerSelected = selectedStaffName.toLowerCase().trim();

      if (bStaffId.isNotEmpty && selectedStaffId.isNotEmpty) {
        return bStaffId == selectedStaffId;
      }

      if (bStaffId.isEmpty &&
          (lowerProvider.isEmpty ||
              lowerProvider.contains('mana-mana') ||
              lowerProvider.contains('any'))) {
        final specificStaffCount = _staffs
            .where((s) =>
                s['id'] != 'any' &&
                s['is_on_leave'] != 'true' &&
                !(s['name'] ?? '').toLowerCase().contains('mana-mana'))
            .length;
        return specificStaffCount <= 1;
      }

      if (lowerProvider.isNotEmpty && lowerSelected.isNotEmpty) {
        return lowerProvider == lowerSelected ||
            lowerProvider.contains(lowerSelected) ||
            lowerSelected.contains(lowerProvider);
      }
    }
    return true;
  }

  /// Booked slots visible to this customer: realtime table rows ∪ privacy-safe RPC rows.
  List<Map<String, dynamic>> get _slotRows {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final b in [..._activeBookings, ..._rpcSlots]) {
      final id = b['id']?.toString() ?? '';
      if (id.isNotEmpty && !seen.add(id)) continue;
      out.add(b);
    }
    return out;
  }

  List<Map<String, dynamic>> _rpcSlots = [];
  Timer? _slotRefreshTimer;
  bool _busy = false;

  Future<void> _refreshBookedSlots() async {
    if (widget.shopId.length <= 20) return;
    try {
      final res = await Supabase.instance.client
          .rpc('get_booked_slots', params: {'p_business_id': widget.shopId});
      if (res is List) {
        _rpcSlots = res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        if (mounted) setState(() {});
      }
    } catch (_) {
      // RPC not deployed yet → rely on the realtime stream.
    }
  }

  bool _isBlockedByMerchant(String targetDate, String timeStr, int checkDurMins, String resourceId) {
    if (_blockedSlots.isEmpty) return false;
    final slotStart = _parseTimeToMinutes(timeStr);
    if (slotStart == null) return false;
    final slotEnd = slotStart + checkDurMins;
    for (final blk in _blockedSlots) {
      final bDate = (blk['date'] ?? '').toString().trim();
      if (bDate != targetDate) continue;
      final bRes = (blk['court_id'] ?? blk['staff_id'] ?? blk['resource_id'] ?? '').toString().trim();
      if (bRes.isNotEmpty && bRes != 'all' && resourceId.isNotEmpty && bRes != resourceId) {
        continue;
      }
      final bStart = _parseTimeToMinutes((blk['start'] ?? blk['start_time'] ?? '').toString());
      final bEnd = _parseTimeToMinutes((blk['end'] ?? blk['end_time'] ?? '').toString());
      if (bStart == null || bEnd == null) return true; // full day block
      if (slotStart < bEnd && slotEnd > bStart) return true;
    }
    return false;
  }

  bool _isSingleSlotAvailable(
    String timeStr,
    int dateIndex, {
    int? courtIndex,
    int? checkDurationMins,
  }) {
    if (dateIndex < 0 || dateIndex >= _dates.length) return false;

    final int targetIdx = courtIndex ?? _frontCardIndex;
    final String targetDate = _dates[dateIndex]['fullDate']!.substring(0, 10);
    if (_specialHolidays.contains(targetDate)) return false;

    final String selectedStaffName = _staffs.isNotEmpty && targetIdx >= 0 && targetIdx < _staffs.length
        ? (_staffs[targetIdx]['name'] ?? '')
        : '';
    final String selectedStaffId = _staffs.isNotEmpty && targetIdx >= 0 && targetIdx < _staffs.length
        ? (_staffs[targetIdx]['id'] ?? '')
        : '';
    if (_staffs.isNotEmpty &&
        targetIdx >= 0 &&
        targetIdx < _staffs.length &&
        _staffs[targetIdx]['is_on_leave'] == 'true') {
      return false;
    }
    final bool isSpecificStaff = selectedStaffId.isNotEmpty &&
        selectedStaffId != 'any' &&
        !selectedStaffName.toLowerCase().contains('mana-mana');

    final int stepDur = checkDurationMins ??
        (_isFacilityBooking ? _activeCourtSlotIntervalMins : _effectiveSlotDurationMins);
    if (_isBlockedByMerchant(targetDate, timeStr, stepDur, selectedStaffId)) {
      return false;
    }

    final bool isSlotTaken;
    if (isSpecificStaff) {
      final int roomUnits = (_isOvernightBooking && _hasDbRoomPricing && targetIdx >= 0 && targetIdx < _staffs.length)
          ? (int.tryParse(_staffs[targetIdx]['units_count'] ?? '1') ?? 1).clamp(1, 99)
          : 1;
      if (roomUnits > 1) {
        final int overlappingCount = _slotRows.where((b) {
          if (_holdingRecordId != null && b['id']?.toString() == _holdingRecordId) {
            return false;
          }
          return _rowTakesSlot(
            b,
            targetDate,
            timeStr,
            true,
            selectedStaffId,
            selectedStaffName,
            checkDurationMins: stepDur,
          );
        }).length;
        isSlotTaken = overlappingCount >= roomUnits;
      } else {
        isSlotTaken = _slotRows.any((b) {
          if (_holdingRecordId != null && b['id']?.toString() == _holdingRecordId) {
            return false;
          }
          return _rowTakesSlot(
            b,
            targetDate,
            timeStr,
            true,
            selectedStaffId,
            selectedStaffName,
            checkDurationMins: stepDur,
          );
        });
      }
    } else {
      final int specificStaffCount = _staffs
          .where((s) =>
              s['id'] != 'any' &&
              s['is_on_leave'] != 'true' &&
              !(s['name'] ?? '').toLowerCase().contains('mana-mana'))
          .length;
      final int overlappingCount = _slotRows.where((b) {
        if (_holdingRecordId != null && b['id']?.toString() == _holdingRecordId) {
          return false;
        }
        return _rowTakesSlot(
          b,
          targetDate,
          timeStr,
          false,
          selectedStaffId,
          selectedStaffName,
          checkDurationMins: stepDur,
        );
      }).length;
      isSlotTaken = overlappingCount >= (specificStaffCount > 0 ? specificStaffCount : 1);
    }

    if (isSlotTaken) return false;

    // Check if the time has passed today (accounting for post-midnight slots belonging to tonight)
    if (dateIndex > 0) return true;

    final now = DateTime.now();
    final parts = timeStr.split(':');
    final h = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    DateTime timeToCompare = DateTime(now.year, now.month, now.day, h, m);
    if (_closeHour < _openHour && h < _openHour) {
      timeToCompare = timeToCompare.add(const Duration(days: 1));
    }

    return timeToCompare.isAfter(now);
  }

  /// Builds a normalized room Map suitable for [StayAvailabilityHelper] from
  /// `_rawStayRooms` (preferred) or `_staffs[staffIdx]`.
  Map<String, dynamic> _roomMapForHelper(int staffIdx) {
    final idx = staffIdx.clamp(0, _staffs.length - 1);
    final staff = _staffs[idx];
    final key = (staff['id'] ?? staff['name'] ?? '').toString();
    final raw = _rawStayRooms[key];
    if (raw != null) return raw;
    List<dynamic> decodedBlocked = const [];
    final blockedJson = (staff['blocked_dates_json'] ?? '').trim();
    if (blockedJson.isNotEmpty) {
      try {
        final d = jsonDecode(blockedJson);
        if (d is List) decodedBlocked = d;
      } catch (_) {}
    }
    List<dynamic> decodedUnits = const [];
    final unitJson = (staff['unit_list_json'] ?? '').trim();
    if (unitJson.isNotEmpty) {
      try {
        final d = jsonDecode(unitJson);
        if (d is List) decodedUnits = d;
      } catch (_) {}
    }
    return {
      'id': staff['id'],
      'name': staff['name'],
      'units_count': int.tryParse(staff['units_count'] ?? '1') ?? 1,
      'night_rate': double.tryParse(staff['night_rate'] ?? '0') ?? 0.0,
      'weekend_rate': double.tryParse(staff['weekend_rate'] ?? '0') ?? 0.0,
      if ((staff['security_deposit'] ?? '').isNotEmpty)
        'security_deposit': double.tryParse(staff['security_deposit']!) ?? 0.0,
      if (decodedBlocked.isNotEmpty) 'blocked_dates': decodedBlocked,
      if (decodedUnits.isNotEmpty) 'unit_list': decodedUnits,
    };
  }

  /// Minimum remaining bookable units across the currently selected stay range.
  int _remainingStayUnits({int? staffIndex}) {
    if (!_isOvernightBooking || _staffs.isEmpty) return 0;
    final room = _roomMapForHelper(staffIndex ?? _frontCardIndex);
    return StayAvailabilityHelper.remainingUnitsForRange(
      room,
      _selectedCalendarDate,
      _nightsCount.clamp(1, 30),
      _slotRows,
      excludeBookingId: _holdingRecordId,
    );
  }

  /// Authoritative security deposit for the currently selected room/property.
  double get _resolvedStaySecurityDeposit {
    if (!_isOvernightBooking || _staffs.isEmpty) return 0.0;
    return StayAvailabilityHelper.resolveSecurityDeposit(
      _roomMapForHelper(_frontCardIndex),
      _stayPoliciesRaw,
    );
  }

  /// Returns true if a specific calendar night [date] has fewer than
  /// `_stayRoomsCount` available units for the selected stay room/unit.
  bool _isOvernightNightBooked(DateTime date, {int? staffIndex}) {
    if (!_isOvernightBooking || _staffs.isEmpty) return false;
    final room = _roomMapForHelper(staffIndex ?? _frontCardIndex);
    final rem = StayAvailabilityHelper.remainingUnitsForNight(
      room,
      date,
      _slotRows,
      excludeBookingId: _holdingRecordId,
    );
    final need = staffIndex != null ? 1 : _stayRoomsCount.clamp(1, 20);
    return rem < need;
  }

  /// Checks whether a booking starting at [timeStr] on [dateIndex] can fit
  /// [durationMins] consecutive open & unbooked slots without exceeding
  /// the venue's closing time or hitting a break window.
  bool _canFitDurationFrom(
    String timeStr,
    int dateIndex, {
    int? durationHours,
    int? durationMins,
    int? courtIndex,
  }) {
    if (!_isFacilityBooking) {
      final int dur = durationMins ?? _effectiveSlotDurationMins;
      // Ensure booking end does not run past closing time
      final startMins = _parseTimeToMinutes(timeStr);
      if (startMins == null) return false;
      final openTotal = _openHour * 60 + _openMinute;
      int closeTotal = _closeHour * 60 + _closeMinute;
      int adjStart = startMins;
      if (closeTotal <= openTotal) {
        closeTotal += 24 * 60;
        if (adjStart < openTotal) adjStart += 24 * 60;
      }
      if (adjStart + dur > closeTotal) return false;
      return _isSingleSlotAvailable(
        timeStr,
        dateIndex,
        courtIndex: courtIndex,
        checkDurationMins: dur,
      );
    }

    if (courtIndex == null && _isTimeFirstFacilityMode && _staffs.isNotEmpty) {
      for (int cIdx = 0; cIdx < _staffs.length; cIdx++) {
        if (_canFitDurationFrom(
          timeStr,
          dateIndex,
          durationHours: durationHours,
          durationMins: durationMins,
          courtIndex: cIdx,
        )) {
          return true;
        }
      }
      return false;
    }

    final int targetMins = durationMins ??
        (durationHours != null ? durationHours * 60 : _facilityDurationMins);
    final int stepMins = _activeCourtSlotIntervalMins;
    final int stepsNeeded = (targetMins / stepMins).ceil().clamp(1, 16);
    final int startIdx = _times.indexOf(timeStr);
    if (startIdx < 0 || startIdx + stepsNeeded > _times.length) return false;

    final int? startMins = _parseTimeToMinutes(timeStr);
    if (startMins == null) return false;

    for (int offset = 0; offset < stepsNeeded; offset++) {
      final String slot = _times[startIdx + offset];
      final int? slotMins = _parseTimeToMinutes(slot);
      if (slotMins == null) return false;
      final int diff = slotMins >= startMins
          ? slotMins - startMins
          : (slotMins + 24 * 60) - startMins;
      if (diff != offset * stepMins) return false;
      if (!_isSingleSlotAvailable(
        slot,
        dateIndex,
        courtIndex: courtIndex,
        checkDurationMins: stepMins,
      )) {
        return false;
      }
    }
    return true;
  }

  int _availableCourtCountForSlot(String timeStr, int dateIndex) {
    if (!_isFacilityBooking || _staffs.isEmpty) return 0;
    int free = 0;
    for (int cIdx = 0; cIdx < _staffs.length; cIdx++) {
      if (_canFitDurationFrom(timeStr, dateIndex, courtIndex: cIdx)) {
        free++;
      }
    }
    return free;
  }

  void _ensureAvailableCourtForSelectedTime() {
    if (!_isTimeFirstFacilityMode ||
        _staffs.isEmpty ||
        _selectedTimeIndex < 0 ||
        _selectedTimeIndex >= _times.length) {
      return;
    }
    final String slot = _times[_selectedTimeIndex];
    if (_frontCardIndex >= 0 &&
        _frontCardIndex < _staffs.length &&
        _canFitDurationFrom(slot, _selectedDateIndex, courtIndex: _frontCardIndex)) {
      return;
    }
    for (int cIdx = 0; cIdx < _staffs.length; cIdx++) {
      if (_canFitDurationFrom(slot, _selectedDateIndex, courtIndex: cIdx)) {
        _frontCardIndex = cIdx;
        return;
      }
    }
  }

  bool _isTimeValid(String timeStr, int dateIndex) {
    return _canFitDurationFrom(timeStr, dateIndex);
  }

  void _clampDurationForDate(int dateIndex) {
    if (!_isFacilityBooking) return;
    final opts = _courtDurationOptionsMins;
    if (!opts.contains(_facilityDurationMins)) {
      _facilityDurationMins = opts.first;
      _facilityDurationHours = (_facilityDurationMins / 60).ceil();
    }
    while (_facilityDurationMins > 60 &&
        !_times.any((t) => _canFitDurationFrom(t, dateIndex, durationMins: _facilityDurationMins))) {
      final lower = opts.where((m) => m < _facilityDurationMins).toList();
      if (lower.isEmpty) break;
      _facilityDurationMins = lower.last;
      _facilityDurationHours = (_facilityDurationMins / 60).ceil();
    }
  }

  String get _fullServiceSummary {
    final List<String> mainNames = _selectedServices
        .where((i) => i >= 0 && i < _servicesList.length)
        .map((i) {
          final base = _servicesList[i]['name']!;
          final v = _selectedServiceVariants[i];
          return (v != null && v.isNotEmpty) ? '$base ($v)' : base;
        })
        .toList();
    final List<String> addonNames = _selectedAddons
        .where((i) => i >= 0 && i < _addonsList.length)
        .map((i) => _addonsList[i]['name']!)
        .toList();
    final List<String> equipNames = _selectedEquipmentLines()
        .map((e) => '${e['name']} ×${e['qty']}')
        .toList();
    final allExtras = [...addonNames, ...equipNames];
    if (mainNames.isEmpty) {
      String baseTitle = '';
      if (_isOvernightBooking && _hasDbRoomPricing && _selectedRoomMap != null) {
        final roomName = (_selectedRoomMap!['name'] ?? '').trim();
        final nights = 'booking.nights_unit'.tr(args: ['$_nightsCount']);
        baseTitle = roomName.isNotEmpty ? '$roomName ($nights)' : nights;
      } else if (_isFacilityBooking && _hasDbCourtPricing && _selectedCourtMap != null) {
        final courtName = (_selectedCourtMap!['name'] ?? '').trim();
        final durLbl = _formatDurationLabel(_facilityDurationMins);
        baseTitle = courtName.isNotEmpty ? '$courtName ($durLbl)' : durLbl;
      }
      if (baseTitle.isNotEmpty) {
        return allExtras.isEmpty
            ? baseTitle
            : '$baseTitle + ${allExtras.join(', ')}';
      }
      return 'booking.selected_service_fallback'.tr();
    }
    if (allExtras.isEmpty) return mainNames.join(', ');
    return '${mainNames.join(', ')} + ${allExtras.join(', ')}';
  }

  Future<void> _autoApplyVoucher() async {
    if (_userDismissedVoucher || _selectedVoucher != null || _subtotal <= 0) return;
    try {
      final best = await VoucherService.getBestAutoVoucher(
        businessId: widget.shopId,
        subtotal: _subtotal,
        category: widget.category,
      );
      if (best != null && mounted && !_userDismissedVoucher && _selectedVoucher == null) {
        final d = (best['calculated_discount'] as num?)?.toDouble() ??
            VoucherService.computeDiscount(best, _subtotal);
        if (d > 0) {
          setState(() {
            _selectedVoucher = best;
            _voucherDiscount = d;
          });
        }
      }
    } catch (e) {
      debugPrint('[BookingsView] Auto-apply voucher error: $e');
    }
  }

  void _refreshBookingVoucher() {
    if (_selectedVoucher == null) {
      if (!_userDismissedVoucher && _subtotal > 0) {
        _autoApplyVoucher();
      }
      return;
    }
    final status = VoucherService.checkVoucherEligibility(
      _selectedVoucher!,
      businessId: widget.shopId,
      subtotal: _subtotal,
      category: widget.category,
    );
    if (status['isEligible'] != true) {
      setState(() {
        _selectedVoucher = null;
        _voucherDiscount = 0.0;
      });
      showGlassToast(context, status['reason'] ?? 'Baucar tidak lagi layak untuk tempahan ini.', isError: true);
      if (!_userDismissedVoucher) {
        _autoApplyVoucher();
      }
    } else {
      setState(() {
        _voucherDiscount = (status['discountAmount'] as num?)?.toDouble() ??
            VoucherService.computeDiscount(_selectedVoucher!, _subtotal);
      });
    }
  }

  Future<void> _openBookingVoucherPicker() async {
    final selected = await VoucherSelectionSheet.show(
      context: context,
      businessId: widget.shopId,
      subtotal: _subtotal,
      currentVoucherCode: _selectedVoucher?['code']?.toString(),
      category: widget.category,
    );

    if (selected == null) return;
    if (selected['clear'] == true) {
      setState(() {
        _selectedVoucher = null;
        _voucherDiscount = 0.0;
        _userDismissedVoucher = true;
      });
      if (mounted) showGlassToast(context, 'Baucar telah dibatalkan');
      return;
    }

    final d = (selected['calculated_discount'] as num?)?.toDouble() ??
        VoucherService.computeDiscount(selected, _subtotal);
    if (!mounted) return;
    setState(() {
      _selectedVoucher = selected;
      _voucherDiscount = d;
      _userDismissedVoucher = false;
    });
    showGlassToast(context, 'Baucar ${selected['code']} digunakan! Jimat RM ${_fmtMoney(d)}');
  }

  String get _notesHintText {
    switch (_bookingType) {
      case BookingType.dining:
        return 'Cth: 4 Dewasa, 1 Kerusi Bayi / Meja tepi tingkap';
      case BookingType.hospitality:
        return 'Cth: Tiba lewat sekitar 8:00 PM / minta katil saiz King';
      case BookingType.petHotel:
        return 'booking.pet_hotel_notes_hint'.tr();
      case BookingType.petService:
        return 'booking.pet_service_notes_hint'.tr();
      case BookingType.barber:
        return 'Cth: Gaya Low Fade & kemaskan janggut';
      case BookingType.automotive:
        return 'Cth: No. Plat VAB 1234 (Honda Civic Putih)';
      case BookingType.health:
        return 'Cth: Simptom demam / pemeriksaan kesihatan tahunan';
      case BookingType.facility:
        return _isFutsalBooking
            ? 'booking.futsal_notes_hint'.tr()
            : 'Cth: 6 pemain / perlukan sewa raket tambahan';
      case BookingType.beauty:
        return 'Cth: Kulit sensitif / pilihan urutan sederhana';
      case BookingType.retail:
        return 'Cth: Saiz M & L / warna tema pastel';
      case BookingType.service:
        return 'Cth: Aircond bilik utama kurang sejuk & berbunyi';
    }
  }

  String _shopName = '';
  String _shopCoverUrl = '';
  String _shopCategory = '';
  String _selectedTime = '';
  DateTime _displayedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);

  String get _resolvedShopName {
    final s = _shopName.trim();
    if (s.isNotEmpty &&
        s.toLowerCase() != 'kedai ngam' &&
        s.toLowerCase() != 'store' &&
        s.toLowerCase() != 'zul barber shop') {
      return s;
    }
    return widget.shopName;
  }

  String get _resolvedCategoryLabel {
    final bType = _loadedBusinessType.trim().toLowerCase();
    if (bType.isNotEmpty) {
      for (final group in NgamCategoryCatalog.groups) {
        for (final sub in group.children) {
          if (sub.id == bType) {
            return sub.titleKey.tr();
          }
        }
      }
    }
    if (_isFutsalBooking) {
      return 'category_explore.items.futsal_court'.tr();
    }
    final raw = (_shopCategory.trim().isNotEmpty ? _shopCategory : widget.category).trim();
    if (raw.isEmpty) return 'Servis';
    if (raw.toLowerCase() == 'fnb' || raw.toLowerCase() == 'f&b') return 'F&B';
    return raw
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
  }

  //  Restored Auto-Save Functions (Scoped by shopId to prevent cross-shop draft contamination)
  Future<void> _saveDraftToPreventLoss(String shopName, String selectedTime) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('draft_shop_name_${widget.shopId}', shopName);
    await prefs.setString('draft_selected_time_${widget.shopId}', selectedTime);
  }

  Future<void> _recoverLostDraft() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      if (widget.shopName.trim().isEmpty) {
        _shopName = prefs.getString('draft_shop_name_${widget.shopId}') ?? widget.shopName;
      } else {
        _shopName = widget.shopName;
      }
      _selectedTime = prefs.getString('draft_selected_time_${widget.shopId}') ?? '';
    });
  }

  Future<void> _clearDraftProgress() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('draft_shop_name_${widget.shopId}');
    await prefs.remove('draft_selected_time_${widget.shopId}');
    await prefs.remove('draft_shop_name');
    await prefs.remove('draft_selected_time');
  }

  //  Generates 60 days (~2 months) of valid upcoming dates
  void _generateUpcomingDates() {
    final now = DateTime.now();
    final List<String> weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
    final List<String> months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

    _dates.clear();
    for (int i = 0; i < 90; i++) { //  Expanded to 90 days for the Calendar
      final date = now.add(Duration(days: i));
      _dates.add({
        "day": weekdays[date.weekday - 1],
        "date": date.day.toString(),
        "month": months[date.month - 1],
        "year": date.year.toString(),
        "fullDate": date.toIso8601String(), //  Required for Calendar Syncing!
      });
    }
  }

  void _selectFirstAvailableSlot() {
    for (int d = 0; d < _dates.length; d++) {
      for (int t = 0; t < _times.length; t++) {
        if (_isTimeValid(_times[t], d)) {
          setState(() {
            _selectedDateIndex = d;
            //  FIX 1: Forces the time to be unselected initially!
            _selectedTimeIndex = -1;
            _selectedTime = '';
            _selectedCalendarDate = DateTime.parse(_dates[d]['fullDate']!);
            _displayedMonth = DateTime(_selectedCalendarDate.year, _selectedCalendarDate.month, 1);
          });
          return;
        }
      }
    }
  }

  Future<void> _fetchMerchantLiveConfig() async {
    String realIndustry = '';
    String realName = widget.shopName;
    String? realBusinessType;
    String? realCategoryGroup;
    String? realBookingMode;

    if (widget.shopId.isNotEmpty) {
      // 0. Auto-heal: Query 3-layer taxonomy & industry sebenar dari table businesses Supabase
      try {
        Map<String, dynamic>? biz;
        try {
          biz = await Supabase.instance.client
              .from('businesses')
              .select('id, business_name, business_industry, category_group, business_type, booking_mode, business_cover_url')
              .eq('id', widget.shopId)
              .maybeSingle();
        } catch (_) {
          // Fallback if 3-layer taxonomy SQL migration has not been applied yet
          biz = await Supabase.instance.client
              .from('businesses')
              .select('id, business_name, business_industry, business_cover_url')
              .eq('id', widget.shopId)
              .maybeSingle();
        }

        if (biz != null) {
          realIndustry = biz['business_industry']?.toString() ?? '';
          realName = biz['business_name']?.toString() ?? widget.shopName;
          realBusinessType = biz['business_type']?.toString();
          realCategoryGroup = biz['category_group']?.toString();
          realBookingMode = biz['booking_mode']?.toString();
          final cover = (biz['business_cover_url'] ?? '').toString().trim();
          if (cover.isNotEmpty) {
            _shopCoverUrl = cover;
          }
          if (realName.trim().isNotEmpty) {
            _shopName = realName.trim();
          }
          if (realIndustry.trim().isNotEmpty) {
            _shopCategory = realIndustry.trim();
          }
          if (realBusinessType != null && realBusinessType.trim().isNotEmpty) {
            _loadedBusinessType = realBusinessType.trim().toLowerCase();
          }
          if (realCategoryGroup != null && realCategoryGroup.trim().isNotEmpty) {
            _loadedCategoryGroup = realCategoryGroup.trim().toLowerCase();
          }
          if (realBookingMode != null && realBookingMode.trim().isNotEmpty) {
            _loadedBookingMode = realBookingMode.trim().toLowerCase();
          }
          final mergedCategory = [realIndustry, widget.category]
              .where((s) => s.trim().isNotEmpty)
              .join(' ');
          final detected = _detectBookingType(
            mergedCategory,
            realName,
            realBusinessType,
            realCategoryGroup,
            realBookingMode,
          );
          final bool isDowngradeToGeneric =
              detected == BookingType.service && _bookingType != BookingType.service;
          if (!isDowngradeToGeneric &&
              (detected != _bookingType || _loadedBusinessType == 'futsal_court')) {
            _bookingType = detected;
            _initCategoryTemplate();
          }
          if (mounted) setState(() {});
        }
      } catch (e) {
        debugPrint('Error fetching business info in booking: $e');
      }
    }

    // 1. Dapatkan waktu operasi & backup taxonomy mirror dari business_settings
    try {
      final settings = await Supabase.instance.client
          .from('business_settings')
          .select('operating_hours')
          .eq('business_id', widget.shopId)
          .maybeSingle();

      if (settings != null && settings['operating_hours'] is Map) {
        final opHours = settings['operating_hours'] as Map<String, dynamic>;
        final opBizType = opHours['business_type']?.toString().trim();
        final opCatGroup = opHours['category_group']?.toString().trim();
        final opBookMode = opHours['booking_mode']?.toString().trim();
        final bool hasOpRooms =
            opHours['rooms'] is List && (opHours['rooms'] as List).isNotEmpty;
        if (_loadedCategoryGroup.isEmpty && opCatGroup != null && opCatGroup.isNotEmpty) {
          _loadedCategoryGroup = opCatGroup.toLowerCase();
        }
        if (_loadedBookingMode.isEmpty && opBookMode != null && opBookMode.isNotEmpty) {
          _loadedBookingMode = opBookMode.toLowerCase();
        }
        final bool realBizEmptyOrGeneric = realBusinessType == null ||
            realBusinessType.trim().isEmpty ||
            realBusinessType.trim().toLowerCase() == 'service';
        if (realBizEmptyOrGeneric && opBizType != null && opBizType.isNotEmpty) {
          _loadedBusinessType = opBizType.toLowerCase();
        }

        final effectiveBizType =
            (!realBizEmptyOrGeneric ? realBusinessType : opBizType) ?? _loadedBusinessType;
        final effectiveCatGroup =
            (realCategoryGroup != null && realCategoryGroup.trim().isNotEmpty)
                ? realCategoryGroup
                : opCatGroup;
        final effectiveBookMode =
            (realBookingMode != null && realBookingMode.trim().isNotEmpty)
                ? realBookingMode
                : opBookMode;
        final mergedCategory = [realIndustry, widget.category]
            .where((s) => s.trim().isNotEmpty)
            .join(' ');
        BookingType detectedFromSettings = _detectBookingType(
          mergedCategory,
          realName,
          effectiveBizType,
          effectiveCatGroup,
          effectiveBookMode,
        );
        if (hasOpRooms &&
            detectedFromSettings != BookingType.hospitality &&
            detectedFromSettings != BookingType.petHotel &&
            detectedFromSettings != BookingType.facility) {
          final stayProf = StayProfileConfig.resolve(
            businessType: effectiveBizType,
            categoryGroup: effectiveCatGroup,
            bookingMode: effectiveBookMode,
            category: mergedCategory,
            industry: realIndustry,
            hasRooms: true,
          );
          detectedFromSettings = (stayProf?.isPetHotel ?? false)
              ? BookingType.petHotel
              : BookingType.hospitality;
        }
        final bool isDowngrade = detectedFromSettings == BookingType.service &&
            _bookingType != BookingType.service;
        if (!isDowngrade &&
            (detectedFromSettings != _bookingType ||
                _loadedBusinessType == 'futsal_court')) {
          _bookingType = detectedFromSettings;
          _initCategoryTemplate();
          if (mounted) setState(() {});
        }

        // Parse schedule, holidays, blocked slots, buffers, and cancellation policy
        if (opHours['weekly_schedule'] is Map) {
          _weeklySchedule = Map<String, dynamic>.from(opHours['weekly_schedule'] as Map);
        }
        if (opHours['special_holidays'] is List) {
          _specialHolidays = (opHours['special_holidays'] as List)
              .map((e) {
                if (e is Map) return (e['date'] ?? '').toString().trim();
                return e.toString().trim();
              })
              .where((s) => s.length >= 10)
              .map((s) => s.substring(0, 10))
              .toSet();
        }
        if (opHours['blocked_slots'] is List) {
          _blockedSlots = (opHours['blocked_slots'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        final int cfgSlotDur = (opHours['slot_duration'] as num?)?.toInt() ??
            (opHours['slot_interval_minutes'] as num?)?.toInt() ??
            (_bookingType == BookingType.facility ? 60 : 30);
        _slotIntervalMins = cfgSlotDur.clamp(15, 120);
        _bufferMinutes = ((opHours['buffer_minutes'] as num?)?.toInt() ?? 0).clamp(0, 60);
        _cancellationCutoffHours =
            ((opHours['cancellation_cutoff_hours'] as num?)?.toInt() ?? 24).clamp(1, 168);

        final openStr = opHours['open_time'] as String?;
        final closeStr = opHours['close_time'] as String?;

        _openHour = 9;
        _openMinute = 0;
        _closeHour = 22;
        _closeMinute = 0;

        if (openStr != null && openStr.contains(':')) {
          final p = openStr.split(':');
          _openHour = int.tryParse(p[0].trim()) ?? 9;
          _openMinute = p.length > 1 ? (int.tryParse(p[1].trim()) ?? 0) : 0;
        }
        if (closeStr != null && closeStr.contains(':')) {
          final p = closeStr.split(':');
          _closeHour = int.tryParse(p[0].trim()) ?? 22;
          _closeMinute = p.length > 1 ? (int.tryParse(p[1].trim()) ?? 0) : 0;
        }

        // Load real courts from business_settings.operating_hours['courts'] for Sports / Facility venues
        if (_bookingType == BookingType.facility) {
          final rawCourts = opHours['courts'];
          if (rawCourts is List) {
            final List<Map<String, String>> dbCourts = [];
            _rawCourtsMap.clear();
            for (final item in rawCourts) {
              if (item is! Map) continue;
              final m = Map<String, dynamic>.from(item);
              if (m['is_active'] == false) continue;
              final name = (m['name'] ?? '').toString().trim();
              if (name.isEmpty) continue;
              final cid = (m['id'] ?? name).toString();
              _rawCourtsMap[cid] = m;
              final surface = (m['surface'] ?? '').toString().trim();
              final sportType = (m['sport_type'] ?? '').toString().trim();
              final dayRate = (m['hourly_rate'] as num?)?.toDouble() ?? 0.0;
              final nightRate = (m['night_rate'] as num?)?.toDouble() ?? 0.0;
              final weekendRate = (m['weekend_rate'] as num?)?.toDouble() ?? 0.0;
              final nightStart = (m['night_start_hour'] as num?)?.toInt() ?? 19;
              final slotInt = (m['slot_interval_minutes'] as num?)?.toInt() ?? 60;
              final maxPlayers = (m['max_players'] as num?)?.toInt() ?? (_isFutsalBooking ? 10 : 4);
              final isIndoor = m['is_indoor'] == true;
              final hasLed = m['has_led'] == true;
              final tags = <String>[
                if (sportType.isNotEmpty) sportType,
                if (surface.isNotEmpty) surface,
                if (isIndoor) 'Indoor',
                if (hasLed) 'LED',
              ];
              dbCourts.add({
                'id': cid,
                'name': name,
                'sport_type': sportType,
                'specialty': tags.join(' • '),
                'hourly_rate': dayRate > 0 ? _fmtMoney(dayRate) : '0',
                'night_rate': nightRate > 0 ? _fmtMoney(nightRate) : '0',
                'weekend_rate': weekendRate > 0 ? _fmtMoney(weekendRate) : '0',
                'night_start_hour': '$nightStart',
                'slot_interval_minutes': '$slotInt',
                'max_players': '$maxPlayers',
                'rating': dayRate > 0 ? 'RM${_fmtMoney(dayRate)}/hr' : '',
                'image': (m['image_url'] ?? '').toString(),
              });
            }
            _staffs = dbCourts;
            if (dbCourts.isNotEmpty) {
              int initialIdx = 0;
              final targetCourtId = widget.initialCourtId?.trim() ?? '';
              if (targetCourtId.isNotEmpty) {
                final found = dbCourts.indexWhere(
                  (c) => (c['id'] ?? '').trim() == targetCourtId,
                );
                if (found >= 0) initialIdx = found;
              }
              _frontCardIndex = initialIdx;
              final chosenMax = int.tryParse(dbCourts[initialIdx]['max_players'] ?? '') ?? 10;
              _paxCount = chosenMax;
            }
          }
        }

        _rebuildTimesForSelectedDate();

        // Load real stay rooms / cabins / units from business_settings.operating_hours['rooms']
        if (_isOvernightBooking) {
          final stayProf = _stayProfile ??
              (_bookingType == BookingType.petHotel
                  ? StayProfileConfig.petHotel
                  : StayProfileConfig.homestay);
          final rawRooms = opHours['rooms'];
          if (rawRooms is List) {
            final List<Map<String, String>> dbRooms = [];
            _rawStayRooms.clear();
            _stayPropertyGallery = (opHours['property_gallery'] is List)
                ? (opHours['property_gallery'] as List)
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList()
                : [];
            _stayPoliciesRaw = opHours['stay_policies'] is Map
                ? Map<String, dynamic>.from(opHours['stay_policies'] as Map)
                : null;
            _petPoliciesRaw = opHours['pet_policies'] is Map
                ? Map<String, dynamic>.from(opHours['pet_policies'] as Map)
                : null;
            final activeRoomCount = rawRooms
                .whereType<Map>()
                .where((r) => r['is_active'] != false)
                .length;
            for (final item in rawRooms) {
              if (item is! Map) continue;
              final m = Map<String, dynamic>.from(item);
              if (m['is_active'] == false) continue;
              final rawName = (m['name'] ?? '').toString().trim();
              final unitMode = (m['unit_mode'] ?? 'room').toString().trim();
              final bedrooms = (m['bedrooms'] as num?)?.toInt() ?? 0;
              final name = StayDisplayHelper.resolveUnitDisplayTitle(
                room: m,
                businessName: _shopName,
                activeRoomTypesCount: activeRoomCount,
                wholeUnitLabel: stayProf.unitModeTagKey(unitMode).tr(),
                bedroomsLabel: bedrooms > 0
                    ? 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms'])
                    : null,
              );
              if (rawName.isEmpty && name.isEmpty) continue;
              final bedType = (m['bed_type'] ?? '').toString().trim();
              final nightRate = (m['night_rate'] as num?)?.toDouble() ?? 0.0;
              final weekendRate = (m['weekend_rate'] as num?)?.toDouble() ?? 0.0;
              final maxGuests = (m['max_guests'] as num?)?.toInt() ?? 2;
              final bathrooms = (m['bathrooms'] as num?)?.toInt() ?? 0;
              final rawUnitList = m['unit_list'] is List
                  ? (m['unit_list'] as List)
                      .whereType<Map>()
                      .map((u) => Map<String, dynamic>.from(u))
                      .toList()
                  : const <Map<String, dynamic>>[];
              final availableUnits = rawUnitList
                  .where((u) => (u['status'] ?? 'available').toString() == 'available')
                  .toList();
              if (rawUnitList.isNotEmpty && availableUnits.isEmpty) {
                continue; // All physical units are in cleaning/maintenance
              }
              final unitsCount = rawUnitList.isNotEmpty
                  ? availableUnits.length
                  : ((m['units_count'] as num?)?.toInt() ?? 1);
              final checkInTime = (m['check_in_time'] ?? '15:00').toString().trim();
              final checkOutTime = (m['check_out_time'] ?? '12:00').toString().trim();
              final amenities = (m['amenities'] is List)
                  ? (m['amenities'] as List)
                      .take(2)
                      .map((a) => stayProf.amenityLabelKey(a.toString().trim()).tr())
                      .toList()
                  : const <String>[];
              final tags = <String>[
                if (bedType.isNotEmpty) bedType,
                stayProf.capacityUnitKey.tr(args: ['$maxGuests']),
                ...amenities,
              ];
              final resolvedImg = StayDisplayHelper.resolvePrimaryImage(
                room: m,
                shopCoverUrl: _shopCoverUrl,
                propertyGallery: _stayPropertyGallery,
              );
              _rawStayRooms[(m['id'] ?? name).toString()] = m;
              dbRooms.add({
                'id': (m['id'] ?? name).toString(),
                'stay_kind': (m['stay_kind'] ?? stayProf.id).toString(),
                'name': name,
                'specialty': tags.join(' • '),
                'night_rate': nightRate > 0 ? _fmtMoney(nightRate) : '0',
                'weekend_rate': weekendRate > 0 ? _fmtMoney(weekendRate) : '0',
                'max_guests': '$maxGuests',
                'bedrooms': '$bedrooms',
                'bathrooms': '$bathrooms',
                'units_count': '${unitsCount > 0 ? unitsCount : 1}',
                if (availableUnits.isNotEmpty)
                  'unit_list_json': jsonEncode(availableUnits),
                if (((m['security_deposit'] as num?)?.toDouble() ?? 0.0) > 0)
                  'security_deposit': _fmtMoney((m['security_deposit'] as num).toDouble()),
                if (m['blocked_dates'] is List && (m['blocked_dates'] as List).isNotEmpty)
                  'blocked_dates_json': jsonEncode(m['blocked_dates']),
                'check_in_time': checkInTime,
                'check_out_time': checkOutTime,
                'unit_mode': unitMode,
                'rating': nightRate > 0
                    ? 'customer.price_per_night'.tr(args: ['RM${_fmtMoney(nightRate)}'])
                    : '',
                'image': resolvedImg,
              });
            }
            _staffs = dbRooms;
            _servicesList = [];
            _addonsList = [];
            _selectedServices.clear();
            if (dbRooms.isNotEmpty) {
              int initialIdx = 0;
              final targetRoomId = widget.initialRoomId?.trim() ?? '';
              if (targetRoomId.isNotEmpty) {
                final found = dbRooms.indexWhere(
                  (r) => (r['id'] ?? '').trim() == targetRoomId,
                );
                if (found >= 0) initialIdx = found;
              }
              _frontCardIndex = initialIdx;
              final maxG = (int.tryParse(dbRooms[initialIdx]['max_guests'] ?? '') ?? 2).clamp(1, 50);
              final availU = (int.tryParse(dbRooms[initialIdx]['units_count'] ?? '') ?? 1).clamp(1, 20);
              final desiredRooms = (widget.initialRoomsCount ?? _stayRoomsCount).clamp(1, availU);
              _stayRoomsCount = desiredRooms;
              final cap = maxG * _stayRoomsCount;
              final int desiredPax;
              if (widget.initialPax != null && widget.initialPax! >= 1) {
                desiredPax = widget.initialPax!.clamp(1, cap);
              } else {
                desiredPax = (stayProf.isPetHotel ? 1 : (2 > cap ? cap : 2)).clamp(1, cap);
              }
              _stayAdults = desiredPax;
              _stayChildren = 0;
              _paxCount = desiredPax;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error fetching business_settings in booking: $e');
    } finally {
      _dbCourtsLoaded = true;
      _dbRoomsLoaded = true;
    }

    // 2. Dapatkan katalog servis sebenar dari business_products (jika wujud)
    try {
      List<dynamic> products;
      try {
        products = await Supabase.instance.client
            .from('business_products')
            .select('id, name, price, duration_minutes, item_type, deposit_amount, variants, modifiers, description, category')
            .eq('shop_id', widget.shopId)
            .eq('is_active', true);
      } catch (_) {
        products = await Supabase.instance.client
            .from('business_products')
            .select('id, name, price, duration_minutes, item_type')
            .eq('shop_id', widget.shopId)
            .eq('is_active', true);
      }

      if (products.isNotEmpty) {
        final services = products.where((p) => p['item_type'] == 'service').toList();
        final effective = services.isNotEmpty
            ? services
            : (_isFacilityBooking || _isOvernightBooking ? const [] : products);

        if (effective.isNotEmpty) {
          _rawServiceProducts.clear();
          _servicesList = effective.take(40).map<Map<String, String>>((row) {
            final rowMap = Map<String, dynamic>.from(row as Map);
            final id = rowMap['id']?.toString() ?? '';
            if (id.isNotEmpty) _rawServiceProducts[id] = rowMap;
            final name = rowMap['name']?.toString() ?? 'Servis';
            final priceVal = (rowMap['price'] as num?)?.toDouble() ?? 0.0;
            final dur = (rowMap['duration_minutes'] as num?)?.toInt() ?? 30;
            final dep = (rowMap['deposit_amount'] as num?)?.toDouble() ?? 0.0;
            return {
              "id": id,
              "name": name,
              "price": "RM${_fmtMoney(priceVal)}",
              "time": "${dur}m",
              if (dep > 0) "deposit_amount": _fmtMoney(dep),
            };
          }).toList();
          // Template add-ons are placeholders (not real merchant data) → hide them.
          _addonsList = [];
          _selectedAddons.clear();
          final bool hasBaseResourcePricing =
              (_isFacilityBooking && _hasDbCourtPricing) ||
              (_isOvernightBooking && _hasDbRoomPricing);
          _selectedServices.removeWhere((i) => i >= _servicesList.length);
          bool matchedInitial = false;
          if (widget.initialServiceId != null || widget.initialServiceName != null) {
            final targetId = widget.initialServiceId?.trim() ?? '';
            final targetName = widget.initialServiceName?.trim().toLowerCase() ?? '';
            final matchIdx = _servicesList.indexWhere((s) =>
                (targetId.isNotEmpty && s['id'] == targetId) ||
                (targetName.isNotEmpty && (s['name'] ?? '').toLowerCase() == targetName));
            if (matchIdx >= 0) {
              _selectedServices
                ..clear()
                ..add(matchIdx);
              final rawP = _rawServiceProducts[_servicesList[matchIdx]['id'] ?? ''];
              if (rawP != null) {
                _autoSelectDefaultVariantForService(matchIdx, _extractProductVariants(rawP));
              }
              matchedInitial = true;
            }
          }
          if (hasBaseResourcePricing && !matchedInitial) {
            _selectedServices.clear();
          } else if (_selectedServices.isEmpty && _servicesList.isNotEmpty) {
            _selectedServices.add(0);
            final rawP = _rawServiceProducts[_servicesList[0]['id'] ?? ''];
            if (rawP != null) {
              _autoSelectDefaultVariantForService(0, _extractProductVariants(rawP));
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error fetching business_products in booking: $e');
    }

    // 3. Dapatkan staf sebenar melalui RPC get_public_bookable_staff (dengan fallback team_members)
    if (_bookingType == BookingType.service ||
        _bookingType == BookingType.barber ||
        _bookingType == BookingType.health ||
        _bookingType == BookingType.beauty ||
        _bookingType == BookingType.petService ||
        _bookingType == BookingType.automotive) {
      await _loadPublicBookableStaffForDate(_selectedCalendarDate);
    }

    if (mounted) {
      setState(() {
        if (_selectedTime.isNotEmpty) {
          final normSel = _padTime(_selectedTime);
          final restoredIdx = _times.indexOf(normSel);
          if (restoredIdx >= 0 && _isTimeValid(_times[restoredIdx], _selectedDateIndex)) {
            _selectedTimeIndex = restoredIdx;
            _selectedTime = normSel;
          } else {
            _selectedTimeIndex = -1;
            _selectedTime = '';
          }
        } else {
          if (_selectedTimeIndex >= _times.length) {
            _selectedTimeIndex = -1;
            _selectedTime = '';
          }
          _selectFirstAvailableSlot();
        }
      });
    }
  }

  Future<void> _loadPublicBookableStaffForDate(DateTime date) async {
    if (widget.shopId.length <= 20) return;
    final isoDate = StayAvailabilityHelper.formatIsoDate(date);
    List<Map<String, dynamic>> members = [];
    try {
      final rpcRes = await Supabase.instance.client.rpc(
        'get_public_bookable_staff',
        params: {
          'p_business_id': widget.shopId,
          'p_date': isoDate,
        },
      );
      if (rpcRes is List) {
        members = rpcRes.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    } catch (e) {
      debugPrint('[BookingsView] get_public_bookable_staff fallback: $e');
      try {
        final rows = await Supabase.instance.client
            .from('team_members')
            .select('id, name, designation')
            .eq('business_id', widget.shopId)
            .eq('status', 'active');
        members = (rows as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      } catch (_) {}
    }

    final List<Map<String, String>> dbStaffs = [
      {
        "id": "any",
        "name": 'booking.any_available_staff'.tr(),
        "specialty": 'booking.fastest_available_slot'.tr(),
        "rating": "",
        "image": "",
        "is_on_leave": "false",
      }
    ];

    for (final m in members) {
      final designation = (m['designation'] ?? '').toString().trim();
      final specs = (m['specialties'] is List)
          ? (m['specialties'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).take(2).toList()
          : const <String>[];
      final specLine = [
        if (designation.isNotEmpty) designation,
        ...specs,
      ].join(' • ');
      final gender = (m['gender'] ?? '').toString().trim();
      final onLeave = m['is_on_leave'] == true;
      dbStaffs.add({
        "id": (m['id'] ?? '').toString(),
        "name": (m['name'] ?? 'Staff').toString(),
        "specialty": specLine.isNotEmpty ? specLine : 'booking.staff_on_duty'.tr(),
        "gender": gender,
        "bio": (m['bio'] ?? '').toString(),
        "rating": gender.isNotEmpty ? gender : '',
        "image": (m['avatar_url'] ?? '').toString(),
        "is_on_leave": onLeave ? 'true' : 'false',
      });
    }

    final currentSelectedId = _staffs.isNotEmpty &&
            _frontCardIndex >= 0 &&
            _frontCardIndex < _staffs.length
        ? (_staffs[_frontCardIndex]['id'] ?? '')
        : '';
    int targetIdx = 0;
    final desiredId = currentSelectedId.isNotEmpty && currentSelectedId != 'any'
        ? currentSelectedId
        : (widget.initialStaffId?.trim() ?? '');
    if (desiredId.isNotEmpty) {
      final found = dbStaffs.indexWhere(
        (s) => s['id'] == desiredId && s['is_on_leave'] != 'true',
      );
      if (found >= 0) targetIdx = found;
    }

    if (mounted) {
      setState(() {
        _staffs = dbStaffs;
        _frontCardIndex = targetIdx.clamp(0, dbStaffs.length - 1);
      });
    } else {
      _staffs = dbStaffs;
      _frontCardIndex = targetIdx.clamp(0, dbStaffs.length - 1);
    }
  }

  void _listenToRealtimeBookings() {
    if (widget.shopId.isEmpty) return;
    _timeStream = Supabase.instance.client
        .from('bookings')
        .stream(primaryKey: ['id'])
        .eq('business_id', widget.shopId)
        .listen((data) {
      if (!mounted) return;
      setState(() {
        _activeBookings = data
            .where((b) => !const ['cancelled', 'rejected', 'declined', 'no_show'].contains(b['status']))
            .map((b) => Map<String, dynamic>.from(b))
            .toList();
      });
    }, onError: (e) {
      debugPrint('[BookingsView] Realtime bookings stream notice: $e');
    });
  }

  @override
  void initState() {
    super.initState();
    NgamCoinsService.init();
    final currentUser = Supabase.instance.client.auth.currentUser;
    // Benarkan pelawat belum log masuk melihat bilik, tarikh & harga secara bebas.
    // Pengesahan log masuk hanya diminta apabila mereka benar-benar menekan butang Tempah / Sahkan.

    String initName = UserData.userName.value.trim();
    if (initName.isEmpty || initName == 'Guest') {
      initName = (currentUser?.userMetadata?['full_name'] as String?) ??
          (currentUser?.userMetadata?['name'] as String?) ??
          (currentUser?.email?.split('@').first) ??
          '';
    }
    String initPhone = UserModel.sanitizePhone(UserData.userPhone.value) ?? '';
    if (initPhone.isEmpty) {
      initPhone = UserModel.sanitizePhone(
            currentUser?.phone ?? (currentUser?.userMetadata?['phone'] as String?),
          ) ??
          '';
    }
    _customerNameCtrl = TextEditingController(text: initName);
    _customerPhoneCtrl = TextEditingController(text: initPhone);
    _bookingNotesCtrl = TextEditingController();

    _initCategoryTemplate();
    _generateUpcomingDates();
    if (widget.initialCheckIn != null) {
      final d = DateTime(
        widget.initialCheckIn!.year,
        widget.initialCheckIn!.month,
        widget.initialCheckIn!.day,
      );
      _selectedCalendarDate = d;
      _displayedMonth = DateTime(d.year, d.month, 1);
      final targetStr = d.toIso8601String().substring(0, 10);
      final idx = _dates.indexWhere(
        (m) => (m['fullDate'] ?? '').startsWith(targetStr),
      );
      if (idx >= 0) _selectedDateIndex = idx;
    }
    if (widget.initialNights != null && widget.initialNights! >= 1) {
      _nightsCount = widget.initialNights!.clamp(1, 30);
    }
    if (widget.initialRoomsCount != null && widget.initialRoomsCount! >= 1) {
      _stayRoomsCount = widget.initialRoomsCount!.clamp(1, 20);
    }
    if (widget.initialPax != null && widget.initialPax! >= 1) {
      _paxCount = widget.initialPax!.clamp(1, 50);
      _stayAdults = _paxCount;
      _stayChildren = 0;
    } else if (_bookingType == BookingType.petHotel) {
      _stayAdults = 1;
      _stayChildren = 0;
      _paxCount = 1;
    }
    if (widget.initialDurationHours != null && widget.initialDurationHours! >= 1) {
      _facilityDurationHours = widget.initialDurationHours!.clamp(1, 4);
      _facilityDurationMins = _facilityDurationHours * 60;
    }
    if (widget.initialTimeSlot != null && widget.initialTimeSlot!.trim().isNotEmpty) {
      final norm = _padTime(widget.initialTimeSlot!.trim());
      final tIdx = _times.indexOf(norm);
      if (tIdx >= 0) {
        _selectedTimeIndex = tIdx;
        _selectedTime = _times[tIdx];
      } else {
        _selectedTime = norm;
        _selectFirstAvailableSlot();
      }
    } else {
      _selectFirstAvailableSlot();
    }
    _recoverLostDraft();
    _prefillCustomerPhoneFromDb();
    _listenToRealtimeBookings();
    _fetchMerchantLiveConfig();
    _refreshBookedSlots();
    _slotRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) => _refreshBookedSlots());
  }

  Future<void> _prefillCustomerPhoneFromDb() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) return;
    if (_customerPhoneCtrl.text.trim().isNotEmpty &&
        _customerNameCtrl.text.trim().isNotEmpty &&
        _customerNameCtrl.text.trim() != 'Guest') {
      return;
    }
    try {
      final row = await Supabase.instance.client
          .from('users')
          .select('user_phone, user_name')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      String dbPhone = UserModel.sanitizePhone(row?['user_phone']?.toString()) ?? '';
      final dbName = (row?['user_name'] ?? '').toString().trim();

      if (dbPhone.isEmpty) {
        try {
          final addr = await Supabase.instance.client
              .from('user_addresses')
              .select('phone')
              .eq('user_id', uid)
              .order('is_default', ascending: false)
              .limit(1)
              .maybeSingle();
          dbPhone = UserModel.sanitizePhone(addr?['phone']?.toString()) ?? '';
        } catch (_) {}
      }

      if (!mounted) return;
      if (_customerPhoneCtrl.text.trim().isEmpty && dbPhone.isNotEmpty) {
        _customerPhoneCtrl.text = dbPhone;
        UserData.userPhone.value = dbPhone;
      }
      if ((_customerNameCtrl.text.trim().isEmpty || _customerNameCtrl.text.trim() == 'Guest') &&
          dbName.isNotEmpty) {
        _customerNameCtrl.text = dbName;
        UserData.userName.value = dbName;
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  void dispose() {
    _customerNameCtrl.dispose();
    _customerPhoneCtrl.dispose();
    _bookingNotesCtrl.dispose();
    _industryDetailCtrl.dispose();
    _petEmergencyPhoneCtrl.dispose();
    _petPreferredVetCtrl.dispose();
    _stayVehiclePlateCtrl.dispose();
    _timeStream?.cancel();
    _slotRefreshTimer?.cancel();
    if (_holdingRecordId != null && !_isSubmitted) {
      _releaseHold(); // fire-and-forget; frees the slot for others
    }
    super.dispose();
  }

  void _handleBack() async {
    if (_currentStep > 0) {
      if (_currentStep == 1 && _holdingRecordId != null) {
        await _releaseHold();
      }
      if (mounted) setState(() => _currentStep--);
      return;
    }
    safeNavBack(context, fallbackRoute: '/customer-home');
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isDesktop = screenWidth >= 960;
    final bool isTablet = screenWidth >= 640 && screenWidth < 960;
    final bool useDesktopSplit =
        isDesktop && !_isSubmitted && !_isUnconfiguredStayOrFacility;
    final double contentMaxWidth =
        isDesktop ? 1120.0 : (isTablet ? 720.0 : double.infinity);

    final int safeIdx =
        _staffs.isEmpty ? 0 : _frontCardIndex.clamp(0, _staffs.length - 1);
    final Map<String, String> activeStaff = _staffs.isNotEmpty
        ? _staffs[safeIdx]
        : {
            "id": "any",
            "name": "Mana-mana Staf",
            "specialty": "",
            "rating": "5.0",
            "image":
                "https://images.unsplash.com/photo-1503951914875-452162b0f3f1?q=80&w=400",
          };

    final Widget stepColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.initialServiceName != null &&
            widget.initialServiceName!.trim().isNotEmpty) ...[
          _buildPreselectedServicePill(isDark),
          const SizedBox(height: 14),
        ],
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _accentPrimary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: HugeIcon(
                  icon: _providerSummaryIcon,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                child: Align(
                  key: ValueKey<String>(_pageTitle),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _pageTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isDesktop ? 18 : 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                      color: NgamSurfaceTokens.textPrimary(isDark),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: _buildCurrentStep(isDark, activeStaff),
        ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: NgamSurfaceTokens.scaffoldBg(isDark),
        body: SizedBox.expand(
          child: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                if (useDesktopSplit)
                  Positioned.fill(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  padding:
                                      const EdgeInsets.fromLTRB(0, 74, 0, 48),
                                  child: stepColumn,
                                ),
                              ),
                              const SizedBox(width: 28),
                              SizedBox(
                                width: 360,
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  padding:
                                      const EdgeInsets.fromLTRB(0, 74, 0, 32),
                                  child: _buildDesktopSummarySidebar(
                                      isDark, activeStaff),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Positioned.fill(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        16,
                        72,
                        16,
                        _isSubmitted ? 40 : 120,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: _isSubmitted
                                ? (isDesktop ? 640 : 600)
                                : contentMaxWidth,
                          ),
                          child: _isSubmitted
                              ? _buildSuccessState(isDark)
                              : stepColumn,
                        ),
                      ),
                    ),
                  ),

                // Sticky Frosted Bottom Action Bar (Mobile & Tablet only; Desktop uses right sidebar)
                if (!_isSubmitted && !useDesktopSplit)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _buildStickyBottomBar(isDark, activeStaff),
                  ),

                // Top Floating Glass Breadcrumb Header (44px): Back + Stay > Add-ons > Confirm
                Positioned(
                  top: 10,
                  left: isDesktop ? 24 : 16,
                  right: isDesktop ? 24 : 16,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: contentMaxWidth),
                      child: Row(
                        children: [
                          GlassNavButton.back(
                            context: context,
                            isDark: isDark,
                            onBack: _handleBack,
                            fallbackRoute: '/customer-home',
                            size: 44,
                            iconSize: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildTopBreadcrumbPill(isDark),
                          ),
                        ],
                      ),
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

  Widget _buildGlassBox({
    required Widget child,
    required bool isDark,
    double radius = 22,
    double opacity = 1.0,
    EdgeInsets? padding,
    double? height,
    double? width,
    Color? borderColor,
    Color? fillColor,
  }) {
    return Container(
      height: height,
      width: width,
      padding: padding,
      decoration: BoxDecoration(
        color: fillColor ??
            (isDark ? const Color(0xFF1E1E1E) : Colors.white),
        borderRadius: BorderRadius.circular(radius),
        border: borderColor != null
            ? Border.all(color: borderColor, width: 1.0)
            : null,
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: child,
    );
  }

  Widget _buildTopBreadcrumbPill(bool isDark) {
    final labels = _isOvernightBooking
        ? [
            'booking.step_stay'.tr(),
            'booking.step_addons'.tr(),
            'booking.step_confirm'.tr(),
          ]
        : [
            'booking.step_slot'.tr(),
            'booking.step_service'.tr(),
            'booking.step_confirm'.tr(),
          ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(100),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: 44.0,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(100),
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.78),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.15)
                  : Colors.black.withValues(alpha: 0.08),
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(labels.length * 2 - 1, (idx) {
              if (idx.isOdd) {
                final nextStepIdx = (idx + 1) ~/ 2;
                final bool unlocked = _currentStep >= nextStepIdx;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: unlocked ? 0.75 : 0.25,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowRight01,
                      size: 13,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                );
              }
              final stepIdx = idx ~/ 2;
              final bool isUnlocked = _currentStep >= stepIdx;
              final bool isActive = _currentStep == stepIdx;
              final bool canTapBack = stepIdx < _currentStep;
              return Flexible(
                child: GestureDetector(
                  onTap: canTapBack
                      ? () async {
                          if (_currentStep == 1 && _holdingRecordId != null) {
                            await _releaseHold();
                          }
                          if (mounted) setState(() => _currentStep = stepIdx);
                        }
                      : null,
                  behavior: HitTestBehavior.opaque,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: isUnlocked ? 1.0 : 0.32,
                    child: Text(
                      labels[stepIdx],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                        color: isActive
                            ? (isDark ? Colors.white : const Color(0xFF0F172A))
                            : (isDark ? Colors.white70 : const Color(0xFF334155)),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildModernStepper(bool isDark) {
    final steps = _isOvernightBooking
        ? [
            (label: 'booking.step_stay'.tr(), icon: HugeIcons.strokeRoundedCalendar03),
            (label: 'booking.step_addons'.tr(), icon: HugeIcons.strokeRoundedLayers01),
            (label: 'booking.step_confirm'.tr(), icon: HugeIcons.strokeRoundedCheckmarkCircle02),
          ]
        : [
            (label: 'booking.step_slot'.tr(), icon: HugeIcons.strokeRoundedCalendar03),
            (label: 'booking.step_service'.tr(), icon: HugeIcons.strokeRoundedLayers01),
            (label: 'booking.step_confirm'.tr(), icon: HugeIcons.strokeRoundedCheckmarkCircle02),
          ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        children: List.generate(steps.length, (i) {
          final bool isActive = _currentStep == i;
          final bool isDone = _currentStep > i;
          final bool canTapBack = i < _currentStep;

          return Expanded(
            child: GestureDetector(
              onTap: canTapBack
                  ? () async {
                      if (_currentStep == 1 && _holdingRecordId != null) {
                        await _releaseHold();
                      }
                      if (mounted) setState(() => _currentStep = i);
                    }
                  : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                decoration: BoxDecoration(
                  color: isActive
                      ? (isDark ? Colors.white.withValues(alpha: 0.14) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.06),
                            blurRadius: 6,
                          ),
                        ]
                      : const [],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    HugeIcon(
                      icon: steps[i].icon,
                      size: 14,
                      color: isActive
                          ? _accentPrimary
                          : (isDone
                              ? const Color(0xFF10B981)
                              : (isDark ? Colors.white54 : const Color(0xFF64748B))),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        steps[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                          color: isActive
                              ? (isDark ? Colors.white : const Color(0xFF0F172A))
                              : (isDone
                                  ? (isDark ? Colors.white70 : const Color(0xFF334155))
                                  : (isDark ? Colors.white54 : const Color(0xFF64748B))),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPreselectedServicePill(bool isDark) {
    final serviceName = widget.initialServiceName!.trim();
    return _buildGlassBox(
      isDark: isDark,
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      fillColor: const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.14 : 0.10),
      borderColor: const Color(0xFF3B82F6).withValues(alpha: 0.35),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xFF3B82F6).withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: const HugeIcon(
              icon: HugeIcons.strokeRoundedSparkles,
              size: 14,
              color: Color(0xFF3B82F6),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'booking.selected_service_label'.tr(),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white60 : const Color(0xFF475569),
                  ),
                ),
                Text(
                  serviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
          if (_subtotal > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'RM$_totalPriceLabel',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF3B82F6),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectorSkeleton(bool isDark) {
    final baseColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);
    final highlightColor = isDark
        ? Colors.white.withValues(alpha: 0.13)
        : Colors.black.withValues(alpha: 0.11);

    return SizedBox(
      height: 118,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 900),
        builder: (context, value, _) {
          final pulse = Color.lerp(baseColor, highlightColor, value)!;
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            clipBehavior: Clip.none,
            itemCount: 2,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, __) => SizedBox(
              width: 228,
              child: _buildGlassBox(
                isDark: isDark,
                radius: 18,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: pulse,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Container(
                          width: 78,
                          height: 22,
                          decoration: BoxDecoration(
                            color: pulse,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 132,
                          height: 13,
                          decoration: BoxDecoration(
                            color: pulse,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 176,
                          height: 10,
                          decoration: BoxDecoration(
                            color: baseColor,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openStayRoomDetail(int index) {
    if (index < 0 || index >= _staffs.length) return;
    final staff = _staffs[index];
    final id = staff['id'] ?? '';
    final room = _rawStayRooms[id] ?? {'name': staff['name'], 'image_url': staff['image']};
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StayRoomDetailScreen(
        room: room,
        shopName: widget.shopName,
        stayProfile: _stayProfile ?? StayProfileConfig.homestay,
        businessId: widget.shopId,
        shop: {'id': widget.shopId, 'business_name': widget.shopName},
        propertyGallery: _stayPropertyGallery,
        stayPolicies: _stayPoliciesRaw,
        petPolicies: _petPoliciesRaw,
        onBookNow: () {
          if (mounted) setState(() => _frontCardIndex = index);
        },
      ),
    ));
  }

  void _openStayPropertyGallery() {
    final accent = _stayProfile?.accentColor ?? const Color(0xFF8B5CF6);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (ctx) => Scaffold(
        backgroundColor: const Color(0xFF0B0B14),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text('stay_gallery.section_title'.tr()),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: StayPhotoTourSection(
            photos: _stayPropertyGallery,
            accentColor: accent,
            propertyName: widget.shopName,
          ),
        ),
      ),
    ));
  }

  Widget _buildStayViewLinks(bool isDark) {
    final hasGallery = _stayPropertyGallery.isNotEmpty;
    final linkColor = _accentPrimary;
    Widget link(dynamic icon, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              HugeIcon(icon: icon, size: 16, color: linkColor),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(color: linkColor, fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    if (!hasGallery) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: link(HugeIcons.strokeRoundedImage01,
          'stay_booking_extra.view_property_gallery'.tr(), _openStayPropertyGallery),
    );
  }

  Widget _buildStaffSelector(bool isDark) {
    if (_staffs.isEmpty) {
      if ((_isFacilityBooking && _dbCourtsLoaded) ||
          (_isOvernightBooking && _dbRoomsLoaded)) {
        return _buildGlassBox(
          isDark: isDark,
          radius: 18,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: HugeIcon(
                  icon: _providerSummaryIcon,
                  size: 18,
                  color: _accentPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isOvernightBooking
                          ? (_stayProfile?.roomsNotConfiguredTitleKey ??
                                  'booking.rooms_not_configured_title')
                              .tr()
                          : 'booking.courts_not_configured_title'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isOvernightBooking
                          ? (_stayProfile?.roomsNotConfiguredDescKey ??
                                  'booking.rooms_not_configured_desc')
                              .tr()
                          : 'booking.courts_not_configured_desc'.tr(),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      if ((_isFacilityBooking && !_dbCourtsLoaded) ||
          (_isOvernightBooking && !_dbRoomsLoaded)) {
        return _buildSelectorSkeleton(isDark);
      }
      return const SizedBox.shrink();
    }
    bool isStayRoomAvail(int idx) {
      if (!_isOvernightBooking) return true;
      return _remainingStayUnits(staffIndex: idx) >= 1;
    }

    final List<int> orderedIndices = List.generate(_staffs.length, (i) => i);
    if (_isOvernightBooking) {
      final avail = orderedIndices.where(isStayRoomAvail).toList();
      final unavail = orderedIndices.where((i) => !isStayRoomAvail(i)).toList();
      orderedIndices
        ..clear()
        ..addAll(avail)
        ..addAll(unavail);
    }

    final selectorList = SizedBox(
      height: _isOvernightBooking ? 142 : 118,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        clipBehavior: Clip.none,
        itemCount: orderedIndices.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, listPos) {
          final index = orderedIndices[listPos];
          final staff = _staffs[index];
          final bool isOnLeave = staff['is_on_leave'] == 'true';
          final bool roomAvail = isStayRoomAvail(index) && !isOnLeave;
          final bool isSelected = index == _frontCardIndex && !isOnLeave;
          final String name = staff['name'] ?? '';
          final String specialty = staff['specialty'] ?? '';
          final bool showPricePill =
              _isFacilityBooking || (_isOvernightBooking && _hasDbRoomPricing);
          final String rating = isOnLeave
              ? 'booking.staff_on_leave_badge'.tr()
              : (staff['rating'] ?? (showPricePill ? '' : ''));
          final String imageUrl = staff['image'] ?? '';

          return GestureDetector(
            onTap: isOnLeave
                ? () {
                    showGlassToast(
                      context,
                      'booking.staff_on_leave_toast'.tr(args: [name]),
                      isError: true,
                    );
                  }
                : () {
              if (_frontCardIndex != index) {
                HapticFeedback.selectionClick();
                setState(() {
                  _frontCardIndex = index;
                  if (_isFacilityBooking) {
                    final mp = int.tryParse(staff['max_players'] ?? '');
                    if (mp != null && mp > 0) _paxCount = mp;
                    _rebuildTimesForSelectedDate();
                  } else if (_isOvernightBooking) {
                    _incompleteStayStart = null;
                    final rem = _remainingStayUnits(staffIndex: index);
                    final maxU = rem > 0
                        ? rem.clamp(1, 20)
                        : (int.tryParse(staff['units_count'] ?? '1') ?? 1).clamp(1, 20);
                    _stayRoomsCount = _stayRoomsCount.clamp(1, maxU);
                    final mg = (int.tryParse(staff['max_guests'] ?? '2') ?? 2).clamp(1, 50);
                    final cap = mg * _stayRoomsCount;
                    if (_stayAdults + _stayChildren > cap) {
                      _stayChildren = 0;
                      _stayAdults = _stayAdults.clamp(1, cap);
                    }
                    _paxCount = (_stayAdults + _stayChildren).clamp(1, cap);
                  }
                  if (!_isOvernightBooking &&
                      _selectedTimeIndex >= 0 &&
                      _selectedTimeIndex < _times.length &&
                      !_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
                    _selectedTimeIndex = -1;
                    _selectedTime = '';
                  }
                });
                if (_isOvernightBooking) {
                  _refreshBookingVoucher();
                }
              }
            },
            child: Opacity(
              opacity: roomAvail ? 1.0 : 0.45,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 228,
              child: _buildGlassBox(
                isDark: isDark,
                radius: 20,
                padding: const EdgeInsets.all(12),
                fillColor: isSelected
                    ? _accentSecondary.withValues(alpha: isDark ? 0.22 : 0.14)
                    : null,
                borderColor: isSelected
                    ? _accentPrimary
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? _accentPrimary
                                  : Colors.white.withValues(alpha: 0.35),
                              width: 1.8,
                            ),
                          ),
                          child: ClipOval(
                            child: Container(
                              width: 38,
                              height: 38,
                              color: isDark
                                  ? Colors.white10
                                  : Colors.black.withValues(alpha: 0.06),
                              child: imageUrl.isNotEmpty
                                  ? NgamNetworkImage(
                                      imageUrl: imageUrl,
                                      width: 38,
                                      height: 38,
                                      cacheWidth: 160,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_) => Center(
                                        child: HugeIcon(
                                          icon: _providerSummaryIcon,
                                          size: 18,
                                          color: isDark
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                    )
                                  : Center(
                                      child: HugeIcon(
                                        icon: _providerSummaryIcon,
                                        size: 18,
                                        color: isDark
                                            ? Colors.white70
                                            : Colors.black54,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (rating.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isOnLeave
                                  ? const Color(0xFFEF4444).withValues(alpha: 0.16)
                                  : (showPricePill
                                      ? _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.12)
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.08)
                                          : Colors.black.withValues(alpha: 0.05))),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!showPricePill && !isOnLeave) ...[
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedStar,
                                    color: Color(0xFFFBBF24),
                                    size: 12,
                                  ),
                                  const SizedBox(width: 3),
                                ],
                                Text(
                                  rating,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isOnLeave
                                        ? const Color(0xFFF87171)
                                        : (showPricePill
                                            ? (_isOvernightBooking
                                                ? (isDark
                                                    ? (_stayProfile?.accentSoft ??
                                                        const Color(0xFFC4B5FD))
                                                    : _accentSecondary)
                                                : (isDark
                                                    ? const Color(0xFF6EE7B7)
                                                    : _accentSecondary))
                                            : (isDark
                                                ? Colors.white
                                                : const Color(0xFF0F172A))),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (isSelected) ...[
                          const SizedBox(width: 6),
                          HugeIcon(icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                            color: _accentPrimary,
                            size: 18,
                          ),
                        ],
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                        if (specialty.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            specialty,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                        if (_isOvernightBooking) ...[
                          const SizedBox(height: 6),
                          GestureDetector(
                            onTap: () => _openStayRoomDetail(index),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedBed,
                                  size: 13,
                                  color: _accentPrimary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'stay_booking_extra.view_room_photos'.tr(),
                                  style: TextStyle(
                                    color: _accentPrimary,
                                    fontSize: 11.5,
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
                ),
              ),
            ),
            ),
          );
        },
      ),
    );
    if (!_isOvernightBooking) return selectorList;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [selectorList, _buildStayViewLinks(isDark)],
    );
  }

  Widget _buildStickyBottomBar(bool isDark, Map<String, String> staff) {
    final double bottomPad = MediaQuery.of(context).padding.bottom;
    final bool isStayRangePending = _isOvernightBooking && _incompleteStayStart != null;
    final String summaryText = _isOvernightBooking
        ? (isStayRangePending
            ? '${_fmtShortDate(_incompleteStayStart!)} → —'
            : '${_fmtShortDate(_selectedCalendarDate)} → ${_fmtShortDate(_checkOutDate)}')
        : (_selectedTimeIndex >= 0 &&
                _selectedTimeIndex < _times.length &&
                _selectedDateIndex >= 0 &&
                _selectedDateIndex < _dates.length
            ? '${_dates[_selectedDateIndex]['date']} ${_dates[_selectedDateIndex]['month']} • $_selectedTimeRangeLabel'
            : 'booking.select_slot_hint'.tr());

    final String priceSummaryLine = _isOvernightBooking
        ? (isStayRangePending
            ? '—'
            : 'RM$_totalPriceLabel • ${'booking.nights_unit'.tr(args: ['$_nightsCount'])}')
        : (_isFacilityBooking
            ? 'RM$_totalPriceLabel • ${_formatDurationLabel(_facilityDurationMins)}'
            : 'RM$_totalPriceLabel • ~${_totalTime}m');

    final double ctaAmount = _currentStep == 2 ? _payableNowAmount : _totalPrice;
    final String buttonLabel = _currentStep == 0
        ? 'booking.continue_btn'.tr()
        : (_currentStep == 1
            ? 'booking.review_btn'.tr()
            : (_busy
                ? 'booking.submitting'.tr()
                : (ctaAmount == 0
                    ? 'booking.submit_free'.tr()
                    : (_isDepositModeActive
                        ? 'booking.submit_deposit'.tr(args: [_fmtMoney(ctaAmount)])
                        : 'booking.submit_paid'.tr(args: [_fmtMoney(ctaAmount)])))));

    if (_isUnconfiguredStayOrFacility) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 6, 16, bottomPad > 0 ? bottomPad + 8 : 14),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: GlassContainer(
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
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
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
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
                child: Row(
            children: [
              if (_currentStep > 0) ...[
                _AnimatedPressable(
                  onTap: _handleBack,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowLeft01,
                        size: 20,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ] else ...[
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        summaryText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? Colors.white70
                              : const Color(0xFF475569),
                        ),
                      ),
                      if (_subtotal > 0)
                        Text(
                          priceSummaryLine,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                flex: 6,
                child: Opacity(
                  opacity: (_currentStep == 0 && isStayRangePending) ? 0.45 : 1.0,
                  child: _AnimatedPressable(
                  onTap: () {
                    if (_currentStep == 0 && isStayRangePending) {
                      HapticFeedback.heavyImpact();
                      showGlassToast(
                        context,
                        'stay_booking_extra.pick_checkout_required'.tr(),
                        isError: true,
                      );
                      return;
                    }
                    _onPrimaryTap(staff);
                  },
                  child: Container(
                    height: 50,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_accentPrimary, _accentSecondary],
                      ),
                      borderRadius: BorderRadius.circular(100),
                      boxShadow: [
                        BoxShadow(
                          color: _accentSecondary.withValues(alpha: 0.35),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Center(
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            )
                          : Text(
                              buttonLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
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

  Widget _buildDesktopSummarySidebar(bool isDark, Map<String, String> staff) {
    final bool isStayRangePending =
        _isOvernightBooking && _incompleteStayStart != null;
    final double ctaAmount = _currentStep == 2 ? _payableNowAmount : _totalPrice;
    final String buttonLabel = _currentStep == 0
        ? 'booking.continue_btn'.tr()
        : (_currentStep == 1
            ? 'booking.review_btn'.tr()
            : (_busy
                ? 'booking.submitting'.tr()
                : (ctaAmount == 0
                    ? 'booking.submit_free'.tr()
                    : (_isDepositModeActive
                        ? 'booking.submit_deposit'
                            .tr(args: [_fmtMoney(ctaAmount)])
                        : 'booking.submit_paid'
                            .tr(args: [_fmtMoney(ctaAmount)])))));

    final String thumbUrl = (staff['image']?.trim().isNotEmpty == true)
        ? staff['image']!.trim()
        : widget.shopImage.trim();
    final String staffName = staff['name'] ?? '';
    final String specialty = staff['specialty'] ?? '';
    final Color textPrimary = NgamSurfaceTokens.textPrimary(isDark);
    final Color textSecondary = NgamSurfaceTokens.textSecondary(isDark);
    final Color dividerColor = NgamSurfaceTokens.divider(isDark);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: NgamSurfaceTokens.cardDecoration(isDark: isDark, radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: Summary title
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedInvoice01,
                    size: 15,
                    color: _accentPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'booking.summary'.tr(),
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Selected Shop / Unit / Provider preview
          Container(
            padding: const EdgeInsets.all(12),
            decoration:
                NgamSurfaceTokens.subCardDecoration(isDark: isDark, radius: 16),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 52,
                    height: 52,
                    child: thumbUrl.isNotEmpty
                        ? NgamNetworkImage(
                            imageUrl: thumbUrl,
                            width: 52,
                            height: 52,
                            cacheWidth: 160,
                            fit: BoxFit.cover,
                          )
                        : Container(
                            color: _accentPrimary.withValues(alpha: 0.14),
                            child: Center(
                              child: HugeIcon(
                                icon: _providerSummaryIcon,
                                size: 22,
                                color: _accentPrimary,
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.shopName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        staffName.isNotEmpty ? staffName : widget.shopName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: textPrimary,
                        ),
                      ),
                      if (specialty.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          specialty,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, color: dividerColor),
          ),

          // Live Schedule / Dates / Guests summary
          if (_isOvernightBooking) ...[
            _buildSummaryRow(
              _bookingType == BookingType.petHotel
                  ? 'stay_booking_extra.dropoff_label'.tr()
                  : 'booking.stay_checkin_label'.tr(),
              isStayRangePending
                  ? '${_fmtDayShortDate(_incompleteStayStart!)} • $_stayCheckInTime'
                  : '${_fmtDayShortDate(_selectedCalendarDate)} • $_stayCheckInTime',
              HugeIcons.strokeRoundedCalendar03,
              isDark,
            ),
            const SizedBox(height: 9),
            _buildSummaryRow(
              _bookingType == BookingType.petHotel
                  ? 'stay_booking_extra.pickup_label'.tr()
                  : 'booking.stay_checkout_label'.tr(),
              isStayRangePending
                  ? '—'
                  : '${_fmtDayShortDate(_checkOutDate)} • $_stayCheckOutTime',
              HugeIcons.strokeRoundedCalendar03,
              isDark,
            ),
            const SizedBox(height: 9),
            _buildSummaryRow(
              _bookingType == BookingType.petHotel
                  ? 'stay_booking_extra.cabins_label'.tr()
                  : 'stay_booking_extra.rooms_label'.tr(),
              _bookingType == BookingType.petHotel
                  ? 'stay_booking_extra.cabins_count_badge'
                      .tr(args: ['$_stayRoomsCount'])
                  : 'stay_booking_extra.rooms_count_badge'
                      .tr(args: ['$_stayRoomsCount']),
              HugeIcons.strokeRoundedBedDouble,
              isDark,
            ),
            const SizedBox(height: 9),
            _buildSummaryRow(
              _bookingType == BookingType.petHotel
                  ? 'booking.stay_pets_summary_label'.tr()
                  : 'booking.stay_guests_summary_label'.tr(),
              _bookingType == BookingType.hospitality && _stayChildren > 0
                  ? 'stay_booking_extra.adults_children_summary'
                      .tr(args: ['$_stayAdults', '$_stayChildren'])
                  : (_stayProfile?.capacityUnitKey ?? 'customer.stay_guests_badge')
                      .tr(args: ['$_paxCount']),
              HugeIcons.strokeRoundedUserGroup,
              isDark,
            ),
          ] else ...[
            _buildSummaryRow(
              'booking.date_label'.tr(),
              _selectedDateIndex >= 0 && _selectedDateIndex < _dates.length
                  ? "${_dates[_selectedDateIndex]['day']}, ${_dates[_selectedDateIndex]['date']} ${_dates[_selectedDateIndex]['month']}"
                  : '—',
              HugeIcons.strokeRoundedCalendar03,
              isDark,
            ),
            const SizedBox(height: 9),
            _buildSummaryRow(
              _isFacilityBooking
                  ? 'booking.match_window_label'.tr()
                  : 'booking.time_label'.tr(),
              _selectedTimeIndex >= 0 && _selectedTimeIndex < _times.length
                  ? _selectedTimeRangeLabel
                  : 'booking.select_slot_hint'.tr(),
              HugeIcons.strokeRoundedClock01,
              isDark,
            ),
          ],

          // Price breakdown
          if (_subtotal > 0) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: dividerColor),
            ),
            if (_voucherDiscount > 0 ||
                (_coinsToUse > 0 && _coinDiscountAmount > 0)) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'booking.service_subtotal'.tr(),
                    style: TextStyle(fontSize: 13, color: textSecondary),
                  ),
                  Text(
                    'RM${_fmtMoney(_subtotal)}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                ],
              ),
              if (_voucherDiscount > 0) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'booking.voucher_discount_label'.tr(),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF10B981),
                      ),
                    ),
                    Text(
                      '-RM${_fmtMoney(_voucherDiscount)}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ],
                ),
              ],
              if (_coinsToUse > 0 && _coinDiscountAmount > 0) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'coins.checkout_summary_label'.tr(args: ['$_coinsToUse']),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF59E0B),
                      ),
                    ),
                    Text(
                      '-RM${_fmtMoney(_coinDiscountAmount)}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF59E0B),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isDepositModeActive
                          ? 'booking.pay_deposit_now_label'.tr()
                          : 'booking.grand_total'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: textSecondary,
                      ),
                    ),
                    if (_isOvernightBooking && !isStayRangePending)
                      Text(
                        'booking.nights_unit'.tr(args: ['$_nightsCount']),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _accentPrimary,
                        ),
                      ),
                  ],
                ),
                Text(
                  isStayRangePending ? '—' : 'RM${_fmtMoney(ctaAmount)}',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.4,
                    color: textPrimary,
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 18),

          // Primary CTA Button
          Opacity(
            opacity: (_currentStep == 0 && isStayRangePending) ? 0.45 : 1.0,
            child: _AnimatedPressable(
              onTap: () {
                if (_currentStep == 0 && isStayRangePending) {
                  HapticFeedback.heavyImpact();
                  showGlassToast(
                    context,
                    'stay_booking_extra.pick_checkout_required'.tr(),
                    isError: true,
                  );
                  return;
                }
                _onPrimaryTap(staff);
              },
              child: Container(
                height: 50,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_accentPrimary, _accentSecondary],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: _accentSecondary.withValues(alpha: 0.30),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Center(
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : Text(
                          buttonLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ),
          ),

          if (_currentStep > 0) ...[
            const SizedBox(height: 10),
            _AnimatedPressable(
              onTap: _handleBack,
              child: Container(
                height: 44,
                decoration: NgamSurfaceTokens.subCardDecoration(
                  isDark: isDark,
                  radius: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      size: 16,
                      color: textPrimary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'common.back'.tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: textPrimary,
                      ),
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

  // ─────────────────────────────────────────────────────────────
  //  Slot hold / release / confirm (robust against RLS + network errors)
  // ─────────────────────────────────────────────────────────────

  Future<void> _releaseHold() async {
    final id = _holdingRecordId;
    _holdingRecordId = null;
    if (id == null || id.startsWith('local_')) return;
    final db = Supabase.instance.client;
    try {
      final existing = await db
          .from('bookings')
          .select('booking_metadata')
          .eq('id', id)
          .maybeSingle();
      final meta = existing?['booking_metadata'];
      if (meta is Map && meta['payment_status']?.toString().toLowerCase() == 'paid') {
        debugPrint('[BookingsView] Skipping _releaseHold for already-paid booking $id');
        return;
      }
    } catch (_) {}
    try {
      // Prefer deleting (keeps merchant list clean). Without a delete policy this
      // returns no rows, so fall back to cancelling (always allowed for own holds).
      final deleted = await db.from('bookings').delete().eq('id', id).select('id');
      if ((deleted as List).isEmpty) {
        await db.from('bookings').update({'status': 'cancelled'}).eq('id', id);
      }
    } catch (_) {
      try {
        await db.from('bookings').update({'status': 'cancelled'}).eq('id', id);
      } catch (_) {}
    } finally {
      _activeBookings.removeWhere((b) => b['id']?.toString() == id);
      _rpcSlots.removeWhere((b) => b['id']?.toString() == id);
      if (mounted) {
        setState(() {});
        _refreshBookedSlots();
      }
    }
  }

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Only real `team_members.id` UUIDs may be written to the SQL `bookings.staff_id`
  /// column (UUID type + FK to `public.team_members`). Sports/facility court IDs
  /// (e.g. `court_1764...`) are stored inside `booking_metadata` instead.
  String? _resolveDbStaffUuid(Map<String, String> staff) {
    if (_isFacilityBooking || _isOvernightBooking) return null;
    final raw = (staff['id'] ?? '').trim();
    if (raw.isEmpty || raw == 'any') return null;
    return _uuidRegex.hasMatch(raw) ? raw : null;
  }

  /// Identifier for the chosen staff member, court, or room stored in
  /// `booking_metadata` and used for slot-level conflict checks.
  String? _resolveSelectionId(Map<String, String> staff) {
    final raw = (staff['id'] ?? '').trim();
    if (raw.isEmpty || raw == 'any') return null;
    return raw;
  }

  /// Re-fetches fresh `business_settings.operating_hours` (`rooms` & `stay_policies`)
  /// and latest `get_booked_slots` right before Step 3 checkout/payment so stale
  /// cache cannot allow double-booking or bypassing newly blocked dates.
  Future<void> _refreshStayLiveAvailability() async {
    if (!_isOvernightBooking || widget.shopId.length <= 20) return;
    try {
      final settings = await Supabase.instance.client
          .from('business_settings')
          .select('operating_hours')
          .eq('business_id', widget.shopId)
          .maybeSingle();
      if (settings != null && settings['operating_hours'] is Map) {
        final opHours = Map<String, dynamic>.from(settings['operating_hours'] as Map);
        if (opHours['stay_policies'] is Map) {
          _stayPoliciesRaw = Map<String, dynamic>.from(opHours['stay_policies'] as Map);
        }
        if (opHours['pet_policies'] is Map) {
          _petPoliciesRaw = Map<String, dynamic>.from(opHours['pet_policies'] as Map);
        }
        final rawRooms = opHours['rooms'];
        if (rawRooms is List) {
          for (final item in rawRooms) {
            if (item is! Map) continue;
            final m = Map<String, dynamic>.from(item);
            final key = (m['id'] ?? m['name'] ?? '').toString();
            if (key.isNotEmpty) _rawStayRooms[key] = m;
          }
        }
      }
    } catch (e) {
      debugPrint('[BookingsView] Live stay settings refresh warning: $e');
    }
    await _refreshBookedSlots();
  }

  Future<Map<String, dynamic>> _insertBooking(Map<String, dynamic> payload) async {
    final db = Supabase.instance.client;
    Future<Map<String, dynamic>> run(Map<String, dynamic> p) async =>
        Map<String, dynamic>.from(await db.from('bookings').insert(p).select().single());
    try {
      return await run(payload);
    } on PostgrestException catch (e) {
      if (payload.containsKey('total_price') &&
          e.message.toLowerCase().contains('total_price')) {
        return await _insertBooking({...payload}..remove('total_price'));
      }
      if (payload.containsKey('staff_id') &&
          (e.code == '22P02' ||
              (e.code == '23503' && e.message.toLowerCase().contains('staff_id')))) {
        return await _insertBooking({...payload}..remove('staff_id'));
      }
      rethrow;
    }
  }

  Future<List<dynamic>> _updateBooking(String id, Map<String, dynamic> payload) async {
    final db = Supabase.instance.client;
    Future<List<dynamic>> run(Map<String, dynamic> p) async =>
        await db.from('bookings').update(p).eq('id', id).select('id');
    try {
      return await run(payload);
    } on PostgrestException catch (e) {
      if (payload.containsKey('total_price') &&
          e.message.toLowerCase().contains('total_price')) {
        return await _updateBooking(id, {...payload}..remove('total_price'));
      }
      if (payload.containsKey('staff_id') &&
          (e.code == '22P02' ||
              (e.code == '23503' && e.message.toLowerCase().contains('staff_id')))) {
        return await _updateBooking(id, {...payload}..remove('staff_id'));
      }
      rethrow;
    }
  }

  bool _isValidPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length >= 9 && digits.length <= 14;
  }

  Future<void> _onPrimaryTap(Map<String, String> staff) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _handlePrimaryAction(staff);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handlePrimaryAction(Map<String, String> staff) async {
    final db = Supabase.instance.client;

    // ───────── STEP 1 → 2: reserve the slot (temporary hold) ─────────
    if (_currentStep == 0) {
      if (_isOvernightBooking) {
        if (_staffs.isEmpty) {
          showGlassToast(
            context,
            (_stayProfile?.roomsNotConfiguredTitleKey ??
                    'booking.rooms_not_configured_title')
                .tr(),
            isError: true,
          );
          return;
        }
        if (_incompleteStayStart != null) {
          showGlassToast(
            context,
            'stay_booking_extra.pick_checkout_required'.tr(),
            isError: true,
          );
          return;
        }
      } else if (_selectedTimeIndex == -1) {
        showGlassToast(context, "Sila pilih slot masa yang tersedia terlebih dahulu.", isError: true);
        return;
      }
      if (widget.shopId.length <= 20) {
        showGlassToast(context, "Kedai ini belum boleh menerima tempahan.", isError: true);
        return;
      }

      if (_isOvernightBooking) {
        await _refreshStayLiveAvailability();
      } else {
        await _refreshBookedSlots();
      }
      if (!mounted) return;
      if (_isOvernightBooking) {
        final remUnits = _remainingStayUnits();
        if (remUnits < _stayRoomsCount) {
          showGlassToast(
            context,
            remUnits > 0
                ? 'stay_booking_extra.insufficient_units'.tr(args: ['$remUnits'])
                : 'stay_hub.room_unavailable_dates'.tr(),
            isError: true,
          );
          return;
        }
        final mg = (int.tryParse(staff['max_guests'] ?? '2') ?? 2).clamp(1, 50);
        final maxCap = mg * _stayRoomsCount;
        if (_paxCount > maxCap) {
          showGlassToast(
            context,
            'stay_booking_extra.max_capacity_exceeded'.tr(args: ['$maxCap']),
            isError: true,
          );
          return;
        }
      } else if (!_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
        showGlassToast(context, 'booking.slot_taken_choose_another'.tr(), isError: true);
        setState(() => _selectedTimeIndex = -1);
        return;
      }

      // Allow guests to browse freely through Steps 0 -> 1 -> 2 without forcing login.
      // Only authenticated users reserve a temporary DB slot hold here; guests are prompted at final Confirm.
      final user = db.auth.currentUser;
      if (user == null) {
        if (_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) {
          _syncPetProfilesToCount(_paxCount);
        }
        if (mounted) setState(() => _currentStep++);
        return;
      }

      final String targetDate = _isOvernightBooking
          ? StayAvailabilityHelper.formatIsoDate(_selectedCalendarDate)
          : _dates[_selectedDateIndex]['fullDate']!.substring(0, 10);
      final String targetTime = _effectiveTargetTime;
      final String holdName = _customerNameCtrl.text.trim().isNotEmpty
          ? _customerNameCtrl.text.trim()
          : (UserData.userName.value.isNotEmpty ? UserData.userName.value : 'Pelanggan Ngam');

      final String? staffUuid = _resolveDbStaffUuid(staff);
      final String? selectionId = _resolveSelectionId(staff);
      final DateTime? holdCheckOutDate = _isOvernightBooking ? _checkOutDate : null;

      Map<String, dynamic> basePayload(bool withCustomerId) => {
            'business_id': widget.shopId,
            if (withCustomerId) 'customer_id': user.id,
            'customer_name': holdName,
            'service_name': 'Holding...',
            'booking_date': targetDate,
            'booking_time': targetTime,
            'status': 'holding',
            'total_price': _totalPrice,
            'pax': _paxCount,
            if (staffUuid != null) 'staff_id': staffUuid,
            'booking_metadata': {
              'customer_auth_id': user.id,
              'provider_name': staff["name"],
              if (_isFacilityBooking) 'court_name': staff["name"],
              if (_isFacilityBooking && selectionId != null) 'court_id': selectionId,
              if (_isOvernightBooking) 'room_name': staff["name"],
              if (_isOvernightBooking && selectionId != null) 'room_id': selectionId,
              if (_stayProfile != null) 'stay_kind': _stayProfile!.id,
              if (_isOvernightBooking) 'check_in_date': targetDate,
              if (_isOvernightBooking) 'nights_count': _nightsCount,
              if (_isOvernightBooking) 'rooms_count': _stayRoomsCount,
              if (_isOvernightBooking) 'stay_adults': _stayAdults,
              if (_isOvernightBooking) 'stay_children': _stayChildren,
              if (holdCheckOutDate != null)
                'check_out_date': StayAvailabilityHelper.formatIsoDate(holdCheckOutDate),
              if (staffUuid != null) 'staff_id': staffUuid,
              'estimated_duration_mins': _effectiveSlotDurationMins,
              if (_bufferMinutes > 0 && !_isFacilityBooking && !_isOvernightBooking)
                'buffer_minutes': _bufferMinutes,
              'phone': _customerPhoneCtrl.text.trim(),
            }
          };

      Map<String, dynamic>? hold;
      try {
        try {
          hold = await _insertBooking(basePayload(true));
        } on PostgrestException catch (e) {
          if (_isOverlapPgError(e) || e.code == '22023') rethrow; // slot taken or price/date validation
          // e.g. customer_id FK for guest accounts → rely on metadata ownership
          hold = await _insertBooking(basePayload(false));
        }
      } on PostgrestException catch (e) {
        debugPrint('[BookingsView] hold failed: ${e.code} ${e.message}');
        if (!mounted) return;
        final isOverlap = _isOverlapPgError(e);
        showGlassToast(
          context,
          isOverlap
              ? (_isOvernightBooking
                  ? 'stay_hub.room_unavailable_dates'.tr()
                  : 'booking.slot_taken_choose_another'.tr())
              : 'booking.slot_reserve_failed'.tr(),
          isError: true,
        );
        if (isOverlap && !_isOvernightBooking) {
          setState(() => _selectedTimeIndex = -1);
          _refreshBookedSlots();
        }
        return;
      } catch (e) {
        debugPrint('[BookingsView] hold error: $e');
        if (!mounted) return;
        showGlassToast(context, 'booking.slot_reserve_network_error'.tr(), isError: true);
        return;
      }

      _holdingRecordId = hold['id'].toString();

      // Two customers may hold the same slot at the same moment: the earliest hold wins.
      await _refreshBookedSlots();
      final myCreated = DateTime.tryParse('${hold['created_at']}');
      final bool isSpecific = staffUuid != null ||
          ((_isFacilityBooking || _isOvernightBooking) && selectionId != null);
      final bool lostRace;
      if (_isOvernightBooking) {
        final roomMap = _roomMapForHelper(_frontCardIndex);
        final earlierRows = _slotRows.where((b) {
          if (b['id']?.toString() == _holdingRecordId) return false;
          final theirs = DateTime.tryParse('${b['created_at']}');
          if (theirs == null || myCreated == null) return true;
          return !theirs.isAfter(myCreated);
        }).toList();
        final remAfterEarlier = StayAvailabilityHelper.remainingUnitsForRange(
          roomMap,
          _selectedCalendarDate,
          _nightsCount.clamp(1, 30),
          earlierRows,
          excludeBookingId: _holdingRecordId,
        );
        lostRace = remAfterEarlier < _stayRoomsCount;
      } else if (isSpecific) {
        final int earlierSpecificCount = _slotRows.where((b) {
          if (b['id']?.toString() == _holdingRecordId) return false;
          if (!_rowTakesSlot(b, targetDate, targetTime, true, selectionId ?? '', staff["name"] ?? '')) return false;
          final theirs = DateTime.tryParse('${b['created_at']}');
          if (theirs == null || myCreated == null) return false;
          return theirs.isBefore(myCreated);
        }).length;
        lostRace = earlierSpecificCount >= 1;
      } else {
        final int specificStaffCount = _staffs
            .where((s) =>
                s['id'] != 'any' &&
                s['is_on_leave'] != 'true' &&
                !(s['name'] ?? '').toLowerCase().contains('mana-mana'))
            .length;
        final int earlierCount = _slotRows.where((b) {
          if (b['id']?.toString() == _holdingRecordId) return false;
          if (!_rowTakesSlot(b, targetDate, targetTime, false, '', staff["name"] ?? '')) return false;
          final theirs = DateTime.tryParse('${b['created_at']}');
          if (theirs == null || myCreated == null) return false;
          return theirs.isBefore(myCreated);
        }).length;
        lostRace = earlierCount >= (specificStaffCount > 0 ? specificStaffCount : 1);
      }
      if (lostRace) {
        await _releaseHold();
        if (!mounted) return;
        showGlassToast(
          context,
          _isOvernightBooking
              ? 'stay_hub.room_unavailable_dates'.tr()
              : 'booking.slot_taken_choose_another'.tr(),
          isError: true,
        );
        if (!_isOvernightBooking) setState(() => _selectedTimeIndex = -1);
        return;
      }

      if (_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) {
        _syncPetProfilesToCount(_paxCount);
      }
      if (mounted) setState(() => _currentStep++);
      return;
    }

    // ───────── STEP 2 → 3: services & mandatory stay/pet intake ─────────
    if (_currentStep == 1) {
      final bool hasBaseResourcePricing =
          (_isFacilityBooking && _hasDbCourtPricing) ||
          (_isOvernightBooking && _hasDbRoomPricing);
      if (_selectedServices.isEmpty && !hasBaseResourcePricing) {
        showGlassToast(context, 'booking.select_service_required'.tr(), isError: true);
        return;
      }
      // If customer added multiple services in Step 2, verify total duration still fits chosen slot
      if (!_isOvernightBooking &&
          !_isFacilityBooking &&
          _selectedTimeIndex >= 0 &&
          _selectedTimeIndex < _times.length &&
          !_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
        showGlassToast(
          context,
          'booking.slot_no_longer_fits_duration'.tr(args: ['${_totalTime}m']),
          isError: true,
        );
        if (_holdingRecordId != null) await _releaseHold();
        if (mounted) {
          setState(() {
            _currentStep = 0;
            _selectedTimeIndex = -1;
          });
        }
        return;
      }
      if (_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) {
        final petErr = _validatePetIntake();
        if (petErr != null) {
          showGlassToast(context, petErr, isError: true);
          return;
        }
        if (_petProfiles.length != _paxCount) {
          _paxCount = _petProfiles.length;
        }
      } else if (_hasConfiguredHumanHouseRules && !_stayHouseRulesAgreed) {
        showGlassToast(context, 'stay_booking_extra.house_rules_agree_error'.tr(), isError: true);
        return;
      }
      final String step2Name = _customerNameCtrl.text.trim();
      final String step2Phone = _customerPhoneCtrl.text.trim();
      final String? nameErr =
          step2Name.length < 2 ? 'booking.err_name_required'.tr() : null;
      final String? phoneErr =
          !_isValidPhone(step2Phone) ? 'booking.err_phone_required'.tr() : null;
      if (nameErr != null || phoneErr != null) {
        setState(() {
          _customerNameError = nameErr;
          _customerPhoneError = phoneErr;
        });
        showGlassToast(context, nameErr ?? phoneErr!, isError: true);
        return;
      }
      setState(() {
        _customerNameError = null;
        _customerPhoneError = null;
        _currentStep++;
      });
      _autoApplyVoucher();
      return;
    }

    // ───────── STEP 3: confirm & send to merchant ─────────
    final currentUser = db.auth.currentUser;
    if (currentUser == null) {
      showGlassToast(context, 'stay_booking_extra.sign_in_to_book'.tr(), isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    final String finalCustomerName = _customerNameCtrl.text.trim();
    final String finalCustomerPhone = _customerPhoneCtrl.text.trim();
    if (finalCustomerName.length < 2 || !_isValidPhone(finalCustomerPhone)) {
      final String? nameErr = finalCustomerName.length < 2
          ? 'booking.err_name_required'.tr()
          : null;
      final String? phoneErr = !_isValidPhone(finalCustomerPhone)
          ? 'booking.err_phone_required'.tr()
          : null;
      setState(() {
        _customerNameError = nameErr;
        _customerPhoneError = phoneErr;
        _currentStep = 1;
      });
      showGlassToast(context, nameErr ?? phoneErr!, isError: true);
      return;
    }
    if (_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) {
      final petErr = _validatePetIntake();
      if (petErr != null) {
        showGlassToast(context, petErr, isError: true);
        setState(() => _currentStep = 1);
        return;
      }
    } else if (_hasConfiguredHumanHouseRules && !_stayHouseRulesAgreed) {
      showGlassToast(context, 'stay_booking_extra.house_rules_agree_error'.tr(), isError: true);
      setState(() => _currentStep = 1);
      return;
    }
    final String finalNotes = _bookingNotesCtrl.text.trim();

    // Fresh server availability & capacity check right before checkout/CHIP
    if (_isOvernightBooking) {
      await _refreshStayLiveAvailability();
      if (!mounted) return;
      final remUnits = _remainingStayUnits();
      if (remUnits < _stayRoomsCount) {
        showGlassToast(
          context,
          remUnits > 0
              ? 'stay_booking_extra.insufficient_units'.tr(args: ['$remUnits'])
              : 'stay_hub.room_unavailable_dates'.tr(),
          isError: true,
        );
        setState(() => _currentStep = 0);
        return;
      }
      final mg = (int.tryParse(staff['max_guests'] ?? '2') ?? 2).clamp(1, 50);
      final maxCap = mg * _stayRoomsCount;
      if (_paxCount > maxCap) {
        showGlassToast(
          context,
          'stay_booking_extra.max_capacity_exceeded'.tr(args: ['$maxCap']),
          isError: true,
        );
        setState(() => _currentStep = 0);
        return;
      }
    } else {
      // Live pre-CHIP verification for Courts & Services
      await _refreshBookedSlots();
      if (!mounted) return;
      if (_selectedTimeIndex < 0 ||
          _selectedTimeIndex >= _times.length ||
          !_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
        showGlassToast(context, 'booking.slot_taken_choose_another'.tr(), isError: true);
        setState(() {
          _currentStep = 0;
          _selectedTimeIndex = -1;
        });
        return;
      }
    }

    // Simpan nama & telefon untuk kemudahan tempahan seterusnya
    UserData.userName.value = finalCustomerName;
    UserData.userPhone.value = finalCustomerPhone;

    // Generate 14-char Ngam Booking reference (cth: NB261123H4W8X3)
    final String shortBookingId = NgamRef.booking();

    final String targetDate = _isOvernightBooking
        ? StayAvailabilityHelper.formatIsoDate(_selectedCalendarDate)
        : _dates[_selectedDateIndex]['fullDate']!.substring(0, 10);
    final String targetTime = _effectiveTargetTime;
    final String combinedServiceTitle = _fullServiceSummary;
    final List<String> selectedAddonNames = _selectedAddons
        .where((i) => i >= 0 && i < _addonsList.length)
        .map((i) => _addonsList[i]['name']!)
        .toList();

    final String? staffId = _resolveDbStaffUuid(staff);
    final String? selectionId = _resolveSelectionId(staff);
    final String? serviceId = (_selectedServices.isNotEmpty && _selectedServices.first < _servicesList.length)
        ? _servicesList[_selectedServices.first]["id"]
        : null;

    String combinedNotes = finalNotes;
    if (_hasAllergies) {
      combinedNotes = combinedNotes.isEmpty
          ? '[Perhatian: $_healthToggleTitle]'
          : '$combinedNotes | [Perhatian: $_healthToggleTitle]';
    }

    final String chosenPaymentType = _paymentMethods[_selectedPaymentIndex]["type"] as String;
    final String chosenPaymentName = (_paymentMethods[_selectedPaymentIndex]["nameKey"] as String).tr();
    final double chargeNow = _payableNowAmount;
    final bool isDepositOrder = _isDepositModeActive && chosenPaymentType != 'cash';

    if ((chosenPaymentType == "fpx" || chosenPaymentType == "card") && chargeNow < 10.0) {
      showGlassToast(context, 'booking.fpx_min_spend_error'.tr(), isError: true);
      return;
    }

    String paymentStatus = chosenPaymentType == 'cash' ? 'unpaid' : 'pending';
    String transactionRef = '';

    final DateTime? checkOutDate = _isOvernightBooking ? _checkOutDate : null;
    final double resolvedDeposit = _isOvernightBooking ? _resolvedStaySecurityDeposit : 0.0;
    final List<String> stayReqLabels = _isOvernightBooking
        ? _staySpecialRequests.map((k) => 'stay_booking_extra.$k'.tr()).toList()
        : const <String>[];
    final List<Map<String, dynamic>> assignedStayUnits = _isOvernightBooking && _staffs.isNotEmpty
        ? StayAvailabilityHelper.selectAvailablePhysicalUnits(
            _roomMapForHelper(_frontCardIndex),
            _selectedCalendarDate,
            _nightsCount.clamp(1, 30),
            _stayRoomsCount,
            _slotRows,
            excludeBookingId: _holdingRecordId,
          )
        : const <Map<String, dynamic>>[];

    final String paxNoteText = _bookingType == BookingType.petHotel
        ? 'booking.pets_unit'.tr(args: ['$_paxCount'])
        : (_isFacilityBooking
            ? 'booking.players_unit'.tr(args: ['$_paxCount'])
            : '$_paxCount Pax');
    final int bookingDurMins = _effectiveSlotDurationMins;
    final String? slotEndTime = !_isOvernightBooking && targetTime.isNotEmpty
        ? _formatEndTime(targetTime, bookingDurMins)
        : null;
    final String? slotTimeRange =
        slotEndTime != null ? '$targetTime – $slotEndTime' : null;
    final List<Map<String, dynamic>> equipmentLines = _selectedEquipmentLines();
    final List<Map<String, dynamic>> selectedServiceItems = _buildSelectedServicesMetadata();
    final int depositPaidCents = isDepositOrder ? (chargeNow * 100).round() : 0;
    final int balanceDueCents = isDepositOrder
        ? ((_totalPrice - chargeNow).clamp(0.0, 999999.0) * 100).round()
        : 0;

    final List<String> noteParts = [
      if (_bookingType == BookingType.dining || _isOvernightBooking || _bookingType == BookingType.facility)
        paxNoteText,
      if (_isOvernightBooking) 'booking.nights_unit'.tr(args: ['$_nightsCount']),
      if (_isOvernightBooking && _stayRoomsCount > 1)
        (_bookingType == BookingType.petHotel
            ? 'stay_booking_extra.cabins_count_badge'.tr(args: ['$_stayRoomsCount'])
            : 'stay_booking_extra.rooms_count_badge'.tr(args: ['$_stayRoomsCount'])),
      if (_isOvernightBooking && _stayEta.isNotEmpty)
        '${(_bookingType == BookingType.petHotel ? 'stay_booking_extra.pet_eta_label' : 'stay_booking_extra.eta_label').tr()}: $_stayEta',
      if (stayReqLabels.isNotEmpty) stayReqLabels.join(', '),
      if ((_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) &&
          _petProfiles.isNotEmpty)
        _petProfiles.map((p) => p.toCompactSummary()).join(' | '),
      if (_bookingType == BookingType.hospitality && _stayVehiclePlateCtrl.text.trim().isNotEmpty)
        '${'stay_booking_extra.vehicle_plate_label'.tr()}: ${_stayVehiclePlateCtrl.text.trim().toUpperCase()}',
      if (_bookingType == BookingType.automotive && _automotiveVehicleType.isNotEmpty)
        'Vehicle: $_automotiveVehicleType',
      if (_isMuslimahSalon && _muslimahHairLength.isNotEmpty)
        'Hair: $_muslimahHairLength${_muslimahPrivateRoom ? ' (Private Room)' : ''}',
      if (_isSpaOrMassage)
        'Therapist: $_spaTherapistGender · Pressure: $_spaPressure${_spaFocusAreas.isNotEmpty ? ' · Focus: ${_spaFocusAreas.join(', ')}' : ''}',
      if (_isFacilityBooking && slotTimeRange != null)
        '$slotTimeRange (${_formatDurationLabel(_facilityDurationMins)})',
      if (equipmentLines.isNotEmpty)
        'Gear: ${equipmentLines.map((e) => '${e['name']} ×${e['qty']}').join(', ')}',
      if (_bookingType != BookingType.petHotel &&
          _bookingType != BookingType.petService &&
          _industryDetailCtrl.text.trim().isNotEmpty)
        _industryDetailCtrl.text.trim(),
      if (combinedNotes.isNotEmpty) combinedNotes,
    ];

    Map<String, dynamic> buildMetadataPayload(String currentPayStatus, String currentRef, {String? overrideMethodName, String? overrideMethodType}) => {
      'short_ref': shortBookingId,
      'booking_id': shortBookingId,
      'customer_auth_id': currentUser.id,
      'customer_name': finalCustomerName,
      'phone': finalCustomerPhone,
      'service_name': combinedServiceTitle,
      'provider_name': staff["name"],
      if (_isFacilityBooking) 'court_name': staff["name"],
      if (_isFacilityBooking && selectionId != null) 'court_id': selectionId,
      if (_isFacilityBooking && (staff['specialty'] ?? '').isNotEmpty)
        'court_specs': staff['specialty'],
      if (_isFacilityBooking && (staff['sport_type'] ?? '').isNotEmpty)
        'sport_type': staff['sport_type'],
      if (_isOvernightBooking) 'room_name': staff["name"],
      if (_isOvernightBooking && selectionId != null) 'room_id': selectionId,
      if (_isOvernightBooking && assignedStayUnits.isNotEmpty) ...() {
        final safeUnits = assignedStayUnits.map((u) {
          final copy = Map<String, dynamic>.from(u);
          copy.remove('access_code');
          copy.remove('lockbox_code');
          copy.remove('wifi_password');
          return copy;
        }).toList();
        final roomNos = safeUnits
            .map((u) => (u['unit_no'] ?? '').toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
        return <String, dynamic>{
          'assigned_units': safeUnits,
          if (roomNos.isNotEmpty) 'checkin_room_no': roomNos.join(', '),
        };
      }(),
      if (_isOvernightBooking && resolvedDeposit > 0)
        'security_deposit': _fmtMoney(resolvedDeposit),
      if (_stayProfile != null) 'stay_kind': _stayProfile!.id,
      if (staffId != null) 'staff_id': staffId,
      if (serviceId != null && serviceId.isNotEmpty) 'service_id': serviceId,
      if (selectedServiceItems.isNotEmpty) 'selected_services': selectedServiceItems,
      if (equipmentLines.isNotEmpty) 'rented_equipment': equipmentLines,
      'addons_list': selectedAddonNames,
      'estimated_duration_mins': bookingDurMins,
      if (_bufferMinutes > 0 && !_isFacilityBooking && !_isOvernightBooking)
        'buffer_minutes': _bufferMinutes,
      if (_isFacilityBooking) 'duration_hours': _facilityDurationMins / 60.0,
      if (slotEndTime != null) 'end_time': slotEndTime,
      if (slotTimeRange != null) 'time_range': slotTimeRange,
      'payment_plan': isDepositOrder ? 'deposit' : 'full',
      if (isDepositOrder) 'deposit_paid_cents': depositPaidCents,
      if (isDepositOrder) 'balance_due_cents': balanceDueCents,
      'payment_method': overrideMethodName ?? chosenPaymentName,
      'payment_type': overrideMethodType ?? chosenPaymentType,
      'payment_status': currentPayStatus,
      if (currentRef.isNotEmpty) 'transaction_ref': currentRef,
      'total_price': "RM$_totalPriceLabel",
      if (_selectedVoucher != null && (_selectedVoucher!['id']?.toString().isNotEmpty == true))
        'voucher_id': _selectedVoucher!['id'].toString(),
      if (_selectedVoucher != null) 'voucher_code': _selectedVoucher!['code'],
      if (_voucherDiscount > 0) 'discount_amount': _voucherDiscount,
      if (_coinsToUse > 0 && _coinDiscountAmount > 0) ...{
        'coins_used': _coinsToUse,
        'coin_discount_amount': _coinDiscountAmount,
        'coin_subsidy_funded_by': 'platform',
      },
      if (_voucherDiscount > 0 || _coinDiscountAmount > 0)
        'original_subtotal': "RM${_fmtMoney(_subtotal)}",
      'shop_name': _resolvedShopName,
      'shop_image': widget.shopImage,
      'category': widget.category,
      'booking_type': _bookingType.name,
      'pax': _paxCount,
      if (_isOvernightBooking) 'check_in_date': targetDate,
      if (_isOvernightBooking) 'nights_count': _nightsCount,
      if (_isOvernightBooking) 'rooms_count': _stayRoomsCount,
      if (_isOvernightBooking) 'stay_adults': _stayAdults,
      if (_isOvernightBooking) 'stay_children': _stayChildren,
      if (_isOvernightBooking && _stayEta.isNotEmpty) 'stay_eta': _stayEta,
      if (_isOvernightBooking && _staySpecialRequests.isNotEmpty)
        'stay_special_requests': _staySpecialRequests.toList(),
      if (_bookingType == BookingType.petHotel || _bookingType == BookingType.petService) ...{
        'pet_profiles': _petProfiles.map((p) => p.toJson()).toList(),
        'pet_emergency_contact': _petEmergencyPhoneCtrl.text.trim(),
        if (_petPreferredVetCtrl.text.trim().isNotEmpty)
          'pet_preferred_vet': _petPreferredVetCtrl.text.trim(),
        'pet_policy_agreed': _petPolicyAgreed,
      },
      if (_bookingType == BookingType.automotive && _automotiveVehicleType.isNotEmpty)
        'automotive_vehicle_type': _automotiveVehicleType,
      if (_isMuslimahSalon) ...{
        'muslimah_hair_length': _muslimahHairLength,
        'muslimah_private_room': _muslimahPrivateRoom,
      },
      if (_isSpaOrMassage) ...{
        'spa_therapist_gender': _spaTherapistGender,
        'spa_pressure': _spaPressure,
        if (_spaFocusAreas.isNotEmpty) 'spa_focus_areas': _spaFocusAreas.toList(),
      },
      if (_bookingType == BookingType.hospitality &&
          _stayVehiclePlateCtrl.text.trim().isNotEmpty)
        'stay_guest_vehicle_plate': _stayVehiclePlateCtrl.text.trim().toUpperCase(),
      if (_bookingType == BookingType.hospitality && _hasConfiguredHumanHouseRules)
        'stay_house_rules_agreed': _stayHouseRulesAgreed,
      if (checkOutDate != null)
        'check_out_date': StayAvailabilityHelper.formatIsoDate(checkOutDate),
      if (_bookingType != BookingType.petHotel &&
          _bookingType != BookingType.petService &&
          _industryDetailCtrl.text.trim().isNotEmpty)
        'industry_detail': _industryDetailCtrl.text.trim(),
      'has_allergies_or_notes': _hasAllergies,
      'notes': noteParts.isNotEmpty
          ? noteParts.join(' • ')
          : 'Tempahan melalui Aplikasi Ngam',
    };

    String resolvedPayMethodName = chosenPaymentName;
    String resolvedPayMethodType = chosenPaymentType;
    bool confirmedByWebhook = false;

    final String formattedDateSummary = _isOvernightBooking
        ? '${_fmtDayShortDate(_selectedCalendarDate)} → ${_fmtDayShortDate(_checkOutDate)}'
        : "${_dates[_selectedDateIndex]['day']}, ${_dates[_selectedDateIndex]['date']} ${_dates[_selectedDateIndex]['month']}";

    if (chosenPaymentType != "cash" && chargeNow > 0) {
      final nowUtc = DateTime.now().toUtc();
      final pendingMeta = {
        ...buildMetadataPayload('pending', ''),
        'payment_window_started_at': nowUtc.toIso8601String(),
        'payment_expires_at': nowUtc.add(const Duration(minutes: 10)).toIso8601String(),
      };
      final String? holdId = _holdingRecordId;
      if (holdId != null && !holdId.startsWith('local_')) {
        try {
          await _updateBooking(holdId, {
            'customer_name': finalCustomerName,
            'service_name': combinedServiceTitle,
            'booking_date': targetDate,
            'booking_time': targetTime,
            'pax': _paxCount,
            'status': 'holding',
            'total_price': _totalPrice,
            if (staffId != null) 'staff_id': staffId,
            'booking_metadata': pendingMeta,
          });
        } on PostgrestException catch (e) {
          debugPrint('[BookingsView] pre-payment hold update warning: ${e.code} ${e.message}');
          if (_isOverlapPgError(e)) {
            if (!mounted) return;
            showGlassToast(
              context,
              _isOvernightBooking
                  ? 'stay_hub.room_unavailable_dates'.tr()
                  : 'booking.slot_taken_choose_another'.tr(),
              isError: true,
            );
            setState(() {
              _currentStep = 0;
              if (!_isOvernightBooking) _selectedTimeIndex = -1;
            });
            _refreshBookedSlots();
            return;
          }
        } catch (e) {
          debugPrint('[BookingsView] pre-payment hold update warning: $e');
        }
      } else {
        try {
          final insertedHold = await _insertBooking({
            'business_id': widget.shopId,
            'customer_id': currentUser.id,
            'customer_name': finalCustomerName,
            'service_name': combinedServiceTitle,
            'booking_date': targetDate,
            'booking_time': targetTime,
            'status': 'holding',
            'pax': _paxCount,
            'total_price': _totalPrice,
            if (staffId != null) 'staff_id': staffId,
            'booking_metadata': pendingMeta,
          });
          _holdingRecordId = insertedHold['id']?.toString();
        } on PostgrestException catch (e) {
          debugPrint('[BookingsView] pre-payment hold insert warning: ${e.code} ${e.message}');
          if (_isOverlapPgError(e)) {
            if (!mounted) return;
            showGlassToast(
              context,
              _isOvernightBooking
                  ? 'stay_hub.room_unavailable_dates'.tr()
                  : 'booking.slot_taken_choose_another'.tr(),
              isError: true,
            );
            setState(() {
              _currentStep = 0;
              if (!_isOvernightBooking) _selectedTimeIndex = -1;
            });
            _refreshBookedSlots();
            return;
          }
        } catch (e) {
          debugPrint('[BookingsView] pre-payment hold insert warning: $e');
        }
      }

      if (!mounted) return;
      final bool paid = await CustomerPaymentModal.show(
        context: context,
        amount: chargeNow,
        orderTitle: isDepositOrder
            ? 'Deposit $combinedServiceTitle - $_resolvedShopName'
            : 'Tempahan $combinedServiceTitle - $_resolvedShopName',
        shopName: _resolvedShopName,
        orderId: shortBookingId,
        customerName: finalCustomerName,
        customerEmail: Supabase.instance.client.auth.currentUser?.email,
        customerPhone: finalCustomerPhone,
        initialMethod: chosenPaymentType,
        holdDurationSeconds: 600,
        voucherCode: _selectedVoucher != null ? _selectedVoucher!['code']?.toString() : null,
        discountAmount: (_voucherDiscount + _coinDiscountAmount) > 0
            ? (_voucherDiscount + _coinDiscountAmount)
            : null,
        onPaymentSuccess: (method, ref) async {
          final lowerM = method.trim().toLowerCase();
          if (lowerM.contains('cash') || lowerM.contains('tunai')) {
            paymentStatus = 'unpaid';
            resolvedPayMethodType = 'cash';
            resolvedPayMethodName = 'booking.pay_counter_title'.tr();
          } else {
            paymentStatus = isDepositOrder ? 'deposit_paid' : 'paid';
            if (method.trim().isNotEmpty) {
              resolvedPayMethodType = method.trim();
            }
          }
          transactionRef = ref;
        },
      );

      // Re-check DB for webhook confirmation (both when paid==true and when modal dismissed)
      final checkHoldId = _holdingRecordId;
      try {
        Map<String, dynamic>? row;
        if (checkHoldId != null && !checkHoldId.startsWith('local_')) {
          row = await db
              .from('bookings')
              .select('id, status, booking_metadata')
              .eq('id', checkHoldId)
              .maybeSingle();
        } else {
          row = await db
              .from('bookings')
              .select('id, status, booking_metadata')
              .eq('booking_metadata->>short_ref', shortBookingId)
              .maybeSingle();
        }
        final meta = row?['booking_metadata'];
        final dbPayStatus = (meta is Map ? meta['payment_status'] : null)?.toString().toLowerCase() ?? '';
        if (dbPayStatus == 'paid' || dbPayStatus == 'deposit_paid') {
          confirmedByWebhook = true;
          paymentStatus = dbPayStatus;
          if (row?['id'] != null) _holdingRecordId = row!['id'].toString();
          final dbRef = (meta is Map ? (meta['transaction_ref'] ?? meta['chip_purchase_id']) : null)?.toString() ?? '';
          if (dbRef.isNotEmpty) transactionRef = dbRef;
        }
      } catch (_) {}

      if (!paid) {
        if (!confirmedByWebhook) {
          if (CustomerPaymentModal.lastExitWasPending) {
            final String? persistedHoldId = _holdingRecordId;
            _isSubmitted = true;
            _holdingRecordId = null;
            if (!mounted) return;
            showGlassToast(context, 'booking.saved_awaiting_payment'.tr());
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (_) => BookingTicketScreen(
                  shopId: widget.shopId,
                  shopName: _resolvedShopName,
                  category: combinedServiceTitle,
                  shopImage: widget.shopImage,
                  providerName: staff["name"] ?? '',
                  date: formattedDateSummary,
                  time: slotTimeRange ?? targetTime,
                  totalPrice: "RM$_totalPriceLabel",
                  bookingId: shortBookingId,
                  status: 'holding',
                  paymentMethod: resolvedPayMethodName,
                  paymentStatus: 'pending',
                  bookingDbId: (persistedHoldId != null && !persistedHoldId.startsWith('local_'))
                      ? persistedHoldId
                      : null,
                ),
              ),
            );
            return;
          }
          await _releaseHold();
          if (!mounted) return;
          showGlassToast(context, 'booking.payment_cancelled'.tr(), isError: true);
          return;
        }
        if (paymentStatus != 'deposit_paid') paymentStatus = 'paid';
        if (mounted) {
          showGlassToast(context, 'payment_modal.already_paid_detected'.tr());
        }
      } else if (paymentStatus != 'unpaid' && paymentStatus != 'deposit_paid') {
        paymentStatus = isDepositOrder ? 'deposit_paid' : 'paid';
      }
    } else {
      paymentStatus = 'unpaid';
    }

    _lastPaymentStatus = paymentStatus;
    _lastPaymentMethod = resolvedPayMethodName;

    final Map<String, dynamic> metadataPayload = buildMetadataPayload(
      paymentStatus,
      transactionRef,
      overrideMethodName: resolvedPayMethodName,
      overrideMethodType: resolvedPayMethodType,
    );

    String? savedId;
    final String? oldHold = _holdingRecordId;

    if (confirmedByWebhook && oldHold != null && !oldHold.startsWith('local_')) {
      // Server webhook already verified & promoted the booking atomically — never overwrite or duplicate it!
      savedId = oldHold;
    } else {
      // 1) Promote our hold → pending (works when RLS allows holding→pending for pay-at-counter)
      if (oldHold != null && !oldHold.startsWith('local_')) {
        try {
          final rows = await _updateBooking(oldHold, {
            'customer_name': finalCustomerName,
            'service_name': combinedServiceTitle,
            'booking_date': targetDate,
            'booking_time': targetTime,
            'pax': _paxCount,
            'status': 'pending',
            'total_price': _totalPrice,
            if (staffId != null) 'staff_id': staffId,
            'booking_metadata': metadataPayload,
          });
          if (rows.isNotEmpty) savedId = oldHold;
        } catch (e) {
          debugPrint('[BookingsView] promote hold failed: $e');
        }
      }

      // 2) Fallback: release the hold and insert a fresh pending booking (cash/counter only)
      if (savedId == null) {
        if ((paymentStatus == 'paid' || paymentStatus == 'deposit_paid') &&
            oldHold != null &&
            !oldHold.startsWith('local_')) {
          // Online payment completed on gateway; keep hold row intact while webhook finalizes
          savedId = oldHold;
        } else {
          await _releaseHold();
          try {
            final inserted = await _insertBooking({
              'business_id': widget.shopId,
              'customer_id': currentUser.id,
              'customer_name': finalCustomerName,
              'service_name': combinedServiceTitle,
              'booking_date': targetDate,
              'booking_time': targetTime,
              'status': 'pending',
              'pax': _paxCount,
              'total_price': _totalPrice,
              if (staffId != null) 'staff_id': staffId,
              'booking_metadata': metadataPayload,
            });
            savedId = inserted['id'].toString();
          } on PostgrestException catch (e) {
            debugPrint('[BookingsView] insert pending failed: ${e.code} ${e.message}');
            if (!mounted) return;
            final isOverlap = _isOverlapPgError(e);
            showGlassToast(
              context,
              isOverlap
                  ? (_isOvernightBooking
                      ? 'stay_hub.room_unavailable_dates'.tr()
                      : 'booking.slot_taken_choose_another'.tr())
                  : 'booking.slot_reserve_failed'.tr(),
              isError: true,
            );
            if (isOverlap) {
              setState(() {
                _currentStep = 0;
                if (!_isOvernightBooking) _selectedTimeIndex = -1;
              });
              _refreshBookedSlots();
            }
            return;
          } catch (e) {
            debugPrint('[BookingsView] insert pending error: $e');
            if (!mounted) return;
            showGlassToast(context, 'booking.slot_reserve_network_error'.tr(), isError: true);
            return;
          }
        }
      }
    }

    _holdingRecordId = savedId;

    // Rekod penebusan baucar supaya tidak boleh diguna semula melebihi kuota
    // (Jika disahkan melalui CHIP webhook, pelayan sudah merekod voucher_usages secara atomik)
    if (_selectedVoucher != null && _voucherDiscount > 0) {
      if (confirmedByWebhook) {
        final perUser = (_selectedVoucher!['usage_limit_per_user'] as num?)?.toInt() ?? 1;
        final code = (_selectedVoucher!['code'] ?? '').toString().toUpperCase();
        if (perUser <= 1 && code.isNotEmpty) {
          await VoucherService.removeSavedVoucher(code);
        }
      } else {
        await VoucherService.recordVoucherRedemption(
          voucher: _selectedVoucher!,
          discountAmount: _voucherDiscount,
          orderSubtotal: _subtotal,
          businessId: widget.shopId,
          bookingId: savedId,
          customerPhone: finalCustomerPhone,
        );
      }
    }

    if (_coinsToUse > 0 && _coinDiscountAmount > 0) {
      final coinBookingRef = savedId.isNotEmpty
          ? 'spend:booking:$savedId'
          : 'spend:booking:$shortBookingId';
      await NgamCoinsService.redeemForCheckout(
        referenceKey: coinBookingRef,
        coinsToUse: _coinsToUse,
        subtotalRm: _subtotal,
        bookingId: savedId,
        businessId: widget.shopId,
        title: _resolvedShopName,
      );
    }

    final dateStr = formattedDateSummary;
    final timeStr = targetTime;

    await _clearDraftProgress();

    LocalNotificationService.showBookingConfirmed(
      shopName: _resolvedShopName,
      category: combinedServiceTitle,
      shopImage: widget.shopImage,
      providerName: staff["name"] ?? '',
      date: dateStr,
      time: timeStr,
      totalPrice: "RM$_totalPriceLabel",
      bookingId: shortBookingId,
      status: 'pending',
    );

    if (mounted) {
      setState(() {
        _generatedBookingId = shortBookingId;
        _isSubmitted = true;
      });
    }
  }

  Widget _buildCurrentStep(bool isDark, Map<String, String> staff) {
    if (_currentStep == 0) return _buildStepOneTimeSelection(isDark);
    if (_currentStep == 1) return _buildStepTwoServicesAndAddons(isDark);
    return _buildStepThreeCheckout(isDark, staff);
  }

  Widget _buildPremiumInput({
    required bool isDark,
    required String label,
    required String hint,
    required dynamic icon,
    required TextEditingController controller,
    TextInputType? keyboardType,
    List<TextInputFormatter>? formatters,
    TextCapitalization? textCapitalization,
    String? Function(String?)? validator,
    String? errorText,
    ValueChanged<String>? onChanged,
  }) {
    final borderRadius = BorderRadius.circular(14);
    final bool hasError = errorText != null && errorText.trim().isNotEmpty;
    const Color errColor = Color(0xFFEF4444);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label,
            style: TextStyle(
              color: hasError
                  ? errColor
                  : (isDark ? Colors.white60 : const Color(0xFF64748B)),
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          inputFormatters: formatters,
          validator: validator,
          onChanged: onChanged,
          textCapitalization: textCapitalization ?? TextCapitalization.none,
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              color: isDark ? Colors.white30 : const Color(0xFF94A3B8),
              fontWeight: FontWeight.w500,
              fontSize: 13.5,
            ),
            errorText: hasError ? errorText : null,
            errorMaxLines: 2,
            errorStyle: const TextStyle(
              color: errColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
            filled: true,
            fillColor: hasError
                ? errColor.withValues(alpha: isDark ? 0.08 : 0.05)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.black.withValues(alpha: 0.035)),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 14, right: 10),
              child: HugeIcon(
                icon: icon,
                color: hasError
                    ? errColor
                    : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                size: 17,
              ),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 20),
            border: OutlineInputBorder(
              borderRadius: borderRadius,
              borderSide: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.09)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: borderRadius,
              borderSide: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.09)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: borderRadius,
              borderSide: BorderSide(
                color: _accentPrimary.withValues(alpha: 0.85),
                width: 1.3,
              ),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: borderRadius,
              borderSide: const BorderSide(
                color: errColor,
                width: 1.2,
              ),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: borderRadius,
              borderSide: const BorderSide(
                color: errColor,
                width: 1.4,
              ),
            ),
          ),
        ),
      ],
    );
  }

  bool get _isUnconfiguredStayOrFacility =>
      (_isOvernightBooking && _dbRoomsLoaded && _staffs.isEmpty) ||
      (_isFacilityBooking && _dbCourtsLoaded && _staffs.isEmpty);

  Widget _buildStepOneTimeSelection(bool isDark) {
    if (_isUnconfiguredStayOrFacility) {
      return Column(
        key: const ValueKey('unconfigured_empty'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildStaffSelector(isDark),
        ],
      );
    }
    final l10n = AppLocalizations.of(context)!;
    final now = DateTime.now();
    final maxDate = now.add(const Duration(days: 89));

    final String selDay = _dates.isNotEmpty
        ? _dates[_selectedDateIndex]['day']!
        : '';
    final String selDate = _dates.isNotEmpty
        ? _dates[_selectedDateIndex]['date']!
        : '';
    final String selMonth = _dates.isNotEmpty
        ? _dates[_selectedDateIndex]['month']!
        : '';

    const List<String> monthNames = [
      "January",
      "February",
      "March",
      "April",
      "May",
      "June",
      "July",
      "August",
      "September",
      "October",
      "November",
      "December"
    ];
    const List<String> shortDays = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"];

    final int daysInMonth =
        DateUtils.getDaysInMonth(_displayedMonth.year, _displayedMonth.month);
    final int firstWeekday =
        DateTime(_displayedMonth.year, _displayedMonth.month, 1).weekday;

    final bool hasAnyValidSlot = List.generate(_times.length, (i) => i)
        .any((i) => _isTimeValid(_times[i], _selectedDateIndex));

    return Column(
      key: const ValueKey(0),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 0. Service-First Quick Picker (Barbershop / Salon / Spa / Car Wash / Pet Grooming)
        if (!_isFacilityBooking && !_isOvernightBooking && _servicesList.isNotEmpty) ...[
          _buildServiceFirstQuickBar(isDark),
          const SizedBox(height: 16),
        ],

        // 1. Horizontal Glass Staff / Station / Suite Selector
        // (In Time-First facility mode — QR / Discover / general Book — courts appear right below Available Time)
        if (!_isTimeFirstFacilityMode) ...[
          _buildStaffSelector(isDark),
          const SizedBox(height: 20),
        ],

        // 2 & 3. Overnight: Airbnb-style Compact Scrollable Multi-Month Calendar Card (Ngam Glass)
        // Non-Overnight: Standard Inline Single-Date Calendar Card
        if (_isOvernightBooking)
          Builder(
            builder: (context) {
              final r = _selectedRoomMap;
              final double wkday = double.tryParse(r?['night_rate'] ?? '') ?? 0.0;
              final double wkend = double.tryParse(r?['weekend_rate'] ?? '') ?? 0.0;
              final int maxGuestsPerUnit =
                  (int.tryParse(r?['max_guests'] ?? '2') ?? 2).clamp(1, 50);
              final int liveRem = _remainingStayUnits();
              final int cfgUnits =
                  (int.tryParse(r?['units_count'] ?? '1') ?? 1).clamp(1, 20);
              final int maxUnits = (liveRem > 0 ? liveRem : cfgUnits).clamp(1, 20);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StayScrollableCalendarCard(
                    checkIn: _selectedCalendarDate,
                    checkOut: _checkOutDate,
                    weekdayRate: wkday,
                    weekendRate: wkend,
                    checkInTime: (r?['check_in_time']?.toString().trim().isNotEmpty == true)
                        ? r!['check_in_time'].toString().trim()
                        : _stayCheckInTime,
                    checkOutTime: (r?['check_out_time']?.toString().trim().isNotEmpty == true)
                        ? r!['check_out_time'].toString().trim()
                        : _stayCheckOutTime,
                    accentColor: _accentPrimary,
                    accentSecondary: _accentSecondary,
                    accentSoft: _stayProfile?.accentSoft ?? _accentPrimary,
                    isDateDisabled: _isOvernightNightBooked,
                    onIncompleteStartSelected: (dt) {
                      if (mounted) setState(() => _incompleteStayStart = dt);
                    },
                    onRangeChanged: (result) {
                      setState(() {
                        _incompleteStayStart = null;
                        _selectedCalendarDate = result.checkIn;
                        _displayedMonth =
                            DateTime(result.checkIn.year, result.checkIn.month, 1);
                        _nightsCount = result.nights;
                        final newRem = _remainingStayUnits();
                        final effMaxU = (newRem > 0 ? newRem : cfgUnits).clamp(1, 20);
                        if (_stayRoomsCount > effMaxU) {
                          _stayRoomsCount = effMaxU;
                          final cap = maxGuestsPerUnit * _stayRoomsCount;
                          if (_stayAdults + _stayChildren > cap) {
                            _stayChildren = 0;
                            _stayAdults = _stayAdults.clamp(1, cap);
                            _paxCount = _stayAdults;
                          }
                        }
                        final targetString = StayAvailabilityHelper.formatIsoDate(_selectedCalendarDate);
                        _selectedDateIndex = _dates.indexWhere(
                          (d) => d['fullDate']!.substring(0, 10) == targetString,
                        );
                        if (_selectedDateIndex == -1) _selectedDateIndex = 0;
                      });
                      _refreshBookingVoucher();
                    },
                  ),
                  const SizedBox(height: 14),
                  _buildStayGuestsAndRoomsCard(
                    isDark: isDark,
                    maxGuestsPerUnit: maxGuestsPerUnit,
                    maxUnits: maxUnits,
                  ),
                ],
              );
            },
          )
        else
        _buildGlassBox(
          isDark: isDark,
          radius: 22,
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCalendar03,
                      size: 16,
                      color: _accentPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.bkApptDate,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'booking.select_date_sub'.tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.13),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: _accentPrimary.withValues(alpha: 0.45),
                        width: 0.9,
                      ),
                    ),
                    child: Text(
                      "$selDay, $selDate $selMonth",
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? (_isFacilityBooking
                                ? const Color(0xFF34D399)
                                : _accentPrimary)
                            : _accentSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Month Navigation Bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: () {
                      final DateTime prev = DateTime(
                          _displayedMonth.year, _displayedMonth.month - 1, 1);
                      final DateTime minMonth =
                          DateTime(now.year, now.month, 1);
                      if (!prev.isBefore(minMonth)) {
                        setState(() => _displayedMonth = prev);
                      }
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowLeft01,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    "${monthNames[_displayedMonth.month - 1]} ${_displayedMonth.year}",
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      final DateTime next = DateTime(
                          _displayedMonth.year, _displayedMonth.month + 1, 1);
                      final DateTime maxMonth =
                          DateTime(maxDate.year, maxDate.month, 1);
                      if (!next.isAfter(maxMonth)) {
                        setState(() => _displayedMonth = next);
                      }
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.05),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowRight01,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: shortDays
                    .map(
                      (day) => Expanded(
                        child: Center(
                          child: Text(
                            day,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 8),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: daysInMonth + firstWeekday - 1,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 4,
                  childAspectRatio: 1.08,
                ),
                itemBuilder: (context, index) {
                  if (index < firstWeekday - 1) return const SizedBox.shrink();

                  final int day = index - (firstWeekday - 1) + 1;
                  final DateTime thisDate = DateTime(
                      _displayedMonth.year, _displayedMonth.month, day);

                  final DateTime pureThis =
                      DateTime(thisDate.year, thisDate.month, thisDate.day);
                  final DateTime pureNow =
                      DateTime(now.year, now.month, now.day);
                  final DateTime pureSelected = DateTime(
                      _selectedCalendarDate.year,
                      _selectedCalendarDate.month,
                      _selectedCalendarDate.day);

                  final bool isSelected = pureSelected == pureThis;
                  final bool isToday = pureNow == pureThis;
                  final bool isClosedOrHoliday = _isDateClosedOrHoliday(pureThis);
                  final bool isPast = pureThis.isBefore(pureNow) ||
                      pureThis.isAfter(maxDate) ||
                      isClosedOrHoliday;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: isPast
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedCalendarDate = thisDate;
                              final targetString =
                                  StayAvailabilityHelper.formatIsoDate(_selectedCalendarDate);
                              _selectedDateIndex = _dates.indexWhere((d) =>
                                  d['fullDate']!.substring(0, 10) ==
                                  targetString);
                              if (_selectedDateIndex == -1) {
                                _selectedDateIndex = 0;
                              }
                              _rebuildTimesForSelectedDate();
                              _selectedTimeIndex = -1;
                              _selectedTime = '';
                              _clampDurationForDate(_selectedDateIndex);
                            });
                            if (!_isFacilityBooking && !_isOvernightBooking) {
                              _loadPublicBookableStaffForDate(_selectedCalendarDate);
                            }
                          },
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? _accentPrimary
                              : (!isSelected && isToday
                                  ? _accentPrimary.withValues(alpha: 0.12)
                                  : Colors.transparent),
                          shape: BoxShape.circle,
                          border: !isSelected && isToday
                              ? Border.all(
                                  color: _accentPrimary.withValues(alpha: 0.5),
                                  width: 1.2,
                                )
                              : null,
                        ),
                        child: Center(
                          child: Text(
                            day.toString(),
                            style: TextStyle(
                              fontSize: 13.5,
                              decoration: isClosedOrHoliday && !pureThis.isBefore(pureNow)
                                  ? TextDecoration.lineThrough
                                  : null,
                              fontWeight: isSelected || isToday
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : (isPast
                                      ? (isDark ? Colors.white24 : Colors.black26)
                                      : (isToday
                                          ? _accentPrimary
                                          : (isDark
                                              ? Colors.white
                                              : const Color(0xFF0F172A)))),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // 3b. Match Duration Selector (1h / 1.5h / 2h / 3h) for Sports Courts
        if (_isFacilityBooking) ...[
          _buildCourtDurationSelector(isDark),
          const SizedBox(height: 18),
        ],

        // 4. Time Slot Picker or Court × Time Availability Matrix
        if (!_isOvernightBooking)
        _buildGlassBox(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedClock01,
                      size: 16,
                      color: _accentPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.bkAvailTime,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'booking.avail_time_hours_sub'.tr(
                            args: [_openTimeLabel, _closeTimeLabel],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isFacilityBooking && _staffs.length >= 2) ...[
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _showCourtMatrixView = !_showCourtMatrixView);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: _showCourtMatrixView
                              ? _accentPrimary
                              : _accentPrimary.withValues(alpha: isDark ? 0.16 : 0.10),
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(
                            color: _accentPrimary.withValues(alpha: 0.45),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          _showCourtMatrixView
                              ? 'booking.view_slots_grid'.tr()
                              : 'booking.view_court_matrix'.tr(),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: _showCourtMatrixView
                                ? Colors.white
                                : (isDark ? const Color(0xFF34D399) : _accentSecondary),
                          ),
                        ),
                      ),
                    ),
                  ] else if (_isFacilityBooking) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFBBF24).withValues(alpha: isDark ? 0.14 : 0.12),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: const Color(0xFFFBBF24).withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const HugeIcon(icon: HugeIcons.strokeRoundedMoon02,
                            size: 11,
                            color: Color(0xFFFBBF24),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'booking.night_led_hint'.tr(),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              if (!hasAnyValidSlot)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : Colors.black.withValues(alpha: 0.03),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedClock01,
                        size: 18,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'booking.no_slots_today'.tr(),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (_isFacilityBooking && _showCourtMatrixView && _staffs.length >= 2)
                _buildCourtAvailabilityMatrix(isDark)
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    const double spacing = 8;
                    final int cols = constraints.maxWidth > 520 ? 5 : 4;
                    final double itemWidth =
                        (constraints.maxWidth - (spacing * (cols - 1))) / cols;
                    final validIndices = <int>[];
                    for (int i = 0; i < _times.length; i++) {
                      if (_isTimeValid(_times[i], _selectedDateIndex) ||
                          _isSlotIncludedInSelectedRange(i)) {
                        validIndices.add(i);
                      }
                    }
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: validIndices.map((i) {
                        final bool isValid = _isTimeValid(_times[i], _selectedDateIndex);
                        final bool isSelected = i == _selectedTimeIndex;
                        final bool isInRange = _isSlotIncludedInSelectedRange(i);
                        return SizedBox(
                          width: itemWidth,
                          child: _buildModernTimeChip(
                            _times[i],
                            isSelected: isSelected,
                            isInRange: isInRange,
                            isValid: isValid,
                            isDark: isDark,
                            index: i,
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
            ],
          ),
        ),

        // 4b. Time-First Available Court Selector (for QR / Discover / general Book entry)
        if (_isTimeFirstFacilityMode && !_showCourtMatrixView) ...[
          const SizedBox(height: 18),
          _buildTimeFirstCourtSelector(isDark),
        ],

        // 5. Pax / Pets section for Dining & Facility (Overnight uses dedicated Guests & Rooms card)
        if (_bookingType == BookingType.dining ||
            _bookingType == BookingType.facility) ...[
          const SizedBox(height: 18),
          _buildGlassBox(
            isDark: isDark,
            radius: 20,
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: HugeIcon(
                        icon: _bookingType == BookingType.petHotel
                            ? HugeIcons.strokeRoundedHome01
                            : HugeIcons.strokeRoundedUserGroup,
                        size: 16,
                        color: _accentPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _bookingType == BookingType.petHotel
                                ? 'booking.guests_pet_hotel'.tr()
                                : (_bookingType == BookingType.hospitality
                                    ? 'booking.guests_hospitality'.tr()
                                    : (_bookingType == BookingType.dining
                                        ? 'booking.guests_dining'.tr()
                                        : 'booking.guests_facility'.tr())),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _bookingType == BookingType.petHotel
                                ? 'booking.guests_pet_sub'.tr()
                                : (_isFutsalBooking
                                    ? 'booking.guests_futsal_sub'.tr()
                                    : 'booking.guests_sub'.tr()),
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      children: [
                        HoldRepeatButton(
                          enabled: _paxCount > 1,
                          onStep: () {
                            if (_paxCount > 1) setState(() => _paxCount--);
                          },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white10
                                  : Colors.black.withValues(alpha: 0.06),
                              shape: BoxShape.circle,
                            ),
                            child: HugeIcon(icon: HugeIcons.strokeRoundedRemove01,
                              size: 16,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            _bookingType == BookingType.petHotel
                                ? 'booking.pets_unit'.tr(args: ['$_paxCount'])
                                : (_isFacilityBooking
                                    ? 'booking.players_unit'.tr(args: ['$_paxCount'])
                                    : '$_paxCount Pax'),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        HoldRepeatButton(
                          enabled: _paxCount <
                              (_isOvernightBooking && _selectedRoomMap != null
                                  ? (int.tryParse(_selectedRoomMap!['max_guests'] ?? '') ?? 30)
                                      .clamp(1, 30)
                                  : 30),
                          onStep: () {
                            final maxCap = _isOvernightBooking && _selectedRoomMap != null
                                ? (int.tryParse(_selectedRoomMap!['max_guests'] ?? '') ?? 30)
                                    .clamp(1, 30)
                                : 30;
                            if (_paxCount < maxCap) setState(() => _paxCount++);
                          },
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: _accentPrimary,
                              shape: BoxShape.circle,
                            ),
                            child: const HugeIcon(icon: HugeIcons.strokeRoundedAdd01,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCourtDurationSelector(bool isDark) {
    final String rangeText = _selectedTimeRangeLabel;
    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: HugeIcon(
                  icon: _providerSummaryIcon,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'booking.court_duration_title'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'booking.court_duration_sub'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              if (rangeText.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.13),
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(
                      color: _accentPrimary.withValues(alpha: 0.45),
                      width: 0.9,
                    ),
                  ),
                  child: Text(
                    rangeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: isDark ? const Color(0xFF34D399) : _accentSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: _courtDurationOptionsMins.asMap().entries.map((entry) {
              final int idx = entry.key;
              final int mins = entry.value;
              final bool active = _facilityDurationMins == mins;
              final bool canFitAnySlot = _times.any(
                (t) => _canFitDurationFrom(t, _selectedDateIndex, durationMins: mins),
              );
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: idx < _courtDurationOptionsMins.length - 1 ? 7 : 0,
                  ),
                  child: GestureDetector(
                    onTap: !canFitAnySlot
                        ? null
                        : () {
                            if (_facilityDurationMins == mins) return;
                            HapticFeedback.selectionClick();
                            bool clearedLateSlot = false;
                            setState(() {
                              _facilityDurationMins = mins;
                              _facilityDurationHours = (mins / 60).ceil();
                              if (_selectedTimeIndex >= 0 &&
                                  _selectedTimeIndex < _times.length &&
                                  !_isTimeValid(_times[_selectedTimeIndex], _selectedDateIndex)) {
                                _selectedTimeIndex = -1;
                                _selectedTime = '';
                                clearedLateSlot = true;
                              } else {
                                _ensureAvailableCourtForSelectedTime();
                              }
                            });
                            if (clearedLateSlot && mounted) {
                              showGlassToast(
                                context,
                                'booking.duration_exceeds_closing'.tr(args: [_closeTimeLabel]),
                                isError: true,
                              );
                            }
                          },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: active && canFitAnySlot
                            ? LinearGradient(
                                colors: [_accentPrimary, _accentSecondary],
                              )
                            : null,
                        color: active && canFitAnySlot
                            ? null
                            : (!canFitAnySlot
                                ? (isDark
                                    ? Colors.white.withValues(alpha: 0.025)
                                    : Colors.black.withValues(alpha: 0.025))
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.06)
                                    : Colors.black.withValues(alpha: 0.04))),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active && canFitAnySlot
                              ? _accentPrimary
                              : (!canFitAnySlot
                                  ? (isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : Colors.black.withValues(alpha: 0.04))
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.black.withValues(alpha: 0.08))),
                        ),
                        boxShadow: active && canFitAnySlot
                            ? [
                                BoxShadow(
                                  color: _accentSecondary.withValues(alpha: 0.32),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ]
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          _formatDurationLabel(mins),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: active && canFitAnySlot ? FontWeight.w800 : FontWeight.w600,
                            decoration: !canFitAnySlot ? TextDecoration.lineThrough : null,
                            color: active && canFitAnySlot
                                ? Colors.white
                                : (!canFitAnySlot
                                    ? (isDark ? Colors.white24 : Colors.black26)
                                    : (isDark ? Colors.white70 : const Color(0xFF334155))),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  /// Time-First Available Court Selector (shown below Available Time when entered
  /// from QR Banner / Discover / general "Book" button without a pre-selected court).
  Widget _buildTimeFirstCourtSelector(bool isDark) {
    final bool hasTime = _selectedTimeIndex >= 0 && _selectedTimeIndex < _times.length;
    final String? chosenSlot = hasTime ? _times[_selectedTimeIndex] : null;
    final String rangeText = _selectedTimeRangeLabel;
    final int freeCount = chosenSlot != null
        ? _availableCourtCountForSlot(chosenSlot, _selectedDateIndex)
        : _staffs.length;

    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: HugeIcon(
                  icon: _providerSummaryIcon,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'booking.time_first_court_title'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      hasTime && rangeText.isNotEmpty
                          ? 'booking.time_first_court_sub_for_window'.tr(args: [rangeText])
                          : 'booking.time_first_court_sub_pick_time'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              if (_staffs.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: (freeCount > 0 ? _accentPrimary : const Color(0xFFEF4444))
                        .withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(
                      color: (freeCount > 0 ? _accentPrimary : const Color(0xFFEF4444))
                          .withValues(alpha: 0.4),
                      width: 0.9,
                    ),
                  ),
                  child: Text(
                    'booking.courts_free_badge'.tr(args: ['$freeCount']),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: freeCount > 0
                          ? (isDark ? const Color(0xFF34D399) : _accentSecondary)
                          : const Color(0xFFF87171),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (_staffs.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : Colors.black.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  HugeIcon(
                    icon: _providerSummaryIcon,
                    size: 18,
                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'booking.courts_not_configured_desc'.tr(),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark ? Colors.white60 : const Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              children: List.generate(_staffs.length, (cIdx) {
                final court = _staffs[cIdx];
                final bool isAvailable = chosenSlot == null
                    ? true
                    : _canFitDurationFrom(chosenSlot, _selectedDateIndex, courtIndex: cIdx);
                final bool isSelected = _frontCardIndex == cIdx && isAvailable;
                final double totalRm = _calculateCourtTotalForIndex(cIdx);
                final double hourlyRm = double.tryParse(court['hourly_rate'] ?? '') ?? 0.0;
                final String priceLabel = hasTime && totalRm > 0
                    ? 'RM${_fmtMoney(totalRm)}'
                    : (hourlyRm > 0 ? 'RM${_fmtMoney(hourlyRm)}/hr' : '');

                return Padding(
                  padding: EdgeInsets.only(bottom: cIdx < _staffs.length - 1 ? 8 : 0),
                  child: GestureDetector(
                    onTap: !isAvailable
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _frontCardIndex = cIdx;
                              final mp = int.tryParse(court['max_players'] ?? '');
                              if (mp != null && mp > 0) {
                                _paxCount = mp.clamp(1, 30);
                              }
                            });
                          },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12)
                            : (!isAvailable
                                ? (isDark
                                    ? Colors.white.withValues(alpha: 0.025)
                                    : Colors.black.withValues(alpha: 0.025))
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : Colors.black.withValues(alpha: 0.03))),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? _accentPrimary
                              : (!isAvailable
                                  ? (isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : Colors.black.withValues(alpha: 0.04))
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.1)
                                      : Colors.black.withValues(alpha: 0.07))),
                          width: isSelected ? 1.4 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? _accentPrimary
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.07)
                                      : Colors.black.withValues(alpha: 0.05)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Center(
                              child: HugeIcon(
                                icon: _providerSummaryIcon,
                                size: 16,
                                color: isSelected
                                    ? Colors.white
                                    : (!isAvailable
                                        ? (isDark ? Colors.white24 : Colors.black26)
                                        : _accentPrimary),
                              ),
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  court['name'] ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: !isAvailable
                                        ? (isDark ? Colors.white30 : Colors.black38)
                                        : (isDark ? Colors.white : const Color(0xFF0F172A)),
                                  ),
                                ),
                                if ((court['specialty'] ?? '').isNotEmpty) ...[
                                  const SizedBox(height: 1),
                                  Text(
                                    court['specialty']!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: !isAvailable
                                          ? (isDark ? Colors.white24 : Colors.black26)
                                          : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (priceLabel.isNotEmpty)
                                Text(
                                  priceLabel,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                    color: !isAvailable
                                        ? (isDark ? Colors.white24 : Colors.black26)
                                        : (isSelected
                                            ? (isDark ? const Color(0xFF34D399) : _accentSecondary)
                                            : (isDark ? Colors.white : const Color(0xFF0F172A))),
                                  ),
                                ),
                              const SizedBox(height: 2),
                              Text(
                                isAvailable
                                    ? 'booking.court_status_available'.tr()
                                    : 'booking.court_status_booked'.tr(),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: isAvailable
                                      ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
                                      : const Color(0xFFF87171),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 8),
                          HugeIcon(
                            icon: isSelected
                                ? HugeIcons.strokeRoundedCheckmarkCircle02
                                : (isAvailable
                                    ? HugeIcons.strokeRoundedCircle
                                    : HugeIcons.strokeRoundedUnavailable),
                            size: 18,
                            color: isSelected
                                ? _accentPrimary
                                : (!isAvailable
                                    ? (isDark ? Colors.white24 : Colors.black26)
                                    : (isDark ? Colors.white30 : Colors.black26)),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildModernTimeChip(
    String time, {
    required bool isSelected,
    bool isInRange = false,
    required bool isValid,
    required bool isDark,
    required int index,
  }) {
    final bool showNightLed = _isFacilityBooking && _isNightSlot(time);

    if (!isValid && !isInRange) {
      return Container(
        height: 42,
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.025)
              : Colors.black.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.black.withValues(alpha: 0.04),
          ),
        ),
        child: Center(
          child: Text(
            time,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              decoration: TextDecoration.lineThrough,
              color: isDark ? Colors.white24 : Colors.black26,
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: isValid
          ? () {
              HapticFeedback.selectionClick();
              setState(() {
                _selectedTimeIndex = index;
                _selectedTime = time;
                _shopName = _resolvedShopName;
                _ensureAvailableCourtForSelectedTime();
              });
              _saveDraftToPreventLoss(_shopName, _selectedTime);
            }
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 42,
        decoration: BoxDecoration(
          gradient: isSelected
              ? LinearGradient(
                  colors: [_accentPrimary, _accentSecondary],
                )
              : null,
          color: isSelected
              ? null
              : (isInRange
                  ? _accentPrimary.withValues(alpha: isDark ? 0.22 : 0.16)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.white.withValues(alpha: 0.72))),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? _accentPrimary
                : (isInRange
                    ? _accentPrimary.withValues(alpha: 0.7)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.white.withValues(alpha: 0.9))),
            width: isSelected || isInRange ? 1.2 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: _accentSecondary.withValues(alpha: 0.38),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                time,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected || isInRange ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected
                      ? Colors.white
                      : (isInRange
                          ? (isDark ? const Color(0xFF6EE7B7) : _accentSecondary)
                          : (isDark ? Colors.white : const Color(0xFF0F172A))),
                ),
              ),
              if (showNightLed) ...[
                const SizedBox(width: 2),
                HugeIcon(icon: HugeIcons.strokeRoundedMoon02,
                  size: 10,
                  color: isSelected
                      ? const Color(0xFFFDE68A)
                      : const Color(0xFFFBBF24),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepTwoServicesAndAddons(bool isDark) {
    final bool isStayAddonsMode = _isOvernightBooking && _hasDbRoomPricing;
    final List<Map<String, dynamic>> courtEquip = _activeCourtEquipmentList;
    return Column(
      key: const ValueKey(1),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isFacilityBooking && courtEquip.isNotEmpty) ...[
          _buildEquipmentRentalCard(isDark, courtEquip),
          const SizedBox(height: 16),
        ],
        if (_servicesList.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  isStayAddonsMode ? _addonsTitle : _mainServiceTitle,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
              if (!_isOvernightBooking && !_isFacilityBooking && _selectedServices.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    'booking.basket_summary_pill'.tr(args: [
                      '${_selectedServices.length}',
                      '${_totalTime}m',
                    ]),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _accentPrimary,
                    ),
                  ),
                ),
            ],
          ),
          if (isStayAddonsMode) ...[
            const SizedBox(height: 3),
            Text(
              'booking.stay_optional_addons_hint'.tr(),
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
              ),
            ),
          ] else if (!_isFacilityBooking) ...[
            const SizedBox(height: 3),
            Text(
              'booking.multi_service_hint'.tr(),
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
              ),
            ),
          ],
          const SizedBox(height: 10),
          ...List.generate(
            _servicesList.length,
            (index) => _buildSelectionTile(
              _servicesList[index],
              index,
              isDark,
              _selectedServices,
              !_isOvernightBooking,
            ),
          ),
        ] else if (_addonsList.isEmpty && _isOvernightBooking) ...[
          _buildGlassBox(
            isDark: isDark,
            radius: 18,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                    size: 18,
                    color: _accentPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'booking.stay_ready_addons_title'.tr(),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'booking.stay_ready_addons_desc'.tr(),
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: isDark ? Colors.white54 : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_addonsList.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            _addonsTitle,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          ...List.generate(
            _addonsList.length,
            (index) => _buildSelectionTile(
              _addonsList[index],
              index,
              isDark,
              _selectedAddons,
              true,
            ),
          ),
        ],
        if (_servicesList.isNotEmpty || _addonsList.isNotEmpty || courtEquip.isNotEmpty)
          const SizedBox(height: 18),

        // ─── Niche-Specific Intake Forms ────────────────────────────────
        if (_bookingType == BookingType.automotive) ...[
          _buildAutomotiveIntakeCard(isDark),
          const SizedBox(height: 16),
        ],
        if (_isMuslimahSalon) ...[
          _buildMuslimahSalonIntakeCard(isDark),
          const SizedBox(height: 16),
        ],
        if (_isSpaOrMassage) ...[
          _buildSpaIntakeCard(isDark),
          const SizedBox(height: 16),
        ],
        if (_bookingType == BookingType.petHotel ||
            _bookingType == BookingType.petService) ...[
          PetStayIntakeForm(
            pets: _petProfiles,
            maxPets: _bookingType == BookingType.petHotel
                ? ((int.tryParse(_selectedRoomMap?['max_guests'] ?? '4') ?? 4) *
                        _stayRoomsCount)
                    .clamp(1, 20)
                : 6,
            emergencyPhoneCtrl: _petEmergencyPhoneCtrl,
            preferredVetCtrl: _petPreferredVetCtrl,
            policyAgreed: _petPolicyAgreed,
            onPolicyAgreedChanged: (val) => setState(() => _petPolicyAgreed = val),
            onChanged: () {
              if (mounted) {
                setState(() {
                  if (_petProfiles.isNotEmpty) {
                    _paxCount = _petProfiles.length;
                  }
                });
              }
            },
            petPolicies: _petPoliciesRaw,
            roomAcceptedSpecies: _resolvedPetAcceptedSpecies,
            accentColor: _accentPrimary,
            isDark: isDark,
          ),
          const SizedBox(height: 16),
        ] else ...[
          Text(
            "booking.requirements_safety".tr(),
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          _buildGlassBox(
            isDark: isDark,
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _healthToggleTitle,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _healthToggleSubtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color:
                              isDark ? Colors.white54 : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                NgamSwitch(
                  value: _hasAllergies,
                  activeColor: _accentPrimary,
                  onChanged: (val) => setState(() => _hasAllergies = val),
                ),
              ],
            ),
          ),
        ],
        if (_hasConfiguredHumanHouseRules) ...[
          const SizedBox(height: 14),
          _buildHumanHouseRulesCard(isDark),
        ],
        if (_isOvernightBooking) ...[
          const SizedBox(height: 14),
          _buildStaySpecialRequestsCard(
            isDark: isDark,
            showArrivalTime: false,
            showRequests: true,
          ),
        ],
      ],
    );
  }

  Widget _buildHumanHouseRulesCard(bool isDark) {
    final p = _stayPoliciesRaw ?? const <String, dynamic>{};
    final quiet = (p['quiet_hours'] ?? '').toString().trim();
    final customRules = (p['house_rules'] ?? '').toString().trim();
    final noSmoking = p['no_smoking'] == true;
    final noParties = p['no_parties'] == true;
    final petsAllowed = p['pets_allowed_human_stay'] == true;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return _buildGlassBox(
      isDark: isDark,
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedShield01,
                size: 16,
                color: _accentPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                'stay_booking_extra.house_rules_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              if (quiet.isNotEmpty)
                _houseRuleChip(
                  'stay_booking_extra.house_rules_quiet_hours'.tr(args: [quiet]),
                  isDark,
                ),
              if (noSmoking)
                _houseRuleChip(
                  'stay_booking_extra.house_rules_no_smoking'.tr(),
                  isDark,
                ),
              if (noParties)
                _houseRuleChip(
                  'stay_booking_extra.house_rules_no_parties'.tr(),
                  isDark,
                ),
              _houseRuleChip(
                petsAllowed
                    ? 'stay_booking_extra.house_rules_pets_allowed'.tr()
                    : 'stay_booking_extra.house_rules_no_pets'.tr(),
                isDark,
              ),
            ],
          ),
          if (customRules.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              customRules,
              style: TextStyle(color: textSecondary, fontSize: 12, height: 1.4),
            ),
          ],
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () =>
                setState(() => _stayHouseRulesAgreed = !_stayHouseRulesAgreed),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: _stayHouseRulesAgreed
                    ? _accentPrimary.withValues(alpha: isDark ? 0.16 : 0.10)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : Colors.black.withValues(alpha: 0.03)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _stayHouseRulesAgreed
                      ? _accentPrimary.withValues(alpha: 0.55)
                      : (isDark ? Colors.white12 : Colors.black12),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HugeIcon(
                    icon: _stayHouseRulesAgreed
                        ? HugeIcons.strokeRoundedCheckmarkCircle02
                        : HugeIcons.strokeRoundedCircle,
                    color: _stayHouseRulesAgreed ? _accentPrimary : textSecondary,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'stay_booking_extra.house_rules_agree_checkbox'.tr(),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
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

  Widget _houseRuleChip(String label, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: _accentPrimary.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: _accentPrimary.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: isDark ? Colors.white.withValues(alpha: 0.9) : _accentPrimary,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildStepThreeCheckout(bool isDark, Map<String, String> staff) {
    final r = _selectedRoomMap;
    final double wkday = double.tryParse(r?['night_rate'] ?? '') ?? 0.0;
    final double wkend = double.tryParse(r?['weekend_rate'] ?? '') ?? 0.0;
    return Column(
      key: const ValueKey(2),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isFacilityBooking && _hasDbCourtPricing) ...[
          _buildCourtPriceBreakdownCard(isDark),
          const SizedBox(height: 12),
        ],
        if (_isOvernightBooking) ...[
          if (wkday > 0) ...[
            _buildStayPriceBreakdownCard(
              isDark: isDark,
              weekdayRate: wkday,
              weekendRate: wkend,
            ),
            const SizedBox(height: 12),
          ],
          _buildStaySpecialRequestsCard(
            isDark: isDark,
            showArrivalTime: true,
            showRequests: false,
          ),
          const SizedBox(height: 16),
        ],
        Text(
          "booking.summary".tr(),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 10),

        _buildGlassBox(
          isDark: isDark,
          radius: 22,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isFacilityBooking && _hasDbCourtPricing)
                _buildReceiptRow(
                  '${staff["name"]!} • ${_formatDurationLabel(_facilityDurationMins)}',
                  'RM${_fmtMoney(_calculateSelectedCourtTotal())}',
                  isDark,
                ),
              if (_isFacilityBooking && _selectedEquipmentQuantities.isNotEmpty)
                ..._selectedEquipmentLines().map(
                  (eq) => _buildReceiptRow(
                    '${eq['name']} ×${eq['qty']}',
                    'RM${_fmtMoney((eq['subtotal'] as num).toDouble())}',
                    isDark,
                  ),
                ),
              if (_isOvernightBooking && _hasDbRoomPricing)
                _buildReceiptRow(
                  '${staff["name"]!} • ${'booking.room_stay_line'.tr(args: ['$_nightsCount'])}',
                  'RM${_fmtMoney(_calculateSelectedRoomTotal())}',
                  isDark,
                ),
              ..._selectedServices.where((i) => i >= 0 && i < _servicesList.length).map((i) {
                final int mult = _serviceMultiplier(i);
                final double unitPrice = _effectiveServiceUnitPrice(i);
                final String? variant = _selectedServiceVariants[i];
                final Set<String> mods = _selectedServiceModifiers[i] ?? const <String>{};
                final parts = <String>[
                  _servicesList[i]["name"]!,
                  if (variant != null && variant.isNotEmpty) '($variant)',
                  if (mods.isNotEmpty) '+ ${mods.join(', ')}',
                  if (mult > 1) '(x$mult)',
                ];
                final String title = parts.join(' ');
                final String priceStr = 'RM${_fmtMoney(unitPrice * mult)}';
                return _buildReceiptRow(title, priceStr, isDark);
              }),
              ..._selectedAddons.map(
                (i) => _buildReceiptRow(
                  _addonsList[i]["name"]!,
                  _addonsList[i]["price"]!.replaceAll('+', ''),
                  isDark,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Divider(
                  height: 1,
                  color: isDark
                      ? Colors.white12
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              _buildSummaryRow(
                "booking.location_label".tr(),
                _resolvedShopName,
                HugeIcons.strokeRoundedStore01,
                isDark,
              ),
              const SizedBox(height: 10),
              _buildSummaryRow(
                _providerSummaryLabel,
                staff["name"]!,
                _providerSummaryIcon,
                isDark,
              ),
              const SizedBox(height: 10),
              if (_isOvernightBooking) ...[
                _buildSummaryRow(
                  _bookingType == BookingType.petHotel
                      ? 'stay_booking_extra.dropoff_label'.tr()
                      : 'booking.stay_checkin_label'.tr(),
                  '${_fmtDayShortDate(_selectedCalendarDate)} • $_stayCheckInTime',
                  HugeIcons.strokeRoundedCalendar03,
                  isDark,
                ),
                const SizedBox(height: 10),
                _buildSummaryRow(
                  _bookingType == BookingType.petHotel
                      ? 'stay_booking_extra.pickup_label'.tr()
                      : 'booking.stay_checkout_label'.tr(),
                  '${_fmtDayShortDate(_checkOutDate)} • $_stayCheckOutTime',
                  HugeIcons.strokeRoundedCalendar03,
                  isDark,
                ),
                const SizedBox(height: 10),
                _buildSummaryRow(
                  _bookingType == BookingType.petHotel
                      ? 'stay_booking_extra.cabins_label'.tr()
                      : 'stay_booking_extra.rooms_label'.tr(),
                  _bookingType == BookingType.petHotel
                      ? 'stay_booking_extra.cabins_count_badge'.tr(args: ['$_stayRoomsCount'])
                      : 'stay_booking_extra.rooms_count_badge'.tr(args: ['$_stayRoomsCount']),
                  HugeIcons.strokeRoundedBedDouble,
                  isDark,
                ),
                const SizedBox(height: 10),
                _buildSummaryRow(
                  _bookingType == BookingType.petHotel
                      ? 'booking.stay_pets_summary_label'.tr()
                      : 'booking.stay_guests_summary_label'.tr(),
                  _bookingType == BookingType.hospitality && _stayChildren > 0
                      ? 'stay_booking_extra.adults_children_summary'
                          .tr(args: ['$_stayAdults', '$_stayChildren'])
                      : (_stayProfile?.capacityUnitKey ?? 'customer.stay_guests_badge')
                          .tr(args: ['$_paxCount']),
                  HugeIcons.strokeRoundedUserGroup,
                  isDark,
                ),
                if (_resolvedStaySecurityDeposit > 0) ...[
                  const SizedBox(height: 10),
                  _buildSummaryRow(
                    'stay_booking_extra.security_deposit_checkout'.tr(),
                    'RM${_fmtMoney(_resolvedStaySecurityDeposit)} • ${'stay_booking_extra.security_deposit_pay_property'.tr()}',
                    HugeIcons.strokeRoundedShield01,
                    isDark,
                  ),
                ],
                if (_bookingType == BookingType.petHotel && _petProfiles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  PetProfileSummaryCard(
                    pets: _petProfiles,
                    emergencyPhone: _petEmergencyPhoneCtrl.text.trim(),
                    preferredVet: _petPreferredVetCtrl.text.trim(),
                    isDark: isDark,
                  ),
                ],
              ] else ...[
                _buildSummaryRow(
                  "booking.date_label".tr(),
                  "${_dates[_selectedDateIndex]['day']}, ${_dates[_selectedDateIndex]['date']} ${_dates[_selectedDateIndex]['month']}",
                  HugeIcons.strokeRoundedCalendar03,
                  isDark,
                ),
                const SizedBox(height: 10),
                _buildSummaryRow(
                  _isFacilityBooking
                      ? "booking.match_window_label".tr()
                      : "booking.time_label".tr(),
                  _selectedTimeRangeLabel,
                  HugeIcons.strokeRoundedClock01,
                  isDark,
                ),
                if (_bookingType == BookingType.petService && _petProfiles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  PetProfileSummaryCard(
                    pets: _petProfiles,
                    emergencyPhone: _petEmergencyPhoneCtrl.text.trim(),
                    preferredVet: _petPreferredVetCtrl.text.trim(),
                    isDark: isDark,
                  ),
                ],
              ],
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Divider(
                  height: 1,
                  color: isDark
                      ? Colors.white12
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _isFacilityBooking
                        ? "booking.court_duration_title".tr()
                        : (_isOvernightBooking
                            ? "booking.nights_title".tr()
                            : "booking.estimated_duration".tr()),
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _isFacilityBooking
                          ? _formatDurationLabel(_facilityDurationMins)
                          : (_isOvernightBooking
                              ? 'booking.nights_unit'.tr(args: ['$_nightsCount'])
                              : "~$_totalTime mins"),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: _accentPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // ─── Unified Customer Info & Notes Card ─────────────────────────
        _buildGlassBox(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedUser,
                      size: 16,
                      color: _accentPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "booking.customer_info_notes".tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          "booking.customer_info_sub".tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _buildPremiumInput(
                isDark: isDark,
                label: "booking.customer_name_label".tr(),
                hint: "booking.customer_name_hint".tr(),
                icon: HugeIcons.strokeRoundedUser,
                controller: _customerNameCtrl,
                keyboardType: TextInputType.name,
                errorText: _customerNameError,
                onChanged: (_) {
                  if (_customerNameError != null) {
                    setState(() => _customerNameError = null);
                  }
                },
              ),
              const SizedBox(height: 12),
              _buildPremiumInput(
                isDark: isDark,
                label: "booking.phone_label".tr(),
                hint: "booking.phone_hint".tr(),
                icon: HugeIcons.strokeRoundedCall02,
                controller: _customerPhoneCtrl,
                keyboardType: TextInputType.phone,
                errorText: _customerPhoneError,
                onChanged: (_) {
                  if (_customerPhoneError != null) {
                    setState(() => _customerPhoneError = null);
                  }
                },
              ),
              if (_bookingType == BookingType.hospitality) ...[
                const SizedBox(height: 12),
                _buildPremiumInput(
                  isDark: isDark,
                  label: 'stay_booking_extra.vehicle_plate_label'.tr(),
                  hint: 'stay_booking_extra.vehicle_plate_hint'.tr(),
                  icon: HugeIcons.strokeRoundedCar01,
                  controller: _stayVehiclePlateCtrl,
                  keyboardType: TextInputType.text,
                ),
              ],
              if (_bookingType == BookingType.automotive ||
                  _bookingType == BookingType.service) ...[
                const SizedBox(height: 12),
                _buildPremiumInput(
                  isDark: isDark,
                  label: _bookingType == BookingType.automotive
                      ? "booking.vehicle_label".tr()
                      : "booking.address_label".tr(),
                  hint: _bookingType == BookingType.automotive
                      ? "booking.vehicle_hint".tr()
                      : "booking.address_hint".tr(),
                  icon: _bookingType == BookingType.automotive
                      ? HugeIcons.strokeRoundedCar01
                      : HugeIcons.strokeRoundedLocation01,
                  controller: _industryDetailCtrl,
                  keyboardType: TextInputType.text,
                ),
              ],
              const SizedBox(height: 12),
              _buildPremiumInput(
                isDark: isDark,
                label: "booking.notes_label".tr(),
                hint: _notesHintText,
                icon: HugeIcons.strokeRoundedNote01,
                controller: _bookingNotesCtrl,
                keyboardType: TextInputType.text,
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),
        _buildBookingVoucherSection(isDark),
        const SizedBox(height: 12),
        NgamCoinsCheckoutCard(
          isDark: isDark,
          orderSubtotal: _subtotal,
          payableAfterVoucher: (_subtotal - _voucherDiscount).clamp(0.0, 999999.0),
          enabled: _useNgamCoins,
          onChanged: (val) => setState(() => _useNgamCoins = val),
        ),
        const SizedBox(height: 16),

        // ─── Deposit vs Full Payment Plan Selector (when service has deposit_amount) ──
        if (_canPayDepositOnline) ...[
          _buildPaymentPlanCard(isDark),
          const SizedBox(height: 16),
        ],

        // ─── Unified Payment Method Card ────────────────────────────────
        _buildGlassBox(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCreditCard,
                      size: 16,
                      color: _accentPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "booking.payment_method".tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          "booking.payment_method_sub".tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? Colors.white54 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...List.generate(_paymentMethods.length, (i) {
                final double payNow = _payableNowAmount;
                if (payNow < 10.0 &&
                    _selectedPaymentIndex < _paymentMethods.length &&
                    (_paymentMethods[_selectedPaymentIndex]["type"] == "fpx" ||
                        _paymentMethods[_selectedPaymentIndex]["type"] == "card")) {
                  _selectedPaymentIndex = 0;
                }
                final String pType = (_paymentMethods[i]["type"] ?? '').toString();
                final bool isFpx = pType == "fpx" || pType == "card";
                final bool isFpxDisabled = isFpx && payNow < 10.0;
                final bool isCashDisabled = pType == "cash" && _payDepositOnly && _canPayDepositOnline;
                final bool isDisabled = isFpxDisabled || isCashDisabled;
                final bool isSel = _selectedPaymentIndex == i && !isDisabled;

                final String methodName = (_paymentMethods[i]["nameKey"] as String).tr();
                final String? badgeKey = _paymentMethods[i]["badgeKey"] as String?;
                final String? badge = isFpxDisabled
                    ? 'booking.fpx_min_spend_badge'.tr()
                    : (badgeKey != null ? badgeKey.tr() : null);
                final Color badgeColor = isFpxDisabled
                    ? Colors.amber.shade700
                    : const Color(0xFF10B981);
                final String subtitle = isFpxDisabled
                    ? 'booking.fpx_min_spend_subtitle'.tr()
                    : (_paymentMethods[i]["subtitleKey"] as String).tr();

                return AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: isDisabled ? 0.45 : 1.0,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: i < _paymentMethods.length - 1 ? 8 : 0),
                    child: GestureDetector(
                      onTap: () {
                        if (isFpxDisabled) {
                          HapticFeedback.heavyImpact();
                          showGlassToast(
                            context,
                            'booking.fpx_min_spend_error'.tr(),
                            isError: true,
                          );
                          return;
                        }
                        if (isCashDisabled) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _payDepositOnly = false;
                            _selectedPaymentIndex = i;
                          });
                          return;
                        }
                        HapticFeedback.selectionClick();
                        setState(() => _selectedPaymentIndex = i);
                      },
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: isSel
                              ? _accentPrimary.withValues(alpha: isDark ? 0.14 : 0.10)
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : Colors.black.withValues(alpha: 0.025)),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSel
                                ? _accentPrimary.withValues(alpha: 0.85)
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.06)),
                            width: isSel ? 1.3 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: isSel
                                    ? _accentPrimary.withValues(alpha: 0.18)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : Colors.black.withValues(alpha: 0.04)),
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Center(
                                child: HugeIcon(
                                  icon: _paymentMethods[i]["icon"],
                                  color: isDisabled
                                      ? Colors.grey
                                      : (isSel
                                          ? _accentPrimary
                                          : (isDark
                                              ? Colors.white70
                                              : const Color(0xFF475569))),
                                  size: 19,
                                ),
                              ),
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
                                          methodName,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: isSel ? FontWeight.w800 : FontWeight.w700,
                                            color: isDisabled
                                                ? (isDark ? Colors.white38 : Colors.black38)
                                                : (isDark ? Colors.white : const Color(0xFF0F172A)),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (badge != null) ...[
                                        const SizedBox(width: 7),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(100),
                                            border: Border.all(
                                              color: badgeColor.withValues(alpha: 0.35),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Text(
                                            badge,
                                            style: TextStyle(
                                              color: isDark && !isFpxDisabled
                                                  ? const Color(0xFF34D399)
                                                  : badgeColor,
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2.5),
                                    Text(
                                      subtitle,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        height: 1.3,
                                        color: isDark
                                            ? Colors.white54
                                            : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            HugeIcon(
                              icon: isSel
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedCircle,
                              color: isDisabled
                                  ? Colors.transparent
                                  : (isSel
                                      ? _accentPrimary
                                      : (isDark ? Colors.white30 : Colors.black26)),
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // ─── Cancellation & Reschedule Policy Notice ────────────────────
        _buildGlassBox(
          isDark: isDark,
          radius: 16,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedShield01,
                size: 16,
                color: _accentPrimary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'booking.cancellation_policy_notice'
                      .tr(args: ['$_cancellationCutoffHours']),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: isDark ? Colors.white60 : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        _buildGlassBox(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              if (_voucherDiscount > 0 || (_coinsToUse > 0 && _coinDiscountAmount > 0)) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "booking.service_subtotal".tr(),
                      style: TextStyle(
                        fontSize: 13.5,
                        color:
                            isDark ? Colors.white60 : const Color(0xFF64748B),
                      ),
                    ),
                    Text(
                      "RM${_fmtMoney(_subtotal)}",
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color:
                            isDark ? Colors.white70 : const Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
                if (_voucherDiscount > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedTicket01,
                            color: Color(0xFF10B981),
                            size: 14,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            "${'booking.voucher_discount_label'.tr()} ${_selectedVoucher != null ? '(${_selectedVoucher!['code']})' : ''}",
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        "-RM${_fmtMoney(_voucherDiscount)}",
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_coinsToUse > 0 && _coinDiscountAmount > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedCoins01,
                            color: Color(0xFFF59E0B),
                            size: 14,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'coins.checkout_summary_label'.tr(args: ['$_coinsToUse']),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFF59E0B),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        "-RM${_fmtMoney(_coinDiscountAmount)}",
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFF59E0B),
                        ),
                      ),
                    ],
                  ),
                ],
                Divider(
                  height: 22,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.08),
                ),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    _isDepositModeActive
                        ? "booking.pay_deposit_now_label".tr()
                        : "booking.grand_total".tr(),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                    ),
                  ),
                  Text(
                    "RM${_fmtMoney(_payableNowAmount)}",
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              if (_isDepositModeActive) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "booking.balance_at_shop_label".tr(),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                    Text(
                      "RM${_fmtMoney((_totalPrice - _payableNowAmount).clamp(0.0, 999999.0))}",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBookingVoucherSection(bool isDark) {
    if (_selectedVoucher != null && _voucherDiscount > 0) {
      final code = (_selectedVoucher!['code'] ?? '').toString().toUpperCase();
      return _buildGlassBox(
        isDark: isDark,
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        fillColor:
            const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.08),
        borderColor: const Color(0xFF10B981).withValues(alpha: 0.4),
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
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'booking.voucher_applied_badge'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'booking.voucher_save_text'
                        .tr(args: [_fmtMoney(_voucherDiscount)]),
                    style: TextStyle(
                      color:
                          isDark ? Colors.white70 : const Color(0xFF334155),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF3B82F6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _openBookingVoucherPicker,
              child: Text(
                'common.change'.tr(),
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              onTap: () {
                setState(() {
                  _selectedVoucher = null;
                  _voucherDiscount = 0.0;
                  _userDismissedVoucher = true;
                });
                showGlassToast(context, 'booking.voucher_cancelled'.tr());
              },
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white12
                      : Colors.black.withValues(alpha: 0.06),
                  shape: BoxShape.circle,
                ),
                child: const HugeIcon(
                  icon: HugeIcons.strokeRoundedCancel01,
                  size: 14,
                  color: Colors.grey,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: _openBookingVoucherPicker,
      child: _buildGlassBox(
        isDark: isDark,
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const HugeIcon(
                icon: HugeIcons.strokeRoundedDiscount01,
                color: Color(0xFF3B82F6),
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'booking.voucher_section_title'.tr(),
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    'booking.voucher_section_sub'.tr(),
                    style: TextStyle(
                      color:
                          isDark ? Colors.white60 : const Color(0xFF64748B),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'booking.voucher_choose_btn'.tr(),
                    style: const TextStyle(
                      color: Color(0xFF3B82F6),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowRight01,
                    color: Color(0xFF3B82F6),
                    size: 12,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReceiptRow(String title, String price, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF334155),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            price,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(String label, String val, dynamic icon, bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HugeIcon(
          icon: icon,
          size: 16,
          color: isDark ? Colors.white54 : const Color(0xFF64748B),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            color: isDark ? Colors.white60 : const Color(0xFF64748B),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            val,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessState(bool isDark) {
    final int safeIdx =
        _staffs.isEmpty ? 0 : _frontCardIndex.clamp(0, _staffs.length - 1);
    final String providerName =
        _staffs.isNotEmpty ? (_staffs[safeIdx]["name"] ?? '') : '';

    return Padding(
      key: const ValueKey("success_state"),
      padding: const EdgeInsets.only(top: 28),
      child: _buildGlassBox(
        isDark: isDark,
        radius: 28,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0.75, end: 1.0),
          duration: const Duration(milliseconds: 550),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) {
            return Transform.scale(
              scale: scale,
              child: child,
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 88,
                width: 88,
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF10B981),
                    width: 2.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF10B981).withValues(alpha: 0.35),
                      blurRadius: 20,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                    color: Color(0xFF10B981),
                    size: 44,
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                "booking.submitted_title".tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "booking.submitted_desc".tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
              ),
              if (_generatedBookingId.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _generatedBookingId,
                    style: const TextStyle(
                      color: Color(0xFF3B82F6),
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                child: _AnimatedPressable(
                  onTap: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (context) => BookingTicketScreen(
                          shopId: widget.shopId,
                          shopName: _resolvedShopName,
                          category: _fullServiceSummary,
                          shopImage: widget.shopImage,
                          providerName: providerName,
                          date: _isOvernightBooking
                              ? '${_fmtDayShortDate(_selectedCalendarDate)} → ${_fmtDayShortDate(_checkOutDate)}'
                              : "${_dates[_selectedDateIndex]['day']}, ${_dates[_selectedDateIndex]['date']} ${_dates[_selectedDateIndex]['month']}",
                          time: _selectedTimeRangeLabel.isNotEmpty
                              ? _selectedTimeRangeLabel
                              : _effectiveTargetTime,
                          totalPrice: "RM$_totalPriceLabel",
                          bookingId: _generatedBookingId,
                          status: 'pending',
                          paymentMethod: _lastPaymentMethod,
                          paymentStatus: _lastPaymentStatus,
                          bookingDbId: (_holdingRecordId != null &&
                                  !_holdingRecordId!.startsWith('local_'))
                              ? _holdingRecordId
                              : null,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [_accentPrimary, _accentSecondary],
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: _accentSecondary.withValues(alpha: 0.35),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        "booking.view_order".tr(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Text(
                  "booking.back_to_home".tr(),
                  style: TextStyle(
                    color: isDark ? Colors.white60 : const Color(0xFF475569),
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionTile(
    Map<String, String> item,
    int index,
    bool isDark,
    Set<int> stateSet,
    bool isMultiSelect,
  ) {
    final bool isSelected = stateSet.contains(index);
    final String itemId = (item['id'] ?? '').trim();
    final Map<String, dynamic>? rawProd =
        !isMultiSelect || stateSet == _selectedServices ? _rawServiceProducts[itemId] : null;
    final List<Map<String, dynamic>> variants =
        rawProd != null ? _extractProductVariants(rawProd) : const [];
    final List<Map<String, dynamic>> modifiers =
        rawProd != null ? _extractProductModifiers(rawProd) : const [];
    final double depositAmt = double.tryParse(item['deposit_amount'] ?? '') ?? 0.0;
    final String? chosenVar = _selectedServiceVariants[index];
    final Set<String> chosenMods = _selectedServiceModifiers[index] ?? const <String>{};
    final double effectivePrice = stateSet == _selectedServices
        ? _effectiveServiceUnitPrice(index)
        : _parseMoney(item['price'] ?? '');
    final int effectiveDur = stateSet == _selectedServices
        ? _effectiveServiceDurationMins(index)
        : (int.tryParse((item['time'] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            if (isMultiSelect) {
              if (isSelected) {
                stateSet.remove(index);
                if (stateSet == _selectedServices) {
                  _selectedServiceVariants.remove(index);
                  _selectedServiceModifiers.remove(index);
                }
              } else {
                stateSet.add(index);
                if (stateSet == _selectedServices && variants.isNotEmpty) {
                  _autoSelectDefaultVariantForService(index, variants);
                }
              }
            } else {
              stateSet.clear();
              stateSet.add(index);
              if (stateSet == _selectedServices && variants.isNotEmpty) {
                _autoSelectDefaultVariantForService(index, variants);
              }
            }
          });
          _refreshBookingVoucher();
        },
        child: _buildGlassBox(
          isDark: isDark,
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          fillColor: isSelected
              ? _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.10)
              : null,
          borderColor: isSelected ? _accentPrimary : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  HugeIcon(
                    icon: isSelected
                        ? (isMultiSelect
                            ? HugeIcons.strokeRoundedCheckmarkSquare02
                            : HugeIcons.strokeRoundedCheckmarkCircle02)
                        : (isMultiSelect
                            ? HugeIcons.strokeRoundedSquare
                            : HugeIcons.strokeRoundedCircle),
                    color: isSelected
                        ? _accentPrimary
                        : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item["name"]!,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w600,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (effectiveDur > 0)
                              Text(
                                '${effectiveDur}m',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white54
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            if (depositAmt > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B)
                                      .withValues(alpha: isDark ? 0.18 : 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'booking.deposit_badge'
                                      .tr(args: ['RM${_fmtMoney(depositAmt)}']),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? const Color(0xFFFCD34D)
                                        : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? _accentPrimary.withValues(alpha: 0.18)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.05)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'RM${_fmtMoney(effectivePrice)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: isSelected
                            ? _accentPrimary
                            : (isDark ? Colors.white : const Color(0xFF0F172A)),
                      ),
                    ),
                  ),
                ],
              ),
              if (isSelected && variants.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'booking.select_option_variant'.tr(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: variants.map((v) {
                    final vName = (v['name'] ?? '').toString();
                    final vPrice = (v['price'] as num?)?.toDouble() ?? 0.0;
                    final bool active = chosenVar == vName;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedServiceVariants[index] = vName);
                        _refreshBookingVoucher();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: active
                              ? _accentPrimary
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.07)
                                  : Colors.black.withValues(alpha: 0.05)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          vPrice > 0 ? '$vName • RM${_fmtMoney(vPrice)}' : vName,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? Colors.white
                                : (isDark ? Colors.white70 : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              if (isSelected && modifiers.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'booking.optional_addons_label'.tr(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: modifiers.map((m) {
                    final mName = (m['name'] ?? '').toString();
                    final mPrice = (m['price'] as num?)?.toDouble() ?? 0.0;
                    final mDur = (m['duration_minutes'] as num?)?.toInt() ?? 0;
                    final bool active = chosenMods.contains(mName);
                    final extras = <String>[
                      if (mPrice > 0) '+RM${_fmtMoney(mPrice)}',
                      if (mDur > 0) '+${mDur}m',
                    ];
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          final set = _selectedServiceModifiers.putIfAbsent(
                            index,
                            () => <String>{},
                          );
                          if (active) {
                            set.remove(mName);
                          } else {
                            set.add(mName);
                          }
                        });
                        _refreshBookingVoucher();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: active
                              ? _accentPrimary.withValues(alpha: isDark ? 0.28 : 0.16)
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : Colors.black.withValues(alpha: 0.04)),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: active
                                ? _accentPrimary
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.10)
                                    : Colors.black.withValues(alpha: 0.08)),
                          ),
                        ),
                        child: Text(
                          extras.isEmpty ? mName : '$mName (${extras.join(' · ')})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? _accentPrimary
                                : (isDark ? Colors.white70 : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
  Widget _buildStayGuestsAndRoomsCard({
    required bool isDark,
    required int maxGuestsPerUnit,
    required int maxUnits,
  }) {
    final int safeRooms = _stayRoomsCount.clamp(1, maxUnits);
    final int maxTotalGuests = maxGuestsPerUnit * safeRooms;
    final int totalGuests = _stayAdults + _stayChildren;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : Colors.black54;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _accentPrimary.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedUserGroup,
                  size: 16,
                  color: _accentPrimary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'stay_booking_extra.guests_rooms_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _accentPrimary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: _accentPrimary.withValues(alpha: 0.30),
                ),
              ),
              child: Text(
                'booking.max_capacity'.tr(args: ['$maxTotalGuests']),
                style: TextStyle(
                  color: _accentPrimary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildGlassBox(
          isDark: isDark,
          radius: 22,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          if (_bookingType == BookingType.petHotel) ...[
            _buildStayCounterRow(
              isDark: isDark,
              label: 'booking.stay_pets_summary_label'.tr(),
              value: _stayAdults.clamp(1, maxTotalGuests),
              canDec: _stayAdults > 1,
              canInc: _stayAdults < maxTotalGuests,
              onDec: () => setState(() {
                _stayAdults--;
                _stayChildren = 0;
                _paxCount = _stayAdults;
              }),
              onInc: () => setState(() {
                _stayAdults++;
                _stayChildren = 0;
                _paxCount = _stayAdults;
              }),
            ),
          ] else ...[
            _buildStayCounterRow(
              isDark: isDark,
              label: 'stay_booking_extra.adults'.tr(),
              value: _stayAdults,
              canDec: _stayAdults > 1,
              canInc: totalGuests < maxTotalGuests,
              onDec: () => setState(() {
                _stayAdults--;
                _paxCount = _stayAdults + _stayChildren;
              }),
              onInc: () => setState(() {
                _stayAdults++;
                _paxCount = _stayAdults + _stayChildren;
              }),
            ),
            const SizedBox(height: 8),
            _buildStayCounterRow(
              isDark: isDark,
              label: 'stay_booking_extra.children'.tr(),
              value: _stayChildren,
              canDec: _stayChildren > 0,
              canInc: totalGuests < maxTotalGuests,
              onDec: () => setState(() {
                _stayChildren--;
                _paxCount = _stayAdults + _stayChildren;
              }),
              onInc: () => setState(() {
                _stayChildren++;
                _paxCount = _stayAdults + _stayChildren;
              }),
            ),
          ],
          if (maxUnits > 1) ...[
            const SizedBox(height: 8),
            _buildStayCounterRow(
              isDark: isDark,
              label: 'stay_booking_extra.rooms_units'.tr(),
              value: safeRooms,
              canDec: safeRooms > 1,
              canInc: safeRooms < maxUnits,
              onDec: () {
                setState(() {
                  _stayRoomsCount = (safeRooms - 1).clamp(1, maxUnits);
                  final cap = maxGuestsPerUnit * _stayRoomsCount;
                  if (_stayAdults + _stayChildren > cap) {
                    _stayChildren = 0;
                    _stayAdults = _stayAdults.clamp(1, cap);
                    _paxCount = _stayAdults;
                  }
                });
                _refreshBookingVoucher();
              },
              onInc: () {
                setState(() {
                  _stayRoomsCount = (safeRooms + 1).clamp(1, maxUnits);
                });
                _refreshBookingVoucher();
              },
            ),
          ],
        ],
      ),
        ),
      ],
    );
  }

  Widget _buildStayCounterRow({
    required bool isDark,
    required String label,
    required int value,
    required bool canDec,
    required bool canInc,
    required VoidCallback onDec,
    required VoidCallback onInc,
  }) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        GestureDetector(
          onTap: canDec ? onDec : null,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: canDec ? 0.10 : 0.03)
                  : Colors.black.withValues(alpha: canDec ? 0.08 : 0.03),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedMinusSign,
                size: 14,
                color: canDec
                    ? textPrimary
                    : (isDark ? Colors.white24 : Colors.black26),
              ),
            ),
          ),
        ),
        SizedBox(
          width: 34,
          child: Center(
            child: Text(
              '$value',
              style: TextStyle(
                color: textPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        GestureDetector(
          onTap: canInc ? onInc : null,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: canInc
                  ? _accentPrimary.withValues(alpha: 0.22)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.03)
                      : Colors.black.withValues(alpha: 0.03)),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedPlusSign,
                size: 14,
                color: canInc
                    ? _accentPrimary
                    : (isDark ? Colors.white24 : Colors.black26),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStayPriceBreakdownCard({
    required bool isDark,
    required double weekdayRate,
    required double weekendRate,
  }) {
    int weekdayNights = 0;
    int weekendNights = 0;
    final double effWeekend = weekendRate > 0 ? weekendRate : weekdayRate;
    for (int i = 0; i < _nightsCount; i++) {
      final d = _selectedCalendarDate.add(Duration(days: i));
      final isWknd = d.weekday == DateTime.friday || d.weekday == DateTime.saturday;
      if (isWknd && weekendRate > 0 && weekendRate != weekdayRate) {
        weekendNights++;
      } else {
        weekdayNights++;
      }
    }
    final double wkdaySub = weekdayNights * weekdayRate * _stayRoomsCount;
    final double wkendSub = weekendNights * effWeekend * _stayRoomsCount;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : Colors.black54;
    String fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

    return _buildGlassBox(
      isDark: isDark,
      radius: 22,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedInvoice01,
                size: 16,
                color: _accentPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                'stay_booking_extra.price_breakdown_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (_stayRoomsCount > 1) ...[
                const SizedBox(width: 6),
                Text(
                  'stay_booking_extra.rooms_multiplier_line'.tr(args: ['$_stayRoomsCount']),
                  style: TextStyle(
                    color: _accentPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          if (weekdayNights > 0)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'stay_booking_extra.weekday_nights_line'.tr(args: ['$weekdayNights', fmt(weekdayRate)]),
                  style: TextStyle(color: textSecondary, fontSize: 12.5),
                ),
                Text(
                  'RM${fmt(wkdaySub)}',
                  style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          if (weekendNights > 0) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'stay_booking_extra.weekend_nights_line'.tr(args: ['$weekendNights', fmt(effWeekend)]),
                  style: TextStyle(color: textSecondary, fontSize: 12.5),
                ),
                Text(
                  'RM${fmt(wkendSub)}',
                  style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStaySpecialRequestsCard({
    required bool isDark,
    bool showArrivalTime = true,
    bool showRequests = true,
  }) {
    final bool isPet = _bookingType == BookingType.petHotel;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : Colors.black54;
    final List<String> reqKeys = isPet
        ? PetProfileEntry.specialRequestKeysForSpecies(
            _petProfiles.map((p) => p.species).toSet(),
          )
        : const [
            'req_early_checkin',
            'req_late_checkout',
            'req_extra_pillow',
            'req_prayer_mat',
            'req_baby_cot',
            'req_quiet_room',
            'req_ground_floor',
          ];
    final List<String> etaOptions = isPet
        ? const ['09:00', '11:00', '14:00', '16:00', '18:00']
        : const ['14:00', '15:00', '16:00', '18:00', '20:00+'];
    final String etaTitleKey = isPet
        ? 'stay_booking_extra.pet_eta_label'
        : 'stay_booking_extra.eta_label';
    final String reqTitleKey = isPet
        ? 'stay_booking_extra.pet_special_requests_title'
        : 'stay_booking_extra.special_requests_title';

    return _buildGlassBox(
      isDark: isDark,
      radius: 22,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(
                icon: showArrivalTime && !showRequests
                    ? HugeIcons.strokeRoundedClock01
                    : HugeIcons.strokeRoundedNoteEdit,
                size: 16,
                color: _accentPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                showArrivalTime && !showRequests
                    ? etaTitleKey.tr()
                    : reqTitleKey.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (showArrivalTime) ...[
            if (showRequests) ...[
              const SizedBox(height: 10),
              Text(
                etaTitleKey.tr(),
                style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: etaOptions.map((eta) {
                final active = _stayEta == eta;
                return GestureDetector(
                  onTap: () => setState(() => _stayEta = eta),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: active
                          ? _accentPrimary.withValues(alpha: 0.22)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : Colors.black.withValues(alpha: 0.04)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active ? _accentPrimary : (isDark ? Colors.white12 : Colors.black12),
                      ),
                    ),
                    child: Text(
                      eta,
                      style: TextStyle(
                        color: active ? _accentPrimary : textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (showRequests) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: reqKeys.map((k) {
                final active = _staySpecialRequests.contains(k);
                return GestureDetector(
                  onTap: () => setState(() {
                    if (active) {
                      _staySpecialRequests.remove(k);
                    } else {
                      _staySpecialRequests.add(k);
                    }
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: active
                          ? _accentPrimary.withValues(alpha: 0.22)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : Colors.black.withValues(alpha: 0.04)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active ? _accentPrimary : (isDark ? Colors.white12 : Colors.black12),
                      ),
                    ),
                    child: Text(
                      'stay_booking_extra.$k'.tr(),
                      style: TextStyle(
                        color: active ? _accentPrimary : textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }
}

class _AnimatedPressable extends StatefulWidget {
  final Widget child; final VoidCallback onTap;
  const _AnimatedPressable({required this.child, required this.onTap});
  @override
  State<_AnimatedPressable> createState() => _AnimatedPressableState();
}
class _AnimatedPressableState extends State<_AnimatedPressable> with SingleTickerProviderStateMixin {
  late AnimationController _c; late Animation<double> _s;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 100));
    _s = Tween<double>(begin: 1.0, end: 0.94).animate(CurvedAnimation(parent: _c, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
        onTapDown: (_) => _c.forward(),
        onTapUp: (_) { _c.reverse(); widget.onTap(); },
        onTapCancel: () => _c.reverse(),
        child: ScaleTransition(scale: _s, child: widget.child));
  }
}
