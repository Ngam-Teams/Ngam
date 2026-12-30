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
import 'package:ngam/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/booking_notification_service.dart'; //  ADD THIS LINE
import '../../services/chip_payment_service.dart';
import '../../widgets/glass_toast.dart'; //  ADD THIS TO YOUR IMPORTS
import '../../services/voucher_service.dart';
import '../../widgets/voucher_selection_sheet.dart';
import '../../widgets/customer_payment_modal.dart';
import '../../widgets/hold_repeat_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/ngam_switch.dart';
import '../../utils/ngam_category_catalog.dart';
import '../../utils/stay_display_helper.dart';
import '../../utils/ngam_ref.dart';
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

  int _selectedDateIndex = 0; // Keep this!
  DateTime _selectedCalendarDate = DateTime.now(); //  ADD THIS FOR THE CALENDAR
  int _selectedTimeIndex = -1;

  final Set<int> _selectedServices = {0};
  final Set<int> _selectedAddons = {};
  bool _hasAllergies = false;

  int _selectedPaymentIndex = 0;
  Map<String, dynamic>? _selectedVoucher;
  double _voucherDiscount = 0.0;
  bool _userDismissedVoucher = false;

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
    if (!_isFacilityBooking) return start;
    final durMins = _totalTime >= 60 ? _totalTime : _facilityDurationHours * 60;
    return '$start – ${_formatEndTime(start, durMins)}';
  }

  bool _isSlotIncludedInSelectedRange(int index) {
    if (!_isFacilityBooking || _selectedTimeIndex < 0 || _selectedTimeIndex >= _times.length) {
      return false;
    }
    if (index == _selectedTimeIndex) return false;
    final durMins = _totalTime >= 60 ? _totalTime : _facilityDurationHours * 60;
    if (durMins <= 60) return false;
    final startMins = _parseTimeToMinutes(_times[_selectedTimeIndex]);
    final slotMins = _parseTimeToMinutes(_times[index]);
    if (startMins == null || slotMins == null) return false;
    final diff = slotMins >= startMins ? slotMins - startMins : (slotMins + 24 * 60) - startMins;
    return diff > 0 && diff < durMins;
  }

  bool _isNightSlot(String time) {
    final mins = _parseTimeToMinutes(time);
    if (mins == null) return false;
    final h = mins ~/ 60;
    return h >= 19 || h < 5;
  }

  bool _dbCourtsLoaded = false;
  bool _dbRoomsLoaded = false;
  String _openTimeLabel = '09:00';
  String _closeTimeLabel = '22:00';

  /// Context-aware booking order for Sports / Facility venues:
  /// - Entered from QR Banner / Discover / General "Book" button (no initialCourtId):
  ///   Date -> Match Duration -> Available Time -> Choose Available Court (Time-First).
  /// - Entered from a specific Court card on Ngam Home / Storefront (initialCourtId set):
  ///   Pre-selected Court on top -> Date -> Match Duration -> Available Time (Court-First).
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
  /// using weekend rate for Friday/Saturday/Sunday nights when configured.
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

  /// Calculates exact court rental total for a specific court index across
  /// _facilityDurationHours, applying Day Rate vs Night LED Rate hour-by-hour.
  double _calculateCourtTotalForIndex(int courtIdx) {
    if (courtIdx < 0 || courtIdx >= _staffs.length) return 0.0;
    final c = _staffs[courtIdx];
    final double dayRate = double.tryParse(c['hourly_rate'] ?? '') ?? 0.0;
    final double nightRate = double.tryParse(c['night_rate'] ?? '') ?? 0.0;
    final int nightStart = int.tryParse(c['night_start_hour'] ?? '') ?? 19;
    if (dayRate <= 0) return 0.0;

    final int hours = _facilityDurationHours.clamp(1, 8);
    if (nightRate <= 0 || _selectedTimeIndex < 0 || _selectedTimeIndex >= _times.length) {
      return double.parse((dayRate * hours).toStringAsFixed(2));
    }

    final startMins = _parseTimeToMinutes(_times[_selectedTimeIndex]);
    if (startMins == null) {
      return double.parse((dayRate * hours).toStringAsFixed(2));
    }

    double sum = 0.0;
    final int startHour = startMins ~/ 60;
    for (int offset = 0; offset < hours; offset++) {
      final int hr = (startHour + offset) % 24;
      final bool isNight = hr >= nightStart || hr < 5;
      sum += isNight ? nightRate : dayRate;
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  /// Calculates exact court rental total across _facilityDurationHours,
  /// applying Day Rate vs Night LED Rate hour-by-hour based on night_start_hour.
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
  final List<String> _times = ["8:00", "9:00", "10:00", "11:00", "12:00", "14:00", "15:00", "16:00", "17:00", "19:00", "20:00"];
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

    // 4. FACILITY / COURT / SUKAN
    if (cat.contains('sport') ||
        cat.contains('sukan') ||
        cat.contains('court') ||
        cat.contains('gelanggang') ||
        cat.contains('futsal') ||
        cat.contains('badminton') ||
        cat.contains('pickleball') ||
        cat.contains('tennis') ||
        cat.contains('squash') ||
        cat.contains('padang') ||
        cat.contains('kemudahan') ||
        cat.contains('arena') ||
        cat.contains('gym') ||
        cat.contains('fitness') ||
        cat.contains('swimming') ||
        cat.contains('renang') ||
        name.contains('sport') ||
        name.contains('sukan') ||
        name.contains('futsal') ||
        name.contains('badminton') ||
        name.contains('pickleball') ||
        name.contains('tennis') ||
        name.contains('court') ||
        name.contains('gelanggang') ||
        name.contains('arena') ||
        name.contains('gym') ||
        name.contains('fitness') ||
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

    switch (_bookingType) {
      case BookingType.dining:
        _staffs = [
          {
            "name": "Meja Santai Tingkap (2-4 Pax)",
            "specialty": "Pemandangan Luar & Pencahayaan Cantik",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1517248135467-4c7edcad34c4?q=80&w=400",
          },
          {
            "name": "Meja Booth Sofa (4-6 Pax)",
            "specialty": "Ruang Privasi & Selesa Berkumpul",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1555396273-367ea4eb4db5?q=80&w=400",
          },
          {
            "name": "Meja Jamuan Keluarga (6-10 Pax)",
            "specialty": "Ruang Luas Tengah Restoran",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1550966871-3ed3cdb5ed0c?q=80&w=400",
          },
          {
            "name": "Bilik VIP Eksklusif (10-15 Pax)",
            "specialty": "Bilik Tertutup Berhawa Dingin & TV",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1544025162-d76694265947?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Tempahan Meja Santai (Walk-in Hold)", "price": "RM0", "time": "90m"},
          {"name": "Pakej Makan Malam Kombo Keluarga", "price": "RM120", "time": "90m"},
          {"name": "Pakej Sambutan Hari Jadi / Ulang Tahun", "price": "RM85", "time": "120m"},
          {"name": "Set Minum Petang Hi-Tea & Pastri", "price": "RM45", "time": "60m"},
          {"name": "Pakej Chef Tasting / Omakase Khas", "price": "RM180", "time": "120m"},
        ];
        _addonsList = [
          {"name": "Kerusi Bayi (Baby Chair)", "price": "+RM0", "time": "+0m"},
          {"name": "Hiasan Meja Hari Jadi & Belon Eksklusif", "price": "+RM35", "time": "+0m"},
          {"name": "Kek Coklat Fudge Mini & Lilin Sambutan", "price": "+RM25", "time": "+0m"},
          {"name": "Pilihan Meja Berhawa Dingin Sejuk", "price": "+RM0", "time": "+0m"},
          {"name": "Jug Jus Buah Segar (Untuk 4 Pax)", "price": "+RM18", "time": "+0m"},
        ];
        break;

      case BookingType.hospitality:
      case BookingType.petHotel:
        // 100% database-driven: rooms/cabins come from business_settings.operating_hours['rooms'],
        // and optional add-on services come from business_products. No hardcoded dummy data.
        _staffs = [];
        _servicesList = [];
        _addonsList = [];
        break;

      case BookingType.petService:
        _staffs = [
          {
            "name": "Mana-mana Groomer / Pakar Haiwan",
            "specialty": "Slot Paling Pantas & Pengendalian Lembut",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1514888286974-6c03e2ca1dba?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Basic Grooming (Mandi, Kering, Kuku & Telinga)", "price": "RM55", "time": "60m"},
          {"name": "Medicated Bath (Rawatan Kutu / Fungus)", "price": "RM75", "time": "75m"},
          {"name": "Full Grooming + Lion Cut / Styling", "price": "RM95", "time": "90m"},
        ];
        _addonsList = [
          {"name": "De-shedding / Buang Bulu Mati", "price": "+RM20", "time": "+20m"},
          {"name": "Syampu Anti-Kutu Premium", "price": "+RM15", "time": "+10m"},
          {"name": "Potong Kuku & Cuci Telinga Tambahan", "price": "+RM12", "time": "+15m"},
        ];
        break;

      case BookingType.barber:
        _staffs = [
          {
            "name": "Mana-mana Barber Bertugas (Paling Pantas)",
            "specialty": "Giliran Pertama Tanpa Tunggu Lama",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1503951914875-452162b0f3f1?q=80&w=400",
          },
          {
            "name": "Adi Mawi (Master Barber)",
            "specialty": "Fade King & Pakar Pompadour Klasik",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1534528741775-53994a69daeb?q=80&w=400",
          },
          {
            "name": "Haris Iqram (Senior Barber & Beard Master)",
            "specialty": "Pakar Guntingan Moden, Taper & Shave",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?q=80&w=400",
          },
          {
            "name": "Zul 'The Barber' (Founder & Stylist)",
            "specialty": "Konsultasi Bentuk Wajah & Gaya Premium",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1519085360753-af0119f7cbe7?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Signature Fade & Scissor Haircut", "price": "RM35", "time": "30m"},
          {"name": "Guntingan Rambut Asas & Trim Kemas", "price": "RM25", "time": "20m"},
          {"name": "Gunting Rambut Kanak-kanak / Pelajar", "price": "RM20", "time": "20m"},
          {"name": "Full Royal Shave & Hot Towel", "price": "RM30", "time": "25m"},
          {"name": "Pakej Gentleman (Haircut + Shave + Wash + Massage)", "price": "RM65", "time": "50m"},
          {"name": "Rawatan Kelemumur & Kulit Kepala (Scalp Treatment)", "price": "RM45", "time": "35m"},
          {"name": "Pewarna Rambut / Bleach & Tone", "price": "RM80", "time": "60m"},
        ];
        _addonsList = [
          {"name": "Rawatan Tuala Panas & Minyak Herba", "price": "+RM15", "time": "+10m"},
          {"name": "Cuci Rambut Menthol Dingin & Blow Dry", "price": "+RM10", "time": "+10m"},
          {"name": "Urutan Leher & Bahu Santai (Massage)", "price": "+RM12", "time": "+10m"},
          {"name": "Trim & Bentuk Janggut / Misai Rapi", "price": "+RM10", "time": "+10m"},
          {"name": "Sapuan Pomade / Hair Wax Premium", "price": "+RM5", "time": "+0m"},
        ];
        break;

      case BookingType.automotive:
        _staffs = [
          {
            "name": "Stesen Servis Pantas",
            "specialty": "Tukar Minyak, Filter & Diagnostic Komputer",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1520340356584-f9917d1eea6f?q=80&w=400",
          },
          {
            "name": "Bay Cuci Kereta Snow Wash & Detailing",
            "specialty": "Salun Kilat, Nano Coating & Interior Vacuum",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1601362840469-51e4d8d58785?q=80&w=400",
          },
          {
            "name": "Pusat Diagnostik & Tayar 3D Laser",
            "specialty": "Pakar Mekanikal Bertauliah & Balancing",
            "rating": "4.8",
            "image": "https://images.unsplash.com/photo-1486006920555-c77dce18193b?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Cuci Salji Snow Wash & Vacuum Dalaman", "price": "RM20", "time": "30m"},
          {"name": "Servis Minyak Hitam Semi-Sintetik & Filter", "price": "RM110", "time": "45m"},
          {"name": "Servis Minyak Hitam Fully Synthetic (10k km)", "price": "RM180", "time": "50m"},
          {"name": "Wax & Polish Kilat Body 3-Lapisan", "price": "RM75", "time": "60m"},
          {"name": "Alignment 3D Komputer & Balancing 4 Roda", "price": "RM45", "time": "35m"},
          {"name": "Pemeriksaan Keselamatan 25 Titik", "price": "RM0", "time": "20m"},
        ];
        _addonsList = [
          {"name": "Cuci Ruang Enjin Menggunakan Stim", "price": "+RM25", "time": "+20m"},
          {"name": "Sanitasi Asap Fogging Anti-Bakteria Kabin", "price": "+RM20", "time": "+15m"},
          {"name": "Tukar Bilah Wiper Silikon Baharu Depan", "price": "+RM35", "time": "+10m"},
          {"name": "Top-up Radiator Coolant & Minyak Brek", "price": "+RM15", "time": "+5m"},
          {"name": "Coating Cermin Anti-Hujan Rain-Repellent", "price": "+RM25", "time": "+10m"},
        ];
        break;

      case BookingType.health:
        _staffs = [
          {
            "name": "Doktor Perubatan Am Bertugas Seterusnya",
            "specialty": "Giliran Pantas & Rawatan Segera",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1584515979956-d9f6e5d09982?q=80&w=400",
          },
          {
            "name": "Dr. Amirul Hakim",
            "specialty": "Pakar Kesihatan Keluarga & Kronik",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1622253692010-333f2da6031d?q=80&w=400",
          },
          {
            "name": "Dr. Farah Nadhirah",
            "specialty": "Pakar Kesihatan Kanak-kanak & Wanita",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1594824813590-78531e217277?q=80&w=400",
          },
          {
            "name": "Dr. Dental (Pakar Pergigian)",
            "specialty": "Pembersihan Karang Gigi, Tampalan & Pemutihan",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1629909613654-28e377c37b09?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Konsultasi Am Doktor & Pemeriksaan Kesihatan", "price": "RM40", "time": "20m"},
          {"name": "Pakej Cuci Karang Gigi (Scaling & Polishing)", "price": "RM85", "time": "35m"},
          {"name": "Pemeriksaan Kesihatan Komprehensif Eksekutif", "price": "RM120", "time": "45m"},
          {"name": "Rawatan Ringan, Jahitan & Dressing Luka", "price": "RM45", "time": "25m"},
          {"name": "Suntikan Vaksin / Vitamin Booster", "price": "RM50", "time": "15m"},
        ];
        _addonsList = [
          {"name": "Ujian Pantas Glukosa (Gula) & Kolesterol", "price": "+RM20", "time": "+10m"},
          {"name": "Ujian Tekanan Darah & ECG Jantung", "price": "+RM35", "time": "+15m"},
          {"name": "Ujian Air Kencing Urine Test Analisis", "price": "+RM15", "time": "+10m"},
          {"name": "Ubat-ubatan Tambahan Asas (Demam/Batuk)", "price": "+RM20", "time": "+0m"},
        ];
        break;

      case BookingType.facility:
        if (_times.length <= 11 && !_times.contains('22:00')) {
          _times.addAll(['21:00', '22:00', '23:00']);
        }
        if (_isFutsalBooking && _paxCount == 2) {
          _paxCount = 10;
        }
        // 100% database-driven: courts come from business_settings.operating_hours['courts'],
        // and optional services/gear come from business_products. No hardcoded dummy data.
        _staffs = [];
        _servicesList = [];
        _addonsList = [];
        break;

      case BookingType.beauty:
        _staffs = [
          {
            "name": "Mana-mana Terapis Wanita Bertugas",
            "specialty": "Giliran Pantas & Layanan Lembut",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1544005313-94ddf0286df2?q=80&w=400",
          },
          {
            "name": "Puan Farhana (Senior Aesthetician)",
            "specialty": "Pakar Kulit Wajah, Facial Glowing & Anti-Aging",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1573496359142-b8d87734a5a2?q=80&w=400",
          },
          {
            "name": "Kak Lily (Pakar Urutan & Spa)",
            "specialty": "Urutan Tradisional, Herba & Refleksologi",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1580489944761-15a19d654956?q=80&w=400",
          },
          {
            "name": "Sarah (Nail & Lash Specialist)",
            "specialty": "Manicure Gel, Nail Art & Lash Lift Lentik",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1560066984-138dadb4c035?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Rawatan Glowing Facial & Hydrating Spa", "price": "RM85", "time": "75m"},
          {"name": "Urutan Aromaterapi Seluruh Badan & Refleksologi", "price": "RM75", "time": "60m"},
          {"name": "Pakej Spa Herba Tradisional & Mandian Bunga", "price": "RM120", "time": "90m"},
          {"name": "Manicure & Pedicure Gel Spa Bersih", "price": "RM55", "time": "50m"},
          {"name": "Rawatan Rambut Spa Muslimah & Masker Keratin", "price": "RM70", "time": "60m"},
          {"name": "Lash Lift & Tinting Bulu Mata Lentik", "price": "RM50", "time": "45m"},
        ];
        _addonsList = [
          {"name": "Lulur Badan & Body Scrub Herba Wangi", "price": "+RM25", "time": "+15m"},
          {"name": "Minyak Aromaterapi Essential Khas", "price": "+RM15", "time": "+0m"},
          {"name": "Masker Kolagen Emas Anti-Kedut Wajah", "price": "+RM20", "time": "+0m"},
          {"name": "Urutan Batu Panas (Hot Stone Therapy)", "price": "+RM30", "time": "+15m"},
          {"name": "Serum Rambut Argan Oil & Vitamin Booster", "price": "+RM15", "time": "+0m"},
        ];
        break;

      case BookingType.retail:
        _staffs = [
          {
            "name": "Personal Shopper & Perunding Gaya",
            "specialty": "Bimbingan Produk, Padanan & Saiz",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1441986300917-64674bd600d8?q=80&w=400",
          },
          {
            "name": "Bilik Fitting & Percubaan Eksklusif VIP",
            "specialty": "Ruang Percubaan Pakaian VIP Selesa",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1472851294608-062f824d29cc?q=80&w=400",
          },
          {
            "name": "Slot Ambil Barang Ekspres (Click & Collect)",
            "specialty": "Pengambilan Pantas Tanpa Perlu Beratur",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1526178613552-2b45c6c302f0?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Janji Temu Lawatan Butik & Akses Koleksi", "price": "RM0", "time": "30m"},
          {"name": "Sesi Konsultasi Fesyen & Ukuran Khas", "price": "RM30", "time": "45m"},
          {"name": "Sesi Fitting Baju Pengantin / Busana Majlis VIP", "price": "RM60", "time": "60m"},
        ];
        _addonsList = [
          {"name": "Khidmat Ukur & Jahit Alteration Segera", "price": "+RM20", "time": "+15m"},
          {"name": "Balutan Hadiah Eksklusif & Kad Ucapan Khas", "price": "+RM15", "time": "+0m"},
          {"name": "Penghantaran Terus ke Kenderaan (Curbside)", "price": "+RM0", "time": "+0m"},
        ];
        break;

      case BookingType.service:
        _staffs = [
          {
            "name": "Juruteknik Bertauliah Seterusnya (Segera)",
            "specialty": "Pakar Khidmat Am & Giliran Paling Cepat",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1581092921461-eab62e97a780?q=80&w=400",
          },
          {
            "name": "Pak Din (Pakar Servis Aircond & Elektrik)",
            "specialty": "Berpengalaman 12 Tahun, Kemas & Pantas",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1621905251189-08b45d6a269e?q=80&w=400",
          },
          {
            "name": "Crew Bersih Pro (Pakar Pembersihan Rumah)",
            "specialty": "Deep Cleaning & Sanitasi Menyeluruh",
            "rating": "4.9",
            "image": "https://images.unsplash.com/photo-1581578731548-c64695cc6952?q=80&w=400",
          },
          {
            "name": "Studio Foto & Potret Kreatif",
            "specialty": "Sesi Penggambaran Profil & Studio",
            "rating": "5.0",
            "image": "https://images.unsplash.com/photo-1520854221256-17451cc331bf?q=80&w=400",
          },
        ];
        _servicesList = [
          {"name": "Servis Cuci Aircond Kimia Asas (1 Unit / 1.0-1.5HP)", "price": "RM75", "time": "45m"},
          {"name": "Servis Aircond Overhaul Kimia Lengkap (1 Unit)", "price": "RM130", "time": "75m"},
          {"name": "Pemeriksaan & Pembaikan Pendawaian Elektrik", "price": "RM60", "time": "45m"},
          {"name": "Deep Cleaning Rumah / Apartment (Asas 2 Jam)", "price": "RM110", "time": "120m"},
          {"name": "Pemeriksaan & Servis Paip Tersumbat / Bocor", "price": "RM70", "time": "45m"},
          {"name": "Sesi Fotografi Studio / Potret Profil (1 Jam)", "price": "RM150", "time": "60m"},
        ];
        _addonsList = [
          {"name": "Tambah Gas Aircond R32 / R410A Penuh", "price": "+RM35", "time": "+15m"},
          {"name": "Pembersihan Outdoor Unit Condenser Ekstra", "price": "+RM25", "time": "+15m"},
          {"name": "Sanitasi Kabus Anti-Bakteria & Virus", "price": "+RM30", "time": "+15m"},
          {"name": "Tukar Soket / Suis Lampu Tambahan", "price": "+RM20", "time": "+10m"},
          {"name": "Pembersihan Karpet / Kusyen Ekstra", "price": "+RM25", "time": "+15m"},
        ];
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
    if (_bookingType != BookingType.petHotel) return null;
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

  double _parseMoney(String s) =>
      double.tryParse(RegExp(r'[0-9]+(\.[0-9]+)?').firstMatch(s)?.group(0) ?? '') ?? 0.0;

  String _fmtMoney(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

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
    if (_isOvernightBooking && _hasDbRoomPricing) {
      total += _calculateSelectedRoomTotal();
    }
    for (int i in _selectedServices) {
      if (i >= 0 && i < _servicesList.length) {
        total += _parseMoney(_servicesList[i]["price"] ?? '') * _serviceMultiplier(i);
      }
    }
    for (int i in _selectedAddons) {
      if (i >= 0 && i < _addonsList.length) {
        total += _parseMoney(_addonsList[i]["price"] ?? '');
      }
    }
    return double.parse(total.toStringAsFixed(2));
  }

  double get _totalPrice {
    final sub = _subtotal;
    final total = (sub - _voucherDiscount).clamp(0.0, 999999.0);
    return double.parse(total.toStringAsFixed(2));
  }

  String get _totalPriceLabel => _fmtMoney(_totalPrice);

  int get _totalTime {
    int time = 0;
    for (int i in _selectedServices) {
      if (i >= 0 && i < _servicesList.length) {
        final dur = int.tryParse((_servicesList[i]["time"] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
        time += dur * (_isFacilityBooking && dur <= 60 ? _facilityDurationHours : 1);
      }
    }
    for (int i in _selectedAddons) {
      if (i >= 0 && i < _addonsList.length) {
        time += int.tryParse((_addonsList[i]["time"] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      }
    }
    if (_isFacilityBooking && time < _facilityDurationHours * 60) {
      return _facilityDurationHours * 60;
    }
    return time;
  }

  String get _pageTitle {
    if (_isSubmitted) return "Booking complete!";
    switch (_bookingType) {
      case BookingType.dining:
        if (_currentStep == 0) return 'booking.select_table'.tr();
        if (_currentStep == 1) return "Pakej & keperluan meja:";
        return "Sahkan tempahan meja:";
      case BookingType.hospitality:
        if (_currentStep == 0) return 'booking.select_room'.tr();
        if (_currentStep == 1) return "Pakej penginapan & tambahan:";
        return "Sahkan tempahan penginapan:";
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
        if (_currentStep == 1) return "Pilih gaya potongan & rawatan:";
        return "Sahkan tempahan barber:";
      case BookingType.automotive:
        if (_currentStep == 0) return 'booking.select_station'.tr();
        if (_currentStep == 1) return "Pilih pakej kenderaan:";
        return "Sahkan servis kenderaan:";
      case BookingType.health:
        if (_currentStep == 0) return 'booking.select_doctor'.tr();
        if (_currentStep == 1) return "Pilih rawatan & ujian:";
        return "Sahkan janji temu klinik:";
      case BookingType.facility:
        if (_isFutsalBooking) {
          if (_currentStep == 0) return "booking.futsal_step_0".tr();
          if (_currentStep == 1) return "booking.futsal_step_1".tr();
          return "booking.futsal_step_2".tr();
        }
        if (_currentStep == 0) return 'booking.select_court'.tr();
        if (_currentStep == 1) return "Pilih tempoh & peralatan:";
        return "Sahkan tempahan court:";
      case BookingType.beauty:
        if (_currentStep == 0) return 'booking.select_therapist'.tr();
        if (_currentStep == 1) return "Pilih rawatan spa & estetika:";
        return "Sahkan tempahan spa & salun:";
      case BookingType.retail:
        if (_currentStep == 0) return 'booking.select_session'.tr();
        if (_currentStep == 1) return "Pakej & keperluan lawatan:";
        return "Sahkan janji temu butik:";
      case BookingType.service:
        if (_currentStep == 0) return 'booking.select_specialist'.tr();
        if (_currentStep == 1) return "Pilih servis & tambahan:";
        return "Sahkan tempahan servis:";
    }
  }

  String get _mainServiceTitle {
    switch (_bookingType) {
      case BookingType.dining: return "Pilihan Meja / Pakej Makan";
      case BookingType.hospitality: return "Pilihan Bilik & Pakej Penginapan";
      case BookingType.petHotel: return "booking.pet_hotel_service_title".tr();
      case BookingType.petService: return "booking.pet_service_service_title".tr();
      case BookingType.barber: return "Pakej Potongan & Penggayaan";
      case BookingType.automotive: return "Pakej Servis Kenderaan";
      case BookingType.health: return "Pilihan Rawatan & Konsultasi";
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_service_title".tr()
            : "Tempoh Sesi Permainan";
      case BookingType.beauty: return "Pilihan Rawatan Utama";
      case BookingType.retail: return "Pilihan Sesi & Bantuan";
      case BookingType.service: return "Servis Utama";
    }
  }

  String get _addonsTitle {
    switch (_bookingType) {
      case BookingType.dining: return "Permintaan & Kemudahan Khas";
      case BookingType.hospitality: return "Kemudahan & Fasiliti Tambahan";
      case BookingType.petHotel: return "booking.pet_hotel_addons_title".tr();
      case BookingType.petService: return "booking.pet_service_addons_title".tr();
      case BookingType.barber: return "Servis Tambahan & Rawatan";
      case BookingType.automotive: return "Servis Tambahan Pilihan";
      case BookingType.health: return "Ujian & Rawatan Lanjutan";
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_addons_title".tr()
            : "Sewa Peralatan Tambahan";
      case BookingType.beauty: return "Pakej Tambahan & Aroma";
      case BookingType.retail: return "Perkhidmatan Tambahan";
      case BookingType.service: return "Servis Tambahan (Add-ons)";
    }
  }

  String get _healthToggleTitle {
    switch (_bookingType) {
      case BookingType.dining: return "Alergi Makanan / Keperluan Diet Khas?";
      case BookingType.hospitality: return "Bilik Bebas Asap Rokok (Non-Smoking) / Aras Tinggi?";
      case BookingType.petHotel: return "booking.pet_hotel_toggle_title".tr();
      case BookingType.petService: return "booking.pet_service_toggle_title".tr();
      case BookingType.barber: return "Kulit Kepala Sensitif atau Alahan Sabun/Pewarna?";
      case BookingType.automotive: return "Kenderaan Saiz Besar (SUV / 4x4 / MPV)?";
      case BookingType.health: return "Alahan Ubat-ubatan (Drug Allergies)?";
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_toggle_title".tr()
            : "Perlu Bantuan Fasilitator / Pengadil?";
      case BookingType.beauty: return "Kulit Sensitif atau Mengandung?";
      case BookingType.retail: return "Perlukan Bantuan Aksesibiliti?";
      case BookingType.service: return "Lokasi Bertingkat / Perlukan Tangga Khas?";
    }
  }

  String get _healthToggleSubtitle {
    switch (_bookingType) {
      case BookingType.dining: return "Tandakan jika ada alahan kacang, makanan laut atau gluten";
      case BookingType.hospitality: return "Tandakan untuk mengutamakan bilik bebas bau rokok atau bilik aras tinggi";
      case BookingType.petHotel: return "booking.pet_hotel_toggle_sub".tr();
      case BookingType.petService: return "booking.pet_service_toggle_sub".tr();
      case BookingType.barber: return "Kulit sensitif terhadap sabun pencuci, minyak wangi atau pewarna rambut";
      case BookingType.automotive: return "Tandakan jika kenderaan anda memerlukan ruang bay besar";
      case BookingType.health: return "Tandakan jika ada alahan kepada sebarang jenis ubat";
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_toggle_sub".tr()
            : "Tandakan jika memerlukan bantuan fasilitator perlawanan";
      case BookingType.beauty: return "Tandakan jika ada alahan produk kulit atau perlukan minyak mesra ibu mengandung";
      case BookingType.retail: return "Tandakan jika memerlukan bantuan kerusi roda atau panduan khas";
      case BookingType.service: return "Tandakan jika perlu membawa tangga panjang atau alat pemanjat khas";
    }
  }

  String get _providerSummaryLabel {
    switch (_bookingType) {
      case BookingType.dining: return "Pilihan Meja";
      case BookingType.hospitality: return "Pilihan Bilik / Suite";
      case BookingType.petHotel: return "booking.pet_hotel_provider_label".tr();
      case BookingType.petService: return "booking.pet_service_provider_label".tr();
      case BookingType.barber: return "Pakar Barber";
      case BookingType.automotive: return "Stesen / Servis";
      case BookingType.health: return "Doktor / Pakar";
      case BookingType.facility:
        return _isFutsalBooking
            ? "booking.futsal_provider_label".tr()
            : "Gelanggang / Bilik";
      case BookingType.beauty: return "Terapis / Bilik";
      case BookingType.retail: return "Sesi / Butik";
      case BookingType.service: return "Juruteknik / Staf";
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
    final String bTime = b['booking_time']?.toString().trim() ?? '';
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

    int? parseMins(String t) {
      final p = t.split(':');
      if (p.length < 2) return null;
      final h = int.tryParse(p[0]);
      final m = int.tryParse(p[1]);
      if (h == null || m == null) return null;
      return h * 60 + m;
    }

    final int? slotMins = parseMins(timeStr);
    final int? bookedStartMins = parseMins(bTime);
    if (!_isOvernightBooking) {
      if (slotMins == null || bookedStartMins == null) {
        if (bTime != timeStr) return false;
      } else {
        final int bookedDur = (metaMap['estimated_duration_mins'] as num?)?.toInt() ?? 60;
        final int effectiveBookedDur = bookedDur > 60 ? bookedDur : 60;
        final int myDur = checkDurationMins ?? (_totalTime > 60 ? _totalTime : 60);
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

      // Exact staff UUID / court / room ID match -> taken by this resource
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

  /// Uses the `get_booked_slots` RPC (see supabase/migrations/20261030_*.sql) which
  /// exposes only slot data (no customer names/phones). Silently ignored until deployed.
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

  bool _isSingleSlotAvailable(String timeStr, int dateIndex, {int? courtIndex}) {
    if (dateIndex < 0 || dateIndex >= _dates.length) return false;

    final int targetIdx = courtIndex ?? _frontCardIndex;
    final String targetDate = _dates[dateIndex]['fullDate']!.substring(0, 10);
    final String selectedStaffName = _staffs.isNotEmpty && targetIdx >= 0 && targetIdx < _staffs.length
        ? (_staffs[targetIdx]['name'] ?? '')
        : '';
    final String selectedStaffId = _staffs.isNotEmpty && targetIdx >= 0 && targetIdx < _staffs.length
        ? (_staffs[targetIdx]['id'] ?? '')
        : '';
    final bool isSpecificStaff = selectedStaffId.isNotEmpty &&
        selectedStaffId != 'any' &&
        !selectedStaffName.toLowerCase().contains('mana-mana');

    // Semak jika slot masa pada tarikh (dan staf/bilik/court) tersebut telah ditempah orang lain
    final int? singleSlotDur = _isFacilityBooking ? 60 : null;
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
            checkDurationMins: singleSlotDur,
          );
        }).length;
        isSlotTaken = overlappingCount >= roomUnits;
      } else {
        isSlotTaken = _slotRows.any((b) {
          if (_holdingRecordId != null && b['id']?.toString() == _holdingRecordId) {
            return false; // Jangan kunci slot yang sedang dipegang oleh pengguna ini sendiri
          }
          return _rowTakesSlot(
            b,
            targetDate,
            timeStr,
            true,
            selectedStaffId,
            selectedStaffName,
            checkDurationMins: singleSlotDur,
          );
        });
      }
    } else {
      final int specificStaffCount = _staffs
          .where((s) =>
              s['id'] != 'any' &&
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
          checkDurationMins: singleSlotDur,
        );
      }).length;
      isSlotTaken = overlappingCount >= (specificStaffCount > 0 ? specificStaffCount : 1);
    }

    if (isSlotTaken) return false;

    // Check if the time has passed today
    if (dateIndex > 0) return true;

    final now = DateTime.now();
    final parts = timeStr.split(':');
    final timeToCompare = DateTime(now.year, now.month, now.day, int.parse(parts[0]), int.parse(parts[1]));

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
  /// [durationHours] consecutive open & unbooked hourly slots without exceeding
  /// the venue's closing time.
  ///
  /// When [courtIndex] is null and [_isTimeFirstFacilityMode] is active, returns
  /// true if AT LEAST ONE court is available for the entire match window.
  bool _canFitDurationFrom(
    String timeStr,
    int dateIndex, {
    int? durationHours,
    int? courtIndex,
  }) {
    if (!_isFacilityBooking) {
      return _isSingleSlotAvailable(timeStr, dateIndex, courtIndex: courtIndex);
    }

    if (courtIndex == null && _isTimeFirstFacilityMode && _staffs.isNotEmpty) {
      for (int cIdx = 0; cIdx < _staffs.length; cIdx++) {
        if (_canFitDurationFrom(
          timeStr,
          dateIndex,
          durationHours: durationHours,
          courtIndex: cIdx,
        )) {
          return true;
        }
      }
      return false;
    }

    final int hours = (durationHours ?? _facilityDurationHours).clamp(1, 8);
    final int startIdx = _times.indexOf(timeStr);
    if (startIdx < 0 || startIdx + hours > _times.length) return false;

    final int? startMins = _parseTimeToMinutes(timeStr);
    if (startMins == null) return false;

    for (int offset = 0; offset < hours; offset++) {
      final String slot = _times[startIdx + offset];
      final int? slotMins = _parseTimeToMinutes(slot);
      if (slotMins == null) return false;
      final int diff = slotMins >= startMins
          ? slotMins - startMins
          : (slotMins + 24 * 60) - startMins;
      if (diff != offset * 60) return false;
      if (!_isSingleSlotAvailable(slot, dateIndex, courtIndex: courtIndex)) return false;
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
    while (_facilityDurationHours > 1 &&
        !_times.any((t) => _canFitDurationFrom(t, dateIndex, durationHours: _facilityDurationHours))) {
      _facilityDurationHours--;
    }
  }

  String get _fullServiceSummary {
    final List<String> mainNames = _selectedServices
        .where((i) => i >= 0 && i < _servicesList.length)
        .map((i) => _servicesList[i]['name']!)
        .toList();
    final List<String> addonNames = _selectedAddons
        .where((i) => i >= 0 && i < _addonsList.length)
        .map((i) => _addonsList[i]['name']!)
        .toList();
    if (mainNames.isEmpty) {
      String baseTitle = '';
      if (_isOvernightBooking && _hasDbRoomPricing && _selectedRoomMap != null) {
        final roomName = (_selectedRoomMap!['name'] ?? '').trim();
        final nights = 'booking.nights_unit'.tr(args: ['$_nightsCount']);
        baseTitle = roomName.isNotEmpty ? '$roomName ($nights)' : nights;
      } else if (_isFacilityBooking && _hasDbCourtPricing && _selectedCourtMap != null) {
        final courtName = (_selectedCourtMap!['name'] ?? '').trim();
        final hours = 'booking.hours_unit'.tr(args: ['$_facilityDurationHours']);
        baseTitle = courtName.isNotEmpty ? '$courtName ($hours)' : hours;
      }
      if (baseTitle.isNotEmpty) {
        return addonNames.isEmpty
            ? baseTitle
            : '$baseTitle + ${addonNames.join(', ')}';
      }
      return 'Servis Pilihan';
    }
    if (addonNames.isEmpty) return mainNames.join(', ');
    return '${mainNames.join(', ')} + ${addonNames.join(', ')}';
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

        final openStr = opHours['open_time'] as String?;
        final closeStr = opHours['close_time'] as String?;

        int openH = 9;
        int closeH = 22;

        if (openStr != null && openStr.contains(':')) {
          openH = int.tryParse(openStr.split(':')[0]) ?? 9;
        }
        if (closeStr != null && closeStr.contains(':')) {
          closeH = int.tryParse(closeStr.split(':')[0]) ?? 22;
        }
        _openTimeLabel = '${openH.toString().padLeft(2, '0')}:00';
        _closeTimeLabel = '${closeH.toString().padLeft(2, '0')}:00';

        List<String> dynamicTimes = [];
        if (closeH > openH) {
          for (int h = openH; h < closeH; h++) {
            dynamicTimes.add('$h:00');
          }
        } else if (closeH < openH) {
          for (int h = openH; h < 24; h++) {
            dynamicTimes.add('$h:00');
          }
          for (int h = 0; h < closeH; h++) {
            dynamicTimes.add('$h:00');
          }
        }

        if (dynamicTimes.isNotEmpty) {
          _times.clear();
          _times.addAll(dynamicTimes);
        }

        // Load real courts from business_settings.operating_hours['courts'] for Sports / Facility venues
        if (_bookingType == BookingType.facility) {
          final rawCourts = opHours['courts'];
          if (rawCourts is List) {
            final List<Map<String, String>> dbCourts = [];
            for (final item in rawCourts) {
              if (item is! Map) continue;
              final m = Map<String, dynamic>.from(item);
              if (m['is_active'] == false) continue;
              final name = (m['name'] ?? '').toString().trim();
              if (name.isEmpty) continue;
              final surface = (m['surface'] ?? '').toString().trim();
              final dayRate = (m['hourly_rate'] as num?)?.toDouble() ?? 0.0;
              final nightRate = (m['night_rate'] as num?)?.toDouble() ?? 0.0;
              final nightStart = (m['night_start_hour'] as num?)?.toInt() ?? 19;
              final maxPlayers = (m['max_players'] as num?)?.toInt() ?? (_isFutsalBooking ? 10 : 4);
              final isIndoor = m['is_indoor'] == true;
              final hasLed = m['has_led'] == true;
              final tags = <String>[
                if (surface.isNotEmpty) surface,
                if (isIndoor) 'Indoor',
                if (hasLed) 'LED',
              ];
              dbCourts.add({
                'id': (m['id'] ?? name).toString(),
                'name': name,
                'specialty': tags.join(' • '),
                'hourly_rate': dayRate > 0 ? _fmtMoney(dayRate) : '0',
                'night_rate': nightRate > 0 ? _fmtMoney(nightRate) : '0',
                'night_start_hour': '$nightStart',
                'max_players': '$maxPlayers',
                'rating': dayRate > 0 ? 'RM${_fmtMoney(dayRate)}/j' : '',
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
      final products = await Supabase.instance.client
          .from('business_products')
          .select('id, name, price, duration_minutes, item_type')
          .eq('shop_id', widget.shopId)
          .eq('is_active', true);

      if (products.isNotEmpty) {
        final services = products.where((p) => p['item_type'] == 'service').toList();
        final effective = services.isNotEmpty ? services : products;

        if (effective.isNotEmpty) {
          _servicesList = effective.take(40).map<Map<String, String>>((row) {
            final name = row['name']?.toString() ?? 'Servis';
            final priceVal = (row['price'] as num?)?.toDouble() ?? 0.0;
            final dur = (row['duration_minutes'] as num?)?.toInt() ?? 30;
            return {
              "id": row['id']?.toString() ?? '',
              "name": name,
              "price": "RM${_fmtMoney(priceVal)}",
              "time": "${dur}m",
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
              matchedInitial = true;
            }
          }
          if (hasBaseResourcePricing && !matchedInitial) {
            _selectedServices.clear();
          } else if (_selectedServices.isEmpty && _servicesList.isNotEmpty) {
            _selectedServices.add(0);
          }
        }
      }
    } catch (e) {
      debugPrint('Error fetching business_products in booking: $e');
    }

    // 3. Dapatkan staf sebenar dari team_members (hanya jika jenis service/barber/health/automotive/beauty/petService)
    if (_bookingType == BookingType.service ||
        _bookingType == BookingType.barber ||
        _bookingType == BookingType.health ||
        _bookingType == BookingType.beauty ||
        _bookingType == BookingType.petService ||
        _bookingType == BookingType.automotive) {
      try {
        final members = await Supabase.instance.client
            .from('team_members')
            .select('id, name, designation')
            .eq('business_id', widget.shopId)
            .eq('status', 'active');

        if (members.isNotEmpty) {
          final List<Map<String, String>> dbStaffs = [
            {
              "id": "any",
              "name": "Mana-mana Staf Bertugas",
              "specialty": "Giliran Slot Paling Cepat",
              "rating": "5.0",
              "image": "https://images.unsplash.com/photo-1503951914875-452162b0f3f1?q=80&w=400",
            }
          ];

          for (var m in members) {
            dbStaffs.add({
              "id": m['id']?.toString() ?? '',
              "name": m['name']?.toString() ?? 'Pakar',
              "specialty": m['designation']?.toString() ?? 'Staff Bertugas',
              "rating": "4.9",
              "image": "https://images.unsplash.com/photo-1534528741775-53994a69daeb?q=80&w=400",
            });
          }

          _staffs = dbStaffs;
        }
      } catch (e) {
        debugPrint('Error fetching team_members in booking: $e');
      }
    }

    if (mounted) {
      setState(() {
        if (_selectedTime.isNotEmpty) {
          final restoredIdx = _times.indexOf(_selectedTime);
          if (restoredIdx >= 0 && _isTimeValid(_times[restoredIdx], _selectedDateIndex)) {
            _selectedTimeIndex = restoredIdx;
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
    String initPhone = UserData.userPhone.value.trim();
    if (initPhone.isEmpty) {
      initPhone = currentUser?.phone ??
          (currentUser?.userMetadata?['phone'] as String?) ??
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
    }
    if (widget.initialTimeSlot != null && widget.initialTimeSlot!.trim().isNotEmpty) {
      final tIdx = _times.indexOf(widget.initialTimeSlot!.trim());
      if (tIdx >= 0) {
        _selectedTimeIndex = tIdx;
        _selectedTime = _times[tIdx];
      } else {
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
      String dbPhone = (row?['user_phone'] ?? '').toString().trim();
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
          dbPhone = (addr?['phone'] ?? '').toString().trim();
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor:
            isDark ? const Color(0xFF0C0C0C) : const Color(0xFFEEF3F9),
        body: SizedBox.expand(
          child: Stack(
            children: [
              // Ambient luminous gradient backdrop (light mode only — dark mode matches Ngam Business #0C0C0C)
              if (!isDark) ...[
                Positioned.fill(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFFF0F6FF),
                          Color(0xFFE9EFF8),
                          Color(0xFFF6F9FC),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: -90,
                  left: -80,
                  child: Container(
                    width: 340,
                    height: 340,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFF3B82F6).withValues(alpha: 0.16),
                          const Color(0xFF3B82F6).withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 160,
                  right: -90,
                  child: Container(
                    width: 280,
                    height: 280,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFF6366F1).withValues(alpha: 0.12),
                          const Color(0xFF6366F1).withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 60,
                  left: -60,
                  child: Container(
                    width: 260,
                    height: 260,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFF0EA5E9).withValues(alpha: 0.11),
                          const Color(0xFF0EA5E9).withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ],

              SafeArea(
                bottom: false,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          16,
                          72,
                          16,
                          _isSubmitted ? 40 : 120,
                        ),
                        child: _isSubmitted
                            ? _buildSuccessState(isDark)
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (widget.initialServiceName != null &&
                                      widget.initialServiceName!
                                          .trim()
                                          .isNotEmpty) ...[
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
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.2,
                                                color: isDark
                                                    ? Colors.white
                                                    : const Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  AnimatedSwitcher(
                                    duration:
                                        const Duration(milliseconds: 300),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: _buildCurrentStep(isDark, activeStaff),
                                  ),
                                ],
                              ),
                      ),
                    ),

                    // Sticky Frosted Bottom Action Bar
                    if (!_isSubmitted)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: _buildStickyBottomBar(isDark, activeStaff),
                      ),

                    // Top Floating Glass Breadcrumb Header (44px): Back + Stay > Add-ons > Confirm
                    Positioned(
                      top: 10,
                      left: 16,
                      right: 16,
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
                  ],
                ),
              ),
            ],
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
    Widget link(IconData icon, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: linkColor),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(color: linkColor, fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    if (!hasGallery) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: link(Icons.photo_library_outlined,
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
          final bool roomAvail = isStayRoomAvail(index);
          final staff = _staffs[index];
          final bool isSelected = index == _frontCardIndex;
          final String name = staff['name'] ?? '';
          final String specialty = staff['specialty'] ?? '';
          final bool showPricePill =
              _isFacilityBooking || (_isOvernightBooking && _hasDbRoomPricing);
          final String rating = staff['rating'] ?? (showPricePill ? '' : '5.0');
          final String imageUrl = staff['image'] ?? '';

          return GestureDetector(
            onTap: () {
              if (_frontCardIndex != index) {
                HapticFeedback.selectionClick();
                setState(() {
                  _frontCardIndex = index;
                  if (_isFacilityBooking) {
                    final mp = int.tryParse(staff['max_players'] ?? '');
                    if (mp != null && mp > 0) _paxCount = mp;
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
                              color: showPricePill
                                  ? _accentPrimary.withValues(alpha: isDark ? 0.2 : 0.12)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.05)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!showPricePill) ...[
                                  const Icon(
                                    Icons.star_rounded,
                                    color: Color(0xFFFBBF24),
                                    size: 13,
                                  ),
                                  const SizedBox(width: 3),
                                ],
                                Text(
                                  rating,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: showPricePill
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
                                            : const Color(0xFF0F172A)),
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
            ? 'RM$_totalPriceLabel • ${'booking.hours_unit'.tr(args: ['$_facilityDurationHours'])}'
            : 'RM$_totalPriceLabel • ~${_totalTime}m');

    final String buttonLabel = _currentStep == 0
        ? 'booking.continue_btn'.tr()
        : (_currentStep == 1
            ? 'booking.review_btn'.tr()
            : (_busy
                ? 'booking.submitting'.tr()
                : (_totalPrice == 0
                    ? 'booking.submit_free'.tr()
                    : 'booking.submit_paid'.tr(args: [_totalPriceLabel]))));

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

      var user = db.auth.currentUser;
      if (user == null) {
        if (!mounted) return;
        showGlassToast(context, 'stay_booking_extra.sign_in_to_book'.tr(), isError: true);
        Navigator.pushNamed(context, '/login');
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
              if (_isFacilityBooking) 'estimated_duration_mins': _totalTime,
              'phone': _customerPhoneCtrl.text.trim(),
            }
          };

      Map<String, dynamic>? hold;
      try {
        try {
          hold = await _insertBooking(basePayload(true));
        } on PostgrestException catch (e) {
          if (e.code == '23505') rethrow; // slot already taken (unique index)
          // e.g. customer_id FK for guest accounts → rely on metadata ownership
          hold = await _insertBooking(basePayload(false));
        }
      } on PostgrestException catch (e) {
        debugPrint('[BookingsView] hold failed: ${e.code} ${e.message}');
        if (!mounted) return;
        showGlassToast(
          context,
          e.code == '23505'
              ? (_isOvernightBooking
                  ? 'stay_hub.room_unavailable_dates'.tr()
                  : 'booking.slot_taken_choose_another'.tr())
              : 'booking.slot_reserve_failed'.tr(),
          isError: true,
        );
        if (e.code == '23505' && !_isOvernightBooking) {
          setState(() => _selectedTimeIndex = -1);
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

      if (_bookingType == BookingType.petHotel) {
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
        showGlassToast(context, "Sila pilih sekurang-kurangnya satu servis utama.", isError: true);
        return;
      }
      if (_bookingType == BookingType.petHotel) {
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
      setState(() => _currentStep++);
      _autoApplyVoucher();
      return;
    }

    // ───────── STEP 3: confirm & send to merchant ─────────
    final String finalCustomerName = _customerNameCtrl.text.trim();
    final String finalCustomerPhone = _customerPhoneCtrl.text.trim();
    if (finalCustomerName.length < 2) {
      showGlassToast(context, "Sila masukkan nama anda.", isError: true);
      return;
    }
    if (!_isValidPhone(finalCustomerPhone)) {
      showGlassToast(context, "Sila masukkan no. telefon yang sah supaya kedai boleh menghubungi anda.", isError: true);
      return;
    }
    if (_bookingType == BookingType.petHotel) {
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
    final currentUser = db.auth.currentUser;
    if (currentUser == null) {
      showGlassToast(context, "Sesi tamat. Sila log masuk semula.", isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    String combinedNotes = finalNotes;
    if (_hasAllergies) {
      combinedNotes = combinedNotes.isEmpty
          ? '[Perhatian: $_healthToggleTitle]'
          : '$combinedNotes | [Perhatian: $_healthToggleTitle]';
    }

    final String chosenPaymentType = _paymentMethods[_selectedPaymentIndex]["type"] as String;
    final String chosenPaymentName = (_paymentMethods[_selectedPaymentIndex]["nameKey"] as String).tr();

    if ((chosenPaymentType == "fpx" || chosenPaymentType == "card") && _totalPrice < 10.0) {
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
    final String? facilityEndTime = _isFacilityBooking
        ? _formatEndTime(targetTime, _totalTime >= 60 ? _totalTime : _facilityDurationHours * 60)
        : null;
    final String? facilityTimeRange =
        facilityEndTime != null ? '$targetTime – $facilityEndTime' : null;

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
      if (_bookingType == BookingType.petHotel && _petProfiles.isNotEmpty)
        _petProfiles.map((p) => p.toCompactSummary()).join(' | '),
      if (_bookingType == BookingType.hospitality && _stayVehiclePlateCtrl.text.trim().isNotEmpty)
        '${'stay_booking_extra.vehicle_plate_label'.tr()}: ${_stayVehiclePlateCtrl.text.trim().toUpperCase()}',
      if (_isFacilityBooking && facilityTimeRange != null)
        '$facilityTimeRange (${'booking.hours_unit'.tr(args: ['$_facilityDurationHours'])})',
      if (_bookingType != BookingType.petHotel && _industryDetailCtrl.text.trim().isNotEmpty)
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
      'addons_list': selectedAddonNames,
      'estimated_duration_mins': _totalTime,
      if (_isFacilityBooking) 'duration_hours': _facilityDurationHours,
      if (facilityEndTime != null) 'end_time': facilityEndTime,
      if (facilityTimeRange != null) 'time_range': facilityTimeRange,
      'payment_method': overrideMethodName ?? chosenPaymentName,
      'payment_type': overrideMethodType ?? chosenPaymentType,
      'payment_status': currentPayStatus,
      if (currentRef.isNotEmpty) 'transaction_ref': currentRef,
      'total_price': "RM$_totalPriceLabel",
      if (_selectedVoucher != null && (_selectedVoucher!['id']?.toString().isNotEmpty == true))
        'voucher_id': _selectedVoucher!['id'].toString(),
      if (_selectedVoucher != null) 'voucher_code': _selectedVoucher!['code'],
      if (_voucherDiscount > 0) 'discount_amount': _voucherDiscount,
      if (_voucherDiscount > 0) 'original_subtotal': "RM${_fmtMoney(_subtotal)}",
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
      if (_bookingType == BookingType.petHotel) ...{
        'pet_profiles': _petProfiles.map((p) => p.toJson()).toList(),
        'pet_emergency_contact': _petEmergencyPhoneCtrl.text.trim(),
        if (_petPreferredVetCtrl.text.trim().isNotEmpty)
          'pet_preferred_vet': _petPreferredVetCtrl.text.trim(),
        'pet_policy_agreed': _petPolicyAgreed,
      },
      if (_bookingType == BookingType.hospitality &&
          _stayVehiclePlateCtrl.text.trim().isNotEmpty)
        'stay_guest_vehicle_plate': _stayVehiclePlateCtrl.text.trim().toUpperCase(),
      if (_bookingType == BookingType.hospitality && _hasConfiguredHumanHouseRules)
        'stay_house_rules_agreed': _stayHouseRulesAgreed,
      if (checkOutDate != null)
        'check_out_date': StayAvailabilityHelper.formatIsoDate(checkOutDate),
      if (_bookingType != BookingType.petHotel && _industryDetailCtrl.text.trim().isNotEmpty)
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

    // Jika pembayaran dalam talian (DuitNow QR atau FPX / Kad), kemas kini rekod 'holding' dahulu
    // dengan harga sebenar, short_ref & payment_expires_at (10 minit) supaya pelayan CHIP boleh
    // mengesahkan harga tanpa menghantar notifikasi awal ke Ngam Business sebelum bayaran selesai,
    // serta muncul dalam Tempahan & Pesanan pelanggan sebagai "Menunggu Pembayaran"!
    if (chosenPaymentType != "cash" && _totalPrice > 0) {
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
          if (e.code == '23505') {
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
          if (e.code == '23505') {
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
            return;
          }
        } catch (e) {
          debugPrint('[BookingsView] pre-payment hold insert warning: $e');
        }
      }

      if (!mounted) return;
      final bool paid = await CustomerPaymentModal.show(
        context: context,
        amount: _totalPrice,
        orderTitle: 'Tempahan $combinedServiceTitle - $_resolvedShopName',
        shopName: _resolvedShopName,
        orderId: shortBookingId,
        customerName: finalCustomerName,
        customerEmail: Supabase.instance.client.auth.currentUser?.email,
        customerPhone: finalCustomerPhone,
        initialMethod: chosenPaymentType,
        holdDurationSeconds: 600,
        voucherCode: _selectedVoucher != null ? _selectedVoucher!['code']?.toString() : null,
        discountAmount: _voucherDiscount > 0 ? _voucherDiscount : null,
        onPaymentSuccess: (method, ref) async {
          final lowerM = method.trim().toLowerCase();
          if (lowerM.contains('cash') || lowerM.contains('tunai')) {
            paymentStatus = 'unpaid';
            resolvedPayMethodType = 'cash';
            resolvedPayMethodName = 'booking.pay_counter_title'.tr();
          } else {
            paymentStatus = 'paid';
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
        if (dbPayStatus == 'paid') {
          confirmedByWebhook = true;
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
                  time: targetTime,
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
        paymentStatus = 'paid';
        if (mounted) {
          showGlassToast(context, 'payment_modal.already_paid_detected'.tr());
        }
      } else if (paymentStatus != 'unpaid') {
        paymentStatus = 'paid';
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
        if (paymentStatus == 'paid' && oldHold != null && !oldHold.startsWith('local_')) {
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
            showGlassToast(
              context,
              e.code == '23505'
                  ? (_isOvernightBooking
                      ? 'stay_hub.room_unavailable_dates'.tr()
                      : 'booking.slot_taken_choose_another'.tr())
                  : 'booking.slot_reserve_failed'.tr(),
              isError: true,
            );
            if (e.code == '23505') {
              setState(() {
                _currentStep = 0;
                if (!_isOvernightBooking) _selectedTimeIndex = -1;
              });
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
  }) {
    final borderRadius = BorderRadius.circular(14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label,
            style: TextStyle(
              color: isDark ? Colors.white60 : const Color(0xFF64748B),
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
            filled: true,
            fillColor: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.black.withValues(alpha: 0.035),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 14, right: 10),
              child: HugeIcon(
                icon: icon,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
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
                  final bool isPast =
                      pureThis.isBefore(pureNow) || pureThis.isAfter(maxDate);

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: isPast
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedCalendarDate = thisDate;
                              final targetString =
                                  _selectedCalendarDate.toIso8601String().substring(0, 10);
                              _selectedDateIndex = _dates.indexWhere((d) =>
                                  d['fullDate']!.substring(0, 10) ==
                                  targetString);
                              if (_selectedDateIndex == -1) {
                                _selectedDateIndex = 0;
                              }
                              _selectedTimeIndex = -1;
                              _selectedTime = '';
                              _clampDurationForDate(_selectedDateIndex);
                            });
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

        // 3b. Match Duration Selector (1-4 Hours) for Futsal & Sports Courts
        if (_isFacilityBooking) ...[
          _buildCourtDurationSelector(isDark),
          const SizedBox(height: 18),
        ],

        // 4. Hourly Time Slot Picker (non-overnight only; overnight check-in/out is integrated in the calendar card above)
        if (!_isOvernightBooking)
        // 4. Unified Available Time Card (matches Match Duration card template)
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
                  if (_isFacilityBooking) ...[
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
        if (_isTimeFirstFacilityMode) ...[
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
            children: [1, 2, 3, 4].map((hours) {
              final bool active = _facilityDurationHours == hours;
              final bool canFitAnySlot = _times.any(
                (t) => _canFitDurationFrom(t, _selectedDateIndex, durationHours: hours),
              );
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: hours < 4 ? 7 : 0),
                  child: GestureDetector(
                    onTap: !canFitAnySlot
                        ? null
                        : () {
                            if (_facilityDurationHours == hours) return;
                            HapticFeedback.selectionClick();
                            bool clearedLateSlot = false;
                            setState(() {
                              _facilityDurationHours = hours;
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
                          'booking.hours_unit'.tr(args: ['$hours']),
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
                                if ((court['role'] ?? '').isNotEmpty) ...[
                                  const SizedBox(height: 1),
                                  Text(
                                    court['role']!,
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
    return Column(
      key: const ValueKey(1),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_servicesList.isNotEmpty) ...[
          Text(
            isStayAddonsMode ? _addonsTitle : _mainServiceTitle,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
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
          ],
          const SizedBox(height: 10),
          ...List.generate(
            _servicesList.length,
            (index) => _buildSelectionTile(
              _servicesList[index],
              index,
              isDark,
              _selectedServices,
              false,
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
        if (_servicesList.isNotEmpty || _addonsList.isNotEmpty)
          const SizedBox(height: 18),
        if (_bookingType == BookingType.petHotel) ...[
          PetStayIntakeForm(
            pets: _petProfiles,
            maxPets: ((int.tryParse(_selectedRoomMap?['max_guests'] ?? '4') ?? 4) *
                    _stayRoomsCount)
                .clamp(1, 20),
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
                  '${staff["name"]!} • ${'booking.court_rental_line'.tr(args: ['$_facilityDurationHours'])}',
                  'RM${_fmtMoney(_calculateSelectedCourtTotal())}',
                  isDark,
                ),
              if (_isOvernightBooking && _hasDbRoomPricing)
                _buildReceiptRow(
                  '${staff["name"]!} • ${'booking.room_stay_line'.tr(args: ['$_nightsCount'])}',
                  'RM${_fmtMoney(_calculateSelectedRoomTotal())}',
                  isDark,
                ),
              ..._selectedServices.where((i) => i >= 0 && i < _servicesList.length).map((i) {
                final int mult = _serviceMultiplier(i);
                final double unitPrice =
                    _parseMoney(_servicesList[i]["price"]!);
                final String title = mult > 1
                    ? '${_servicesList[i]["name"]!} (x$mult)'
                    : _servicesList[i]["name"]!;
                final String priceStr = mult > 1
                    ? 'RM${_fmtMoney(unitPrice * mult)}'
                    : _servicesList[i]["price"]!;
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
                          ? 'booking.hours_unit_full'.tr(args: ['${(_totalTime / 60).ceil()}'])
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
              ),
              const SizedBox(height: 12),
              _buildPremiumInput(
                isDark: isDark,
                label: "booking.phone_label".tr(),
                hint: "booking.phone_hint".tr(),
                icon: HugeIcons.strokeRoundedCall02,
                controller: _customerPhoneCtrl,
                keyboardType: TextInputType.phone,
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
                  _bookingType == BookingType.service ||
                  _bookingType == BookingType.petService) ...[
                const SizedBox(height: 12),
                _buildPremiumInput(
                  isDark: isDark,
                  label: _bookingType == BookingType.petService
                      ? "booking.pet_detail_label".tr()
                      : (_bookingType == BookingType.automotive
                          ? "booking.vehicle_label".tr()
                          : "booking.address_label".tr()),
                  hint: _bookingType == BookingType.petService
                      ? "booking.pet_detail_hint".tr()
                      : (_bookingType == BookingType.automotive
                          ? "booking.vehicle_hint".tr()
                          : "booking.address_hint".tr()),
                  icon: _bookingType == BookingType.petService
                      ? HugeIcons.strokeRoundedSparkles
                      : (_bookingType == BookingType.automotive
                          ? HugeIcons.strokeRoundedCar01
                          : HugeIcons.strokeRoundedLocation01),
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
        const SizedBox(height: 16),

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
                if (_totalPrice < 10.0 &&
                    _selectedPaymentIndex < _paymentMethods.length &&
                    (_paymentMethods[_selectedPaymentIndex]["type"] == "fpx" || _paymentMethods[_selectedPaymentIndex]["type"] == "card")) {
                  _selectedPaymentIndex = 0;
                }
                final String pType = (_paymentMethods[i]["type"] ?? '').toString();
                final bool isFpx = pType == "fpx" || pType == "card";
                final bool isFpxDisabled = isFpx && _totalPrice < 10.0;
                final bool isSel = _selectedPaymentIndex == i && !isFpxDisabled;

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
                  opacity: isFpxDisabled ? 0.45 : 1.0,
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
                                  color: isFpxDisabled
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
                                            color: isFpxDisabled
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
                              color: isFpxDisabled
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

        const SizedBox(height: 16),

        _buildGlassBox(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              if (_voucherDiscount > 0) ...[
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
                    "booking.grand_total".tr(),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                    ),
                  ),
                  Text(
                    "RM$_totalPriceLabel",
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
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
                          time: _effectiveTargetTime,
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            if (isMultiSelect) {
              if (isSelected) {
                stateSet.remove(index);
              } else {
                stateSet.add(index);
              }
            } else {
              stateSet.clear();
              stateSet.add(index);
            }
          });
          _refreshBookingVoucher();
        },
        child: _buildGlassBox(
          isDark: isDark,
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          fillColor: isSelected
              ? const Color(0xFF2563EB).withValues(alpha: isDark ? 0.20 : 0.12)
              : null,
          borderColor: isSelected ? const Color(0xFF3B82F6) : null,
          child: Row(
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
                    ? const Color(0xFF3B82F6)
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
                    if ((item["time"] ?? '').isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item["time"]!,
                        style: TextStyle(
                          fontSize: 11.5,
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
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF3B82F6).withValues(alpha: 0.18)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.05)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  item["price"]!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isSelected
                        ? const Color(0xFF3B82F6)
                        : (isDark ? Colors.white : const Color(0xFF0F172A)),
                  ),
                ),
              ),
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
