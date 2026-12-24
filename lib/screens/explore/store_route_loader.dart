import 'package:easy_localization/easy_localization.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'business_store_view.dart';
import 'bookings_view.dart';

// =============================================================================
// StoreRouteLoader
// Dynamic deep-link and QR route resolver for Ngam Customer app.
// Handles URL pattern: /store/<business_id>?table=<table_number>&promo=<promo>
// and /book/<business_id> (direct booking link)
// =============================================================================

class StoreRouteLoader extends StatefulWidget {
  final String businessId;
  final String? tableNumber;
  final String? promoCode;
  final bool autoShowPromoPopup;
  final bool openBookingDirectly;
  final DateTime? stayCheckIn;
  final int? stayNights;
  final int? stayGuests;

  const StoreRouteLoader({
    super.key,
    required this.businessId,
    this.tableNumber,
    this.promoCode,
    this.autoShowPromoPopup = true,
    this.openBookingDirectly = false,
    this.stayCheckIn,
    this.stayNights,
    this.stayGuests,
  });

  @override
  State<StoreRouteLoader> createState() => _StoreRouteLoaderState();
}

class _StoreRouteLoaderState extends State<StoreRouteLoader> {
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _shopData;

  @override
  void initState() {
    super.initState();
    _fetchShopDetails();
  }

  Future<void> _fetchShopDetails() async {
    final rawId = widget.businessId.trim();
    if (rawId.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'ID Kedai tidak sah atau tiada.';
        });
      }
      return;
    }

    try {
      // 1. Query businesses table by handle, UUID id, or business_name
      final cleanHandle = rawId.replaceAll('@', '').trim().toLowerCase();

      // First try matching business_handle directly
      Map<String, dynamic>? res = await Supabase.instance.client
          .from('businesses')
          .select()
          .eq('business_handle', cleanHandle)
          .maybeSingle();

      // If not found and rawId matches UUID format, search by id
      if (res == null) {
        final isUuid = RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(rawId);
        if (isUuid) {
          res = await Supabase.instance.client
              .from('businesses')
              .select()
              .eq('id', rawId)
              .maybeSingle();
        }
      }

      // If still not found, try exact business_name match (without loose wildcards to prevent matching wrong shops)
      res ??= await Supabase.instance.client
          .from('businesses')
          .select()
          .ilike('business_name', cleanHandle)
          .maybeSingle();

      // If still not found and handle had hyphens, try replacing hyphens with spaces for exact name
      if (res == null && cleanHandle.contains('-')) {
        final nameWithSpaces = cleanHandle.replaceAll('-', ' ');
        res = await Supabase.instance.client
            .from('businesses')
            .select()
            .ilike('business_name', nameWithSpaces)
            .maybeSingle();
      }

      // If still not found, check if rawId is a voucher code
      if (res == null) {
        try {
          final vRes = await Supabase.instance.client
              .from('vouchers')
              .select('business_id, code')
              .ilike('code', cleanHandle)
              .maybeSingle();
          if (vRes != null && vRes['business_id'] != null) {
            res = await Supabase.instance.client
                .from('businesses')
                .select()
                .eq('id', vRes['business_id'])
                .maybeSingle();
          }
        } catch (_) {}
      }

      if (res == null) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMessage = 'Kedai tidak dijumpai dalam pangkalan data.';
          });
        }
        return;
      }

      final Map<String, dynamic> row = Map<String, dynamic>.from(res);
      final currentUid = Supabase.instance.client.auth.currentUser?.id;
      final isOwner = currentUid != null &&
          row['owner_user_id']?.toString() == currentUid;
      if (row['is_published'] != true && !isOwner) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMessage = 'store_coming_soon.desc'.tr();
          });
        }
        return;
      }
      final bId = row['id']?.toString() ?? '';

      // 2. Fetch business_settings for operating hours
      Map<String, dynamic>? opHours;
      try {
        final settingsRes = await Supabase.instance.client
            .from('business_settings')
            .select('operating_hours')
            .eq('business_id', bId)
            .maybeSingle();
        if (settingsRes != null && settingsRes['operating_hours'] is Map) {
          opHours = Map<String, dynamic>.from(settingsRes['operating_hours']);
        }
      } catch (_) {}

      int parsedOpenHour = 9;
      int parsedOpenMin = 0;
      int parsedCloseHour = 22;
      int parsedCloseMin = 0;

      if (opHours != null) {
        final openStr = opHours['open_time'] as String?;
        final closeStr = opHours['close_time'] as String?;
        if (openStr != null && openStr.contains(':')) {
          final parts = openStr.split(':');
          parsedOpenHour = int.tryParse(parts[0]) ?? 9;
          parsedOpenMin = int.tryParse(parts[1]) ?? 0;
        }
        if (closeStr != null && closeStr.contains(':')) {
          final parts = closeStr.split(':');
          parsedCloseHour = int.tryParse(parts[0]) ?? 22;
          parsedCloseMin = int.tryParse(parts[1]) ?? 0;
        }
      }

      final formattedShop = <String, dynamic>{
        'id': row['id'],
        'name': row['business_name'] ?? 'Peniaga Ngam',
        'business_name': row['business_name'] ?? 'Peniaga Ngam',
        'category': row['business_industry'] ?? 'fnb',
        'location': LatLng(
          (row['latitude'] as num?)?.toDouble() ?? 3.1390,
          (row['longitude'] as num?)?.toDouble() ?? 101.6869,
        ),
        'image': (row['business_logo_url'] as String?)?.isNotEmpty == true
            ? row['business_logo_url']
            : '',
        'business_logo_url': (row['business_logo_url'] as String?)?.isNotEmpty == true
            ? row['business_logo_url']
            : '',
        'cover': (row['business_cover_url'] as String?)?.isNotEmpty == true
            ? row['business_cover_url']
            : '',
        'business_cover_url': (row['business_cover_url'] as String?)?.isNotEmpty == true
            ? row['business_cover_url']
            : '',
        'phone': row['business_phone'] ?? '',
        'address': row['address_line'] ?? row['business_city'] ?? '',
        'openHour': parsedOpenHour,
        'openMinute': parsedOpenMin,
        'closeHour': parsedCloseHour,
        'closeMinute': parsedCloseMin,
        'operating_hours': opHours,
        'rating': (row['rating_average'] as num?)?.toDouble() ?? 4.8,
        'reviews': (row['total_reviews'] as num?)?.toInt() ?? 0,
        'services': ['Dine In', 'Takeaway', 'Pesanan Meja'],
      };

      if (mounted) {
        setState(() {
          _shopData = formattedShop;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Ralat memuatkan maklumat kedai: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: const Color(0xFF0C0C0C),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/splash.png',
                width: 140,
                height: 140,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 20),
              const Text(
                'Membuka Kedai...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (widget.tableNumber != null && widget.tableNumber!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Pesanan Meja #${widget.tableNumber}',
                  style: const TextStyle(
                    color: Color(0xFF00E676),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Color(0xFF2196F3),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null || _shopData == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0C0C0C),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const HugeIcon(
                    icon: HugeIcons.strokeRoundedStore01,
                    color: Colors.redAccent,
                    size: 44,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Kedai Tidak Ditemui',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _errorMessage ?? 'Kedai yang diimbas tidak wujud.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 28),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2196F3),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    Navigator.pushReplacementNamed(context, '/customer-home');
                  },
                  icon: const HugeIcon(icon: HugeIcons.strokeRoundedHome01, size: 20),
                  label: Text('booking.back_to_home'.tr()),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (widget.openBookingDirectly && _shopData != null) {
      final shop = _shopData!;
      return BookingsView(
        shopId: (shop['id'] ?? widget.businessId).toString(),
        shopName: (shop['name'] ?? shop['business_name'] ?? '').toString(),
        category: (shop['category'] ?? shop['business_type'] ?? 'Service').toString(),
        shopImage: (shop['image'] ?? shop['cover'] ?? shop['business_logo_url'] ?? '').toString(),
        initialCheckIn: widget.stayCheckIn,
        initialNights: widget.stayNights,
        initialPax: widget.stayGuests,
      );
    }

    return BusinessStoreView(
      shop: _shopData!,
      tableNumber: widget.tableNumber,
      promoCode: widget.promoCode,
      autoShowPromoPopup: widget.autoShowPromoPopup,
      stayCheckIn: widget.stayCheckIn,
      stayNights: widget.stayNights,
      stayGuests: widget.stayGuests,
    );
  }
}
