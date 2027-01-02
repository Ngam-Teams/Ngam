import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/ngam_skeleton_shimmer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:hugeicons/hugeicons.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/pet_stay_intake.dart';
import '../../utils/stay_availability_helper.dart';
import '../../utils/stay_display_helper.dart';
import '../../utils/stay_profile_config.dart';
import '../../widgets/draggable_pill_track.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/ngam_switch.dart';
import '../../widgets/stay_date_range_picker_sheet.dart';
import '../explore/business_store_view.dart';
import '../shared/saved_screen.dart';

/// Smart Title-Case formatter for Malaysian place names (e.g. "pulau pinang" -> "Pulau Pinang", "kl" -> "KL").
String _formatStayPlaceName(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (cleaned.isEmpty) return '';
  const acronyms = {'kl', 'jb', 'kk', 'klcc', 'klia', 'pj', 'usj', 'pd', 'kb', 'kt'};
  const smallWords = {'di', 'ke', 'dan', 'of', 'the', 'at', 'in'};
  final words = cleaned.split(' ');
  return List.generate(words.length, (i) {
    final w = words[i];
    final lower = w.toLowerCase();
    if (acronyms.contains(lower)) return lower.toUpperCase();
    if (i > 0 && smallWords.contains(lower)) return lower;
    return lower[0].toUpperCase() + lower.substring(1);
  }).join(' ');
}

const List<Map<String, String>> _kPopularMyStayPlaces = [
  {'name': 'Pulau Pinang', 'sub': 'Pulau Pinang, Malaysia', 'lat': '5.4141', 'lng': '100.3288'},
  {'name': 'Langkawi', 'sub': 'Kedah, Malaysia', 'lat': '6.3500', 'lng': '99.8000'},
  {'name': 'Cameron Highlands', 'sub': 'Pahang, Malaysia', 'lat': '4.4721', 'lng': '101.3801'},
  {'name': 'Melaka', 'sub': 'Melaka, Malaysia', 'lat': '2.1896', 'lng': '102.2501'},
  {'name': 'Port Dickson', 'sub': 'Negeri Sembilan, Malaysia', 'lat': '2.5225', 'lng': '101.7963'},
  {'name': 'Kuala Lumpur', 'sub': 'Wilayah Persekutuan, Malaysia', 'lat': '3.1390', 'lng': '101.6869'},
  {'name': 'Ipoh', 'sub': 'Perak, Malaysia', 'lat': '4.5975', 'lng': '101.0901'},
  {'name': 'Taiping', 'sub': 'Perak, Malaysia', 'lat': '4.8519', 'lng': '100.7417'},
  {'name': 'Kundasang', 'sub': 'Sabah, Malaysia', 'lat': '5.9844', 'lng': '116.5764'},
  {'name': 'Desaru', 'sub': 'Johor, Malaysia', 'lat': '1.5453', 'lng': '104.2624'},
  {'name': 'Janda Baik', 'sub': 'Pahang, Malaysia', 'lat': '3.3304', 'lng': '101.8602'},
  {'name': 'Cherating', 'sub': 'Pahang, Malaysia', 'lat': '4.1257', 'lng': '103.3935'},
];

/// ============================================================================
/// StayDiscoveryHubScreen — Clean Ngam Stay Search Landing Page
/// ============================================================================
class StayDiscoveryHubScreen extends StatefulWidget {
  final String? initialCategoryFilter;
  const StayDiscoveryHubScreen({super.key, this.initialCategoryFilter});

  @override
  State<StayDiscoveryHubScreen> createState() => _StayDiscoveryHubScreenState();
}

class _StayDiscoveryHubScreenState extends State<StayDiscoveryHubScreen> {
  final TextEditingController _locationCtrl = TextEditingController();
  final FocusNode _locationFocusNode = FocusNode();
  bool _isSearchMode = false;
  bool _isSuggestLoading = false;
  Timer? _suggestDebounce;
  List<Map<String, String>> _placeSuggestions = [];

  late DateTime _checkIn;
  int _nights = 1;
  int _guests = 2;
  int _roomsCount = 1;
  bool _isPetMode = false;
  String _selectedPetSpecies = 'all';

  bool _isLocating = false;
  bool _nearMeActive = false;
  double? _userLat;
  double? _userLng;
  double? _selectedDestLat;
  double? _selectedDestLng;
  List<Map<String, dynamic>> _hotStays = [];
  List<Map<String, dynamic>> _stayVouchers = [];
  int _highlightsLoadToken = 0;

  DateTime get _checkOut => _checkIn.add(Duration(days: _nights));

  Color get _hubAccent =>
      _isPetMode ? const Color(0xFFF59E0B) : const Color(0xFF8B5CF6);
  Color get _hubAccentDark =>
      _isPetMode ? const Color(0xFFD97706) : const Color(0xFF7C3AED);
  Color get _hubAccentSoft =>
      _isPetMode ? const Color(0xFFFDE68A) : const Color(0xFFC4B5FD);

  @override
  void initState() {
    super.initState();
    _isPetMode = (widget.initialCategoryFilter ?? '').trim().toLowerCase() == 'pet_hotel';
    if (_isPetMode) {
      _guests = 1;
    }
    final now = DateTime.now();
    _checkIn = DateTime(now.year, now.month, now.day);
    _placeSuggestions = List.of(_kPopularMyStayPlaces);
    _locationFocusNode.addListener(_onLocationFocusChanged);
    _loadDiscoverHighlights();
  }

  void _onLocationFocusChanged() {
    if (!mounted) return;
    if (_locationFocusNode.hasFocus && !_isSearchMode) {
      setState(() => _isSearchMode = true);
    }
  }

  void _exitSearchMode() {
    _locationFocusNode.unfocus();
    if (mounted && _isSearchMode) {
      setState(() => _isSearchMode = false);
    }
  }

  void _onSearchQueryChanged(String value) {
    _selectedDestLat = null;
    _selectedDestLng = null;
    if (_nearMeActive) {
      setState(() => _nearMeActive = false);
    }
    final q = value.trim();
    _suggestDebounce?.cancel();
    if (q.isEmpty) {
      setState(() {
        _isSuggestLoading = false;
        _placeSuggestions = List.of(_kPopularMyStayPlaces);
      });
      return;
    }
    // Instant local match first
    final lower = q.toLowerCase();
    final localMatches = _kPopularMyStayPlaces
        .where((p) =>
            p['name']!.toLowerCase().contains(lower) ||
            p['sub']!.toLowerCase().contains(lower))
        .toList();
    setState(() {
      _placeSuggestions = localMatches;
      _isSuggestLoading = true;
    });
    _suggestDebounce = Timer(const Duration(milliseconds: 280), () {
      _fetchNominatimSuggestions(q, localMatches);
    });
  }

  Future<void> _fetchNominatimSuggestions(
    String query,
    List<Map<String, String>> localMatches,
  ) async {
    try {
      final seen = <String>{};
      final merged = <Map<String, String>>[];
      for (final l in localMatches) {
        if (seen.add(l['name']!.toLowerCase())) merged.add(l);
      }

      // 1. Photon (Komoot) — fast prefix autocomplete while typing (e.g. "chang" -> "Changkat Jering")
      try {
        final photonUri = Uri.parse(
          'https://photon.komoot.io/api/'
          '?q=${Uri.encodeComponent(query)}&limit=8&lat=4.2105&lon=101.9758',
        );
        final pResp = await http
            .get(photonUri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 3));
        if (!mounted || _locationCtrl.text.trim() != query) return;
        if (pResp.statusCode == 200) {
          final decoded = jsonDecode(pResp.body);
          final features = decoded is Map ? decoded['features'] : null;
          if (features is List) {
            for (final f in features) {
              if (f is! Map) continue;
              final props = f['properties'] is Map ? f['properties'] as Map : const {};
              final cc = (props['countrycode'] ?? '').toString().toUpperCase();
              if (cc.isNotEmpty && cc != 'MY') continue;
              final primary = (props['name'] ??
                      props['city'] ??
                      props['town'] ??
                      props['village'] ??
                      props['county'] ??
                      props['state'] ??
                      '')
                  .toString()
                  .trim();
              if (primary.isEmpty) continue;
              final cleanName = _formatStayPlaceName(primary);
              if (!seen.add(cleanName.toLowerCase())) continue;
              final subParts = [
                props['city'],
                props['county'],
                props['state'],
              ]
                  .map((e) => (e ?? '').toString().trim())
                  .where((e) => e.isNotEmpty && e.toLowerCase() != cleanName.toLowerCase())
                  .toSet()
                  .toList();
              final geom = f['geometry'] is Map ? f['geometry'] as Map : const {};
              final coords = geom['coordinates'] is List ? geom['coordinates'] as List : const [];
              final sLng = coords.length >= 2 ? coords[0]?.toString() : null;
              final sLat = coords.length >= 2 ? coords[1]?.toString() : null;
              merged.add({
                'name': cleanName,
                'sub': subParts.join(', '),
                if (sLat != null && sLng != null) 'lat': sLat,
                if (sLat != null && sLng != null) 'lng': sLng,
              });
              if (merged.length >= 6) break;
            }
          }
        }
      } catch (_) {}

      // 2. Fallback to Nominatim if Photon returned fewer than 2 results
      if (merged.length < 2) {
        final uri = Uri.parse(
          'https://nominatim.openstreetmap.org/search'
          '?q=${Uri.encodeComponent(query)}&format=json&addressdetails=1&limit=6&countrycodes=my',
        );
        final resp = await http
            .get(
              uri,
              headers: kIsWeb
                  ? const {'Accept': 'application/json'}
                  : const {'Accept': 'application/json', 'User-Agent': 'NgamApp/1.0'},
            )
            .timeout(const Duration(seconds: 4));
        if (!mounted || _locationCtrl.text.trim() != query) return;
        if (resp.statusCode == 200) {
          final raw = jsonDecode(resp.body);
          if (raw is List) {
            for (final item in raw) {
              if (item is! Map) continue;
              final addr = item['address'] is Map ? item['address'] as Map : const {};
              final primary = (item['name'] ??
                      addr['town'] ??
                      addr['city'] ??
                      addr['village'] ??
                      addr['suburb'] ??
                      addr['state'] ??
                      '')
                  .toString()
                  .trim();
              if (primary.isEmpty) continue;
              final cleanName = _formatStayPlaceName(primary);
              if (!seen.add(cleanName.toLowerCase())) continue;
              final sub = (item['display_name'] ?? '').toString().trim();
              final sLat = item['lat']?.toString();
              final sLng = item['lon']?.toString();
              merged.add({
                'name': cleanName,
                'sub': sub,
                if (sLat != null && sLng != null) 'lat': sLat,
                if (sLat != null && sLng != null) 'lng': sLng,
              });
            }
          }
        }
      }

      if (!mounted || _locationCtrl.text.trim() != query) return;
      setState(() {
        _placeSuggestions = merged;
        _isSuggestLoading = false;
      });
      return;
    } catch (_) {}
    if (mounted) setState(() => _isSuggestLoading = false);
  }

  void _selectSuggestion(Map<String, String> item) {
    final name = item['name'] ?? '';
    _locationCtrl.text = name;
    _locationCtrl.selection = TextSelection.fromPosition(TextPosition(offset: name.length));
    final lat = double.tryParse(item['lat'] ?? '');
    final lng = double.tryParse(item['lng'] ?? '');
    setState(() {
      _nearMeActive = false;
      _isSearchMode = false;
      _selectedDestLat = (lat != null && lat != 0) ? lat : null;
      _selectedDestLng = (lng != null && lng != 0) ? lng : null;
    });
    _locationFocusNode.unfocus();
  }

  Future<void> _loadDiscoverHighlights() async {
    final int loadToken = ++_highlightsLoadToken;
    final bool forPetMode = _isPetMode;
    try {
      final client = Supabase.instance.client;
      final bizRows = await client
          .from('businesses')
          .select('*')
          .eq('status', 'active')
          .eq('is_published', true);
      if (!mounted || loadToken != _highlightsLoadToken || _isPetMode != forPetMode) {
        return;
      }
      final candidateStays = (bizRows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((b) {
                final p = StayProfileConfig.resolve(
                  businessType: (b['business_type'] ?? '').toString(),
                  categoryGroup: (b['category_group'] ?? '').toString(),
                  bookingMode: (b['booking_mode'] ?? '').toString(),
                  industry: (b['business_industry'] ?? '').toString(),
                );
                if (p == null) return false;
                return forPetMode
                    ? p.kind == StayKind.petHotel
                    : p.kind != StayKind.petHotel;
              })
          .toList();
      // Pastikan hanya premis yang sudah ada sekurang-kurangnya 1 bilik aktif dipaparkan
      final Set<String> configuredIds = {};
      if (candidateStays.isNotEmpty) {
        try {
          final cIds = candidateStays.map((b) => b['id'].toString()).toList();
          final sRows = await client
              .from('business_settings')
              .select('business_id, operating_hours')
              .inFilter('business_id', cIds);
          if (!mounted || loadToken != _highlightsLoadToken || _isPetMode != forPetMode) {
            return;
          }
          for (final sr in (sRows as List).whereType<Map>()) {
            final oh = sr['operating_hours'];
            if (oh is Map && oh['rooms'] is List) {
              final hasActive = (oh['rooms'] as List)
                  .whereType<Map>()
                  .any((r) => r['is_active'] != false && (r['name'] ?? '').toString().trim().isNotEmpty);
              if (hasActive) configuredIds.add(sr['business_id'].toString());
            }
          }
        } catch (_) {}
      }
      final allConfiguredStays = candidateStays
          .where((b) => configuredIds.contains(b['id'].toString()))
          .toList();
      final stays = allConfiguredStays.take(8).toList();
      final Map<String, String> bizNameById = {
        for (final b in allConfiguredStays)
          b['id'].toString(): (b['business_name'] ?? '').toString().trim(),
      };
      List<Map<String, dynamic>> vouchers = [];
      if (allConfiguredStays.isNotEmpty) {
        try {
          final ids = allConfiguredStays.map((b) => b['id'].toString()).toList();
          final vRows = await client
              .from('vouchers')
              .select('id, code, title, discount_type, discount_value, business_id, start_date, end_date, times_used, total_usage_limit')
              .inFilter('business_id', ids)
              .eq('is_active', true);
          if (!mounted || loadToken != _highlightsLoadToken || _isPetMode != forPetMode) {
            return;
          }
          final nowUtc = DateTime.now().toUtc();
          vouchers = (vRows as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((v) {
                final sRaw = v['start_date']?.toString().trim() ?? '';
                final eRaw = v['end_date']?.toString().trim() ?? '';
                if (sRaw.isNotEmpty) {
                  final sDt = DateTime.tryParse(sRaw)?.toUtc();
                  if (sDt != null && nowUtc.isBefore(sDt)) return false;
                }
                if (eRaw.isNotEmpty) {
                  final eDt = DateTime.tryParse(eRaw)?.toUtc();
                  if (eDt != null && nowUtc.isAfter(eDt)) return false;
                }
                final limit = (v['total_usage_limit'] as num?)?.toInt();
                final used = (v['times_used'] as num?)?.toInt() ?? 0;
                if (limit != null && limit > 0 && used >= limit) return false;
                return true;
              })
              .map((v) => {
                    ...v,
                    '_business_name': bizNameById[v['business_id']?.toString() ?? ''] ?? '',
                  })
              .take(8)
              .toList();
        } catch (_) {}
      }
      if (!mounted || loadToken != _highlightsLoadToken || _isPetMode != forPetMode) {
        return;
      }
      setState(() {
        _hotStays = stays;
        _stayVouchers = vouchers;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _locationFocusNode.removeListener(_onLocationFocusChanged);
    _locationFocusNode.dispose();
    _locationCtrl.dispose();
    super.dispose();
  }

  Future<void> _activateNearMe() async {
    if (_isLocating) return;
    HapticFeedback.selectionClick();
    setState(() => _isLocating = true);
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          showGlassToast(context, 'stay_hub.location_denied'.tr(), isError: true);
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      setState(() {
        _userLat = pos.latitude;
        _userLng = pos.longitude;
        _nearMeActive = true;
        _locationCtrl.text = 'stay_hub.near_me'.tr();
      });
    } catch (_) {
      if (mounted) {
        showGlassToast(context, 'stay_hub.location_denied'.tr(), isError: true);
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  Future<void> _openDatesSheet() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _hubAccent;
    final accentDark = _hubAccentDark;
    final accentSoft = _hubAccentSoft;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF131624).withValues(alpha: 0.84)
                  : Colors.white.withValues(alpha: 0.90),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border(
                top: BorderSide(
                  color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.6),
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  StayScrollableCalendarCard(
                    checkIn: _checkIn,
                    checkOut: _checkOut,
                    weekdayRate: 0,
                    weekendRate: 0,
                    checkInTime: '15:00',
                    checkOutTime: '12:00',
                    accentColor: accent,
                    accentSecondary: accentDark,
                    accentSoft: accentSoft,
                    showAvailabilityBadge: false,
                    onRangeChanged: (res) {
                      setState(() {
                        _checkIn = res.checkIn;
                        _nights = res.nights;
                      });
                      Navigator.of(ctx).pop();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openGuestsRoomsSheet() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _hubAccent;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF131624).withValues(alpha: 0.84)
                    : Colors.white.withValues(alpha: 0.90),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.6),
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 18),
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    _stepperRow(
                      label: _isPetMode
                          ? 'stay_hub.pet_pets_label'.tr()
                          : 'stay_hub.guests_label'.tr(),
                      value: _guests,
                      min: 1,
                      max: 20,
                      textPrimary: textPrimary,
                      accent: accent,
                      onChanged: (v) {
                        setState(() => _guests = v);
                        setModal(() {});
                      },
                    ),
                    const SizedBox(height: 10),
                    _stepperRow(
                      label: _isPetMode
                          ? 'stay_hub.pet_cabins_label'.tr()
                          : 'stay_hub.rooms_label'.tr(),
                      value: _roomsCount,
                      min: 1,
                      max: 10,
                      textPrimary: textPrimary,
                      accent: accent,
                      onChanged: (v) {
                        setState(() => _roomsCount = v);
                        setModal(() {});
                      },
                    ),
                    const SizedBox(height: 20),
                    GestureDetector(
                      onTap: () => Navigator.of(ctx).pop(),
                      child: Container(
                        width: double.infinity,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          'stay_hub.done_btn'.tr(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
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
        ),
      ),
    );
  }

  Widget _stepperRow({
    required String label,
    required int value,
    required int min,
    required int max,
    required Color textPrimary,
    required Color accent,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        IconButton(
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedRemoveCircle,
            color: value > min ? accent : accent.withValues(alpha: 0.3),
            size: 22,
          ),
        ),
        SizedBox(
          width: 28,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        IconButton(
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedAddCircle,
            color: value < max ? accent : accent.withValues(alpha: 0.3),
            size: 22,
          ),
        ),
      ],
    );
  }

  void _openResults() {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final query = _nearMeActive ? '' : _locationCtrl.text.trim();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StayResultsScreen(
          initialQuery: query,
          checkIn: _checkIn,
          nights: _nights,
          guests: _guests,
          roomsCount: _roomsCount,
          nearMe: _nearMeActive,
          userLat: _userLat,
          userLng: _userLng,
          initialDestLat: _nearMeActive ? null : _selectedDestLat,
          initialDestLng: _nearMeActive ? null : _selectedDestLng,
          initialType: _isPetMode
              ? 'pet_hotel'
              : (widget.initialCategoryFilter == 'pet_hotel'
                  ? 'all'
                  : (widget.initialCategoryFilter ?? 'all')),
          initialPetSpecies: _isPetMode ? _selectedPetSpecies : 'all',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final surface = isDark ? const Color(0xFF131624) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final accent = _hubAccent;
    final accentDark = _hubAccentDark;

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final Widget topBarRow = _isSearchMode
        ? Row(
            children: [
              GlassNavButton(
                icon: HugeIcons.strokeRoundedArrowLeft01,
                isDark: isDark,
                size: 44,
                iconSize: 20,
                onTap: _exitSearchMode,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(100),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.white.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.15)
                              : Colors.black.withValues(alpha: 0.08),
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedSearch01,
                            color: textSecondary,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _locationCtrl,
                              focusNode: _locationFocusNode,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              onChanged: _onSearchQueryChanged,
                              onSubmitted: (_) {
                                _exitSearchMode();
                                _openResults();
                              },
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                              decoration: InputDecoration(
                                hintText: _isPetMode
                                    ? 'stay_hub.pet_where_hint'.tr()
                                    : 'stay_hub.where_hint'.tr(),
                                hintStyle: TextStyle(
                                  color: textSecondary,
                                  fontSize: 13,
                                ),
                                filled: false,
                                fillColor: Colors.transparent,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                errorBorder: InputBorder.none,
                                focusedErrorBorder: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                          if (_locationCtrl.text.isNotEmpty)
                            GestureDetector(
                              onTap: () {
                                _locationCtrl.clear();
                                _onSearchQueryChanged('');
                              },
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedCancel01,
                                size: 18,
                                color: textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          )
        : Row(
            children: [
              GlassNavButton.back(
                context: context,
                isDark: isDark,
                size: 44,
                iconSize: 20,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 196),
                    child: _buildStayModeSwitcher(isDark),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              GlassNavButton(
                icon: HugeIcons.strokeRoundedFavourite,
                isDark: isDark,
                size: 44,
                iconSize: 19,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SavedScreen(),
                  ),
                ),
              ),
            ],
          );

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Edge-to-edge scrollable content that flows cleanly underneath the floating glass header
          if (!_isSearchMode)
            Positioned.fill(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  topInset + 72,
                  16,
                  28 + bottomInset,
                ),
                child: Column(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: Image.asset(
                        _isPetMode
                            ? 'assets/icons/clay/pet_hotel_clay_hero.png'
                            : 'assets/icons/clay/stay_clay_hero.png',
                        key: ValueKey<bool>(_isPetMode),
                        height: 245,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Ngam-styled Search Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: isDark
                              ? [
                                  _isPetMode
                                      ? const Color(0xFF241B10)
                                      : const Color(0xFF1A1730),
                                  const Color(0xFF121524),
                                ]
                              : [
                                  Colors.white,
                                  _isPetMode
                                      ? const Color(0xFFFFFBEB)
                                      : const Color(0xFFF5F3FF),
                                ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(
                          color: accent.withValues(alpha: isDark ? 0.35 : 0.22),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
                            blurRadius: 28,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Location Field + Near me Pill Button (matching Simpan pill style)
                          Container(
                            height: 50,
                            padding: const EdgeInsets.only(left: 16, right: 5),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : Colors.black.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: _nearMeActive ? accent : borderColor,
                              ),
                            ),
                            child: Row(
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedLocation01,
                                  color: accent,
                                  size: 18,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      setState(() => _isSearchMode = true);
                                      Future.microtask(() => _locationFocusNode.requestFocus());
                                    },
                                    child: AbsorbPointer(
                                      child: TextField(
                                        controller: _locationCtrl,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        decoration: InputDecoration(
                                          hintText: _isPetMode
                                              ? 'stay_hub.pet_where_hint'.tr()
                                              : 'stay_hub.where_hint'.tr(),
                                          hintStyle: TextStyle(
                                            color: textSecondary,
                                            fontSize: 13,
                                          ),
                                          filled: false,
                                          fillColor: Colors.transparent,
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          contentPadding: EdgeInsets.zero,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: _activateNearMe,
                                  child: Container(
                                    height: 40,
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    decoration: BoxDecoration(
                                      color: accent,
                                      borderRadius: BorderRadius.circular(100),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_isLocating)
                                          const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        else
                                          const HugeIcon(
                                            icon: HugeIcons.strokeRoundedNavigation03,
                                            color: Colors.white,
                                            size: 14,
                                          ),
                                        const SizedBox(width: 5),
                                        Text(
                                          'stay_hub.near_me'.tr(),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),

                          // 2. Dates + Guests/Rooms (or Pets/Cabins in Pet Hotel mode)
                          Row(
                            children: [
                              Expanded(
                                flex: 6,
                                child: GestureDetector(
                                  onTap: _openDatesSheet,
                                  child: Container(
                                    height: 46,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(alpha: 0.04),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: borderColor),
                                    ),
                                    child: Row(
                                      children: [
                                        HugeIcon(
                                          icon: HugeIcons.strokeRoundedCalendar03,
                                          color: accent,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            '${DateFormat('d MMM').format(_checkIn)} - ${DateFormat('d MMM').format(_checkOut)} ($_nights${'stay_hub.night_short'.tr()})',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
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
                                  onTap: _openGuestsRoomsSheet,
                                  child: Container(
                                    height: 46,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(alpha: 0.04),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: borderColor),
                                    ),
                                    child: Row(
                                      children: [
                                        HugeIcon(
                                          icon: _isPetMode
                                              ? HugeIcons.strokeRoundedSparkles
                                              : HugeIcons.strokeRoundedUserGroup,
                                          color: accent,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            _isPetMode
                                                ? '${'stay_hub.pets_short_hub'.tr(args: ['$_guests'])} · ${'stay_booking_extra.cabins_count_badge'.tr(args: ['$_roomsCount'])}'
                                                : 'stay_hub.guests_rooms_summary'
                                                    .tr(args: ['$_guests', '$_roomsCount']),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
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
                          if (_isPetMode) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 34,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                children: [
                                  'all',
                                  ...PetProfileEntry.speciesOptions.where((s) => s != 'other'),
                                ].map((sp) {
                                  final active = _selectedPetSpecies == sp;
                                  final label = sp == 'all'
                                      ? 'stay_hub.pet_species_all'.tr()
                                      : 'pet_stay.species_$sp'.tr();
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 7),
                                    child: GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        setState(() => _selectedPetSpecies = sp);
                                      },
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 180),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: active
                                              ? accent
                                              : (isDark
                                                  ? Colors.white.withValues(alpha: 0.06)
                                                  : Colors.black.withValues(alpha: 0.045)),
                                          borderRadius: BorderRadius.circular(100),
                                          border: Border.all(
                                            color: active ? accent : borderColor,
                                          ),
                                        ),
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            color: active ? Colors.white : textPrimary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),

                          // 3. Find Now CTA (Ngam native font + HugeIcon)
                          GestureDetector(
                            onTap: _openResults,
                            child: Container(
                              width: double.infinity,
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [accent, accentDark],
                                ),
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.32),
                                    blurRadius: 14,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedSearch01,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _isPetMode
                                        ? 'stay_hub.pet_search_btn'.tr()
                                        : 'stay_hub.find_now_cta'.tr(),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_stayVouchers.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          HugeIcon(icon: HugeIcons.strokeRoundedTicket02, color: accent, size: 17),
                          const SizedBox(width: 7),
                          Text(
                            _isPetMode
                                ? 'stay_hub.pet_vouchers_title'.tr()
                                : 'stay_hub.vouchers_title'.tr(),
                            style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 92,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _stayVouchers.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 10),
                          itemBuilder: (_, idx) {
                            final v = _stayVouchers[idx];
                            final code = (v['code'] ?? '').toString();
                            final title = (v['title'] ?? code).toString();
                            final bizName = (v['_business_name'] ?? '').toString().trim();
                            final val = (v['discount_value'] as num?)?.toDouble() ?? 0;
                            final isPct = (v['discount_type'] ?? '').toString().toLowerCase().contains('percent');
                            final badge = isPct ? '${val.toInt()}% OFF' : 'RM${val.toInt()} OFF';
                            return GestureDetector(
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: code));
                                showGlassToast(context, 'stay_hub.voucher_copied'.tr(args: [code]));
                              },
                              child: Container(
                                width: 204,
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [accent.withValues(alpha: isDark ? 0.22 : 0.12), surface],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: accent,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                                        ),
                                        const Spacer(),
                                        Text(code, style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
                                    ),
                                    if (bizName.isNotEmpty)
                                      Text(
                                        bizName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: textSecondary, fontSize: 10.5, fontWeight: FontWeight.w600),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (_hotStays.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          const HugeIcon(icon: HugeIcons.strokeRoundedFire, color: Color(0xFFF97316), size: 17),
                          const SizedBox(width: 7),
                          Text(
                            _isPetMode
                                ? 'stay_hub.pet_hot_stays_title'.tr()
                                : 'stay_hub.hot_stays_title'.tr(),
                            style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 164,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _hotStays.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (_, idx) {
                            final biz = _hotStays[idx];
                            final name = (biz['business_name'] ?? '').toString().trim();
                            final city = (biz['business_city'] ?? biz['state'] ?? '').toString().trim();
                            final img = (biz['business_cover_url']?.toString().trim().isNotEmpty == true)
                                ? biz['business_cover_url'].toString().trim()
                                : (biz['business_logo_url'] ?? '').toString().trim();
                            return GestureDetector(
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => BusinessStoreView(
                                    shop: biz,
                                    stayCheckIn: _checkIn,
                                    stayNights: _nights,
                                    stayGuests: _guests,
                                    initialRoomsCount: _roomsCount,
                                  ),
                                ),
                              ),
                              child: Container(
                                width: 172,
                                decoration: BoxDecoration(
                                  color: surface,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: borderColor),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      height: 102,
                                      width: double.infinity,
                                      child: img.isNotEmpty
                                          ? NgamNetworkImage(imageUrl: img, fit: BoxFit.cover, cacheWidth: 360)
                                          : Container(
                                              color: accent.withValues(alpha: 0.14),
                                              child: const Center(
                                                child: HugeIcon(
                                                  icon: HugeIcons.strokeRoundedHotel01,
                                                  color: Colors.white54,
                                                  size: 26,
                                                ),
                                              ),
                                            ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
                                          ),
                                          if (city.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              city,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: textSecondary, fontSize: 11),
                                            ),
                                          ],
                                        ],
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
                  ],
                ),
              ),
            ),

          // Subtle top gradient fade so scrolling content flows smoothly behind the floating glass header
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Container(
                height: topInset + 66,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      bg.withValues(alpha: 0.72),
                      bg.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Floating Glass Top Bar (+ Maps-style Autocomplete Dropdown when Search Mode is active)
          Positioned(
            top: topInset + 10,
            left: 16,
            right: 16,
            bottom: _isSearchMode ? bottomInset : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                topBarRow,
                if (_isSearchMode && _placeSuggestions.isNotEmpty)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                          child: Container(
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF141827).withValues(alpha: 0.94)
                                  : Colors.white.withValues(alpha: 0.96),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: borderColor),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_locationCtrl.text.trim().isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                    child: Text(
                                      'stay_hub.popular_destinations'.tr(),
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                Flexible(
                                  child: ListView.separated(
                                    shrinkWrap: true,
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    itemCount: _placeSuggestions.length,
                                    separatorBuilder: (_, __) => Divider(
                                      height: 1,
                                      indent: 58,
                                      color: borderColor,
                                    ),
                                    itemBuilder: (_, idx) {
                                      final item = _placeSuggestions[idx];
                                      return ListTile(
                                        dense: true,
                                        leading: Container(
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.white.withValues(alpha: 0.06)
                                                : Colors.black.withValues(alpha: 0.04),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Center(
                                            child: HugeIcon(
                                              icon: HugeIcons.strokeRoundedLocation01,
                                              color: textSecondary,
                                              size: 16,
                                            ),
                                          ),
                                        ),
                                        title: Text(
                                          item['name'] ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        subtitle: (item['sub'] ?? '').isNotEmpty
                                            ? Text(
                                                item['sub']!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: textSecondary,
                                                  fontSize: 11.5,
                                                ),
                                              )
                                            : null,
                                        onTap: () => _selectSuggestion(item),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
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

  Widget _buildStayModeSwitcher(bool isDark) {
    final inactiveTextColor =
        isDark ? Colors.white.withValues(alpha: 0.78) : const Color(0xFF475569);

    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 100.0),
      settings: LiquidGlassSettings(
        thickness: 0.1,
        blur: 12.0,
        glassColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.75),
        lightIntensity: isDark ? 0.3 : 1.0,
        ambientStrength: isDark ? 0.15 : 0.4,
        saturation: 1.0,
      ),
      child: Container(
        height: 44.0,
        width: double.infinity,
        padding: const EdgeInsets.all(3.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(100.0),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.15)
                : Colors.black.withValues(alpha: 0.08),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: DraggablePillTrack(
          count: 2,
          selectedIndex: _isPetMode ? 1 : 0,
          duration: const Duration(milliseconds: 300),
          onChanged: (idx) {
            final toPet = idx == 1;
            if (toPet == _isPetMode) return;
            setState(() {
              _isPetMode = toPet;
              _guests = toPet ? 1 : (_guests < 2 ? 2 : _guests);
              _hotStays = [];
              _stayVouchers = [];
            });
            _loadDiscoverHighlights();
          },
          pillBuilder: (context, isDragging, activeIdx) {
            final pillColor = activeIdx == 1
                ? const Color(0xFFF97316)
                : const Color(0xFF8B5CF6);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: pillColor,
                borderRadius: BorderRadius.circular(50.0),
                boxShadow: [
                  BoxShadow(
                    color: pillColor.withValues(
                      alpha: isDark ? 0.40 : 0.28,
                    ),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
            );
          },
          childBuilder: (context, activeIdx) => Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (!_isPetMode) return;
                    HapticFeedback.selectionClick();
                    setState(() {
                      _isPetMode = false;
                      if (_guests < 2) _guests = 2;
                      _hotStays = [];
                      _stayVouchers = [];
                    });
                    _loadDiscoverHighlights();
                  },
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          style: TextStyle(
                            color: activeIdx == 0
                                ? Colors.white
                                : inactiveTextColor,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                          child: Text('stay_hub.mode_human_stay'.tr()),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_isPetMode) return;
                    HapticFeedback.selectionClick();
                    setState(() {
                      _isPetMode = true;
                      _guests = 1;
                      _hotStays = [];
                      _stayVouchers = [];
                    });
                    _loadDiscoverHighlights();
                  },
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          style: TextStyle(
                            color: activeIdx == 1
                                ? Colors.white
                                : inactiveTextColor,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                          child: Text('stay_hub.mode_pet_hotel'.tr()),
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
    );
  }
}

/// ============================================================================
/// StayResultsScreen — Dedicated Search Results Page with Sort, Filter & Compact Cards
/// ============================================================================
class StayResultsScreen extends StatefulWidget {
  final String initialQuery;
  final DateTime checkIn;
  final int nights;
  final int guests;
  final int roomsCount;
  final bool nearMe;
  final double? userLat;
  final double? userLng;
  final double? initialDestLat;
  final double? initialDestLng;
  final String initialType;
  final String initialPetSpecies;

  const StayResultsScreen({
    super.key,
    required this.initialQuery,
    required this.checkIn,
    required this.nights,
    required this.guests,
    required this.roomsCount,
    this.nearMe = false,
    this.userLat,
    this.userLng,
    this.initialDestLat,
    this.initialDestLng,
    this.initialType = 'all',
    this.initialPetSpecies = 'all',
  });

  @override
  State<StayResultsScreen> createState() => _StayResultsScreenState();
}

class _StayUnitCandidate {
  final Map<String, dynamic> business;
  final Map<String, dynamic> room;
  final StayProfileConfig profile;
  final Map<String, dynamic> stayPolicies;
  final Map<String, dynamic> petPolicies;
  final int activeRoomTypesCount;
  final List<Map<String, dynamic>> propertyGallery;

  const _StayUnitCandidate({
    required this.business,
    required this.room,
    required this.profile,
    this.stayPolicies = const {},
    this.petPolicies = const {},
    this.activeRoomTypesCount = 1,
    this.propertyGallery = const [],
  });
}

class _StayResultsScreenState extends State<StayResultsScreen> {
  bool _isLoading = true;
  String _selectedType = 'all';
  String _selectedPetSpecies = 'all';
  final Set<String> _selectedPetAmenities = <String>{};
  String _sortBy = 'recommended'; // recommended, price_low, price_high, nearest
  bool _availableOnly = false;

  bool get _isPetResultsMode =>
      widget.initialType == 'pet_hotel' || _selectedType == 'pet_hotel';

  Color get _resultsAccent =>
      _isPetResultsMode ? const Color(0xFFF59E0B) : const Color(0xFF8B5CF6);

  double? _destLat;
  double? _destLng;
  String _destLabel = '';

  List<_StayUnitCandidate> _allUnits = [];
  List<Map<String, dynamic>> _activeBookings = [];

  DateTime get _checkOut => widget.checkIn.add(Duration(days: widget.nights));

  @override
  void initState() {
    super.initState();
    _selectedType = widget.initialType;
    _selectedPetSpecies = widget.initialPetSpecies.trim().isEmpty
        ? 'all'
        : widget.initialPetSpecies.trim().toLowerCase();
    _destLat = widget.initialDestLat;
    _destLng = widget.initialDestLng;
    if (_destLat != null && _destLng != null && widget.initialQuery.trim().isNotEmpty) {
      _destLabel = _formatStayPlaceName(widget.initialQuery);
    }
    if (widget.nearMe && widget.userLat != null && widget.userLng != null) {
      _sortBy = 'nearest';
    }
    _loadStayInventory();
  }

  Future<void> _geocodeDestination(String rawQuery) async {
    if (_destLat != null && _destLng != null) return;
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return;
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/search'
        '?q=${Uri.encodeComponent(trimmed)}&format=json&addressdetails=1&limit=1&countrycodes=my',
      );
      final resp = await http
          .get(
            uri,
            headers: kIsWeb
                ? const {'Accept': 'application/json'}
                : const {'Accept': 'application/json', 'User-Agent': 'NgamApp/1.0'},
          )
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return;
      final list = jsonDecode(resp.body);
      if (list is! List || list.isEmpty) return;
      final first = list.first;
      if (first is! Map) return;
      final lat = double.tryParse((first['lat'] ?? '').toString());
      final lng = double.tryParse((first['lon'] ?? '').toString());
      if (lat == null || lng == null) return;
      final addr = first['address'] is Map ? first['address'] as Map : const {};
      final rawPlaceName = (addr['town'] ??
              addr['city'] ??
              addr['village'] ??
              addr['suburb'] ??
              addr['municipality'] ??
              addr['county'] ??
              addr['state'] ??
              first['name'] ??
              '')
          .toString()
          .trim();
      _destLat = lat;
      _destLng = lng;
      _destLabel = rawPlaceName.isNotEmpty
          ? _formatStayPlaceName(rawPlaceName)
          : 'stay_hub.city_centre'.tr();
    } catch (_) {
      // Fallback silently to text/fuzzy matching
    }
  }

  bool _isStayBusiness(Map<String, dynamic> biz) {
    final profile = StayProfileConfig.resolve(
      businessType: (biz['business_type'] ?? '').toString(),
      categoryGroup: (biz['category_group'] ?? '').toString(),
      bookingMode: (biz['booking_mode'] ?? '').toString(),
      industry: (biz['business_industry'] ?? '').toString(),
    );
    if (profile == null) return false;
    if (widget.initialType == 'pet_hotel') {
      return profile.kind == StayKind.petHotel;
    }
    if (profile.kind == StayKind.petHotel) return false;
    return true;
  }

  Future<void> _loadStayInventory() async {
    if (mounted) setState(() => _isLoading = true);
    const readTimeout = Duration(seconds: 8);
    try {
      final client = Supabase.instance.client;
      final geocodeFuture = widget.initialQuery.trim().isNotEmpty
          ? _geocodeDestination(widget.initialQuery)
          : Future<void>.value();
      final bizRows = await client
          .from('businesses')
          .select('*')
          .eq('status', 'active')
          .eq('is_published', true)
          .timeout(readTimeout);

      final stayBusinesses = (bizRows as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where(_isStayBusiness)
          .toList();

      if (stayBusinesses.isEmpty) {
        await geocodeFuture;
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
      List<Map<String, dynamic>> bookings = [];
      final Map<String, List<double>> ratingsByBiz = {};

      // Run settings, booked slots, reviews, and geocode in parallel instead of 4 sequential waterfalls
      await Future.wait([
        geocodeFuture,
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
          } catch (_) {}
        }(),
        () async {
          try {
            final rpcLists = await Future.wait(
              bizIds.map((bid) async {
                try {
                  final bRows = await client.rpc(
                    'get_booked_slots',
                    params: {'p_business_id': bid},
                  ).timeout(readTimeout);
                  return (bRows as List? ?? const [])
                      .whereType<Map>()
                      .map((e) {
                        final row = Map<String, dynamic>.from(e);
                        final meta = row['booking_metadata'] is Map
                            ? Map<String, dynamic>.from(row['booking_metadata'] as Map)
                            : const <String, dynamic>{};
                        return {
                          ...row,
                          'business_id': bid,
                          'staff_id': (meta['room_id'] ?? row['staff_id'] ?? '').toString(),
                          'service_name': (meta['room_name'] ?? meta['provider_name'] ?? '').toString(),
                          'end_date': (meta['check_out_date'] ?? '').toString(),
                          'duration_nights': (meta['nights_count'] as num?)?.toInt() ?? 1,
                        };
                      })
                      .where((b) {
                        final st = (b['status'] ?? '').toString().toLowerCase();
                        return st != 'cancelled' && st != 'rejected' && st != 'no_show';
                      })
                      .toList();
                } catch (_) {
                  return <Map<String, dynamic>>[];
                }
              }),
            );
            bookings = rpcLists.expand((x) => x).toList();
          } catch (_) {}
        }(),
        () async {
          try {
            final rRows = await client
                .from('reviews')
                .select('business_id, rating')
                .inFilter('business_id', bizIds)
                .timeout(readTimeout);
            for (final row in (rRows as List).whereType<Map>()) {
              final bid = row['business_id']?.toString() ?? '';
              final rVal = (row['rating'] as num?)?.toDouble();
              if (bid.isNotEmpty && rVal != null && rVal > 0) {
                ratingsByBiz.putIfAbsent(bid, () => []).add(rVal);
              }
            }
          } catch (_) {}
        }(),
      ]);

      for (final biz in stayBusinesses) {
        final bid = biz['id'].toString();
        final list = ratingsByBiz[bid];
        if (list != null && list.isNotEmpty) {
          final avg = list.reduce((a, b) => a + b) / list.length;
          biz['_avg_rating'] = avg;
          biz['_review_count'] = list.length;
        } else {
          final fallbackRating = (biz['rating_average'] as num?)?.toDouble() ??
              (biz['rating'] as num?)?.toDouble() ??
              (biz['average_rating'] as num?)?.toDouble() ??
              0.0;
          final fallbackCount = (biz['total_reviews'] as num?)?.toInt() ??
              (biz['review_count'] as num?)?.toInt() ??
              0;
          biz['_avg_rating'] = fallbackRating;
          biz['_review_count'] = fallbackCount;
        }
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
        final policies = (oh is Map && oh['stay_policies'] is Map)
            ? Map<String, dynamic>.from(oh['stay_policies'] as Map)
            : const <String, dynamic>{};
        final petPolicies = (oh is Map && oh['pet_policies'] is Map)
            ? Map<String, dynamic>.from(oh['pet_policies'] as Map)
            : const <String, dynamic>{};
        final propertyGallery = (oh is Map && oh['property_gallery'] is List)
            ? (oh['property_gallery'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        final activeRoomMaps = rawRooms
            .whereType<Map>()
            .map((r) => Map<String, dynamic>.from(r))
            .where((room) => room['is_active'] != false)
            .toList();
        for (final room in activeRoomMaps) {
          units.add(_StayUnitCandidate(
            business: biz,
            room: room,
            profile: profile,
            stayPolicies: policies,
            petPolicies: petPolicies,
            activeRoomTypesCount: activeRoomMaps.length,
            propertyGallery: propertyGallery,
          ));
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
      debugPrint('[StaySearchResults] _loadStayInventory error: $e');
    } finally {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  int _remainingUnitsForCandidate(_StayUnitCandidate item) {
    final bid = item.business['id'].toString();
    final bizBookings = _activeBookings
        .where((b) => b['business_id']?.toString() == bid)
        .toList();
    return StayAvailabilityHelper.remainingUnitsForRange(
      item.room,
      widget.checkIn,
      widget.nights,
      bizBookings,
    );
  }

  bool _isUnitAvailable(_StayUnitCandidate item) {
    return _remainingUnitsForCandidate(item) >= widget.roomsCount;
  }

  double? _parseCoord(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString().trim());
  }

  double? _distanceKm(Map<String, dynamic> biz) {
    final refLat = _destLat ?? widget.userLat;
    final refLng = _destLng ?? widget.userLng;
    if (refLat == null || refLng == null) return null;
    final lat = _parseCoord(biz['latitude']);
    final lng = _parseCoord(biz['longitude']);
    if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) return null;
    const r = 6371.0;
    final dLat = (lat - refLat) * math.pi / 180;
    final dLng = (lng - refLng) * math.pi / 180;
    final a = (math.sin(dLat / 2) * math.sin(dLat / 2) +
            math.cos(refLat * math.pi / 180) *
                math.cos(lat * math.pi / 180) *
                math.sin(dLng / 2) *
                math.sin(dLng / 2))
        .clamp(0.0, 1.0);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static int _levenshtein(String s, String t) {
    if (s == t) return 0;
    if (s.isEmpty) return t.length;
    if (t.isEmpty) return s.length;
    final v0 = List<int>.generate(t.length + 1, (i) => i);
    final v1 = List<int>.filled(t.length + 1, 0);
    for (int i = 0; i < s.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < t.length; j++) {
        final cost = s.codeUnitAt(i) == t.codeUnitAt(j) ? 0 : 1;
        v1[j + 1] = math.min(
          math.min(v1[j] + 1, v0[j + 1] + 1),
          v0[j] + cost,
        );
      }
      for (int j = 0; j <= t.length; j++) {
        v0[j] = v1[j];
      }
    }
    return v0[t.length];
  }

  static double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;
    final maxLen = math.max(a.length, b.length);
    return 1.0 - (_levenshtein(a, b) / maxLen);
  }

  /// Returns 0.0..1.0 fuzzy match score between query and property fields.
  /// Allows minor typos (e.g. "homstay muhamad" -> "Homestay Muhammad", "taipng" -> "Taiping").
  double _fuzzyTextScore(String q, List<String> fields) {
    final hay = fields.join(' ').trim();
    if (hay.isEmpty) return 0.0;
    if (hay.contains(q)) return 1.0;

    final qTokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (qTokens.isEmpty) return 0.0;

    // Check if all query words appear as substrings
    if (qTokens.every((t) => hay.contains(t))) return 0.95;

    // Whole-field similarity (e.g. full hotel name or city name with typos)
    double bestWhole = 0.0;
    for (final f in fields) {
      if (f.isEmpty) continue;
      final s = _similarity(q, f);
      if (s > bestWhole) bestWhole = s;
    }

    // Token-by-token best fuzzy similarity
    final hayTokens = hay
        .split(RegExp(r'[\s,\-/\.]+'))
        .where((t) => t.length >= 2)
        .toList();
    if (hayTokens.isEmpty) return bestWhole;

    double tokenScoreSum = 0.0;
    for (final qt in qTokens) {
      double bestTok = 0.0;
      for (final ht in hayTokens) {
        if (ht.contains(qt) || (qt.length >= 4 && qt.contains(ht))) {
          bestTok = 1.0;
          break;
        }
        final sim = _similarity(qt, ht);
        if (sim > bestTok) bestTok = sim;
      }
      tokenScoreSum += bestTok;
    }
    final avgTokenSim = tokenScoreSum / qTokens.length;
    return math.max(bestWhole, avgTokenSim);
  }

  double _totalPriceForStay(Map<String, dynamic> room) {
    return StayAvailabilityHelper.calculateStayTotal(
      room,
      widget.checkIn,
      widget.nights,
      roomsCount: widget.roomsCount,
    );
  }

  double _sortablePrice(Map<String, dynamic> room, {bool lowFirst = true}) {
    final p = (room['night_rate'] as num?)?.toDouble() ??
        double.tryParse((room['night_rate'] ?? '').toString()) ??
        0.0;
    if (p <= 0) return lowFirst ? 999999999.0 : -1.0;
    return p;
  }

  String _fmtMoney(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  static const List<double> _destinationRadiusTiersKm = [40.0, 80.0, 150.0, 300.0];

  List<String> _acceptedSpeciesFor(_StayUnitCandidate item) {
    final rawRoom = item.room['accepted_species'];
    if (rawRoom is List && rawRoom.isNotEmpty) {
      return rawRoom
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final rawPol = item.petPolicies['accepted_species'];
    if (rawPol is List && rawPol.isNotEmpty) {
      return rawPol
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const <String>[];
  }

  List<(_StayUnitCandidate, bool)> get _filteredResults {
    final q = widget.initialQuery.trim().toLowerCase();
    final Map<String, double> matchScoreByBiz = {};

    // Pre-filter by type, pet species/amenities, guest capacity & availability flag
    final List<(_StayUnitCandidate, bool)> baseCandidates = [];
    for (final item in _allUnits) {
      if (_selectedType == 'homestay' && item.profile.kind != StayKind.homestay) continue;
      if (_selectedType == 'chalet' && item.profile.kind != StayKind.chalet) continue;
      if (_selectedType == 'glamping' && item.profile.kind != StayKind.glamping) continue;
      if (_selectedType == 'hotel' && item.profile.kind != StayKind.hotel) continue;
      if (_selectedType == 'resort' && item.profile.kind != StayKind.resort) continue;
      if (_selectedType == 'roomstay' && item.profile.kind != StayKind.roomstay) continue;
      if (_selectedType == 'pet_hotel' && item.profile.kind != StayKind.petHotel) continue;

      if (_isPetResultsMode && _selectedPetSpecies != 'all') {
        final accepted = _acceptedSpeciesFor(item);
        // Only filter out when the property/enclosure explicitly restricts species and does not include the selected one
        if (accepted.isNotEmpty && !accepted.contains(_selectedPetSpecies)) {
          continue;
        }
      }
      if (_isPetResultsMode && _selectedPetAmenities.isNotEmpty) {
        final roomAmenities = (item.room['amenities'] is List)
            ? (item.room['amenities'] as List)
                .map((e) => e.toString().trim().toLowerCase())
                .toSet()
            : const <String>{};
        if (!_selectedPetAmenities.every(roomAmenities.contains)) continue;
      }

      final maxG = (item.room['max_guests'] as num?)?.toInt() ?? 2;
      if (maxG * widget.roomsCount < widget.guests) continue;

      final avail = _isUnitAvailable(item);
      if (_availableOnly && !avail) continue;
      baseCandidates.add((item, avail));
    }

    List<(_StayUnitCandidate, bool)> out = [];
    if (q.isEmpty) {
      out = baseCandidates;
    } else {
      final hasDestGeo = _destLat != null && _destLng != null;
      final tiers = hasDestGeo ? _destinationRadiusTiersKm : const [40.0];

      for (final radiusKm in tiers) {
        final List<(_StayUnitCandidate, bool)> tierOut = [];
        for (final entry in baseCandidates) {
          final item = entry.$1;
          final fields = [
            item.business['business_name'],
            item.business['business_city'],
            item.business['state'],
            item.business['address_line'],
            item.room['name'],
          ].map((e) => (e ?? '').toString().toLowerCase().trim()).toList();

          final textScore = _fuzzyTextScore(q, fields);
          final distFromDest = hasDestGeo ? _distanceKm(item.business) : null;
          final withinRadius = distFromDest != null && distFromDest <= radiusKm;

          if (textScore < 0.65 && !withinRadius) continue;

          final bid = item.business['id'].toString();
          final prev = matchScoreByBiz[bid] ?? 0.0;
          if (textScore > prev) matchScoreByBiz[bid] = textScore;
          tierOut.add(entry);
        }
        if (tierOut.isNotEmpty) {
          out = tierOut;
          break;
        }
      }
    }

    // Group 1 card per property (best available & lowest valid price)
    final Map<String, (_StayUnitCandidate, bool)> grouped = {};
    for (final entry in out) {
      final bid = entry.$1.business['id'].toString();
      final existing = grouped[bid];
      if (existing == null) {
        grouped[bid] = entry;
      } else {
        final exAvail = existing.$2;
        final curAvail = entry.$2;
        final exPrice = _sortablePrice(existing.$1.room, lowFirst: true);
        final curPrice = _sortablePrice(entry.$1.room, lowFirst: true);
        if ((!exAvail && curAvail) || (exAvail == curAvail && curPrice < exPrice)) {
          grouped[bid] = entry;
        }
      }
    }

    final list = grouped.values.toList();
    list.sort((a, b) {
      if (_sortBy == 'price_low') {
        return _sortablePrice(a.$1.room, lowFirst: true)
            .compareTo(_sortablePrice(b.$1.room, lowFirst: true));
      }
      if (_sortBy == 'price_high') {
        return _sortablePrice(b.$1.room, lowFirst: false)
            .compareTo(_sortablePrice(a.$1.room, lowFirst: false));
      }
      if (_sortBy == 'highest_rated') {
        final ra = (a.$1.business['rating'] as num?)?.toDouble() ?? 0.0;
        final rb = (b.$1.business['rating'] as num?)?.toDouble() ?? 0.0;
        if ((ra - rb).abs() > 0.01) return rb.compareTo(ra);
      }
      if (_sortBy == 'nearest') {
        final da = _distanceKm(a.$1.business) ?? 999999;
        final db = _distanceKm(b.$1.business) ?? 999999;
        return da.compareTo(db);
      }
      if (a.$2 != b.$2) return a.$2 ? -1 : 1;
      if (q.isNotEmpty) {
        final sa = matchScoreByBiz[a.$1.business['id'].toString()] ?? 0.0;
        final sb = matchScoreByBiz[b.$1.business['id'].toString()] ?? 0.0;
        if ((sa - sb).abs() > 0.1) return sb.compareTo(sa);
        if (_destLat != null && _destLng != null) {
          final da = _distanceKm(a.$1.business) ?? 999999;
          final db = _distanceKm(b.$1.business) ?? 999999;
          if ((da - db).abs() > 0.5) return da.compareTo(db);
        }
      }
      return _sortablePrice(a.$1.room, lowFirst: true)
          .compareTo(_sortablePrice(b.$1.room, lowFirst: true));
    });
    return list;
  }

  void _openSortSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _selectedType == 'pet_hotel'
        ? const Color(0xFFF59E0B)
        : const Color(0xFF8B5CF6);
    final hasRefLocation = (_destLat != null && _destLng != null) ||
        (widget.userLat != null && widget.userLng != null);
    final options = [
      ('recommended', 'stay_hub.sort_recommended'.tr()),
      ('highest_rated', 'stay_hub.sort_highest_rated'.tr()),
      ('price_low', 'stay_hub.sort_price_low'.tr()),
      ('price_high', 'stay_hub.sort_price_high'.tr()),
      if (hasRefLocation) ('nearest', 'stay_hub.sort_nearest'.tr()),
    ];
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF131624).withValues(alpha: 0.86)
                  : Colors.white.withValues(alpha: 0.92),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  for (final o in options)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        o.$2,
                        style: TextStyle(
                          color: _sortBy == o.$1
                              ? accent
                              : (isDark ? Colors.white : const Color(0xFF0F172A)),
                          fontWeight: _sortBy == o.$1 ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                      trailing: _sortBy == o.$1
                          ? HugeIcon(icon: HugeIcons.strokeRoundedTick02, color: accent, size: 20)
                          : null,
                      onTap: () {
                        setState(() => _sortBy = o.$1);
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openFilterSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _resultsAccent;
    final isPet = _isPetResultsMode;
    final tp = isDark ? Colors.white : const Color(0xFF0F172A);
    final ts = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final humanTypes = [
      ('all', 'stay_hub.filter_all'.tr()),
      ('homestay', 'stay_hub.filter_homestay'.tr()),
      ('chalet', 'stay_hub.filter_chalet'.tr()),
      ('glamping', 'stay_hub.filter_glamping'.tr()),
      ('hotel', 'stay_hub.filter_hotel'.tr()),
      ('resort', 'stay_hub.filter_resort'.tr()),
      ('roomstay', 'stay_hub.filter_roomstay'.tr()),
    ];
    final petSpeciesChoices = ['all', ...PetProfileEntry.speciesOptions];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
              ),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF131624).withValues(alpha: 0.90)
                    : Colors.white.withValues(alpha: 0.94),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: Colors.grey.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'stay_hub.filter_btn'.tr(),
                              style: TextStyle(
                                color: tp,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (_availableOnly ||
                              (isPet
                                  ? (_selectedPetSpecies != 'all' ||
                                      _selectedPetAmenities.isNotEmpty)
                                  : _selectedType != 'all'))
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _availableOnly = false;
                                  if (isPet) {
                                    _selectedPetSpecies = 'all';
                                    _selectedPetAmenities.clear();
                                  } else {
                                    _selectedType = 'all';
                                  }
                                });
                                setModal(() {});
                              },
                              child: Text(
                                'stay_hub.reset_filters'.tr(),
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      NgamSwitchTile(
                        contentPadding: const EdgeInsets.symmetric(vertical: 6),
                        activeColor: accent,
                        title: 'stay_hub.available_badge'.tr(),
                        value: _availableOnly,
                        onChanged: (v) {
                          setState(() => _availableOnly = v);
                          setModal(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      if (isPet) ...[
                        Text(
                          'stay_hub.pet_filter_species_title'.tr(),
                          style: TextStyle(
                            color: ts,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: petSpeciesChoices.map((sp) {
                            final active = _selectedPetSpecies == sp;
                            final label = sp == 'all'
                                ? 'stay_hub.pet_species_all'.tr()
                                : 'pet_stay.species_$sp'.tr();
                            return GestureDetector(
                              onTap: () {
                                setState(() => _selectedPetSpecies = sp);
                                setModal(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? accent
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(alpha: 0.045)),
                                  borderRadius: BorderRadius.circular(100),
                                  border: Border.all(
                                    color: active
                                        ? accent
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.12)
                                            : Colors.black.withValues(alpha: 0.08)),
                                  ),
                                ),
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    color: active ? Colors.white : tp,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'stay_hub.pet_filter_amenities_title'.tr(),
                          style: TextStyle(
                            color: ts,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: StayProfileConfig.petHotelFilterAmenities.map((ak) {
                            final active = _selectedPetAmenities.contains(ak);
                            return GestureDetector(
                              onTap: () {
                                setState(() {
                                  if (active) {
                                    _selectedPetAmenities.remove(ak);
                                  } else {
                                    _selectedPetAmenities.add(ak);
                                  }
                                });
                                setModal(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? accent
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(alpha: 0.045)),
                                  borderRadius: BorderRadius.circular(100),
                                  border: Border.all(
                                    color: active
                                        ? accent
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.12)
                                            : Colors.black.withValues(alpha: 0.08)),
                                  ),
                                ),
                                child: Text(
                                  StayProfileConfig.petHotel.amenityLabelKey(ak).tr(),
                                  style: TextStyle(
                                    color: active ? Colors.white : tp,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ] else ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: humanTypes.map((t) {
                            final active = _selectedType == t.$1;
                            return GestureDetector(
                              onTap: () {
                                setState(() => _selectedType = t.$1);
                                setModal(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? accent
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(alpha: 0.045)),
                                  borderRadius: BorderRadius.circular(100),
                                  border: Border.all(
                                    color: active
                                        ? accent
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.12)
                                            : Colors.black.withValues(alpha: 0.08)),
                                  ),
                                ),
                                child: Text(
                                  t.$2,
                                  style: TextStyle(
                                    color: active ? Colors.white : tp,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 18),
                      GestureDetector(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Container(
                          width: double.infinity,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            'stay_hub.done_btn'.tr(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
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
          ),
        ),
      ),
    );
  }

  void _openStayMap() {
    final results = _filteredResults;
    final bool isPet = _isPetResultsMode;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _StayMapScreen(
          results: results,
          destLat: _destLat ?? widget.userLat,
          destLng: _destLng ?? widget.userLng,
          isPetMode: isPet,
          summaryTitle: widget.nearMe
              ? 'stay_hub.near_me'.tr()
              : (_destLabel.isNotEmpty
                  ? _destLabel
                  : (widget.initialQuery.isEmpty
                      ? (isPet
                          ? 'stay_hub.filter_pet_hotel'.tr()
                          : 'stay_hub.filter_all'.tr())
                      : _formatStayPlaceName(widget.initialQuery))),
          summarySub:
              '${DateFormat('d MMM').format(widget.checkIn)} – ${DateFormat('d MMM').format(_checkOut)} • ${isPet ? 'stay_hub.pets_short_hub'.tr(args: ['${widget.guests}']) : 'stay_hub.guests_short'.tr(args: ['${widget.guests}'])}',
          onOpenProperty: _openProperty,
        ),
      ),
    );
  }

  void _openProperty(_StayUnitCandidate item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BusinessStoreView(
          shop: item.business,
          stayCheckIn: widget.checkIn,
          stayNights: widget.nights,
          stayGuests: widget.guests,
          initialRoomsCount: widget.roomsCount,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final surface = isDark ? const Color(0xFF131624) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final bool isPet = _isPetResultsMode;
    final Color accent = _resultsAccent;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final results = _filteredResults;
    final bool hasActiveFilter = _availableOnly ||
        (isPet
            ? (_selectedPetSpecies != 'all' || _selectedPetAmenities.isNotEmpty)
            : _selectedType != 'all');

    final summaryTitle = widget.nearMe
        ? 'stay_hub.near_me'.tr()
        : (_destLabel.isNotEmpty
            ? _destLabel
            : (widget.initialQuery.isEmpty
                ? (isPet
                    ? 'stay_hub.filter_pet_hotel'.tr()
                    : 'stay_hub.filter_all'.tr())
                : _formatStayPlaceName(widget.initialQuery)));
    final String speciesSuffix = (isPet && _selectedPetSpecies != 'all')
        ? ' • ${'pet_stay.species_$_selectedPetSpecies'.tr()}'
        : '';
    final summarySub =
        '${DateFormat('d MMM').format(widget.checkIn)} – ${DateFormat('d MMM').format(_checkOut)} • ${isPet ? 'stay_hub.pets_short_hub'.tr(args: ['${widget.guests}']) : 'stay_hub.guests_short'.tr(args: ['${widget.guests}'])}$speciesSuffix';

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Edge-to-edge Scrollable Results List (flows cleanly underneath floating glass header)
          Positioned.fill(
            child: _isLoading
                ? NgamSkeletonShimmer.stayList(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      topInset + 116,
                      16,
                      24 + bottomInset,
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadStayInventory,
                    color: accent,
                    edgeOffset: topInset + 110,
                    child: results.isEmpty
                        ? ListView(
                            padding: EdgeInsets.only(top: topInset + 130),
                            children: [
                              const SizedBox(height: 80),
                              Center(
                                child: Text(
                                  'stay_hub.empty_title'.tr(),
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              topInset + 112,
                              16,
                              32 + bottomInset,
                            ),
                            itemCount: results.length + 1,
                            separatorBuilder: (_, idx) =>
                                SizedBox(height: idx == 0 ? 8 : 12),
                            itemBuilder: (_, i) {
                              if (i == 0) {
                                return Text(
                                  'stay_hub.properties_found'
                                      .tr(args: ['${results.length}']),
                                  style: TextStyle(
                                    color: textSecondary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                );
                              }
                              final r = results[i - 1];
                              return _compactCard(
                                r.$1,
                                r.$2,
                                surface: surface,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                                borderColor: borderColor,
                                accent: accent,
                              );
                            },
                          ),
                  ),
          ),

          // Soft top scrim so scrolling cards dissolve smoothly under the floating glass header
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topInset + 110,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.62, 1.0],
                    colors: [
                      bg.withValues(alpha: 0.94),
                      bg.withValues(alpha: 0.68),
                      bg.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Floating Ngam Liquid Glassmorphism Header + Sort | Filter | Map Bar
          Positioned(
            top: topInset + 10,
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
                    const SizedBox(width: 12),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: GlassContainer(
                          useOwnLayer: true,
                          quality: GlassQuality.standard,
                          shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
                          settings: LiquidGlassSettings(
                            thickness: 0.1,
                            blur: 2.0,
                            glassColor: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.white.withValues(alpha: 0.72),
                            lightIntensity: isDark ? 0.3 : 1.0,
                            ambientStrength: isDark ? 0.15 : 0.4,
                            saturation: 1.0,
                          ),
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.15)
                                    : Colors.black.withValues(alpha: 0.08),
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black
                                      .withValues(alpha: isDark ? 0.28 : 0.06),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                Image.asset(
                                  isPet
                                      ? 'assets/icons/clay/pet_hotel_clay_hero.png'
                                      : 'assets/icons/clay/stay.png',
                                  width: 24,
                                  height: 24,
                                  fit: BoxFit.contain,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        summaryTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          height: 1.15,
                                        ),
                                      ),
                                      Text(
                                        summarySub,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: textSecondary,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          height: 1.15,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    GlassNavButton(
                      icon: HugeIcons.strokeRoundedFavourite,
                      isDark: isDark,
                      size: 44,
                      iconSize: 19,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SavedScreen()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Liquid Glass Sort | Filter | Map Bar
                GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
                  settings: LiquidGlassSettings(
                    thickness: 0.1,
                    blur: 2.0,
                    glassColor: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.white.withValues(alpha: 0.72),
                    lightIntensity: isDark ? 0.3 : 1.0,
                    ambientStrength: isDark ? 0.15 : 0.4,
                    saturation: 1.0,
                  ),
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.15)
                            : Colors.black.withValues(alpha: 0.08),
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: isDark ? 0.22 : 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(100),
                            ),
                            onTap: _openSortSheet,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedSorting05,
                                  color: _sortBy != 'recommended' ? accent : textPrimary,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'stay_hub.sort_btn'.tr(),
                                  style: TextStyle(
                                    color: _sortBy != 'recommended' ? accent : textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: _openFilterSheet,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedFilterHorizontal,
                                  color: hasActiveFilter ? accent : textPrimary,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'stay_hub.filter_btn'.tr(),
                                  style: TextStyle(
                                    color: hasActiveFilter ? accent : textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(100),
                            ),
                            onTap: _openStayMap,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedMapsLocation01,
                                  color: textPrimary,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'stay_hub.map_btn'.tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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

  Widget _pillBtn({
    IconData? icon,
    required String label,
    required bool active,
    required Color accent,
    required Color surface,
    required Color textPrimary,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? accent : surface,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(color: active ? accent : borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: active ? Colors.white : textPrimary),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Rich property result card adapted from Trip.com / Booking.com / Agoda
  Widget _compactCard(
    _StayUnitCandidate item,
    bool isAvailable, {
    required Color surface,
    required Color textPrimary,
    required Color textSecondary,
    required Color borderColor,
    required Color accent,
  }) {
    final biz = item.business;
    final room = item.room;
    final name = (biz['business_name'] ?? '').toString().trim();
    final city = [biz['business_city'], biz['state']]
        .map((e) => (e ?? '').toString().trim())
        .where((e) => e.isNotEmpty)
        .join(', ');
    final dist = _distanceKm(biz);
    final imgUrl = StayDisplayHelper.resolvePrimaryImage(
      room: room,
      shopCoverUrl: biz['business_cover_url']?.toString(),
      propertyGallery: item.propertyGallery,
      shopLogoUrl: biz['business_logo_url']?.toString(),
      preferShopCoverFirst: true,
    );
    final nightRate = (room['night_rate'] as num?)?.toDouble() ?? 0.0;
    final total = _totalPriceForStay(room);
    final isVerified = biz['kyc_status'] == 'verified';
    final unitMode = (room['unit_mode'] ?? 'room').toString();
    final maxGuests = (room['max_guests'] as num?)?.toInt() ?? 2;
    final bedrooms = (room['bedrooms'] as num?)?.toInt() ?? 0;
    final bathrooms = (room['bathrooms'] as num?)?.toInt() ?? 0;
    final totalUnits = StayAvailabilityHelper.effectiveUnitsCount(room);
    final remainingUnits = _remainingUnitsForCandidate(item);
    final cardSpecSubtitle = StayDisplayHelper.resolveDiscoveryCardSubtitle(
      room: room,
      businessName: name,
      activeRoomTypesCount: item.activeRoomTypesCount,
      unitModeLabel: item.profile.unitModeTagKey(unitMode).tr(),
      capacityLabel: item.profile.storeCapacityPillKey.tr(args: ['$maxGuests']),
      bedroomsLabel: (item.profile.showBedroomsAndBathrooms && bedrooms > 0)
          ? 'store.stay_bedrooms_pill'.tr(args: ['$bedrooms'])
          : null,
      bathroomsLabel: (item.profile.showBedroomsAndBathrooms && bathrooms > 0)
          ? 'store.stay_bathrooms_pill'.tr(args: ['$bathrooms'])
          : null,
    );
    final showScarcity = isAvailable &&
        StayDisplayHelper.shouldShowScarcityBadge(
          totalUnits: totalUnits,
          remainingUnits: remainingUnits,
        );
    final amenities = (room['amenities'] is List)
        ? (room['amenities'] as List)
            .map((a) => item.profile.amenityLabelKey(a.toString().trim()).tr())
            .take(2)
            .toList()
        : const <String>[];

    return GestureDetector(
      onTap: () => _openProperty(item),
      child: Opacity(
        opacity: isAvailable ? 1.0 : 0.52,
        child: Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left portrait photo (Trip.com / Booking.com / Agoda style)
                SizedBox(
                  width: 122,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      imgUrl.isNotEmpty
                          ? NgamNetworkImage(
                              imageUrl: imgUrl,
                              fit: BoxFit.cover,
                              cacheWidth: 360,
                            )
                          : Container(
                              color: accent.withValues(alpha: 0.14),
                              child: const Center(
                                child: HugeIcon(
                                  icon: HugeIcons.strokeRoundedHotel01,
                                  color: Colors.white54,
                                  size: 26,
                                ),
                              ),
                            ),
                      if (!isAvailable)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.78),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: Text(
                              'stay_hub.booked_out_tag'.tr(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      if (((biz['_avg_rating'] as num?)?.toDouble() ?? 0.0) > 0)
                        Positioned(
                          bottom: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const HugeIcon(
                                  icon: HugeIcons.strokeRoundedStar,
                                  color: Color(0xFFF59E0B),
                                  size: 11,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  ((biz['_avg_rating'] as num).toDouble()).toStringAsFixed(1),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Right details + right-aligned price block
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Title + Verified badge
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                ),
                                if (isVerified) ...[
                                  const SizedBox(width: 5),
                                  const Padding(
                                    padding: EdgeInsets.only(top: 1),
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedCheckmarkBadge02,
                                      color: Color(0xFF10B981),
                                      size: 16,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 5),

                            // Rating pill + quality word + review count (Booking.com / Trip.com / Agoda style)
                            Builder(
                              builder: (_) {
                                final double avgRating =
                                    (biz['_avg_rating'] as num?)?.toDouble() ?? 0.0;
                                final int reviewCount =
                                    (biz['_review_count'] as num?)?.toInt() ?? 0;
                                final String rawType =
                                    (biz['business_type'] ?? 'homestay').toString().trim();
                                final String propTypeLabel = rawType.isNotEmpty
                                    ? '${rawType[0].toUpperCase()}${rawType.substring(1).replaceAll('_', ' ')}'
                                    : 'Homestay';
                                if (avgRating > 0) {
                                  final String wordKey = avgRating >= 4.5
                                      ? 'stay_hub.rating_superb'
                                      : (avgRating >= 4.0
                                          ? 'stay_hub.rating_very_good'
                                          : (avgRating >= 3.5
                                              ? 'stay_hub.rating_good'
                                              : 'stay_hub.rating_pleasant'));
                                  return Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: item.profile.isPetHotel
                                              ? accent
                                              : const Color(0xFF4F46E5),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          '${avgRating.toStringAsFixed(1)} ★',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        reviewCount > 0
                                            ? '${wordKey.tr()} • ${'stay_hub.reviews_count'.tr(args: ['$reviewCount'])}'
                                            : wordKey.tr(),
                                        style: TextStyle(
                                          color: textPrimary.withValues(alpha: 0.85),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accent.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: accent.withValues(alpha: 0.35),
                                        ),
                                      ),
                                      child: Text(
                                        item.profile.isPetHotel
                                            ? 'customer.badge_pet_hotel'.tr()
                                            : propTypeLabel,
                                        style: TextStyle(
                                          color: item.profile.isPetHotel
                                              ? const Color(0xFFF59E0B)
                                              : const Color(0xFFA78BFA),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'stay_hub.new_on_ngam'.tr(),
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 5),

                            // Location + distance
                            Row(
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedLocation01,
                                  color: textSecondary,
                                  size: 12,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    dist != null
                                        ? (_destLat != null && _destLabel.isNotEmpty
                                            ? '${'stay_hub.km_from_place'.tr(args: [dist.toStringAsFixed(1), _destLabel])}${city.isNotEmpty && city.toLowerCase() != _destLabel.toLowerCase() ? ' • $city' : ''}'
                                            : '${dist.toStringAsFixed(1)} km${city.isNotEmpty ? ' • $city' : ''}')
                                        : city,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),

                            // Clean property specs (Whole Unit) or Room & Bed summary
                            if (cardSpecSubtitle.isNotEmpty) ...[
                              Text(
                                cardSpecSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textPrimary.withValues(alpha: 0.85),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],

                            // Accepted species chips for Pet Hotels
                            if (item.profile.isPetHotel) ...[
                              Builder(
                                builder: (_) {
                                  final spList = _acceptedSpeciesFor(item);
                                  if (spList.isEmpty) return const SizedBox.shrink();
                                  final visible = spList.take(3).toList();
                                  final extra = spList.length - visible.length;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 5),
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      children: [
                                        for (final sp in visible)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: accent.withValues(alpha: 0.14),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'pet_stay.species_$sp'.tr(),
                                              style: TextStyle(
                                                color: accent,
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        if (extra > 0)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: accent.withValues(alpha: 0.10),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '+$extra',
                                              style: TextStyle(
                                                color: accent,
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],

                            // Cancellation policy + amenities (from real stay_policies, never hardcoded!)
                            Builder(
                              builder: (_) {
                                final cancelKey = (item.stayPolicies['cancellation'] ?? '')
                                    .toString()
                                    .trim()
                                    .toLowerCase();
                                final bool isStrict = cancelKey == 'strict';
                                final bool isModerate = cancelKey == 'moderate';
                                final Color policyColor = isStrict
                                    ? const Color(0xFFF97316)
                                    : (isModerate
                                        ? const Color(0xFF0EA5E9)
                                        : const Color(0xFF10B981));
                                final String policyText = isStrict
                                    ? 'stay_hub.strict_cancel_tag'.tr()
                                    : (isModerate
                                        ? 'stay_hub.moderate_cancel_tag'.tr()
                                        : 'stay_hub.free_cancel_tag'.tr());
                                return Row(
                                  children: [
                                    HugeIcon(
                                      icon: isStrict
                                          ? HugeIcons.strokeRoundedAlert02
                                          : HugeIcons.strokeRoundedTick02,
                                      color: policyColor,
                                      size: 13,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        [
                                          policyText,
                                          ...amenities,
                                        ].join(' • '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: policyColor,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),

                            // Urgency scarcity line ONLY for multi-unit stays (totalUnits > 1)
                            if (showScarcity) ...[
                              const SizedBox(height: 3),
                              Text(
                                'stay_hub.only_n_left'.tr(args: ['$remainingUnits']),
                                style: const TextStyle(
                                  color: Color(0xFFF97316),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),

                        // Right-aligned Price block (single authoritative total)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                item.profile.isPetHotel
                                    ? (widget.roomsCount > 1
                                        ? 'stay_hub.for_n_nights_cabins'.tr(
                                            args: ['${widget.nights}', '${widget.roomsCount}'],
                                          )
                                        : 'stay_hub.for_n_nights_cabin'.tr(
                                            args: ['${widget.nights}'],
                                          ))
                                    : (widget.roomsCount > 1
                                        ? 'stay_hub.for_n_nights_rooms'.tr(
                                            args: ['${widget.nights}', '${widget.roomsCount}'],
                                          )
                                        : 'stay_hub.for_n_nights_room'.tr(
                                            args: ['${widget.nights}'],
                                          )),
                                style: TextStyle(
                                  color: textSecondary,
                                  fontSize: 10.5,
                                ),
                              ),
                              const SizedBox(height: 1),
                              if (nightRate > 0) ...[
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      'RM${_fmtMoney(nightRate)}',
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      ' / ${'stay_hub.per_night_word'.tr()}',
                                      style: TextStyle(
                                        color: textSecondary,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 1),
                                if (total > 0 && (widget.nights > 1 || widget.roomsCount > 1))
                                  Text(
                                    'stay_hub.total_incl_fees'.tr(
                                      args: [_fmtMoney(total)],
                                    ),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  )
                                else
                                  Text(
                                    'stay_hub.incl_taxes_fees'.tr(),
                                    style: TextStyle(
                                      color: textSecondary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                              ] else
                                Text(
                                  'stay_hub.price_on_request'.tr(),
                                  style: TextStyle(
                                    color: accent,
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
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// ============================================================================
/// _StayMapScreen — Dedicated Stay-Only Map with Price Bubbles & Tight Carousel
/// ============================================================================
class _StayMapScreen extends StatefulWidget {
  final List<(_StayUnitCandidate, bool)> results;
  final double? destLat;
  final double? destLng;
  final bool isPetMode;
  final String summaryTitle;
  final String summarySub;
  final ValueChanged<_StayUnitCandidate> onOpenProperty;

  const _StayMapScreen({
    required this.results,
    required this.destLat,
    required this.destLng,
    this.isPetMode = false,
    required this.summaryTitle,
    required this.summarySub,
    required this.onOpenProperty,
  });

  @override
  State<_StayMapScreen> createState() => _StayMapScreenState();
}

class _StayMapScreenState extends State<_StayMapScreen>
    with TickerProviderStateMixin {
  final MapController _mapController = MapController();
  late final PageController _pageController;
  AnimationController? _mapMoveController;
  bool _isProgrammaticPageScroll = false;
  int _selectedIndex = 0;

  late final List<(_StayUnitCandidate, bool, LatLng)> _mappable;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.88);
    _mappable = [];
    for (final r in widget.results) {
      final biz = r.$1.business;
      final lat = _parseCoord(biz['latitude'] ?? biz['lat']);
      final lng = _parseCoord(biz['longitude'] ?? biz['lng']);
      if (lat != null && lng != null) {
        _mappable.add((r.$1, r.$2, LatLng(lat, lng)));
      }
    }
  }

  static double? _parseCoord(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  @override
  void dispose() {
    _mapMoveController?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  LatLng get _initialCenter {
    if (_mappable.isNotEmpty) return _mappable.first.$3;
    if (widget.destLat != null && widget.destLng != null) {
      return LatLng(widget.destLat!, widget.destLng!);
    }
    return const LatLng(3.1390, 101.6869); // Kuala Lumpur fallback
  }

  void _animatedMapMove(LatLng destLocation, double destZoom) {
    try {
      final camera = _mapController.camera;
      final latTween = Tween<double>(
        begin: camera.center.latitude,
        end: destLocation.latitude,
      );
      final lngTween = Tween<double>(
        begin: camera.center.longitude,
        end: destLocation.longitude,
      );
      final zoomTween = Tween<double>(
        begin: camera.zoom,
        end: destZoom,
      );

      _mapMoveController?.stop();
      _mapMoveController?.dispose();

      final controller = AnimationController(
        duration: const Duration(milliseconds: 420),
        vsync: this,
      );
      _mapMoveController = controller;

      final animation = CurvedAnimation(
        parent: controller,
        curve: Curves.easeOutCubic,
      );

      controller.addListener(() {
        if (!mounted) return;
        _mapController.move(
          LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
          zoomTween.evaluate(animation),
        );
      });

      controller.addStatusListener((status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          if (_mapMoveController == controller) {
            _mapMoveController = null;
          }
          controller.dispose();
        }
      });

      controller.forward();
    } catch (_) {
      try {
        _mapController.move(destLocation, destZoom);
      } catch (_) {}
    }
  }

  void _focusProperty(int idx, {bool animatePage = true}) {
    if (idx < 0 || idx >= _mappable.length) return;
    setState(() => _selectedIndex = idx);
    final target = _mappable[idx].$3;
    _animatedMapMove(target, 14.2);
    if (animatePage && _pageController.hasClients) {
      _isProgrammaticPageScroll = true;
      _pageController
          .animateToPage(
            idx,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
        _isProgrammaticPageScroll = false;
      });
    }
  }

  double _nightlyPriceOf(_StayUnitCandidate item) {
    final raw = item.room['night_rate'] ??
        item.room['price_per_night'] ??
        item.room['price'] ??
        item.room['base_price'] ??
        item.room['weekend_rate'] ??
        item.business['starting_price'] ??
        0;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString()) ?? 0.0;
  }

  String _priceBubbleLabel(_StayUnitCandidate item) {
    final p = _nightlyPriceOf(item);
    if (p <= 0) return 'RM—';
    return 'RM${p.toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final Color accent =
        widget.isPetMode ? const Color(0xFFF59E0B) : const Color(0xFF8B5CF6);
    final bottomGap = MediaQuery.of(context).padding.bottom + 12.0;

    return Scaffold(
      body: Stack(
        children: [
          // 1. Full-bleed Stay-Only Map with Google Maps Tiles & Compact Price Bubbles
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _initialCenter,
              initialZoom: _mappable.isNotEmpty ? 12.5 : 11.0,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
                subdomains: const ['0', '1', '2', '3'],
                userAgentPackageName: 'com.ngam.app',
                retinaMode: RetinaMode.isHighDensity(context),
                tileBuilder: (context, tileWidget, tile) {
                  if (!isDark) return tileWidget;
                  return ColorFiltered(
                    colorFilter: const ColorFilter.matrix([
                      // Calibrated 1:1 Google Maps Dark Mode Color Matrix
                       0.489, -1.062, -0.418, 0.0, 272.461,
                      -0.201, -0.165, -0.604, 0.0, 273.593,
                      -0.155, -0.872,  0.174, 0.0, 270.512,
                       0.0,    0.0,    0.0,   1.0,   0.0,
                    ]),
                    child: tileWidget,
                  );
                },
              ),
              MarkerLayer(
                markers: List.generate(_mappable.length, (i) {
                  final entry = _mappable[i];
                  final isSelected = i == _selectedIndex;
                  final label = _priceBubbleLabel(entry.$1);
                  return Marker(
                    point: entry.$3,
                    width: 72,
                    height: 30,
                    child: Center(
                      child: GestureDetector(
                        onTap: () => _focusProperty(i),
                        child: AnimatedScale(
                          scale: isSelected ? 1.12 : 1.0,
                          duration: const Duration(milliseconds: 180),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? accent
                                  : (isDark ? const Color(0xFF151929) : Colors.white),
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: isSelected
                                    ? Colors.white.withValues(alpha: 0.85)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : Colors.black.withValues(alpha: 0.14)),
                                width: isSelected ? 1.5 : 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: isSelected ? 0.42 : 0.25),
                                  blurRadius: isSelected ? 12 : 6,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected ? Colors.white : textPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),

          // 2. Floating Top Glass Header (Back + Summary Pill + List Button)
          Positioned(
            top: MediaQuery.of(context).padding.top + 10,
            left: 16,
            right: 16,
            child: Row(
              children: [
                GlassNavButton.back(
                  context: context,
                  isDark: isDark,
                  size: 44,
                  iconSize: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassContainer(
                    useOwnLayer: true,
                    quality: GlassQuality.standard,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
                    settings: LiquidGlassSettings(
                      thickness: 0.1,
                      blur: 12.0,
                      glassColor: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.72),
                      lightIntensity: isDark ? 0.3 : 1.0,
                      ambientStrength: isDark ? 0.15 : 0.4,
                      saturation: 1.0,
                    ),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(50.0),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.15)
                              : Colors.black.withValues(alpha: 0.08),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.summaryTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              height: 1.15,
                            ),
                          ),
                          Text(
                            widget.summarySub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              height: 1.15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: GlassContainer(
                    useOwnLayer: true,
                    quality: GlassQuality.standard,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
                    settings: LiquidGlassSettings(
                      thickness: 0.1,
                      blur: 12.0,
                      glassColor: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.72),
                      lightIntensity: isDark ? 0.3 : 1.0,
                      ambientStrength: isDark ? 0.15 : 0.4,
                      saturation: 1.0,
                    ),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(50.0),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.15)
                              : Colors.black.withValues(alpha: 0.08),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedMenu01,
                            color: textPrimary,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'stay_hub.list_btn'.tr(),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 3. Tight Bottom Stay Carousel (flush to Home navbar bottom gap)
          if (_mappable.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomGap,
              child: SizedBox(
                height: 118,
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _mappable.length,
                  onPageChanged: (idx) {
                    if (_isProgrammaticPageScroll) return;
                    _focusProperty(idx, animatePage: false);
                  },
                  itemBuilder: (_, idx) {
                    final item = _mappable[idx].$1;
                    final isAvail = _mappable[idx].$2;
                    final biz = item.business;
                    final name = (biz['business_name'] ?? '').toString().trim();
                    final city = (biz['business_city'] ?? biz['city'] ?? biz['state'] ?? '').toString().trim();
                    final img = (biz['business_cover_url'] ??
                            biz['cover_image_url'] ??
                            biz['business_logo_url'] ??
                            '')
                        .toString()
                        .trim();
                    final price = _nightlyPriceOf(item);
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: GestureDetector(
                        onTap: () => widget.onOpenProperty(item),
                        child: GlassContainer(
                          shape: const LiquidRoundedSuperellipse(borderRadius: 22.0),
                          settings: LiquidGlassSettings(
                            thickness: 0.1,
                            blur: 2.0,
                            glassColor: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.white.withValues(alpha: 0.18),
                            lightIntensity: isDark ? 0.3 : 1.0,
                            ambientStrength: isDark ? 0.15 : 0.4,
                            saturation: 1.0,
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22.0),
                              border: Border.all(
                                color: idx == _selectedIndex
                                    ? accent.withValues(alpha: 0.65)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.15)
                                        : Colors.white.withValues(alpha: 0.4)),
                                width: idx == _selectedIndex ? 1.4 : 0.8,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.14),
                                  blurRadius: 24,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: SizedBox(
                                      width: 96,
                                      height: 96,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          NgamNetworkImage(
                                            imageUrl: img,
                                            fit: BoxFit.cover,
                                            cacheWidth: 240,
                                          ),
                                          if (!isAvail)
                                            Positioned(
                                              top: 6,
                                              left: 6,
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: Colors.black.withValues(alpha: 0.78),
                                                  borderRadius: BorderRadius.circular(100),
                                                ),
                                                child: Text(
                                                  'stay_hub.booked_out_tag'.tr(),
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 8.5,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        if (city.isNotEmpty)
                                          Text(
                                            city,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        const Spacer(),
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                price > 0
                                                    ? 'RM ${price.toStringAsFixed(0)}'
                                                    : 'stay_hub.price_on_request'.tr(),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: accent,
                                                  fontSize: price > 0 ? 15 : 12,
                                                  fontWeight: FontWeight.w900,
                                                ),
                                              ),
                                            ),
                                            if (price > 0)
                                              Text(
                                                'stay_hub.per_night_short'.tr(),
                                                style: TextStyle(
                                                  color: textSecondary,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  HugeIcon(
                                    icon: HugeIcons.strokeRoundedArrowRight01,
                                    color: textSecondary,
                                    size: 18,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
