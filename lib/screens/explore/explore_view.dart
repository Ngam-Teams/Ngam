import 'package:easy_localization/easy_localization.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../widgets/ngam_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'bookings_view.dart';
import 'dart:math';
import 'package:ngam/l10n/generated/app_localizations.dart';
import '../../config/app_env_urls.dart';
import '../../widgets/glass_box.dart';
import 'package:url_launcher/url_launcher.dart';
import 'business_store_view.dart';
import '../../utils/qr_route_helper.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import '../../widgets/glass_toast.dart';
import '../../widgets/bottom_nav_customer.dart';
import 'package:supabase_flutter/supabase_flutter.dart'; 
import 'qr_scanner_screen.dart';
import '../shared/my_queue_ticket_screen.dart';
import '../../widgets/ngam_maps_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../widgets/review_video_dialog.dart';
import '../../widgets/customer_desktop_sidebar.dart';
import '../../widgets/property_reviews_section.dart';
import '../../utils/ngam_category_catalog.dart';

enum ShopStatus { open, closingSoon, closed }

/// Request sent from other tabs (e.g. Home feed) to prefill the Discover search.
class ExploreSearchRequest {
  final String? query;
  final String? categoryId;
  final bool focusSearch;
  const ExploreSearchRequest({this.query, this.categoryId, this.focusSearch = false});
}

class ExploreView extends StatefulWidget {
  /// Set this, then switch to the Discover tab. ExploreView consumes it.
  static final ValueNotifier<ExploreSearchRequest?> pendingSearch = ValueNotifier<ExploreSearchRequest?>(null);
  static bool isMobileProfileSheetOpen = false;
  /// Registered by the active ExploreView state so CustomerHomeScreen handles
  /// in-tab overlays (search, navigation, desktop shop panel) only when active.
  static bool Function()? activeBackHandler;

  const ExploreView({super.key});

  @override
  State<ExploreView> createState() => _ExploreViewState();
}

// REMOVED WidgetsBindingObserver here
class _ExploreViewState extends State<ExploreView> with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {

  @override
  bool get wantKeepAlive => true;

  final MapController _mapController = MapController();
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  // --- IN-APP TURN-BY-TURN DIRECTION STATE ---
  bool _isNavigating = false;
  List<LatLng> _routePoints = [];
  String _navDistance = '';
  String _navDuration = '';
  String _navInstruction = '';
  String _nextManeuverDistance = '';
  double _navBearing = 0.0;
  bool _isNavStepsExpanded = false;
  List<Map<String, dynamic>> _parsedNavSteps = [];
  dynamic _navManeuverIcon = HugeIcons.strokeRoundedNavigation03;
  Map<String, dynamic>? _navTargetShop;
  final DraggableScrollableController _sheetController = DraggableScrollableController();

  double _calculateBearing(LatLng start, LatLng end) {
    final double startLat = start.latitude * (math.pi / 180.0);
    final double startLng = start.longitude * (math.pi / 180.0);
    final double endLat = end.latitude * (math.pi / 180.0);
    final double endLng = end.longitude * (math.pi / 180.0);

    final double dLng = endLng - startLng;
    final double y = math.sin(dLng) * math.cos(endLat);
    final double x = math.cos(startLat) * math.sin(endLat) -
        math.sin(startLat) * math.cos(endLat) * math.cos(dLng);

    final double initialBearing = math.atan2(y, x);
    return (initialBearing * 180.0 / math.pi + 360.0) % 360.0;
  }

  Timer? _minuteTicker;

  final Color _lightModeGray = const Color(0xFF3A3A3C);

  bool _isSearchPanelOpen = false;
  bool _isMapReady = false;
  bool _isMapLocked = false;
  final double _baseLatitudeOffset = -0.0055;

  double get _adaptiveOffset {
    double currentZoom = _mapController.camera.zoom;
    // Formula: Offset * 2^(BaseZoom - CurrentZoom)
    return _baseLatitudeOffset * pow(2, 14.0 - currentZoom);
  }


  // --- 1. CONTROLLERS & TIMERS ---
  late PageController _pageController;
  late ScrollController _desktopCarouselController;
  Timer? _snapBackTimer;
  Timer? _debounce;
  StreamSubscription<Position>? _positionStream;

  // --- 2. STATE VARIABLES ---
  LatLng _currentLocation = const LatLng(3.1390, 101.6869);
  bool _followUser = true;
  bool _isSearching = false;
  bool _isProfileOpen = false;
  int _activeProfileSheetToken = 0;

  Map<String, dynamic>? _selectedShop;
  List<Map<String, dynamic>> _nearbyShops = [];
  List<Map<String, dynamic>> _displayedShops = []; //  Added this back!
  String? _activeSearchQuery;

  // --- NEW: ADVANCED SEARCH STATE ---
  final Set<String> _expandedCategories = {};
  List<Map<String, dynamic>> _searchMatchedCategories = [];
  List<Map<String, dynamic>> _searchMatchedShops = [];

  List<Map<String, dynamic>> _realShops = [];

  List<Map<String, dynamic>> _getCategoryTree(BuildContext context) {
    return NgamCategoryCatalog.groups.map((g) {
      return {
        'label': g.titleKey.tr(),
        'id': g.id,
        'icon': g.icon,
        'color': g.color,
        'synonyms': g.groupSynonyms,
        'sub': g.children
            .map((c) => {
                  'label': c.titleKey.tr(),
                  'id': c.id,
                  'icon': c.icon,
                  'synonyms': c.synonyms,
                })
            .toList(),
      };
    }).toList();
  }

  LatLng _getDynamicCenterOffset(Map<String, dynamic> shop, double targetZoom, {bool? panelOpen}) {
    final double screenHeight = MediaQuery.of(context).size.height;
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isLandscape = screenWidth > screenHeight;
    final bool isDesktop = screenWidth >= 768 || (isLandscape && screenWidth >= 500);

    double degreesPerPixelAtZoom14 = 0.0055 / 64.0;
    double scale = pow(2, 14.0 - targetZoom).toDouble();

    if (isDesktop) {
      // 1. Dapatkan kelebaran sebenar sidebar mengikut status kembang atau kecil
      final bool isSidebarExpanded = CustomerDesktopSidebar.isExpandedNotifier.value;
      final double sidebarWidth = CustomerDesktopSidebar.getSidebarTotalWidth(context, isSidebarExpanded);
      final double gap = 18.0;

      // 2. Ruang di sebelah kiri yang dihalang oleh Sidebar (+ Panel Maklumat Kedai jika aktif)
      final bool isPanelActive = panelOpen ?? (_isProfileOpen);
      final double leftObstruction;
      if (isPanelActive) {
        final double panelWidth = (screenWidth * 0.30).clamp(350.0, 440.0);
        leftObstruction = sidebarWidth + gap + panelWidth;
      } else {
        leftObstruction = sidebarWidth;
      }

      // 3. Titik tengah bagi kawasan peta yang TERBUKA di sebelah kanan
      final double visibleCenterX = (leftObstruction + gap + screenWidth) / 2.0;

      // 4. Titik tengah menegak bagi kawasan peta (tolak ketinggian carousel di bawah ~140px)
      final double bottomObstruction = 140.0;
      final double visibleMapHeight = screenHeight - bottomObstruction;
      // Anjakan 28px ke bawah supaya keseluruhan blok (marker pin + popup label) betul-betul di tengah
      final double visibleCenterY = (visibleMapHeight / 2.0) + 28.0;

      // 5. Hitung anjakan piksel dari titik tengah fizikal skrin
      final double dx = visibleCenterX - (screenWidth / 2.0);
      final double dy = visibleCenterY - (screenHeight / 2.0);

      // 6. Tukar beza piksel kepada koordinat Latitud & Longitud offset
      final double latOffset = dy * degreesPerPixelAtZoom14 * scale;
      final double lonOffset = dx * degreesPerPixelAtZoom14 * scale;

      return LatLng(
        shop['location'].latitude + latOffset,
        shop['location'].longitude - lonOffset,
      );
    }

    // Untuk Mobile (<800px):
    final double topSafeArea = MediaQuery.of(context).padding.top;
    final double bottomSafeArea = MediaQuery.of(context).padding.bottom;

    double textAvailableWidth = screenWidth - 108;
    final TextPainter textPainter = TextPainter(
      text: TextSpan(
          text: shop['name'],
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 2,
    )..layout(maxWidth: textAvailableWidth);

    int numLines = textPainter.computeLineMetrics().length;
    double baseHeight = numLines > 1 ? 435.0 : 405;

    double sheetExtent = (baseHeight + bottomSafeArea) / screenHeight;
    sheetExtent = sheetExtent.clamp(0.40, 0.85);

    final double searchBarBottom = topSafeArea + 80;
    final double bottomSheetTop = screenHeight * (1.0 - sheetExtent);

    double visibleCenterY = searchBarBottom + (bottomSheetTop - searchBarBottom) / 2.0;
    visibleCenterY += 30.0; 

    double pixelOffset = visibleCenterY - (screenHeight / 2.0);
    double latOffset = pixelOffset * degreesPerPixelAtZoom14 * scale;

    return LatLng(
      shop['location'].latitude + latOffset,
      shop['location'].longitude,
    );
  }




  @override
  void initState() {
    super.initState();

    //  1. Initialize the PageController for your bottom carousel
    _pageController = PageController(viewportFraction: 0.85);
    _desktopCarouselController = ScrollController();
    ExploreView.activeBackHandler = _handleInTabBack;

    ExploreView.pendingSearch.addListener(_consumePendingSearch);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingSearch());

    //  2. Attach the listener for the search bar focus
    _searchFocus.addListener(_onSearchFocusChanged);
    CustomerDesktopSidebar.isExpandedNotifier.addListener(_onSidebarExpandedChanged);

    //  3. Load cached location immediately for instant startup
    _loadCachedLocation();

    //  4. Start GPS tracking
    _initLocationTracking();

    //  5. Fetch the data (using the correct method name)
    _fetchShopsFromDatabase();

    //  6. Start punctual minute ticker for real-time store open/closed transitions
    _startMinuteTicker();
  }

  void _startMinuteTicker() {
    _minuteTicker?.cancel();
    final now = DateTime.now();
    final delayToNextMinute = Duration(
      seconds: 60 - now.second,
      milliseconds: 1000 - now.millisecond,
    );

    _minuteTicker = Timer(delayToNextMinute, () {
      if (!mounted) return;
      setState(() {});
      _minuteTicker = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() {});
      });
    });
  }

  //  1. ADD THIS VARIABLE right above the fetch function
  StreamSubscription<List<Map<String, dynamic>>>? _shopsSubscription;

  //  2. REPLACE your old _fetchShopsFromDatabase with this real-time stream
  void _fetchShopsFromDatabase() {
    _shopsSubscription?.cancel(); // Kill any old streams

    _shopsSubscription = Supabase.instance.client
        .from('businesses')
        .stream(primaryKey: ['id'])
        .eq('status', 'active')
        .listen((data) async {
      if (!mounted) return;

      //  SYNC OPENING HOURS FROM business_settings + READY CATALOG IDs
      final Map<String, dynamic> settingsMap = {};
      final Set<String> readyCatalogBizIds = {};
      bool hasLoadedReadiness = false;

      await Future.wait([
        Supabase.instance.client
            .from('business_settings')
            .select('business_id, operating_hours')
            .then((settingsList) {
          for (var s in (settingsList as List)) {
            final bId = s['business_id']?.toString();
            if (bId != null) {
              settingsMap[bId] = s['operating_hours'];
            }
          }
        }).catchError((e) {
          debugPrint('Error fetching business_settings: $e');
        }),
        Supabase.instance.client
            .rpc('get_ready_business_ids')
            .then((readyRes) {
          if (readyRes is List) {
            hasLoadedReadiness = true;
            for (final r in readyRes.whereType<Map>()) {
              final bid = r['business_id']?.toString() ?? '';
              if (bid.isNotEmpty) readyCatalogBizIds.add(bid);
            }
          }
        }).catchError((e) {
          debugPrint('Error fetching ready business IDs: $e');
        }),
      ]);

      if (!mounted) return;

      // Only display published stores with valid non-zero map coordinates
      final publishedWithValidCoords = data.where((row) {
        if (row['is_published'] != true) return false;
        final lat = (row['latitude'] as num?)?.toDouble();
        final lng = (row['longitude'] as num?)?.toDouble();
        if (lat == null || lng == null) return false;
        if (lat == 0.0 && lng == 0.0) return false;
        return true;
      });

      // Transform the raw DB data into UI format & filter by discovery readiness
      final List<Map<String, dynamic>> updatedShops = publishedWithValidCoords
          .map<Map<String, dynamic>>((row) {
        final bId = row['id']?.toString() ?? '';
        final opHours = settingsMap[bId];

        int parsedOpenHour = 9;
        int parsedOpenMin = 0;
        int parsedCloseHour = 22;
        int parsedCloseMin = 0;

        if (opHours is Map) {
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

        final fallbackName = 'explore.unknown_business'.tr();
        final rawBizName = (row['business_name'] ?? '').toString().trim();
        final shopName = rawBizName.isNotEmpty ? rawBizName : fallbackName;

        return {
          'id': row['id'],
          'name': shopName,
          'business_name': shopName,
          'business_handle': (row['business_handle'] ?? row['handle'] ?? '').toString().trim(),
          'category': row['business_industry'] ?? 'service',
          'business_industry': row['business_industry'] ?? 'service',
          'business_type': row['business_type'] ?? (opHours is Map ? opHours['business_type'] : null),
          'category_group': row['category_group'] ?? (opHours is Map ? opHours['category_group'] : null),
          'booking_mode': row['booking_mode'] ?? (opHours is Map ? opHours['booking_mode'] : null),
          'is_open': row['is_open'],
          if (hasLoadedReadiness) 'has_active_catalog': readyCatalogBizIds.contains(bId),
          'location': LatLng(
            (row['latitude'] as num).toDouble(),
            (row['longitude'] as num).toDouble(),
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
          'phone': (row['business_phone'] ?? '').toString().trim(),
          'address': row['address_line'] ?? row['address_city'] ?? '',
          'openHour': parsedOpenHour,
          'openMinute': parsedOpenMin,
          'closeHour': parsedCloseHour,
          'closeMinute': parsedCloseMin,
          'operating_hours': opHours,
          'rating': (row['rating_average'] as num?)?.toDouble() ??
              (row['rating'] as num?)?.toDouble() ??
              0.0,
          'reviews': (row['total_reviews'] as num?)?.toInt() ??
              (row['review_count'] as num?)?.toInt() ??
              0,
          'services': <String>[],
        };
      })
          .where(NgamCategoryCatalog.isShopReadyForDiscovery)
          .toList();

      setState(() {
        _realShops = updatedShops;
        _sortShopsByDistance();
      });
    }, onError: (error) {
      debugPrint('Supabase Stream Error: $error');
    });
  }

  void _onSearchFocusChanged() {
    if (_searchFocus.hasFocus && mounted) {
      setState(() {
        _isSearchPanelOpen = true; // Open panel when tapped
      });
    }
  }

  bool _handleInTabBack() {
    if (!mounted) return false;
    if (_isNavigating) {
      _stopNavigation();
      return true;
    }
    if (_isProfileOpen) {
      setState(() => _isProfileOpen = false);
      ExploreView.isMobileProfileSheetOpen = false;
      BottomNavCustomer.isVisible.value = true;
      return true;
    }
    if (_searchFocus.hasFocus || _searchController.text.isNotEmpty || _isSearchPanelOpen) {
      _killFocus();
      _clearSearch();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    if (ExploreView.activeBackHandler == _handleInTabBack) {
      ExploreView.activeBackHandler = null;
    }
    ExploreView.isMobileProfileSheetOpen = false;
    BottomNavCustomer.isVisible.value = true;
    _shopsSubscription?.cancel();
    _minuteTicker?.cancel();
    _snapBackTimer?.cancel();
    _pageController.dispose();
    _desktopCarouselController.dispose();
    _positionStream?.cancel();
    _debounce?.cancel();
    CustomerDesktopSidebar.isExpandedNotifier.removeListener(_onSidebarExpandedChanged);
    ExploreView.pendingSearch.removeListener(_consumePendingSearch);
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchFocus.dispose();
    _searchController.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  void _onSidebarExpandedChanged() {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final bool isLandscape = media.size.width > media.size.height;
    final bool isDesktop = media.size.width >= 768 || (isLandscape && media.size.width >= 500);
    if (!isDesktop) return;

    setState(() {}); // Kemas kini anjakan komponen desktop mengikut kelebaran sidebar

    // Kira semula titik tengah peta dan gerakkan kamera secara lancar
    if (_isNavigating && _routePoints.isNotEmpty) {
      _fitRouteBounds(_routePoints);
    } else if (_selectedShop != null) {
      double currentZoom = _mapController.camera.zoom;
      LatLng newCenter = _getDynamicCenterOffset(_selectedShop!, currentZoom);
      _animatedMapMove(newCenter, currentZoom);
    } else if (_followUser) {
      _recenterMapOnUser(animated: true);
    }
  }

  // --- 3. CORE LOGIC ---

  void _animatedMapMove(LatLng destLocation, double destZoom) {
    if (!_isMapReady) return;
    final latTween = Tween<double>(begin: _mapController.camera.center.latitude,
        end: destLocation.latitude);
    final lngTween = Tween<double>(
        begin: _mapController.camera.center.longitude,
        end: destLocation.longitude);
    final zoomTween = Tween<double>(
        begin: _mapController.camera.zoom, end: destZoom);

    var controller = AnimationController(
        duration: const Duration(milliseconds: 1000), vsync: this);
    Animation<double> animation = CurvedAnimation(
        parent: controller, curve: Curves.fastOutSlowIn);

    controller.addListener(() {
      _mapController.move(
          LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
          zoomTween.evaluate(animation));
    });
    animation.addStatusListener((status) {
      if (status == AnimationStatus.completed) controller.dispose();
    });
    controller.forward();
  }

  void _killFocus() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) {
      setState(() {
        _isSearchPanelOpen = false; // Completely hides the glass panel
      });
    }
  }

  void _hideKeyboardOnly() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _onMapInteractionStart() {
    _killFocus(); // FIX 2: Kill keyboard as soon as user starts dragging the map
    _snapBackTimer?.cancel();
    if (_followUser) setState(() => _followUser = false);
  }

  void _startSnapBackTimer() {
    _snapBackTimer?.cancel();
    _snapBackTimer = Timer(const Duration(seconds: 5), () {
      // Fixed: Removed _searchResults dependency here
      if (mounted && !_followUser && _selectedShop == null &&
          _searchController.text.isEmpty) {
        setState(() => _followUser = true);
        _animatedMapMove(_currentLocation, _mapController.camera.zoom);
      }
    });
  }

  void _onCarouselPageChanged(int index) {
    if (_isMapLocked) return; // STOP if we are currently handling a pin tap

    if (_pageController.page?.round() == index) {
      setState(() {
        _selectedShop = _displayedShops[index]; // Change here
        _followUser = false;
      });

      LatLng targetLocation = _displayedShops[index]['location'];

      // Apply the ADAPTIVE offset here too
      LatLng offsetLocation = LatLng(
          targetLocation.latitude + _adaptiveOffset,
          targetLocation.longitude
      );

      _animatedMapMove(offsetLocation, _mapController.camera.zoom);
    }
  }

  void _onMapPinTapped(Map<String, dynamic> shop, int index, {double? targetZoom}) {
    _killFocus();

    _isMapLocked = true;

    setState(() {
      _selectedShop = shop;
      _followUser = false;
      _isProfileOpen = true;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pageController.hasClients) {
        _pageController.animateToPage(index, duration: const Duration(milliseconds: 500), curve: Curves.easeInOut);
      }
      if (_desktopCarouselController.hasClients) {
        final double targetScroll = (index * 324.0).clamp(0.0, _desktopCarouselController.position.maxScrollExtent);
        _desktopCarouselController.animateTo(
          targetScroll,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOutCubic,
        );
      }

      double currentZoom = targetZoom ?? _mapController.camera.zoom;
      LatLng offsetLocation = _getDynamicCenterOffset(shop, currentZoom);
      _animatedMapMove(offsetLocation, currentZoom);

      _showBusinessProfile(context, shop);
    });

    Future.delayed(const Duration(milliseconds: 1000), () {
      if (mounted) _isMapLocked = false;
    });
  }

  void _onCarouselCardTapped(Map<String, dynamic> shop, int index, bool isDesktop) {
    if (!isDesktop) {
      _onMapPinTapped(shop, index);
      return;
    }

    _killFocus();
    _isMapLocked = true;
    setState(() {
      _selectedShop = shop;
      _followUser = false;
      _isProfileOpen = true; // Popup kedai dibuka terus di sebelah kiri
    });

    if (_desktopCarouselController.hasClients) {
      final double targetScroll = (index * 324.0).clamp(0.0, _desktopCarouselController.position.maxScrollExtent);
      _desktopCarouselController.animateTo(
        targetScroll,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOutCubic,
      );
    }

    double currentZoom = _mapController.camera.zoom;
    LatLng offsetLocation = _getDynamicCenterOffset(shop, currentZoom);
    _animatedMapMove(offsetLocation, currentZoom);

    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) _isMapLocked = false;
    });
  }

  void _scrollDesktopCarousel({required bool forward}) {
    if (!_desktopCarouselController.hasClients) return;
    final double scrollDelta = forward ? 648.0 : -648.0;
    final double target = (_desktopCarouselController.offset + scrollDelta)
        .clamp(0.0, _desktopCarouselController.position.maxScrollExtent);
    _desktopCarouselController.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOutCubic,
    );
  }

  int _pendingRetries = 0;
  void _consumePendingSearch() {
    final req = ExploreView.pendingSearch.value;
    if (req == null || !mounted) return;
    if (req.categoryId != null) {
      // Wait until shops have loaded so the filter has data.
      if (_nearbyShops.isEmpty && _pendingRetries < 20) {
        _pendingRetries++;
        Future.delayed(const Duration(milliseconds: 300), _consumePendingSearch);
        return;
      }
      _pendingRetries = 0;
      ExploreView.pendingSearch.value = null;
      final id = req.categoryId!;
      String label = NgamCategoryCatalog.titleKeyFor(id)?.tr() ?? id;
      for (final g in _getCategoryTree(context)) {
        if (g['id'] == id) {
          label = g['label'].toString();
          break;
        }
        for (final s in (g['sub'] as List)) {
          if (s['id'] == id) {
            label = s['label'].toString();
            break;
          }
        }
      }
      _executeCategorySearch(id, label);
    } else {
      ExploreView.pendingSearch.value = null;
      if (req.query != null && req.query!.isNotEmpty) {
        _searchController.text = req.query!;
        _handleSearch(req.query!);
      }
      if (req.focusSearch) _searchFocus.requestFocus();
    }
  }

  void _executeCategorySearch(String categoryId, String categoryLabel, {bool isGroup = false}) {
    _killFocus();
    _searchController.text = categoryLabel;

    List<String> targetIds = [categoryId];
    if (isGroup) {
      final tree = _getCategoryTree(context);
      final matchIdx = tree.indexWhere((g) => g['id'] == categoryId);
      if (matchIdx >= 0) {
        targetIds = [
          categoryId,
          ...(tree[matchIdx]['sub'] as List).map((s) => s['id'].toString()),
        ];
      }
    }

    List<Map<String, dynamic>> results = _nearbyShops.where((shop) {
      if (NgamCategoryCatalog.matchesShop(shop, categoryId)) return true;
      return targetIds.any((tid) => NgamCategoryCatalog.matchesShop(shop, tid));
    }).toList();
    _applySearchResults(results, categoryLabel);
  }

  void _applySearchResults(List<Map<String, dynamic>> results, String queryLabel) {
    setState(() {
      _displayedShops = results;
      _activeSearchQuery = queryLabel;
      _searchMatchedCategories = [];
      _searchMatchedShops = [];
      _isSearching = false;
      _selectedShop = results.isNotEmpty ? results.first : null;
    });

    if (results.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(0);
        }
        if (_desktopCarouselController.hasClients) {
          _desktopCarouselController.jumpTo(0.0);
        }
      });
      Future.delayed(const Duration(milliseconds: 50), () {
        if (!mounted) return;
        _animatedMapMove(results.first['location'], 15.0);
      });
    }
  }

  void _handleSearch(String query) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();

    if (query.isEmpty) {
      setState(() {
        _isSearching = false;
        _searchMatchedCategories = [];
        _searchMatchedShops = [];
        _displayedShops = List.from(_nearbyShops);
        _activeSearchQuery = null;
      });
      return;
    }

    setState(() => _isSearching = true);

    _debounce = Timer(const Duration(milliseconds: 300), () {
      final String q = query.trim().toLowerCase();
      List<Map<String, dynamic>> catMatches = [];
      List<Map<String, dynamic>> shopMatches = [];

      for (var group in _getCategoryTree(context)) {
        final gLabel = group['label'].toString().toLowerCase();
        final gId = group['id'].toString().toLowerCase();
        final gSyns = (group['synonyms'] as List?)?.cast<String>() ?? const <String>[];
        if (gLabel.contains(q) || gId.contains(q) || gSyns.any((s) => s.contains(q))) {
          catMatches.add({
            'type': 'group',
            'label': group['label'],
            'id': group['id'],
            'icon': group['icon'],
            'sub': group['sub'],
          });
        }
        for (var sub in (group['sub'] as List)) {
          final sLabel = sub['label'].toString().toLowerCase();
          final sId = sub['id'].toString().toLowerCase();
          final sSyns = (sub['synonyms'] as List?)?.cast<String>() ?? const <String>[];
          if (sLabel.contains(q) || sId.contains(q) || sSyns.any((s) => s.contains(q))) {
            catMatches.add({
              'type': 'sub',
              'label': sub['label'],
              'id': sub['id'],
              'icon': sub['icon'] ?? group['icon'],
            });
          }
        }
      }

      for (var shop in _nearbyShops) {
        final name = (shop['name'] ?? '').toString().toLowerCase();
        final catLabel = NgamCategoryCatalog.formatShopLabel(shop);
        if (name.contains(q)) {
          shopMatches.add({'shop': shop, 'match_reason': null});
        } else if (catLabel.toLowerCase().contains(q) ||
            NgamCategoryCatalog.matchesShop(shop, q)) {
          shopMatches.add({
            'shop': shop,
            'match_reason': AppLocalizations.of(context)!.searchMatchProvides(catLabel),
          });
        } else if (shop['services'] != null) {
          List<String> services = List<String>.from(shop['services']);
          var matchedSrv = services.where((s) => s.toLowerCase().contains(q));
          if (matchedSrv.isNotEmpty) {
            shopMatches.add({
              'shop': shop,
              'match_reason': AppLocalizations.of(context)!.searchMatchProvides(matchedSrv.first),
            });
          }
        }
      }

      if (mounted) {
        setState(() {
          _isSearching = false;
          _searchMatchedCategories = catMatches;
          _searchMatchedShops = shopMatches;
        });
      }
    });
  }

  void _executeSearch(String query) {
    _killFocus();
    if (query.trim().isEmpty) {
      _clearSearch();
      return;
    }
    List<Map<String, dynamic>> results = _searchMatchedShops.map((e) => e['shop'] as Map<String, dynamic>).toList();
    _applySearchResults(results, query);
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _searchMatchedCategories = [];
      _searchMatchedShops = [];
      _isSearching = false;
      _displayedShops = List.from(_nearbyShops);
      _activeSearchQuery = null;
      _selectedShop = null;
    });
  }

  void _openQrScanner() async {
    final scannedData = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QRScannerScreen()),
    );

    if (scannedData == null || scannedData.isEmpty || !mounted) return;

    _handleScannedStoreQr(scannedData);
  }

  bool _isWalkInEnabled(Map<String, dynamic> shop) {
    final oh = shop['operating_hours'];
    if (oh is Map) {
      if (oh['enable_walkin'] is bool) return oh['enable_walkin'] as bool;
      if (oh['service_modes'] is List) {
        return (oh['service_modes'] as List).map((e) => e.toString()).contains('walkin');
      }
    }
    return true;
  }

  bool _isBookingEnabled(Map<String, dynamic> shop) {
    final oh = shop['operating_hours'];
    if (oh is Map) {
      if (oh['enable_booking'] is bool) return oh['enable_booking'] as bool;
      if (oh['service_modes'] is List) {
        return (oh['service_modes'] as List).map((e) => e.toString()).contains('booking');
      }
    }
    return true;
  }

  void _handleScannedStoreQr(String rawData) {
    NgamQrRouteHelper.handleScannedQr(context, rawData);
  }

  Future<void> _loadCachedLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final double? lat = prefs.getDouble('cached_user_lat');
      final double? lng = prefs.getDouble('cached_user_lng');
      if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
        if (mounted) {
          _updateUserLocation(LatLng(lat, lng), moveMap: true);
        }
      }
    } catch (e) {
      debugPrint('Error loading cached location: $e');
    }
  }

  Future<void> _cacheUserLocation(double lat, double lng) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('cached_user_lat', lat);
      await prefs.setDouble('cached_user_lng', lng);
    } catch (_) {}
  }

  void _updateUserLocation(LatLng newLocation, {bool moveMap = false}) {
    if (!mounted) return;
    _currentLocation = newLocation;
    _cacheUserLocation(newLocation.latitude, newLocation.longitude);
    _sortShopsByDistance();
    setState(() {});

    if (moveMap && _isMapReady && _followUser) {
      _recenterMapOnUser();
    }
  }

  void _sortShopsByDistance() {
    if (_realShops.isEmpty) return;

    _realShops.sort((a, b) {
      final locA = a['location'] is LatLng ? a['location'] as LatLng : const LatLng(0, 0);
      final locB = b['location'] is LatLng ? b['location'] as LatLng : const LatLng(0, 0);
      double distA = Geolocator.distanceBetween(
        _currentLocation.latitude, _currentLocation.longitude,
        locA.latitude, locA.longitude,
      );
      double distB = Geolocator.distanceBetween(
        _currentLocation.latitude, _currentLocation.longitude,
        locB.latitude, locB.longitude,
      );
      return distA.compareTo(distB);
    });

    _nearbyShops = List.from(_realShops);

    if (_searchController.text.isEmpty && _activeSearchQuery == null) {
      _displayedShops = List.from(_realShops);
    }
  }

  void _recenterMapOnUser({bool animated = true}) {
    if (!_isMapReady) return;
    double zoom = 14.0;
    try {
      zoom = _mapController.camera.zoom;
    } catch (_) {}

    final media = MediaQuery.of(context);
    final double screenWidth = media.size.width;
    final double screenHeight = media.size.height;
    final bool isLandscape = screenWidth > screenHeight;
    final bool isDesktop = screenWidth >= 768 || (isLandscape && screenWidth >= 500);
    LatLng offsetLocation;

    if (isDesktop) {
      final bool isSidebarExpanded = CustomerDesktopSidebar.isExpandedNotifier.value;
      final double sidebarWidth = CustomerDesktopSidebar.getSidebarTotalWidth(context, isSidebarExpanded);
      final double gap = 18.0;
      final double panelWidth = (screenWidth * 0.30).clamp(350.0, 440.0);
      final double leftObstruction = (_isProfileOpen && _selectedShop != null)
          ? (sidebarWidth + gap + panelWidth)
          : (sidebarWidth);

      final double visibleCenterX = (leftObstruction + gap + screenWidth) / 2.0;
      final double visibleMapHeight = screenHeight - 140.0;
      final double visibleCenterY = (visibleMapHeight / 2.0);

      final double dx = visibleCenterX - (screenWidth / 2.0);
      final double dy = visibleCenterY - (screenHeight / 2.0);

      double degreesPerPixelAtZoom14 = 0.0055 / 64.0;
      double scale = pow(2, 14.0 - zoom).toDouble();

      final double latOffset = dy * degreesPerPixelAtZoom14 * scale;
      final double lonOffset = dx * degreesPerPixelAtZoom14 * scale;

      offsetLocation = LatLng(
        _currentLocation.latitude + latOffset,
        _currentLocation.longitude - lonOffset,
      );
    } else {
      double adaptiveOffset = _baseLatitudeOffset * pow(2, 14.0 - zoom);
      offsetLocation = LatLng(
        _currentLocation.latitude + adaptiveOffset,
        _currentLocation.longitude,
      );
    }

    if (animated) {
      _animatedMapMove(offsetLocation, zoom);
    } else {
      _mapController.move(offsetLocation, zoom);
    }
  }

  Future<void> _onGpsButtonPressed() async {
    setState(() => _followUser = true);
    _recenterMapOnUser(animated: true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          showGlassToast(
            context,
            'customer.gps_disabled_toast'.tr(),
            type: GlassToastType.warning,
          );
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          if (mounted) {
            showGlassToast(
              context,
              'explore.location_permission_required'.tr(),
              type: GlassToastType.warning,
            );
          }
          return;
        }
      }

      Position freshPos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (mounted) {
        _updateUserLocation(LatLng(freshPos.latitude, freshPos.longitude), moveMap: true);
        showGlassToast(context, 'explore.location_updated'.tr(), type: GlassToastType.success);
      }
    } catch (e) {
      debugPrint('GPS button position fetch error: $e');
    }
  }

  Future<void> _initLocationTracking() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
    }

    // 1. Try last known position immediately
    try {
      Position? lastPos = await Geolocator.getLastKnownPosition();
      if (lastPos != null && mounted) {
        _updateUserLocation(LatLng(lastPos.latitude, lastPos.longitude), moveMap: true);
      }
    } catch (_) {}

    // 2. Fetch fresh position with 12s timeout for cold starts
    try {
      Position curPos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (mounted) {
        _updateUserLocation(LatLng(curPos.latitude, curPos.longitude), moveMap: true);
      }
    } catch (e) {
      debugPrint("Initial GPS position grab error/timeout: $e");
    }

    // 3. Listen to live position stream
    _positionStream?.cancel();
    _positionStream = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 3,
      ),
    ).listen((Position pos) {
      if (!mounted) return;
      _updateUserLocation(LatLng(pos.latitude, pos.longitude), moveMap: _followUser);
    });
  }

  String _getDistanceString(LatLng shopLocation) {
    double m = Geolocator.distanceBetween(
      _currentLocation.latitude,
      _currentLocation.longitude,
      shopLocation.latitude,
      shopLocation.longitude,
    );
    // Returns just "447 m" or "1.2 km"
    return m < 1000 ? "${m.toStringAsFixed(0)} m" : "${(m / 1000).toStringAsFixed(1)} km";
  }

  Map<String, dynamic>? _todayScheduleEntry(Map<String, dynamic> shop, DateTime now) {
    final oh = shop['operating_hours'];
    if (oh is! Map) return null;
    final weekly = oh['weekly_schedule'];
    if (weekly is! List || weekly.isEmpty) return null;
    const dayNames = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final todayName = dayNames[now.weekday - 1].toLowerCase();
    for (final item in weekly) {
      if (item is Map && (item['day']?.toString().toLowerCase() ?? '') == todayName) {
        return Map<String, dynamic>.from(item);
      }
    }
    return null;
  }

  DateTime _getTodayCloseDateTime(Map<String, dynamic> shop, DateTime now) {
    int closeH = shop['closeHour'] ?? 22;
    int closeM = shop['closeMinute'] ?? 0;
    final todayItem = _todayScheduleEntry(shop, now);
    final closeStr = todayItem?['close']?.toString();
    if (closeStr != null && closeStr.contains(':')) {
      final p = closeStr.split(':');
      final h = int.tryParse(p[0]);
      final m = int.tryParse(p[1]);
      if (h != null && m != null) {
        closeH = h;
        closeM = m;
      }
    }
    return DateTime(now.year, now.month, now.day, closeH, closeM);
  }

  ShopStatus _getShopStatus(Map<String, dynamic> shop) {
    final DateTime now = DateTime.now();
    final oh = shop['operating_hours'];

    // 1. Check special holidays
    if (oh is Map && oh['special_holidays'] is List) {
      final todayDateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      for (final rawH in (oh['special_holidays'] as List)) {
        if (rawH is! Map) continue;
        final hDate = rawH['date']?.toString();
        final bool isClosed = rawH['isClosed'] == true || rawH['is_closed'] == true;
        if (hDate == todayDateStr && isClosed) {
          return ShopStatus.closed;
        }
      }
    }

    // 2. Check manual open/close toggle & rush mode
    if (shop['is_open'] == false) {
      return ShopStatus.closed;
    }
    if (oh is Map && oh['is_rush_mode'] == true) {
      return ShopStatus.closed;
    }

    // 3. Check weekly schedule for today
    int openHour = shop['openHour'] ?? 9;
    int openMin = shop['openMinute'] ?? 0;
    int closeHour = shop['closeHour'] ?? 22;
    int closeMin = shop['closeMinute'] ?? 0;

    final todayItem = _todayScheduleEntry(shop, now);
    if (todayItem != null) {
      final bool isOpenToday =
          todayItem['isOpen'] != false && todayItem['is_open'] != false;
      if (!isOpenToday) {
        return ShopStatus.closed;
      }
      final openStr = todayItem['open']?.toString();
      final closeStr = todayItem['close']?.toString();
      if (openStr != null && openStr.contains(':')) {
        final p = openStr.split(':');
        openHour = int.tryParse(p[0]) ?? openHour;
        openMin = int.tryParse(p[1]) ?? openMin;
      }
      if (closeStr != null && closeStr.contains(':')) {
        final p = closeStr.split(':');
        closeHour = int.tryParse(p[0]) ?? closeHour;
        closeMin = int.tryParse(p[1]) ?? closeMin;
      }
    }

    DateTime openTime = DateTime(now.year, now.month, now.day, openHour, openMin);
    DateTime closeTime = DateTime(now.year, now.month, now.day, closeHour, closeMin);

    // Midnight Rollover Logic (e.g., 6PM to 3AM)
    if (closeTime.isBefore(openTime)) {
      if (now.isAfter(openTime)) {
        closeTime = closeTime.add(const Duration(days: 1));
      } else {
        openTime = openTime.subtract(const Duration(days: 1));
      }
    }

    if (now.isBefore(openTime) || now.isAfter(closeTime)) {
      return ShopStatus.closed;
    }

    final int minutesLeft = closeTime.difference(now).inMinutes;
    if (minutesLeft >= 0 && minutesLeft <= 30) {
      return ShopStatus.closingSoon;
    }

    return ShopStatus.open;
  }

  LiquidGlassSettings _getGlassSettings(bool isDark, {double blur = 2.0}) {
    return isDark
        ? LiquidGlassSettings(
      thickness: 0.1,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: 0.1,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    )
        : LiquidGlassSettings(
      thickness: 0.1,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: 0.2,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    );
  }

  // --- ACTION BUTTON LOGIC ---
  String _extractShopPhone(Map<String, dynamic> shop) {
    final oh = shop['operating_hours'];
    final candidates = [
      shop['phone'],
      shop['business_phone'],
      shop['contact'],
      if (oh is Map) oh['phone'],
      if (oh is Map) oh['whatsapp'],
    ];
    for (final c in candidates) {
      final s = (c ?? '').toString().trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  String _normalizePhoneForChat(String rawPhone) {
    final digits = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.startsWith('+')) return digits.substring(1);
    if (digits.startsWith('0')) return '6$digits';
    return digits;
  }

  Future<void> _makeCall(Map<String, dynamic> shop) async {
    final phone = _extractShopPhone(shop);
    if (phone.isEmpty) {
      showGlassToast(
        context,
        'explore.no_phone_available'.tr(),
        type: GlassToastType.warning,
      );
      return;
    }
    final Uri uri = Uri(scheme: 'tel', path: phone);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      showGlassToast(
        context,
        'explore.call_launch_failed'.tr(),
        isError: true,
      );
    }
  }

  void _shareShop(Map<String, dynamic> shop, bool isDark) {
    final String shopName =
        (shop['name'] ?? shop['business_name'] ?? 'explore.unknown_business'.tr())
            .toString()
            .trim();
    final String shopId = (shop['id'] ?? '').toString().trim();
    final String handle = (shop['business_handle'] ?? shop['handle'] ?? '').toString().trim();
    final String shareUrl = AppEnvUrls.storeUrl(
      handle: handle.isNotEmpty ? handle : null,
      businessId: shopId.isNotEmpty ? shopId : null,
    );
    final String shareMessage = 'explore.share_shop_message'.tr(args: [shopName, shareUrl]);
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final Color textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.of(ctx).padding.bottom,
          ),
          child: GlassContainer(
            useOwnLayer: true,
            quality: GlassQuality.standard,
            shape: const LiquidRoundedSuperellipse(borderRadius: 28.0),
            settings: LiquidGlassSettings(
              thickness: 0.1,
              blur: 14.0,
              glassColor: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.85),
              lightIntensity: isDark ? 0.3 : 1.0,
              ambientStrength: isDark ? 0.15 : 0.4,
              saturation: 1.0,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28.0),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.15)
                      : Colors.white.withValues(alpha: 0.5),
                  width: 0.9,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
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
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  Text(
                    shopName,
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
                    shareUrl.replaceFirst('https://', ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const HugeIcon(
                      icon: HugeIcons.strokeRoundedCopy01,
                      color: Color(0xFF3B82F6),
                      size: 22,
                    ),
                    title: Text(
                      'explore.copy_store_link'.tr(),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await Clipboard.setData(ClipboardData(text: shareUrl));
                      if (mounted) {
                        showGlassToast(
                          context,
                          'share_sheet.link_copied'.tr(),
                          icon: HugeIcons.strokeRoundedCopy01,
                        );
                      }
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const HugeIcon(
                      icon: HugeIcons.strokeRoundedWhatsapp,
                      color: Color(0xFF10B981),
                      size: 22,
                    ),
                    title: Text(
                      'store.whatsapp'.tr(),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      final waUri = Uri.parse(
                        'https://wa.me/?text=${Uri.encodeComponent(shareMessage)}',
                      );
                      if (await canLaunchUrl(waUri)) {
                        await launchUrl(waUri, mode: LaunchMode.externalApplication);
                      } else {
                        await Clipboard.setData(ClipboardData(text: shareUrl));
                        if (mounted) {
                          showGlassToast(
                            context,
                            'share_sheet.link_copied'.tr(),
                            icon: HugeIcons.strokeRoundedCopy01,
                          );
                        }
                      }
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const HugeIcon(
                      icon: HugeIcons.strokeRoundedShare01,
                      color: Color(0xFF8B5CF6),
                      size: 22,
                    ),
                    title: Text(
                      'explore.share_more_options'.tr(),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        await SharePlus.instance.share(
                          ShareParams(
                            text: shareMessage,
                            subject: '$shopName | Ngam',
                          ),
                        );
                      } catch (_) {
                        await Clipboard.setData(ClipboardData(text: shareUrl));
                        if (mounted) {
                          showGlassToast(
                            context,
                            'share_sheet.link_copied'.tr(),
                            icon: HugeIcons.strokeRoundedCopy01,
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _getDirections(
    Map<String, dynamic> shop, {
    BuildContext? sheetContext,
  }) async {
    final double destLat = shop['location']?.latitude ??
        (shop['latitude'] as num?)?.toDouble() ??
        3.1415;
    final double destLng = shop['location']?.longitude ??
        (shop['longitude'] as num?)?.toDouble() ??
        101.6865;
    final double userLat = _currentLocation.latitude;
    final double userLng = _currentLocation.longitude;

    if (mounted) {
      setState(() {
        _isProfileOpen = false;
        _selectedShop = shop;
        _navTargetShop = shop;
      });
      if (sheetContext != null &&
          ExploreView.isMobileProfileSheetOpen &&
          sheetContext.mounted &&
          Navigator.of(sheetContext).canPop()) {
        ExploreView.isMobileProfileSheetOpen = false;
        Navigator.of(sheetContext).pop();
      }
    }

    final destName = (shop['name'] ?? 'explore.destination'.tr()).toString();
    showGlassToast(
      context,
      'explore.preparing_route'.tr(args: [destName]),
      icon: HugeIcons.strokeRoundedRoute01,
    );

    try {
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/$userLng,$userLat;$destLng,$destLat?overview=full&geometries=geojson&steps=true',
      );

      final response = await http
          .get(
            url,
            headers: kIsWeb ? null : const {'User-Agent': 'NgamApp/1.0'},
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final routes = data['routes'] as List<dynamic>?;
        if (routes != null && routes.isNotEmpty) {
          final route = routes[0];
          final geometry = route['geometry'];
          final coords = geometry['coordinates'] as List<dynamic>;
          final List<LatLng> points = coords.map((c) => LatLng(
            (c[1] as num).toDouble(),
            (c[0] as num).toDouble(),
          )).toList();

          final double distMeters = (route['distance'] as num?)?.toDouble() ?? 0.0;
          final double durSeconds = (route['duration'] as num?)?.toDouble() ?? 0.0;

          String distStr;
          if (distMeters >= 1000) {
            distStr = '${(distMeters / 1000).toStringAsFixed(1)} km';
          } else {
            distStr = '${distMeters.round()} m';
          }

          final int mins = (durSeconds / 60).round();
          String durStr = mins > 0 ? '$mins min' : '1 min';

          String instruction = 'explore.heading_towards'.tr(args: [destName]);
          dynamic maneuverIcon = HugeIcons.strokeRoundedNavigation03;
          String nextManeuverDist = '';
          final List<Map<String, dynamic>> parsedSteps = [];

          final legs = route['legs'] as List<dynamic>?;
          if (legs != null && legs.isNotEmpty && legs[0]['steps'] != null) {
            final steps = legs[0]['steps'] as List<dynamic>;

            for (int i = 0; i < steps.length; i++) {
              final step = steps[i];
              final double sDist = (step['distance'] as num?)?.toDouble() ?? 0.0;
              final String sName = step['name']?.toString() ?? '';
              final man = step['maneuver'] as Map<String, dynamic>?;
              final modifier = man?['modifier']?.toString().toLowerCase() ?? '';
              final type = man?['type']?.toString().toLowerCase() ?? '';

              String stepDistStr = sDist >= 1000 ? '${(sDist / 1000).toStringAsFixed(1)} km' : '${sDist.round()} m';
              dynamic stepIcon = HugeIcons.strokeRoundedArrowUp01;
              String stepInstruction = '';

              if (modifier.contains('left')) {
                stepIcon = HugeIcons.strokeRoundedArrowTurnBackward;
                stepInstruction = sName.isNotEmpty
                    ? 'explore.nav_turn_left_onto'.tr(args: [sName])
                    : 'explore.nav_turn_left_ahead'.tr();
              } else if (modifier.contains('right')) {
                stepIcon = HugeIcons.strokeRoundedArrowTurnForward;
                stepInstruction = sName.isNotEmpty
                    ? 'explore.nav_turn_right_onto'.tr(args: [sName])
                    : 'explore.nav_turn_right_ahead'.tr();
              } else if (modifier.contains('u-turn') || modifier.contains('uturn')) {
                stepIcon = HugeIcons.strokeRoundedNavigation03;
                stepInstruction = 'explore.nav_u_turn'.tr();
              } else if (type == 'arrive') {
                stepIcon = HugeIcons.strokeRoundedFlag01;
                stepInstruction = 'explore.nav_arrive_at'.tr(args: [destName]);
              } else {
                stepIcon = HugeIcons.strokeRoundedArrowUp01;
                stepInstruction = sName.isNotEmpty
                    ? 'explore.nav_continue_onto'.tr(args: [sName])
                    : 'explore.nav_continue_straight'.tr();
              }

              parsedSteps.add({
                'distance': stepDistStr,
                'rawDistance': sDist,
                'instruction': stepInstruction,
                'icon': stepIcon,
                'name': sName,
              });
            }

            if (steps.isNotEmpty) {
              final double nextDist = (steps[0]['distance'] as num?)?.toDouble() ?? 0.0;
              nextManeuverDist = nextDist >= 1000 ? '${(nextDist / 1000).toStringAsFixed(1)} km' : '${nextDist.round()} m';
              if (steps.length > 1 && parsedSteps.length > 1) {
                instruction = parsedSteps[1]['instruction'];
                maneuverIcon = parsedSteps[1]['icon'];
              }
            }
          }

          double initialBearing = 0.0;
          if (points.length >= 2) {
            initialBearing = _calculateBearing(points[0], points[1]);
          }

          if (mounted) {
            BottomNavCustomer.isVisible.value = false;
            setState(() {
              _routePoints = points;
              _navDistance = distStr;
              _navDuration = durStr;
              _navInstruction = instruction;
              _navManeuverIcon = maneuverIcon;
              _nextManeuverDistance = nextManeuverDist.isNotEmpty ? nextManeuverDist : distStr;
              _navBearing = initialBearing;
              _parsedNavSteps = parsedSteps;
              _isNavStepsExpanded = false;
              _isNavigating = true;
            });
            _fitRouteBounds(points);
          }
          return;
        }
      }
    } catch (e) {
      debugPrint('[ExploreView] In-app route fetch error: $e');
    }

    // Fallback: If route fetch fails, draw straight-line route and alert user
    if (mounted) {
      BottomNavCustomer.isVisible.value = false;
      setState(() {
        _routePoints = [_currentLocation, LatLng(destLat, destLng)];
        _navDistance = _getDistanceString(shop['location']);
        _navDuration = '~10 min';
        _navInstruction = 'explore.heading_towards'.tr(args: [destName]);
        _nextManeuverDistance = _navDistance;
        _navBearing = _calculateBearing(_currentLocation, LatLng(destLat, destLng));
        _navManeuverIcon = HugeIcons.strokeRoundedNavigation03;
        _parsedNavSteps = [];
        _isNavStepsExpanded = false;
        _isNavigating = true;
      });
      _fitRouteBounds(_routePoints);
    }
  }

  void _stopNavigation() {
    if (!ExploreView.isMobileProfileSheetOpen) {
      BottomNavCustomer.isVisible.value = true;
    }
    setState(() {
      _isNavigating = false;
      _routePoints = [];
      _navTargetShop = null;
      _parsedNavSteps = [];
      _isNavStepsExpanded = false;
    });
    try {
      _mapController.rotate(0.0);
    } catch (_) {}
    showGlassToast(
      context,
      'explore.nav_ended'.tr(),
      icon: HugeIcons.strokeRoundedCheckmarkCircle02,
    );
  }

  void _openExternalMaps(Map<String, dynamic>? shop) async {
    if (shop == null) return;
    final double lat = shop['location']?.latitude ?? 3.1415;
    final double lng = shop['location']?.longitude ?? 101.6865;
    final String mapUrl = 'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng';
    final Uri uri = Uri.parse(mapUrl);

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _fitRouteBounds(List<LatLng> points) {
    if (points.isEmpty) return;
    try {
      double minLat = points.first.latitude;
      double maxLat = points.first.latitude;
      double minLng = points.first.longitude;
      double maxLng = points.first.longitude;
      for (final p in points) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      final bounds = LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));

      final double screenWidth = MediaQuery.of(context).size.width;
      final double screenHeight = MediaQuery.of(context).size.height;
      final bool isLandscape = screenWidth > screenHeight;
      final bool isDesktop = screenWidth >= 768 || (isLandscape && screenWidth >= 500);
      final double leftPad;
      final double rightPad;

      if (isDesktop) {
        final bool isSidebarExpanded = CustomerDesktopSidebar.isExpandedNotifier.value;
        final double sidebarWidth = CustomerDesktopSidebar.getSidebarTotalWidth(context, isSidebarExpanded);
        final bool isPanelActive = _isProfileOpen && _selectedShop != null;
        final double panelWidth = isPanelActive ? ((screenWidth * 0.30).clamp(350.0, 440.0) + 18.0) : 0.0;
        final double leftObstruction = sidebarWidth + panelWidth;
        // Berikan ruang selamat tambahan ~140px supaya marker pin dan kad popup kedai di atasnya (lebar ~188px) tidak terlindung di sebalik sidebar
        leftPad = leftObstruction + 140.0;
        rightPad = 80.0;
      } else {
        leftPad = 50.0;
        rightPad = 50.0;
      }

      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: EdgeInsets.fromLTRB(leftPad, 140, rightPad, 140),
        ),
      );
    } catch (e) {
      debugPrint('[ExploreView] Fit bounds error: $e');
    }
  }

  Widget _buildNavigationHUD(bool isDark, {required bool isDesktop}) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 24.0),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24.0),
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
            // Maneuver Icon in glowing cyan circle
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [Color(0xFF00E5FF), Color(0xFF0284C7)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.45),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Center(
                child: HugeIcon(
                  icon: _navManeuverIcon,
                  color: Colors.black,
                  size: 24,
                ),
              ),
            ),
            const SizedBox(width: 12),
            // Prominent Distance & Instruction
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      if (_nextManeuverDistance.isNotEmpty) ...[
                        Text(
                          _nextManeuverDistance,
                          style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          _navInstruction,
                          style: TextStyle(
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '•  $_navDuration  •  $_navDistance  •  ${_navTargetShop?['name'] ?? ''}',
                    style: TextStyle(
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Close button
            Tooltip(
              message: 'explore.end_navigation'.tr(),
              child: GestureDetector(
                onTap: _stopNavigation,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.redAccent.withValues(alpha: 0.15),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Center(
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      color: Colors.redAccent,
                      size: 15,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sleek Navigation Bottom Card: Shows destination details, ETA/distance, turn-by-turn steps, and external app launch
  Widget _buildNavigationBottomCard(bool isDark, {required bool isDesktop}) {
    if (_navTargetShop == null) return const SizedBox.shrink();

    final shop = _navTargetShop!;
    final String name = shop['name']?.toString() ?? 'explore.destination'.tr();
    final String? logoUrl = (shop['business_logo_url'] ?? shop['logo_url'] ?? shop['image'])?.toString().trim();
    final String category = NgamCategoryCatalog.formatShopLabel(shop);

    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 24.0),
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
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24.0),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Destination header row
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Row(
                children: [
                  // Thumbnail
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 48,
                      height: 48,
                      color: isDark ? Colors.white10 : Colors.black12,
                      child: (logoUrl != null && logoUrl.isNotEmpty)
                          ? NgamNetworkImage(
                              imageUrl: logoUrl,
                              cacheWidth: 200,
                              fit: BoxFit.cover,
                              errorBuilder: (_) => const HugeIcon(icon: HugeIcons.strokeRoundedStore01, color: Color(0xFF00E5FF)),
                            )
                          : const HugeIcon(icon: HugeIcons.strokeRoundedStore01, color: Color(0xFF00E5FF)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Title & Category
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _navDuration,
                                style: const TextStyle(
                                  color: Color(0xFF00E5FF),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '• $_navDistance • $category',
                                style: TextStyle(
                                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Toggle steps button
                  if (_parsedNavSteps.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isNavStepsExpanded = !_isNavStepsExpanded;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'explore.route_steps'.tr(),
                              style: TextStyle(
                                color: isDark ? Colors.white70 : const Color(0xFF334155),
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 4),
                            HugeIcon(
                              icon: _isNavStepsExpanded ? HugeIcons.strokeRoundedArrowDown01 : HugeIcons.strokeRoundedArrowUp01,
                              color: isDark ? Colors.white70 : const Color(0xFF334155),
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Expandable turn-by-turn steps
            if (_isNavStepsExpanded && _parsedNavSteps.isNotEmpty)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                constraints: const BoxConstraints(maxHeight: 180),
                margin: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                  itemCount: _parsedNavSteps.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 8,
                    color: isDark ? Colors.white10 : Colors.black12,
                  ),
                  itemBuilder: (context, i) {
                    final step = _parsedNavSteps[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                            ),
                            child: Center(
                              child: HugeIcon(
                                icon: step['icon'] ?? HugeIcons.strokeRoundedArrowUp01,
                                color: const Color(0xFF00E5FF),
                                size: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              step['instruction'] ?? '',
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            step['distance'] ?? '',
                            style: TextStyle(
                              color: isDark ? Colors.white54 : const Color(0xFF64748B),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),

            // Action buttons bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _openExternalMaps(shop),
                      icon: const HugeIcon(
                        icon: HugeIcons.strokeRoundedRoute01,
                        color: Colors.black,
                        size: 18,
                      ),
                      label: Text(
                        'explore.open_maps_app'.tr(),
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00E5FF),
                        foregroundColor: Colors.black,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Recenter Route
                  IconButton.filledTonal(
                    onPressed: () => _fitRouteBounds(_routePoints),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedTarget02,
                      color: Colors.white,
                      size: 18,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: isDark ? Colors.white12 : Colors.black12,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      padding: const EdgeInsets.all(12),
                    ),
                    tooltip: 'explore.recenter_route'.tr(),
                  ),
                  const SizedBox(width: 6),
                  // End Navigation
                  IconButton.filled(
                    onPressed: _stopNavigation,
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      color: Colors.white,
                      size: 18,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.redAccent.withValues(alpha: 0.85),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      padding: const EdgeInsets.all(12),
                    ),
                    tooltip: 'explore.end_navigation'.tr(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMessageOptions(BuildContext context, Map<String, dynamic> shop, bool isDark) {
    final phone = _extractShopPhone(shop);
    if (phone.isEmpty) {
      showGlassToast(
        context,
        'explore.no_phone_available'.tr(),
        type: GlassToastType.warning,
      );
      return;
    }

    final normalizedWa = _normalizePhoneForChat(phone);
    final telegramHandle = '+$normalizedWa';
    final l10n = AppLocalizations.of(context)!;
    BottomNavCustomer.isVisible.value = false;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.of(ctx).padding.bottom,
        ),
        child: GlassContainer(
          useOwnLayer: true,
          quality: GlassQuality.standard,
          shape: const LiquidRoundedSuperellipse(borderRadius: 24.0),
          settings: LiquidGlassSettings(
            thickness: 0.1,
            blur: 14.0,
            glassColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.85),
            lightIntensity: isDark ? 0.3 : 1.0,
            ambientStrength: isDark ? 0.15 : 0.4,
            saturation: 1.0,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24.0),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.15)
                    : Colors.white.withValues(alpha: 0.5),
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8, top: 4),
                  child: Text(
                    l10n.msgVia,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
                Divider(color: isDark ? Colors.white12 : Colors.black12),
                _buildMessageOption(
                  l10n.msgWhatsApp,
                  'https://wa.me/$normalizedWa',
                  isDark,
                  HugeIcons.strokeRoundedWhatsapp,
                ),
                _buildMessageOption(
                  l10n.msgTelegram,
                  'https://t.me/$telegramHandle',
                  isDark,
                  HugeIcons.strokeRoundedTelegram,
                ),
                _buildMessageOption(
                  l10n.msgSMS,
                  'sms:$phone',
                  isDark,
                  HugeIcons.strokeRoundedMessage01,
                ),
              ],
            ),
          ),
        ),
      ),
    ).then((_) {
      if (!ExploreView.isMobileProfileSheetOpen && !_isNavigating) {
        BottomNavCustomer.isVisible.value = true;
      }
    });
  }

  Widget _buildMessageOption(String title, String urlString, bool isDark, dynamic icon) {
    return ListTile(
      leading: HugeIcon(icon: icon, color: Colors.blue, size: 24),
      title: Text(title, style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
      trailing: HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, size: 14, color: isDark ? Colors.white30 : Colors.black26),
      onTap: () async {
        Navigator.pop(context); // Close the bottom sheet
        final Uri uri = Uri.parse(urlString);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final double screenWidth = media.size.width;
    final double screenHeight = media.size.height;
    final bool isLandscape = screenWidth > screenHeight;
    final bool isDesktop = screenWidth >= 768 || (isLandscape && screenWidth >= 500);
    final double searchWidth = (screenWidth * 0.40).clamp(340.0, 540.0);
    final double panelWidth = (screenWidth * 0.30).clamp(350.0, 440.0);
    final bool isSearchActive = _isSearchPanelOpen;
    // Di desktop, carousel tidak ditutup apabila panel kedai terbuka (ia cuma beralih ke kanan)
    final bool hideBottomPanel = _isNavigating || isSearchActive || (!isDesktop && _isProfileOpen);
    final double bottomPosition = hideBottomPanel
        ? -500
        : (isDesktop
            ? 24.0
            : (MediaQuery.of(context).viewInsets.bottom > 0
                ? MediaQuery.of(context).viewInsets.bottom + 20
                : 90.0));

    return GestureDetector(
      onTap: () {
          FocusScope.of(context).unfocus();
          _killFocus();
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: isDark ? const Color(0xFF1E1E1E) : const Color(0xFFEDE8DF),
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              Listener(
                onPointerDown: (_) => _onMapInteractionStart(),
                child: Stack(
                  children: [
                    // Base Map Land Background with subtle cartographic grid (Apple Maps / Waze style)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E1E1E) : const Color(0xFFEDE8DF),
                        ),
                        child: CustomPaint(
                          painter: _MapGridPlaceholderPainter(isDark: isDark),
                        ),
                      ),
                    ),
                    FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _currentLocation,
                    initialZoom: 14.0,

                    // --- 1. PREVENT ZOOMING OUT TOO FAR ---
                    minZoom: 3.5,
                    // Locks maximum zoom out (Lower number = further out)
                    maxZoom: 22.0,
                    // Optional: Prevents zooming in so far the tiles blur

                    // --- 2. PREVENT DRAGGING OFF THE MAP ---
                    cameraConstraint: CameraConstraint.contain(
                      bounds: LatLngBounds(
                        const LatLng(-90, -180),
                        // South-West corner of the world
                        const LatLng(90, 180), // North-East corner of the world
                      ),
                    ),

                    interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    onMapReady: () {
                      if (mounted) {
                        setState(() => _isMapReady = true);
                        if (_followUser) {
                          _recenterMapOnUser(animated: false);
                        }
                      }
                    },
                    onTap: (tapPosition, latLng) {
                      // FIX: Drops the keyboard and safely clears the advanced search state!
                      _killFocus();
                      _clearSearch();
                    },
                    onPositionChanged: (pos, hasGesture) {
                      if (hasGesture) {
                        _onMapInteractionStart();
                        // Dismiss the bottom sheet if it's open ONLY on mobile modal sheets
                        if (!isDesktop &&
                            ExploreView.isMobileProfileSheetOpen &&
                            _isProfileOpen &&
                            Navigator.of(context).canPop()) {
                          ExploreView.isMobileProfileSheetOpen = false;
                          _isProfileOpen = false;
                          Navigator.of(context).pop();
                        }
                      } else {
                        _startSnapBackTimer();
                      }
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
                      subdomains: const ['0', '1', '2', '3'],
                      userAgentPackageName: 'com.ngam.app',
                      retinaMode: RetinaMode.isHighDensity(context),
                      tileDisplay: const TileDisplay.fadeIn(
                        duration: Duration(milliseconds: 140),
                        startOpacity: 0.0,
                      ),
                      keepBuffer: 3,
                      panBuffer: 1,

                      tileBuilder: (context, tileWidget, tile) {
                        final Widget themedTile = isDark
                            ? ColorFiltered(
                                colorFilter: const ColorFilter.matrix([
                                  // Calibrated 1:1 Google Maps Dark Mode Color Matrix:
                                  // Land: Midnight Slate-Blue (#20263F ~ #1C2A40)
                                  // Built-up: Soft Indigo-Slate (#282E3F ~ #32384E)
                                  // Forests/Parks: Rich Dark Teal-Blue (#10353C ~ #123848)
                                  // Roads: Crisp Slate-Blue (#2C3653 / #55678B)
                                  // Labels: Clean Silver-White (#CED3D9 / #EEF0F3)
                                   0.489, -1.062, -0.418, 0.0, 272.461,
                                  -0.201, -0.165, -0.604, 0.0, 273.593,
                                  -0.155, -0.872,  0.174, 0.0, 270.512,
                                   0.0,    0.0,    0.0,   1.0,   0.0,
                                ]),
                                child: tileWidget,
                              )
                            : tileWidget;

                        // Seamless land background so unloaded or fading tiles never flash white
                        return ColoredBox(
                          color: isDark ? const Color(0xFF1C2A40) : const Color(0xFFEDE8DF),
                          child: themedTile,
                        );
                      },
                    ),

                    // ROUTE POLYLINE LAYER (In-App 3D Cyberpunk Neon Glow)
                    if (_routePoints.isNotEmpty)
                      PolylineLayer(
                        polylines: [
                          // 1. Outermost soft diffuse neon glow
                          Polyline(
                            points: _routePoints,
                            strokeWidth: 16.0,
                            color: const Color(0xFF00E5FF).withValues(alpha: 0.16),
                          ),
                          // 2. Mid vibrant laser aura
                          Polyline(
                            points: _routePoints,
                            strokeWidth: 9.0,
                            color: const Color(0xFF0284C7).withValues(alpha: 0.65),
                          ),
                          // 3. Electric cyan core line
                          Polyline(
                            points: _routePoints,
                            strokeWidth: 5.0,
                            color: const Color(0xFF00E5FF),
                          ),
                          // 4. White high-beam specular highlight
                          Polyline(
                            points: _routePoints,
                            strokeWidth: 1.8,
                            color: Colors.white.withValues(alpha: 0.90),
                          ),
                        ],
                      ),

                    //  1. CLUSTER LAYER (For all unselected shops)
                    MarkerClusterLayerWidget(
                      options: MarkerClusterLayerOptions(
                        maxClusterRadius: 26,
                        size: const Size(28, 28),

                        //  FIXED: Use the official cluster tap handler!
                        onMarkerTap: (Marker marker) {
                          final shopKey = (marker.key as ValueKey).value;
                          final index = _displayedShops.indexWhere(
                            (s) => (s['id']?.toString() ?? '') == shopKey,
                          );
                          if (index != -1) {
                            _onMapPinTapped(_displayedShops[index], index);
                          }
                        },

                        markers: _displayedShops
                            .asMap()
                            .entries
                            .where((e) =>
                                _selectedShop == null ||
                                (e.value['id']?.toString() ?? '') !=
                                    (_selectedShop!['id']?.toString() ?? ''))
                            .map((e) {
                          final Map<String, dynamic> shop = e.value;
                          final markerKey = shop['id']?.toString() ?? '${e.key}';
                          return Marker(
                            key: ValueKey(markerKey),
                            point: shop['location'],
                            width: 30,
                            height: 30,
                            child: _buildMarkerPin(shop, false),
                          );
                        }).toList(),

                        builder: (context, markers) {
                          return Container(
                            decoration: BoxDecoration(
                                color: Colors.blue.withValues(alpha: 0.9),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 1.5),
                                boxShadow: [
                                  BoxShadow(color: Colors.blue.withValues(alpha: 0.45), blurRadius: 8, spreadRadius: 1)
                                ]
                            ),
                            child: Center(
                              child: Text(
                                markers.length.toString(),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                    //  2. STANDARD MARKER LAYER (For the User Dot & Selected Shop)
                    // We keep these separate so they ALWAYS stay on top and never get clustered!
                    MarkerLayer(markers: [
                      Marker(
                          point: _currentLocation,
                          width: 60,
                          height: 60,
                          child: _PulsingUserMarker(
                            isNavigating: _isNavigating,
                            bearing: _navBearing,
                          )
                      ),
                      if (_selectedShop != null)
                        Marker(
                            point: _selectedShop!['location'],
                            width: 35,
                            height: 35,
                            child: Stack(
                                clipBehavior: Clip.none,
                                alignment: Alignment.center,
                                children: [
                                  Positioned(
                                      bottom: 35,
                                      left: -150,
                                      right: -150,
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        child: _buildShopPopup(_selectedShop!, isDark),
                                      )
                                  ),
                                  _buildMarkerPin(_selectedShop!, true)
                                ]
                            )
                        ),
                    ]),
                  ],
                ),
                  ],
                ),
              ),
              // 0. In-App Navigation Top Maneuver HUD
              if (_isNavigating && _navTargetShop != null)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  top: isDesktop ? 20.0 : (MediaQuery.of(context).padding.top + 10),
                  left: isDesktop ? (screenWidth * 0.5 - 260) : 16.0,
                  right: isDesktop ? (screenWidth * 0.5 - 260) : 16.0,
                  child: _buildNavigationHUD(isDark, isDesktop: isDesktop),
                ),

              // 0B. In-App Navigation Bottom Destination & Route Card
              if (_isNavigating && _navTargetShop != null)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  bottom: isDesktop ? 24.0 : (MediaQuery.of(context).padding.bottom + 16.0),
                  left: isDesktop ? (screenWidth * 0.5 - 260) : 16.0,
                  right: isDesktop ? (screenWidth * 0.5 - 260) : 16.0,
                  child: _buildNavigationBottomCard(isDark, isDesktop: isDesktop),
                ),

              // 1. Search Bar (Hadkan 40% dari kanan di desktop, disembunyikan semasa navigasi aktif)
              if (!_isNavigating)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOutCubic,
                  top: isDesktop ? 16.0 : (MediaQuery.of(context).padding.top + 5.5),
                  right: isDesktop ? 24.0 : 0.0,
                  left: isDesktop ? null : 0.0,
                  width: isDesktop ? searchWidth : null,
                  child: _buildSearchRow(isDark, isDesktop: isDesktop),
                ),

              // 2. Search Results Dropdown (Berada di sebelah kanan di bawah search bar)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOutCubic,
                top: isDesktop ? 72.0 : (MediaQuery.of(context).padding.top + 68),
                right: 24.0,
                left: isDesktop ? null : 24.0,
                width: isDesktop ? searchWidth : null,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  opacity: isSearchActive ? 1.0 : 0.0,
                  child: isSearchActive ? _buildResultsGlass(isDark) : const SizedBox.shrink(),
                ),
              ),

              // 3. Desktop Store Detail Panel (Google Maps style sebelah kiri, tinggi sama sidebar)
              if (isDesktop)
                ValueListenableBuilder<bool>(
                  valueListenable: CustomerDesktopSidebar.isExpandedNotifier,
                  builder: (context, isSidebarExpanded, _) {
                    final double sidebarOffset = isSidebarExpanded ? 276.0 : 88.0;
                    final double gap = 18.0;
                    final bool showDesktopPanel = _isProfileOpen && _selectedShop != null;
                    return AnimatedPositioned(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeInOutCubic,
                      top: 16.0,
                      bottom: 16.0,
                      left: showDesktopPanel ? (sidebarOffset + gap) : (-panelWidth - 50.0),
                      width: panelWidth,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 250),
                        opacity: showDesktopPanel ? 1.0 : 0.0,
                        child: showDesktopPanel
                            ? _buildDesktopStorePanel(isDark, _selectedShop!)
                            : const SizedBox.shrink(),
                      ),
                    );
                  },
                ),

              // 4. Bottom Glass Panel (Carousel kad)
              ValueListenableBuilder<bool>(
                valueListenable: CustomerDesktopSidebar.isExpandedNotifier,
                builder: (context, isSidebarExpanded, _) {
                  final double sidebarOffset = isSidebarExpanded ? 276.0 : 88.0;
                  final double gap = 18.0;
                  final bool showDesktopPanel = isDesktop && _isProfileOpen && _selectedShop != null;
                  final double carouselLeft = isDesktop
                      ? (showDesktopPanel ? (sidebarOffset + gap + panelWidth + gap) : (sidebarOffset + gap))
                      : 0.0;

                  return AnimatedPositioned(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeInOutCubic,
                    bottom: bottomPosition,
                    left: carouselLeft,
                    right: 0.0,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: (hideBottomPanel && !isDesktop) ? 0.0 : 1.0,
                      child: _buildBottomGlassPanel(isDark),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      );
  }

  // --- 4. UI BUILDERS ---


  Widget _buildSearchRow(bool isDark, {bool isDesktop = false}) =>
      Padding(
        padding: EdgeInsets.symmetric(horizontal: isDesktop ? 0 : 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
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
                  height: 42.0,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(50),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 17,
                        height: 17,
                        child: Center(
                          child: _isSearching
                              ? CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                      isDark ? Colors.white : _lightModeGray),
                                )
                              : HugeIcon(
                                  icon: HugeIcons.strokeRoundedSearch01,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.85)
                                      : const Color(0xFF1E293B),
                                  size: 17,
                                  strokeWidth: 2.0,
                                ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Center(
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: Theme.of(context).colorScheme.copyWith(
                                primary: Colors.blue,
                              ),
                              primaryColor: Colors.blue,
                            ),
                            child: TextField(
                              controller: _searchController,
                              focusNode: _searchFocus,
                              onChanged: _handleSearch,
                              onSubmitted: _executeSearch,
                              style: TextStyle(
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                                fontWeight: FontWeight.w500,
                                fontSize: 12.5,
                              ),
                              cursorColor: Colors.blue,
                              decoration: InputDecoration(
                                hintText: 'explore.search_hint'.tr(),
                                hintStyle: TextStyle(
                                  color: isDark
                                      ? Colors.white60
                                      : const Color(0xFF64748B),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                                border: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                errorBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                focusedErrorBorder: InputBorder.none,
                                isDense: true,
                                isCollapsed: true,
                                filled: false,
                                fillColor: Colors.transparent,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_searchController.text.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 8.0),
                          child: GestureDetector(
                            onTap: _clearSearch,
                            child: Center(
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedCancel01,
                                size: 17,
                                color: isDark
                                    ? Colors.white70
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _AnimatedPressable(
              onTap: _openQrScanner,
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
                  height: 42.0,
                  width: 42.0,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(50),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedQrCode01,
                      color: isDark ? Colors.white70 : Colors.black87,
                      size: 22,
                      strokeWidth: 2.0,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildResultsGlass(bool isDark) {
    final bool isTyping = _searchController.text.isNotEmpty;

    Widget content;

    if (isTyping && _isSearching) {
      content = const Padding(
        padding: EdgeInsets.all(32.0),
        child: Center(child: CircularProgressIndicator(color: Colors.blue)),
      );
    } else if (isTyping && _searchMatchedCategories.isEmpty && _searchMatchedShops.isEmpty) {
      content = Padding(
        padding: const EdgeInsets.all(32.0),
        child: Center(child: Text("store.no_matches".tr(), style: TextStyle(color: isDark ? Colors.white54 : Colors.black54))),
      );
    } else if (isTyping) {
      content = ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shrinkWrap: true,
        physics: const ClampingScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (_searchMatchedCategories.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.only(left: 24, bottom: 8, top: 8),
              child: Text(AppLocalizations.of(context)!.searchHeadersCategories, style: TextStyle(color: Colors.blue, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
            ),
            ..._searchMatchedCategories.map((cat) {
              bool isGroup = cat['type'] == 'group';

              if (isGroup) {
                bool isExpanded = _expandedCategories.contains(cat['id']);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: isExpanded ? Colors.blue.withValues(alpha: 0.15) : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                        child: HugeIcon(icon: cat['icon'], color: isExpanded ? Colors.blue : (isDark ? Colors.white70 : Colors.black87), size: 20),
                      ),
                      title: Text(cat['label'], style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 15, fontWeight: isExpanded ? FontWeight.bold : FontWeight.w600)),
                      trailing: TweenAnimationBuilder<double>(
                          tween: Tween<double>(begin: 0.0, end: isExpanded ? 0.5 : 0.0),
                          duration: const Duration(milliseconds: 300),
                          builder: (context, turns, child) {
                            return Transform.rotate(angle: turns * 2 * math.pi, child: child);
                          },
                          child: HugeIcon(icon: HugeIcons.strokeRoundedArrowDown01, color: isDark ? Colors.white54 : Colors.black54, size: 20)
                      ),
                      onTap: () {
                        _hideKeyboardOnly();
                        setState(() {
                          if (isExpanded) {
                            _expandedCategories.remove(cat['id']);
                          } else {
                            _expandedCategories.clear(); //  Closes others
                            _expandedCategories.add(cat['id']);
                          }
                        });
                      },
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      child: !isExpanded ? const SizedBox.shrink() : Padding(
                        padding: const EdgeInsets.only(left: 64, right: 24, bottom: 8),
                        child: Column(
                            children: [
                              ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(AppLocalizations.of(context)!.searchAll(cat['label']), style: const TextStyle(color: Colors.blue, fontSize: 14, fontWeight: FontWeight.bold)),
                                  trailing: HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: Colors.blue.withValues(alpha: 0.5), size: 16),
                                  onTap: () {
                                    _hideKeyboardOnly();
                                    _executeCategorySearch(cat['id'], cat['label'], isGroup: true);
                                  }
                              ),
                              ...(cat['sub'] as List).map((sub) => ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(sub['label'], style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, fontSize: 14)),
                                  trailing: HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: isDark ? Colors.white24 : Colors.black26, size: 16),
                                  onTap: () {
                                    _hideKeyboardOnly();
                                    _executeCategorySearch(sub['id'], sub['label'], isGroup: false);
                                  }
                              )),
                            ]
                        ),
                      ),
                    ),
                  ],
                );
              } else {
                return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: HugeIcon(icon: cat['icon'], color: isDark ? Colors.white70 : Colors.black87, size: 20),
                    title: Text(cat['label'], style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 14, fontWeight: FontWeight.w600)),
                    onTap: () {
                      _hideKeyboardOnly();
                      _executeCategorySearch(cat['id'], cat['label'], isGroup: false);
                    }
                );
              }
            }),
            if (_searchMatchedShops.isNotEmpty) Divider(color: Colors.white.withValues(alpha: isDark ? 0.1 : 0.3), indent: 24, endIndent: 24),
          ],

          if (_searchMatchedShops.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.only(left: 24, bottom: 8, top: 8),
              child: Text(AppLocalizations.of(context)!.searchHeadersShops, style: TextStyle(color: Colors.blue, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
            ),
            ..._searchMatchedShops.map((match) {
              final shop = match['shop'];
              final reason = match['match_reason'];
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Container(
                  width: 36, height: 36,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.3), border: Border.all(color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.5), width: 1.0)),
                  child: Center(child: _getCategoryIcon(shop, size: 16, color: isDark ? Colors.white : _lightModeGray)),
                ),
                title: Text(shop['name'], style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: reason != null ? Text(reason, style: const TextStyle(color: Colors.blue, fontSize: 11, fontWeight: FontWeight.bold)) : null,
                onTap: () {
                  _killFocus();
                  _searchController.text = shop['name'];

                  setState(() {
                    _displayedShops = [shop];
                    _activeSearchQuery = shop['name'];
                    _isSearching = false;
                    _selectedShop = shop;
                  });

                  LatLng offsetLocation = _getDynamicCenterOffset(shop, 15.0);
                  _animatedMapMove(offsetLocation, 15.0);

                  Future.delayed(const Duration(milliseconds: 150), () {
                    if (mounted) {
                      _showBusinessProfile(context, shop);
                    }
                  });
                },
              );
            }),
          ]
        ],
      );
    } else {
      content = ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 16),
          shrinkWrap: true,
          physics: const ClampingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: _getCategoryTree(context).length,
          itemBuilder: (context, index) {
            var group = _getCategoryTree(context)[index];
            bool isExpanded = _expandedCategories.contains(group['id']);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: isExpanded ? Colors.blue.withValues(alpha: 0.15) : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                    child: HugeIcon(icon: group['icon'], color: isExpanded ? Colors.blue : (isDark ? Colors.white70 : Colors.black87), size: 20),
                  ),
                  title: Text(group['label'], style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 15, fontWeight: isExpanded ? FontWeight.bold : FontWeight.w600)),
                  trailing: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0.0, end: isExpanded ? 0.5 : 0.0),
                      duration: const Duration(milliseconds: 300),
                      builder: (context, turns, child) {
                        return Transform.rotate(angle: turns * 2 * math.pi, child: child);
                      },
                      child: HugeIcon(icon: HugeIcons.strokeRoundedArrowDown01, color: isDark ? Colors.white54 : Colors.black54, size: 20)
                  ),
                  onTap: () {
                    _hideKeyboardOnly();
                    setState(() {
                      if (isExpanded) {
                        _expandedCategories.remove(group['id']);
                      } else {
                        _expandedCategories.clear(); //  Closes others
                        _expandedCategories.add(group['id']);
                      }
                    });
                  },
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  child: !isExpanded ? const SizedBox.shrink() : Padding(
                    padding: const EdgeInsets.only(left: 64, right: 24, bottom: 8),
                    child: Column(
                        children: [
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(AppLocalizations.of(context)!.searchAll(group['label']), style: const TextStyle(color: Colors.blue, fontSize: 14, fontWeight: FontWeight.bold)),
                              trailing: HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: Colors.blue.withValues(alpha: 0.5), size: 16),
                              onTap: () {
                                _hideKeyboardOnly();
                                _executeCategorySearch(group['id'], group['label'], isGroup: true);
                              }
                          ),
                          ...(group['sub'] as List).map((sub) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(sub['label'], style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, fontSize: 14)),
                              trailing: HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: isDark ? Colors.white24 : Colors.black26, size: 16),
                              onTap: () {
                                _hideKeyboardOnly();
                                _executeCategorySearch(sub['id'], sub['label'], isGroup: false);
                              }
                          )),
                        ]
                    ),
                  ),
                ),
              ],
            );
          }
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(28.0),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20.0, sigmaY: 20.0),
        child: Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.55),
          decoration: BoxDecoration(
            color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(28.0),
            border: Border.all(color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.6), width: 1.0),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05), blurRadius: 16, offset: const Offset(0, 6))],
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildScrollArrowButton(dynamic icon, VoidCallback onTap, bool isDark) {
    return _AnimatedPressable(
      onTap: onTap,
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        shape: const LiquidRoundedSuperellipse(borderRadius: 100.0),
        settings: _getGlassSettings(isDark),
        child: Container(
          height: 38,
          width: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Center(
            child: HugeIcon(
              icon: icon,
              color: isDark ? Colors.white70 : _lightModeGray,
              size: 18,
              strokeWidth: 2.0,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomGlassPanel(bool isDark) {
    final media = MediaQuery.of(context);
    final bool isLandscape = media.size.width > media.size.height;
    final bool isDesktop = media.size.width >= 768 || (isLandscape && media.size.width >= 500);
    final bool hasCards = _displayedShops.isNotEmpty;
    final bool showHeaderLabel = hasCards || _activeSearchQuery != null;

    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: isDesktop ? 16.0 : ((MediaQuery.of(context).size.width * 0.075) + 8),
              right: 24.0,
              bottom: hasCards ? 8.0 : 4.0,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (showHeaderLabel)
                  Text(
                    _activeSearchQuery == null
                        ? AppLocalizations.of(context)!.nearby
                        : (_displayedShops.isNotEmpty
                            ? AppLocalizations.of(context)!.resultsFor(_activeSearchQuery!)
                            : AppLocalizations.of(context)!.noResultsFoundTitle),
                    // --- APPLIED GRAY TEXT ---
                    style: TextStyle(
                      color: isDark ? Colors.white : _lightModeGray,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (isDesktop && _displayedShops.length > 2) ...[
                      _buildScrollArrowButton(
                        HugeIcons.strokeRoundedArrowLeft01,
                        () => _scrollDesktopCarousel(forward: false),
                        isDark,
                      ),
                      const SizedBox(width: 8),
                      _buildScrollArrowButton(
                        HugeIcons.strokeRoundedArrowRight01,
                        () => _scrollDesktopCarousel(forward: true),
                        isDark,
                      ),
                      const SizedBox(width: 14),
                    ],
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _AnimatedPressable(
                          onTap: _onGpsButtonPressed,
                          child: GlassContainer(
                            useOwnLayer: true,
                            quality: GlassQuality.standard,
                            shape: const LiquidRoundedSuperellipse(borderRadius: 100.0),
                            settings: _getGlassSettings(isDark),
                            child: Container(
                              height: 44,
                              width: 44,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(100),
                                border: Border.all(
                                  color: Colors.white.withValues(
                                      alpha: isDark ? 0.15 : 0.4),
                                  width: 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                        alpha: isDark ? 0.2 : 0.05),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Center(
                                child: HugeIcon(
                                  icon: HugeIcons.strokeRoundedLocationShare02,
                                  color: _followUser
                                      ? Colors.blue
                                      : (isDark ? Colors.white70 : _lightModeGray),
                                  size: 20,
                                  strokeWidth: 2.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        NgamMapsAttributionBadge(isDark: isDark),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (hasCards)
            SizedBox(
              height: 95,
              child: isDesktop
                  ? ListView.builder(
                      controller: _desktopCarouselController,
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _displayedShops.length,
                      itemBuilder: (context, i) {
                        final shop = _displayedShops[i];
                        final isSelected = _selectedShop != null &&
                            (_selectedShop!['id']?.toString() ?? '') ==
                                (shop['id']?.toString() ?? '');
                        return _AnimatedPressable(
                          onTap: () => _onCarouselCardTapped(shop, i, true),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 14),
                            child: SizedBox(
                              width: 310,
                              child: _buildCarouselCard(isDark, shop, isSelected: isSelected),
                            ),
                          ),
                        );
                      },
                    )
                  : PageView.builder(
                      controller: _pageController,
                      onPageChanged: _onCarouselPageChanged,
                      physics: const ClampingScrollPhysics(),
                      itemCount: _displayedShops.length,
                      itemBuilder: (context, i) => _AnimatedPressable(
                        onTap: () => _onMapPinTapped(_displayedShops[i], i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: _buildCarouselCard(isDark, _displayedShops[i]),
                        ),
                      ),
                    ),
            ),
        ],
      ),
    );
  }


  Widget _buildStatusLabel(BuildContext context, Map<String, dynamic> shop) {
    final status = _getShopStatus(shop);
    final l10n = AppLocalizations.of(context)!;
    dynamic icon;
    Color color;
    String text;

    switch (status) {
      case ShopStatus.open:
        icon = HugeIcons.strokeRoundedStore01;
        color = Colors.blue;
        text = l10n.statusOpenCaps;
        break;
      case ShopStatus.closingSoon:
        icon = HugeIcons.strokeRoundedTime02;
        color = Colors.orange;
        text = l10n.statusClosingCaps;
        break;
      case ShopStatus.closed:
        icon = HugeIcons.strokeRoundedUnavailable;
        color = Colors.red;
        text = l10n.statusClosedCaps;
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HugeIcon(icon: icon, color: color, size: 10, strokeWidth: 2.5),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(
            fontSize: 10, color: color, fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _buildShopPopup(Map<String, dynamic> shop, bool isDark) {
    final frostedGlow = [
      Shadow(color: Colors.white.withValues(alpha: 0.5), blurRadius: 8),
      Shadow(color: Colors.black.withValues(alpha: 0.2),
          offset: const Offset(0.5, 0.5),
          blurRadius: 0),
    ];

    return TweenAnimationBuilder<double>(
      key: ValueKey("popup_${shop['id'] ?? shop['name']}"),
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutBack,
      builder: (context, value, child) {
        return Transform.scale(
          scale: value,
          alignment: Alignment.bottomCenter,
          child: Opacity(
            opacity: value.clamp(0.0, 1.0),
            child: child,
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            Positioned(
              bottom: -6,
              child: Transform.rotate(
                angle: 0.785398,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.03) : Colors
                            .white.withValues(alpha: 0.1),
                        border: Border(
                          bottom: BorderSide(color: Colors.white.withValues(alpha: 
                              isDark ? 0.15 : 0.4), width: 1.0),
                          right: BorderSide(color: Colors.white.withValues(alpha: 
                              isDark ? 0.15 : 0.4), width: 1.0),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 
                                isDark ? 0.2 : 0.05),
                            blurRadius: 12,
                            offset: const Offset(2, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.standard,
              shape: LiquidRoundedSuperellipse(borderRadius: 12.0),
              settings: _getGlassSettings(isDark),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                          width: 160,
                          child: Text(
                              shop['name'],
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 13,
                                color: isDark ? Colors.white : _lightModeGray,
                                shadows: isDark ? frostedGlow : [],
                              )
                          )
                      ),
                      const SizedBox(height: 4),
                      Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const HugeIcon(
                                icon: HugeIcons.strokeRoundedStar, color: Colors.amber, size: 10),
                            const SizedBox(width: 4),
                            Text(
                                (((shop['rating'] as num?)?.toDouble() ?? 0.0) > 0)
                                    ? "${((shop['rating'] as num).toDouble()).toStringAsFixed(1)} (${shop['reviews'] ?? 0})"
                                    : 'review.new_listing_badge'.tr(),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.9)
                                      : _lightModeGray.withValues(alpha: 0.8),
                                )
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6),
                              child: Text("|", style: TextStyle(color: isDark
                                  ? Colors.white24
                                  : _lightModeGray.withValues(alpha: 0.2),
                                  fontSize: 10)),
                            ),
                            _buildStatusLabel(context, shop),
                          ]
                      ),
                    ]
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _getCategoryIcon(Map<String, dynamic> shop,
      {double size = 18, Color color = Colors.white}) {
    // 1. Check if it's a mobile service first!
    if (shop['isMobileService'] == true) {
      return HugeIcon(icon: HugeIcons.strokeRoundedDeliveryTruck01,
          color: color,
          size: size,
          strokeWidth: 2.0);
    }

    // 2. Otherwise, check the category as normal
    String cat = shop['category'] ?? 'default';
    dynamic d;
    switch (cat) {
      case 'food':
        d = HugeIcons.strokeRoundedRestaurant01;
        break;
      case 'gas':
        d = HugeIcons.strokeRoundedFuelStation;
        break;
      case 'health':
        d = HugeIcons.strokeRoundedHospital02;
        break;
      case 'barber':
        d = HugeIcons.strokeRoundedScissor;
        break;
      case 'religion':
        d = HugeIcons.strokeRoundedMosque02;
        break;
      case 'market':
        d = HugeIcons.strokeRoundedShoppingBasket01;
        break;
      case 'workshop':
        d = HugeIcons.strokeRoundedSettings02;
        break;
      case 'school':
        d = HugeIcons.strokeRoundedSchool;
        break;
      case 'bank':
        d = HugeIcons.strokeRoundedAtm02;
        break;
      default:
        d = HugeIcons.strokeRoundedStore01;
    }
    return HugeIcon(icon: d, color: color, size: size, strokeWidth: 2.0);
  }

  Widget _buildMarkerPin(Map<String, dynamic> shop, bool sel) {
    final ShopStatus status = _getShopStatus(shop);
    Color pinColor;

    switch (status) {
      case ShopStatus.open:
        pinColor = Colors.blue;
        break;
      case ShopStatus.closingSoon:
        pinColor = Colors.orange;
        break;
      case ShopStatus.closed:
        pinColor = Colors.red;
        break;
    }

    bool isUnfocused = _selectedShop != null && !sel;

    Widget pin = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      width: sel ? 34.0 : 26.0,
      height: sel ? 34.0 : 26.0,
      decoration: BoxDecoration(
        color: sel ? pinColor : pinColor.withValues(alpha: 0.85),
        shape: BoxShape.circle,
        border: Border.all(
            color: Colors.white,
            width: sel ? 2.5 : 1.0
        ),
        boxShadow: [
          if (!isUnfocused)
            BoxShadow(
                color: pinColor.withValues(alpha: 
                    sel ? 0.6 : (status == ShopStatus.closed ? 0.15 : 0.4)),
                blurRadius: sel ? 16 : 8,
                spreadRadius: sel ? 4 : 1
            )
        ],
      ),
      child: Center(
        child: _getCategoryIcon(
          shop,
          size: sel ? 20 : (status == ShopStatus.closed ? 13 : 15),
        ),
      ),
    );

    Widget finalPin = OverflowBox(
      maxWidth: 60,
      maxHeight: 60,
      child: pin,
    );

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: isUnfocused ? 0.4 : 1.0,
      child: finalPin,
    );
  }

  Widget _buildCarouselCard(bool isDark, Map<String, dynamic> shop, {bool isSelected = false}) {
    final frostedGlow = [
      Shadow(color: Colors.white.withValues(alpha: 0.5), blurRadius: 8),
      Shadow(color: Colors.black.withValues(alpha: 0.2),
          offset: const Offset(0.5, 0.5),
          blurRadius: 0),
    ];

    // Compute status for badge
    final ShopStatus status = _getShopStatus(shop);
    Color statusColor;
    String statusText;
    switch (status) {
      case ShopStatus.open:
        statusColor = Colors.blue;
        statusText = AppLocalizations.of(context)!.statusOpenCaps;
        break;
      case ShopStatus.closingSoon:
        statusColor = Colors.orange;
        statusText = AppLocalizations.of(context)!.statusClosingCaps;
        break;
      case ShopStatus.closed:
        statusColor = Colors.red;
        statusText = AppLocalizations.of(context)!.statusClosedCaps;
        break;
    }

    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: LiquidRoundedSuperellipse(borderRadius: 24.0),
      settings: _getGlassSettings(isDark),
      child: Container(
        width: 285,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF3B82F6)
                : Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
            width: isSelected ? 1.8 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? const Color(0xFF3B82F6).withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
              blurRadius: isSelected ? 16 : 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
            children: [
              // Shop image
              ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: shop['image'] != null && shop['image'].toString().isNotEmpty
                      ? NgamNetworkImage(
                          imageUrl: shop['image'].toString(),
                          width: 70,
                          height: 70,
                          cacheWidth: 240,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => Container(
                            width: 70, height: 70,
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.blue.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Center(child: HugeIcon(icon: HugeIcons.strokeRoundedStore01, color: isDark ? Colors.white54 : Colors.blue, size: 28, strokeWidth: 2.0)),
                          ),
                        )
                      : Container(
                          width: 70, height: 70,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.blue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Center(child: HugeIcon(icon: HugeIcons.strokeRoundedStore01, color: isDark ? Colors.white54 : Colors.blue, size: 28, strokeWidth: 2.0)),
                        )
              ),
              const SizedBox(width: 12),
              // Info column: name, category + status
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Business name
                        Text(
                            shop['name'],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 15,
                              color: isDark ? Colors.white : _lightModeGray,
                              shadows: isDark ? frostedGlow : [],
                            )
                        ),
                        const SizedBox(height: 4),
                        // Category & Rating
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                NgamCategoryCatalog.formatShopLabel(shop),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.blue,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            if (((shop['rating'] as num?)?.toDouble() ?? 0.0) > 0) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(
                                  '•',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isDark ? Colors.white38 : Colors.black26,
                                  ),
                                ),
                              ),
                              const HugeIcon(
                                icon: HugeIcons.strokeRoundedStar,
                                size: 13,
                                color: Color(0xFFFFB800),
                              ),
                              const SizedBox(width: 2),
                              Text(
                                ((shop['reviews'] as num?)?.toInt() ?? 0) > 0
                                    ? '${((shop['rating'] as num).toDouble()).toStringAsFixed(1)} (${shop['reviews']})'
                                    : ((shop['rating'] as num).toDouble()).toStringAsFixed(1),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : const Color(0xFF374151),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        // Status badge + distance
                        Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: statusColor.withValues(alpha: 0.4))),
                                child: Text(statusText,
                                    style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: statusColor)),
                              ),
                              const SizedBox(width: 8),
                              HugeIcon(icon: HugeIcons.strokeRoundedLocation01,
                                  color: isDark ? Colors.white54 : _lightModeGray.withValues(alpha: 0.6),
                                  size: 12,
                                  strokeWidth: 2.5),
                              const SizedBox(width: 2),
                              Flexible(
                                  child: Text(
                                      _getDistanceString(shop['location']),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? Colors.white54
                                            : _lightModeGray.withValues(alpha: 0.6),
                                        fontWeight: FontWeight.w600,
                                      ),
                                      overflow: TextOverflow.ellipsis
                                  )
                              )
                            ]
                        )
                      ]
                  )
              ),
              const SizedBox(width: 8),
              // Action button (view profile)
              GestureDetector(
                onTap: () {
                  _killFocus();
                  setState(() {
                    _selectedShop = shop;
                    _followUser = false;
                  });
                  _showBusinessProfile(context, shop);
                },
                child: GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 100.0),
                  settings: _getGlassSettings(isDark),
                  child: Container(
                    height: 36,
                    width: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.4),
                        width: 1.0,
                      ),
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowRight01,
                        color: isDark ? Colors.white70 : _lightModeGray,
                        size: 16,
                        strokeWidth: 2.2,
                      ),
                    ),
                  ),
                ),
              ),
            ]
        ),
      ),
    );
  }

  Widget _buildCoverFallback(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E1E1E), const Color(0xFF0F1216)]
              : [const Color(0xFF2563EB), const Color(0xFF1E40AF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedStore01,
          color: Colors.white.withValues(alpha: 0.18),
          size: 54,
          strokeWidth: 1.8,
        ),
      ),
    );
  }

  Widget _buildShopAlphabetCircle(String initial, double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF2A2B3D),
            Color(0xFF1E1E1E),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 1.2,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.44,
          letterSpacing: -0.5,
        ),
      ),
    );
  }

  Widget _buildStoreCoverBanner({
    required Map<String, dynamic> shop,
    required bool isDark,
    double height = 180.0,
    double logoSize = 82.0,
  }) {
    final String shopName = (shop['name'] ?? shop['business_name'] ?? 'Kedai').toString().trim();
    final String initial = shopName.isNotEmpty ? shopName[0].toUpperCase() : 'N';
    final String coverUrl = (shop['business_cover_url'] ?? shop['cover'])?.toString().trim() ?? '';
    final String logoUrl = (shop['business_logo_url'] ?? shop['logo_url'] ?? shop['image'])?.toString().trim() ?? '';
    final bool hasCover = coverUrl.isNotEmpty &&
        !coverUrl.contains('photo-1503951914875-452162b0f3f1') &&
        !coverUrl.contains('default');
    final bool hasLogo = logoUrl.isNotEmpty &&
        !logoUrl.contains('photo-1535713875002-d1d0cf377fde') &&
        !logoUrl.contains('photo-1503951914875-452162b0f3f1') &&
        logoUrl != coverUrl;

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => BusinessStoreView(shop: shop),
          ),
        );
      },
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // 1. Big rectangular cover banner with rounded corners
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasCover)
                      NgamNetworkImage(
                        imageUrl: coverUrl,
                        cacheWidth: 900,
                        fit: BoxFit.cover,
                        errorBuilder: (_) => _buildCoverFallback(isDark),
                      )
                    else
                      _buildCoverFallback(isDark),

                    // Dark gradient overlay for contrast and depth
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.15),
                            Colors.black.withValues(alpha: 0.72),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 2. Circular Logo Overlaid on Cover (Bigger than business view: 82px)
            Positioned(
              bottom: 12,
              left: 16,
              child: Container(
                width: logoSize,
                height: logoSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.8),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 12,
                      spreadRadius: 1,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: hasLogo
                      ? NgamNetworkImage(
                          imageUrl: logoUrl,
                          cacheWidth: 240,
                          fit: BoxFit.cover,
                          errorBuilder: (_) => _buildShopAlphabetCircle(initial, logoSize),
                        )
                      : _buildShopAlphabetCircle(initial, logoSize),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }





  // ─── Review Media Dialogs (Image & Video Preview) ───────────────────
  void _openReviewImagePreview(BuildContext context, String imageUrl) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black.withValues(alpha: 0.92),
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            Center(
              child: InteractiveViewer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: NgamNetworkImage(
                    imageUrl: imageUrl,
                    cacheWidth: 1080,
                    fit: BoxFit.contain,
                    errorBuilder: (_) => const Padding(
                      padding: EdgeInsets.all(32),
                      child: HugeIcon(icon: HugeIcons.strokeRoundedImageNotFound01, color: Colors.white54, size: 54),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: GestureDetector(
                onTap: () => Navigator.pop(ctx),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, color: Colors.white, size: 22),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openReviewVideoDialog(BuildContext context, String videoUrl, String reviewerName) {
    ReviewVideoDialog.show(
      context,
      videoUrl: videoUrl,
      title: 'Video Ulasan: $reviewerName',
    );
  }

  // ─── Store & Stay Verified Reviews Section (Live from Supabase) ─────────────
  Widget _buildDesktopReviewsSection(Map<String, dynamic> shop, bool isDark) {
    final bid = (shop['id'] ?? shop['business_id'] ?? '').toString().trim();
    final bName = (shop['name'] ?? shop['business_name'] ?? '').toString().trim();
    if (bid.isEmpty) return const SizedBox.shrink();
    return PropertyReviewsSection(
      businessId: bid,
      businessName: bName,
      shop: shop,
      accentColor: const Color(0xFF007AFF),
      useGlassStyle: true,
      maxPreviewReviews: 3,
    );
  }

  Widget _buildDesktopStorePanel(bool isDark, Map<String, dynamic> shop) {
    final String shopName = shop['name'] ?? '';
    final ShopStatus status = _getShopStatus(shop);
    Color statusColor;
    String statusText;

    final int closeH = shop['closeHour'] ?? 22;
    final int closeM = shop['closeMinute'] ?? 0;
    final DateTime now = DateTime.now();
    DateTime closeTime = DateTime(now.year, now.month, now.day, closeH, closeM);

    if (closeTime.isBefore(now) && status != ShopStatus.closed) {
      closeTime = closeTime.add(const Duration(days: 1));
    }

    final int minutesLeft = closeTime.difference(now).inMinutes;

    switch (status) {
      case ShopStatus.open:
        statusColor = Colors.blue;
        statusText = AppLocalizations.of(context)!.statusOpenCaps;
        break;
      case ShopStatus.closingSoon:
        statusColor = Colors.orange;
        statusText = AppLocalizations.of(context)!.closingIn(minutesLeft);
        break;
      case ShopStatus.closed:
        statusColor = Colors.red;
        statusText = AppLocalizations.of(context)!.statusClosedCaps;
        break;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        shape: const LiquidRoundedSuperellipse(borderRadius: 28.0),
        settings: _getGlassSettings(isDark),
        child: Container(
          decoration: BoxDecoration(
            color: isDark
                ? Colors.black.withValues(alpha: 0.20)
                : Colors.white.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.40),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  // 1. Nama Kedai & Status/Kategori (Diberi ruang kanan untuk butang Tutup X)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 56, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shopName,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            letterSpacing: -0.3,
                            color: isDark ? Colors.white : _lightModeGray,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                              ),
                              child: Text(
                                statusText,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                NgamCategoryCatalog.formatShopLabel(shop),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.blue,
                                  letterSpacing: 0.8,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Scrollable Body (Susunan: 2. Gambar Logo -> 3. Statcard -> Tindakan -> Ulasan)
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 2. Gambar Logo (Store Cover Image Banner with Overlaid Circle Logo)
                          _buildStoreCoverBanner(
                            shop: shop,
                            isDark: isDark,
                            height: 180,
                            logoSize: 82,
                          ),
                          const SizedBox(height: 16),

                          // Stat Card (Rating, Reviews, Distance)
                      _buildInnerGlassCard(
                        isDark: isDark,
                        radius: 18.0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            Expanded(
                              child: _buildStatItem(
                                HugeIcons.strokeRoundedStar,
                                (((shop['rating'] as num?)?.toDouble() ?? 0.0) > 0)
                                    ? ((shop['rating'] as num).toDouble()).toStringAsFixed(1)
                                    : 'review.new_listing_badge'.tr(),
                                AppLocalizations.of(context)!.rating,
                                isDark,
                              ),
                            ),
                            _buildVerticalDivider(isDark),
                            Expanded(child: _buildStatItem(HugeIcons.strokeRoundedComment01, shop['reviews']?.toString() ?? '0', AppLocalizations.of(context)!.reviews, isDark)),
                            _buildVerticalDivider(isDark),
                            Expanded(child: _buildStatItem(HugeIcons.strokeRoundedLocation01, _getDistanceString(shop['location']), AppLocalizations.of(context)!.away, isDark)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Quick Action Buttons (Call, Message, Directions)
                      Row(
                        children: [
                          Expanded(
                            flex: 1,
                            child: _buildActionButton(
                              HugeIcons.strokeRoundedCall,
                              null,
                              isDark,
                              false,
                              onTap: () => _makeCall(shop),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: _buildActionButton(
                              HugeIcons.strokeRoundedMessage02,
                              null,
                              isDark,
                              false,
                              onTap: () => _showMessageOptions(context, shop, isDark),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: _buildActionButton(
                              HugeIcons.strokeRoundedRoute01,
                              AppLocalizations.of(context)!.directions,
                              isDark,
                              true,
                              onTap: () => _getDirections(shop),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      const SizedBox(height: 20),

                      // Review & Rating Section
                      _buildDesktopReviewsSection(shop, isDark),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),

              // Pinned Bottom Action Bar (Frosted Glass)
              Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E1E1E).withValues(alpha: 0.60)
                      : Colors.white.withValues(alpha: 0.60),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                    bottom: Radius.circular(28),
                  ),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.06),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
                      blurRadius: 16,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Button 1: View Store Profile
                    Expanded(
                      child: _AnimatedPressable(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => BusinessStoreView(shop: shop),
                            ),
                          );
                        },
                        child: _buildInnerGlassCard(
                          isDark: isDark,
                          radius: 16.0,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: Text(
                              AppLocalizations.of(context)!.btnViewProfile,
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),

                    // Button 2: Walk-In Queue or Book Now (Adaptive to Store Service Modes)
                    if (_isWalkInEnabled(shop) && !_isBookingEnabled(shop))
                      Expanded(
                        child: _AnimatedPressable(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => MyQueueTicketScreen(
                                  initialBusinessId: shop["id"].toString(),
                                  initialShop: shop,
                                ),
                              ),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                                  blurRadius: 14,
                                  offset: const Offset(0, 5),
                                ),
                              ],
                            ),
                            child: Center(
                              child: Text(
                                'store.walkin_queue_btn'.tr(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (_isBookingEnabled(shop))
                      Expanded(
                        child: _AnimatedPressable(
                          onTap: () {
                            if (Supabase.instance.client.auth.currentUser != null) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => BookingsView(
                                    shopId: shop["id"].toString(),
                                    shopName: shop["name"] ?? "Unknown Shop",
                                    category: (shop["business_industry"] ?? shop["category"] ?? "SERVICE").toString(),
                                    shopImage: (shop["cover"] ?? shop["business_cover_url"] ?? shop["image"] ?? "").toString(),
                                  ),
                                ),
                              );
                            } else {
                              showGlassToast(
                                context,
                                "Please sign in or register to make a booking.",
                                isError: true,
                              );
                              Navigator.pushNamed(context, '/login');
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: Colors.blue,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.blue.withValues(alpha: 0.35),
                                  blurRadius: 14,
                                  offset: const Offset(0, 5),
                                ),
                              ],
                            ),
                            child: Center(
                              child: Text(
                                AppLocalizations.of(context)!.bookNow,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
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

          // Butang Tutup (X) diletakkan kemas di bucu atas-kanan kad (gaya Google Maps / Apple Maps)
          Positioned(
            top: 14,
            right: 14,
            child: _AnimatedPressable(
              onTap: () {
                setState(() => _isProfileOpen = false);
                if (_selectedShop != null) {
                  double currentZoom = _mapController.camera.zoom;
                  LatLng newCenter = _getDynamicCenterOffset(_selectedShop!, currentZoom, panelOpen: false);
                  _animatedMapMove(newCenter, currentZoom);
                }
              },
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.07),
                  border: Border.all(
                    color: isDark ? Colors.white.withValues(alpha: 0.16) : Colors.black.withValues(alpha: 0.08),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: isDark ? Colors.white70 : _lightModeGray,
                    size: 16,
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

  // --- 5. BOTTOM SHEET MODAL ---

  void _showBusinessProfile(BuildContext context, Map<String, dynamic> shop) {
    setState(() {
      _selectedShop = shop;
      _isProfileOpen = true;
    });

    final media = MediaQuery.of(context);
    final bool isLandscape = media.size.width > media.size.height;
    final bool isDesktop = media.size.width >= 768 || (isLandscape && media.size.width >= 500);
    if (isDesktop) {
      // Pada desktop, panel sisi diaktifkan melalui state _isProfileOpen di dalam Stack!
      return;
    }

    final int sheetToken = ++_activeProfileSheetToken;
    ExploreView.isMobileProfileSheetOpen = true;
    BottomNavCustomer.isVisible.value = false;

    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final ShopStatus status = _getShopStatus(shop);
    Color statusColor;
    String statusText;

    final int closeH = shop['closeHour'] ?? 22;
    final int closeM = shop['closeMinute'] ?? 0;
    final DateTime now = DateTime.now();
    DateTime closeTime = DateTime(now.year, now.month, now.day, closeH, closeM);

    if (closeTime.isBefore(now) && status != ShopStatus.closed) {
      closeTime = closeTime.add(const Duration(days: 1));
    }

    final int minutesLeft = closeTime.difference(now).inMinutes;

    switch (status) {
      case ShopStatus.open:
        statusColor = Colors.blue;
        statusText = AppLocalizations.of(context)!.statusOpenCaps;
        break;
      case ShopStatus.closingSoon:
        statusColor = Colors.orange;
        statusText = AppLocalizations.of(context)!.closingIn(minutesLeft);
        break;
      case ShopStatus.closed:
        statusColor = Colors.red;
        statusText = AppLocalizations.of(context)!.statusClosedCaps;
        break;
    }

    final double bottomSafeArea = MediaQuery.of(context).padding.bottom;
    final double screenHeight = MediaQuery.of(context).size.height;

    _scaffoldKey.currentState!.showBottomSheet(
      backgroundColor: Colors.transparent,
      elevation: 0,
      enableDrag: false,
      (modalContext) {
        return LayoutBuilder(builder: (ctx, constraints) {
          final String shopName = (shop['name'] ?? shop['business_name'] ?? 'Kedai Ngam').toString();

          // Kira adaptive initial height mengikut panjang tajuk kedai
          double textAvailableWidth = constraints.maxWidth - 108;
          final TextPainter textPainter = TextPainter(
            text: TextSpan(
              text: shopName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            textDirection: ui.TextDirection.ltr,
            maxLines: 2,
          )..layout(maxWidth: textAvailableWidth > 0 ? textAvailableWidth : 250);

          int numLines = textPainter.computeLineMetrics().length;
          // Ketinggian kompak (~44-47% skrin) mengikut permintaan pengguna:
          // Nama kedai, kad statistik dan butang tindakan pantas terus nampak tanpa perlu scroll
          double baseHeight = numLines > 1 ? 385.0 : 355.0;
          double adaptiveInitialSize = ((baseHeight + bottomSafeArea) / screenHeight).clamp(0.42, 0.48);

          final Widget sheet = DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: adaptiveInitialSize,
            minChildSize: 0.0,
            maxChildSize: 0.95,
            snap: true,
            snapSizes: [0.0, adaptiveInitialSize, 0.95],
            expand: false,
            builder: (sheetContext, scrollController) {
              return NotificationListener<DraggableScrollableNotification>(
                onNotification: (notification) {
                  // Mudah ditutup: leret ke bawah melepasi 28% skrin untuk tutup terus
                  if (notification.extent <= 0.28 && _isProfileOpen) {
                    _isProfileOpen = false;
                    _sheetController
                        .animateTo(0.0,
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOut)
                        .then((_) {
                      if (sheetContext.mounted) {
                        Navigator.of(sheetContext).pop();
                      }
                    });
                  }
                  return true;
                },
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                  child: GlassContainer(
                    useOwnLayer: true,
                    quality: GlassQuality.standard,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 32.0),
                    settings: _getGlassSettings(isDark),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.black.withValues(alpha: 0.20)
                            : Colors.white.withValues(alpha: 0.25),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: isDark ? 0.20 : 0.45),
                            width: 1.2,
                          ),
                          left: BorderSide(
                            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.40),
                            width: 1.0,
                          ),
                          right: BorderSide(
                            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.40),
                            width: 1.0,
                          ),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
                            blurRadius: 16,
                            offset: const Offset(0, -4),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          // 1. Frosted Liquid Glass Highlight / Reflection
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: 90,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    (isDark ? Colors.white : Colors.white).withValues(alpha: isDark ? 0.18 : 0.35),
                                    (isDark ? Colors.white : Colors.white).withValues(alpha: isDark ? 0.04 : 0.12),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.35, 1.0],
                                ),
                              ),
                            ),
                          ),

                      // 2. Scrollable Body Content (Susun Atur Baru: Tajuk & Kad Statistik di Atas, Gambar Banner di Bawah)
                      Positioned.fill(
                        bottom: 84 + bottomSafeArea, // Ruang untuk Pinned Action Buttons bawah
                        child: ListView(
                          controller: scrollController,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.only(left: 20, right: 20, top: 16, bottom: 20),
                          children: [
                            // 1. Drag Handle Bar (Kemas & Responsif)
                            Center(
                              child: Container(
                                width: 44,
                                height: 4.5,
                                margin: const EdgeInsets.only(bottom: 14),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.28)
                                      : Colors.black.withValues(alpha: 0.20),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),

                            // 2. Store Title, Category, Status & Share Button (Di Atas Sekali)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        shopName,
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: -0.3,
                                          color: isDark ? Colors.white : _lightModeGray,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 6),
                                      SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        physics: const BouncingScrollPhysics(),
                                        child: Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            Text(
                                              NgamCategoryCatalog.formatShopLabel(shop),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.blue,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 1.2,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: statusColor.withValues(alpha: 0.2),
                                                borderRadius: BorderRadius.circular(8),
                                                border: Border.all(color: statusColor, width: 0.8),
                                              ),
                                              child: Text(
                                                statusText,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: statusColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                GestureDetector(
                                  onTap: () => _shareShop(shop, isDark),
                                  child: _buildInnerGlassCard(
                                    isDark: isDark,
                                    radius: 100,
                                    padding: const EdgeInsets.all(12),
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedShare01,
                                      color: isDark ? Colors.white : _lightModeGray,
                                      size: 20,
                                      strokeWidth: 2.0,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // 3. Stats Dashboard (Rating, Reviews, Jarak nampak serta-merta pada ketinggian awal)
                            _buildInnerGlassCard(
                              isDark: isDark,
                              radius: 16.0,
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  Expanded(
                                    child: _buildStatItem(
                                      HugeIcons.strokeRoundedStar,
                                      (((shop['rating'] as num?)?.toDouble() ?? 0.0) > 0)
                                          ? ((shop['rating'] as num).toDouble()).toStringAsFixed(1)
                                          : 'review.new_listing_badge'.tr(),
                                      AppLocalizations.of(context)!.rating,
                                      isDark,
                                    ),
                                  ),
                                  _buildVerticalDivider(isDark),
                                  Expanded(
                                    child: _buildStatItem(
                                      HugeIcons.strokeRoundedComment01,
                                      (shop['reviews'] ?? 0).toString(),
                                      AppLocalizations.of(context)!.reviews,
                                      isDark,
                                    ),
                                  ),
                                  _buildVerticalDivider(isDark),
                                  Expanded(
                                    child: _buildStatItem(
                                      HugeIcons.strokeRoundedLocation01,
                                      _getDistanceString(shop['location']),
                                      AppLocalizations.of(context)!.away,
                                      isDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),

                            // 4. Shortcut Action Buttons (Call, Message, Directions)
                            Row(
                              children: [
                                Expanded(
                                  flex: 1,
                                  child: _buildActionButton(
                                    HugeIcons.strokeRoundedCall,
                                    null,
                                    isDark,
                                    false,
                                    onTap: () => _makeCall(shop),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 1,
                                  child: _buildActionButton(
                                    HugeIcons.strokeRoundedMessage02,
                                    null,
                                    isDark,
                                    false,
                                    onTap: () => _showMessageOptions(context, shop, isDark),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 2,
                                  child: _buildActionButton(
                                    HugeIcons.strokeRoundedRoute01,
                                    AppLocalizations.of(context)!.directions,
                                    isDark,
                                    true,
                                    onTap: () => _getDirections(
                                      shop,
                                      sheetContext: sheetContext,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),

                            // 5. Store Cover Image Banner with Overlaid Circle Logo (Kini diletakkan di bawah maklumat utama)
                            _buildStoreCoverBanner(
                              shop: shop,
                              isDark: isDark,
                              height: 165,
                              logoSize: 78,
                            ),
                            const SizedBox(height: 18),

                            // 6. Review & Rating Section (Lengkap dengan 3 ulasan terperinci bersama foto & video)
                            _buildDesktopReviewsSection(shop, isDark),
                            const SizedBox(height: 12),
                          ],
                        ),
                      ),

                      // 3. Pinned Bottom Action Bar (Harmonized Glass Style)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: ClipRect(
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                            child: Container(
                              alignment: Alignment.center,
                              padding: EdgeInsets.only(
                                left: 20,
                                right: 20,
                                top: 14,
                                bottom: bottomSafeArea > 0 ? bottomSafeArea + 10 : 16,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.black.withValues(alpha: 0.35)
                                    : Colors.white.withValues(alpha: 0.45),
                                border: Border(
                                  top: BorderSide(
                                    color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.40),
                                    width: 1.0,
                                  ),
                                ),
                              ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // Button 1: View Profile
                              Expanded(
                                child: _AnimatedPressable(
                                  onTap: () {
                                    _searchFocus.unfocus();
                                    Navigator.pop(sheetContext);
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) => BusinessStoreView(shop: shop),
                                      ),
                                    );
                                  },
                                  child: _buildInnerGlassCard(
                                    isDark: isDark,
                                    radius: 16.0,
                                    padding: const EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: Text(
                                        AppLocalizations.of(context)!.btnViewProfile,
                                        style: TextStyle(
                                          color: isDark ? Colors.white : Colors.black87,
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Button 2: Walk-In Queue or Book Now (Adaptive to Store Service Modes)
                              if (_isWalkInEnabled(shop) && !_isBookingEnabled(shop))
                                Expanded(
                                  child: _AnimatedPressable(
                                    onTap: () {
                                      _searchFocus.unfocus();
                                      Navigator.pop(sheetContext);
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) => MyQueueTicketScreen(
                                            initialBusinessId: shop["id"].toString(),
                                            initialShop: shop,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 16),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            Color(0xFF10B981),
                                            Color(0xFF059669),
                                          ],
                                        ),
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: const Color(0xFF34D399).withValues(alpha: 0.85),
                                          width: 1.2,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF10B981).withValues(alpha: 0.42),
                                            blurRadius: 18,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: Center(
                                        child: Text(
                                          'store.walkin_queue_btn'.tr(),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else if (_isBookingEnabled(shop))
                                Expanded(
                                  child: _AnimatedPressable(
                                    onTap: () {
                                      _searchFocus.unfocus();
                                      Navigator.pop(sheetContext);

                                      if (Supabase.instance.client.auth.currentUser != null) {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) => BookingsView(
                                              shopId: shop["id"].toString(),
                                              shopName: shop["name"] ?? "Unknown Shop",
                                              category: (shop["business_industry"] ?? shop["category"] ?? "SERVICE").toString(),
                                              shopImage: (shop["cover"] ?? shop["business_cover_url"] ?? shop["image"] ?? "").toString(),
                                            ),
                                          ),
                                        );
                                      } else {
                                        showGlassToast(
                                          context,
                                          "Please sign in or register to make a booking.",
                                          isError: true,
                                        );
                                        Navigator.pushNamed(context, '/login');
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 16),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            Color(0xFF007AFF),
                                            Color(0xFF0056D2),
                                          ],
                                        ),
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: const Color(0xFF60A5FA).withValues(alpha: 0.85),
                                          width: 1.2,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF007AFF).withValues(alpha: 0.45),
                                            blurRadius: 18,
                                            offset: const Offset(0, 6),
                                          ),
                                          BoxShadow(
                                            color: const Color(0xFF38BDF8).withValues(alpha: 0.25),
                                            blurRadius: 8,
                                            offset: const Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                      child: Center(
                                        child: Text(
                                          AppLocalizations.of(context)!.bookNow,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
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
                    ],
                  ),
                ),
              ),
            ),
          );
            },
          );

          return sheet;
        });
      },
    ).closed.whenComplete(() {
      if (sheetToken != _activeProfileSheetToken) return;
      ExploreView.isMobileProfileSheetOpen = false;
      if (!_isNavigating) {
        BottomNavCustomer.isVisible.value = true;
      }
      if (mounted) {
        setState(() {
          _isProfileOpen = false;
        });
      }
    });
  }

  // =========================================================================
  // HELPER: INNER GLASS CARD (Builds frosted borders & background for items)
  // =========================================================================
  Widget _buildInnerGlassCard({
    required Widget child,
    required bool isDark,
    double radius = 16.0,
    EdgeInsetsGeometry? padding,
    Color? overrideColor,
    Color? overrideBorder,
    List<Color>? gradientColors,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: overrideColor != null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: gradientColors ??
                    (isDark
                        ? [
                            Colors.white.withValues(alpha: 0.12),
                            Colors.white.withValues(alpha: 0.05),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.75),
                            Colors.white.withValues(alpha: 0.50),
                          ]),
              ),
        color: overrideColor,
        border: Border.all(
          color: overrideBorder ??
              (isDark
                  ? Colors.white.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.70)),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
          if (isDark)
            BoxShadow(
              color: const Color(0xFF007AFF).withValues(alpha: 0.05),
              blurRadius: 14,
              offset: const Offset(0, 1),
            ),
        ],
      ),
      child: child,
    );
  }


  Widget _buildStatItem(dynamic icon, String value, String label,
      bool isDark) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(icon: icon, color: Colors.blue, size: 20, strokeWidth: 2.0),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(
              color: isDark ? Colors.white : _lightModeGray,
              fontWeight: FontWeight.bold,
              fontSize: 14)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(
              color: isDark ? Colors.white38 : _lightModeGray.withValues(alpha: 0.5),
              fontSize: 11,
              fontWeight: FontWeight.w500)),
        ],
      );

  Widget _buildVerticalDivider(bool isDark) =>
      Container(
        height: 30,
        width: 1,
        color: isDark ? Colors.white.withValues(alpha: 0.1) : _lightModeGray
            .withValues(alpha: 0.1),
      );

  Widget _buildActionButton(dynamic icon, String? label, bool isDark,
      bool isPrimary, {VoidCallback? onTap}) {
    Color contentColor = isPrimary ? Colors.white : (isDark
        ? Colors.white
        : _lightModeGray);

    return GestureDetector(
      onTap: onTap,
      child: _buildInnerGlassCard(
        isDark: isDark,
        radius: 14.0,
        padding: const EdgeInsets.symmetric(vertical: 12),
        gradientColors: isPrimary
            ? [
                const Color(0xFF0284C7).withValues(alpha: isDark ? 0.75 : 0.85),
                const Color(0xFF0369A1).withValues(alpha: isDark ? 0.60 : 0.75),
              ]
            : null,
        overrideBorder: isPrimary
            ? const Color(0xFF38BDF8).withValues(alpha: isDark ? 0.80 : 0.95)
            : null,
        child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HugeIcon(
                  icon: icon,
                  color: contentColor,
                  size: 18,
                  strokeWidth: 2.0
              ),
              if (label != null) ...[
                const SizedBox(width: 8),
                Text(
                    label,
                    style: TextStyle(
                        color: contentColor,
                        fontWeight: FontWeight.w600
                    )
                ),
              ]
            ]
        ),
      ),
    );
  }
}

// --- SHARED CLASSES ---
class _AnimatedPressable extends StatefulWidget {
  final Widget child; final VoidCallback onTap;
  const _AnimatedPressable({required this.child, required this.onTap});
  @override
  State<_AnimatedPressable> createState() => _AnimatedPressableState();
}
class _AnimatedPressableState extends State<_AnimatedPressable> with SingleTickerProviderStateMixin {
  late AnimationController _c; late Animation<double> _s;



  @override
  void initState() { super.initState(); _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 100)); _s = Tween<double>(begin: 1.0, end: 0.94).animate(CurvedAnimation(parent: _c, curve: Curves.easeOut)); }
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) { return GestureDetector(onTapDown: (_) => _c.forward(), onTapUp: (_) { _c.reverse(); widget.onTap(); }, onTapCancel: () => _c.reverse(), child: ScaleTransition(scale: _s, child: widget.child)); }
}

class _PulsingUserMarker extends StatefulWidget {
  final bool isNavigating;
  final double bearing;
  const _PulsingUserMarker({this.isNavigating = false, this.bearing = 0.0});
  @override
  State<_PulsingUserMarker> createState() => _PulsingUserMarkerState();
}
class _PulsingUserMarkerState extends State<_PulsingUserMarker> with SingleTickerProviderStateMixin {
  late AnimationController _c;

  @override
  void initState() { super.initState(); _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(); }
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (widget.isNavigating) {
      // Cyberpunk 3D Navigation Vehicle Puck (Rotating to route bearing)
      return Stack(
        alignment: Alignment.center,
        children: [
          // Radar pulse ring
          FadeTransition(
            opacity: ReverseAnimation(Tween<double>(begin: 0.0, end: 1.0).animate(_c)),
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.0, end: 2.6).animate(_c),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
          // Directional Vehicle Marker
          Transform.rotate(
            angle: widget.bearing * (math.pi / 180.0),
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0F1522),
                border: Border.all(
                  color: const Color(0xFF00E5FF),
                  width: 2.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.55),
                    blurRadius: 14,
                  ),
                ],
              ),
              child: const Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedNavigation03,
                  color: Color(0xFF00E5FF),
                  size: 20,
                  strokeWidth: 2.8,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Stack(alignment: Alignment.center, children: [
      FadeTransition(opacity: ReverseAnimation(Tween<double>(begin: 0.0, end: 1.0).animate(_c)), child: ScaleTransition(scale: Tween<double>(begin: 1.0, end: 2.5).animate(_c), child: Container(width: 30, height: 30, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.blue.withValues(alpha: 0.3))))),
      Container(width: 30, height: 30, decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.1), shape: BoxShape.circle, border: Border.all(color: Colors.blue.withValues(alpha: 0.2), width: 1.5)), child: const Center(child: HugeIcon(icon: HugeIcons.strokeRoundedLocationUser01, color: Colors.blue, size: 20, strokeWidth: 2.5))),
    ]);
  }
}

/// Pelukis grid kartografi halus (Apple Maps / Waze style) semasa jubin peta dimuat turun
class _MapGridPlaceholderPainter extends CustomPainter {
  final bool isDark;
  const _MapGridPlaceholderPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: isDark ? 0.035 : 0.04)
      ..strokeWidth = 1.0;

    const double step = 64.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MapGridPlaceholderPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
