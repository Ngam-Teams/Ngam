import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';

import '../../core/router/route_back_observer.dart';
import '../../widgets/bottom_nav_customer.dart';
import '../../widgets/customer_desktop_sidebar.dart';
import 'customer_home_feed_view.dart';
import 'customer_feed_screen.dart';
import 'customer_activity_screen.dart';
import '../explore/explore_view.dart';
import '../shared/profile_screen.dart';
import '../../services/app_update_service.dart';
import '../../services/customer_notification_service.dart';

class CustomerHomeScreen extends StatefulWidget {
  final int initialIndex;
  const CustomerHomeScreen({super.key, this.initialIndex = 0});

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  int _currentIndex = 0;
  
  // Array untuk menyimpan status pemuatan setiap tab (5 tabs)
  final List<bool> _initializedPages = [true, false, false, false, false];

  @override
  void initState() {
    super.initState();
    final start = widget.initialIndex.clamp(0, 4);
    _currentIndex = start;
    _initializedPages[start] = true;
    NgamRouteBackObserver.instance.setRootBackHandler(_handleRootBack);
    // Buang splash screen lepas frame pertama di-render & panaskan (pre-warm) Feed di latar belakang
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FlutterNativeSplash.remove();
      // Preload Feed tab secara senyap supaya video pertama sedia dimainkan serta-merta tanpa loading
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted && !_initializedPages[2]) {
          setState(() {
            _initializedPages[2] = true;
          });
        }
      });
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          AppUpdateService.checkOnStartup(context);
        }
      });
      // Start Real-Time Customer Notification Listener
      CustomerNotificationService.instance.initialize();
    });
  }

  @override
  void dispose() {
    NgamRouteBackObserver.instance.setRootBackHandler(null);
    _homeRefreshTrigger.dispose();
    _feedRefreshTrigger.dispose();
    super.dispose();
  }

  static const List<String> _tabPaths = [
    '/customer-home',
    '/tab/discover',
    '/tab/feed',
    '/tab/activity',
    '/tab/profile',
  ];

  final List<int> _tabHistory = [];
  final ValueNotifier<int> _homeRefreshTrigger = ValueNotifier<int>(0);
  final ValueNotifier<int> _feedRefreshTrigger = ValueNotifier<int>(0);

  void _onTabTapped(int index, {bool recordHistory = true}) {
    if (index < 0 || index >= _tabPaths.length) return;
    if (index == _currentIndex) {
      if (index == 0) {
        _homeRefreshTrigger.value++;
      } else if (index == 2) {
        _feedRefreshTrigger.value++;
      }
      return;
    }
    BottomNavCustomer.isVisible.value = !(index == 1 && ExploreView.isMobileProfileSheetOpen);
    if (recordHistory && _currentIndex != index) {
      _tabHistory.add(_currentIndex);
      if (_tabHistory.length > 25) {
        _tabHistory.removeAt(0);
      }
    }
    setState(() {
      _currentIndex = index;
      _initializedPages[index] = true;
    });

    // Keep browser URL & history sentinel in sync cleanly without fighting Flutter's Navigator
    NgamRouteBackObserver.instance.onTabChanged(
      _tabPaths[index],
      recordHistory: recordHistory,
    );
  }

  void _handleRootBack() {
    if (!mounted) return;

    // 1. Let the currently active tab close its own in-tab overlay first
    // (e.g., Explore search/business panel or Feed comments sheet).
    if (_currentIndex == 1 && (ExploreView.activeBackHandler?.call() ?? false)) {
      return;
    }
    if (_currentIndex == 2 && (CustomerFeedScreen.activeBackHandler?.call() ?? false)) {
      return;
    }

    // 2. Pop back through previously visited tabs in history
    while (_tabHistory.isNotEmpty) {
      final prevIndex = _tabHistory.removeLast();
      if (prevIndex != _currentIndex && prevIndex >= 0 && prevIndex < _tabPaths.length) {
        _onTabTapped(prevIndex, recordHistory: false);
        return;
      }
    }

    // 3. If on a non-zero tab without history, return smoothly to Home overview
    if (_currentIndex != 0) {
      _onTabTapped(0, recordHistory: false);
      return;
    }

    // 4. Already on Home tab (0): stay safely on Home and NEVER exit the app
    // on single or double system back press.
  }

  /// Memastikan laman selain peta mempunyai anjakan (offset) mengikut kelebaran sidebar desktop
  Widget _buildDesktopPaddedPage(int index, Widget page) {
    return ValueListenableBuilder<bool>(
      valueListenable: CustomerDesktopSidebar.isExpandedNotifier,
      builder: (context, isExpanded, _) {
        final double sidebarWidth = CustomerDesktopSidebar.getSidebarTotalWidth(context, isExpanded);
        return AnimatedPadding(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOutCubic,
          padding: EdgeInsets.only(left: sidebarWidth),
          child: page,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = [
      _initializedPages[0]
          ? CustomerHomeFeedView(onSwitchTab: _onTabTapped, refreshTrigger: _homeRefreshTrigger)
          : const SizedBox.shrink(),
      _initializedPages[1] ? const ExploreView() : const SizedBox.shrink(),
      _initializedPages[2]
          ? CustomerFeedScreen(
              onSwitchTab: _onTabTapped,
              isTabActive: _currentIndex == 2,
              refreshTrigger: _feedRefreshTrigger,
            )
          : const SizedBox.shrink(),
      _initializedPages[3] ? const CustomerActivityScreen() : const SizedBox.shrink(),
      _initializedPages[4] ? const ProfileScreen() : const SizedBox.shrink(),
    ];

    final isFeedTab = _currentIndex == 2;
    final isDark = isFeedTab || Theme.of(context).brightness == Brightness.dark;
    final navBg = isFeedTab
        ? Colors.black
        : (isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7));
    final iconBrightness = isDark ? Brightness.light : Brightness.dark;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleRootBack();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: navBg,
        systemNavigationBarIconBrightness: iconBrightness,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
        final isLandscape = constraints.maxWidth > constraints.maxHeight;
        final isDesktop = constraints.maxWidth >= 768 || (isLandscape && constraints.maxWidth >= 500);

        // Desktop / Landscape Layout: Collapsible Modern Glass Sidebar
        if (isDesktop) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Scaffold(
            backgroundColor: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
            resizeToAvoidBottomInset: false,
            body: Stack(
              children: [
                // 1. Full-screen Content Pages
                Positioned.fill(
                  child: IndexedStack(
                    index: _currentIndex,
                    children: [
                      // Tab 0: Laman Utama (Home Feed)
                      _buildDesktopPaddedPage(0, pages[0]),
                      // Tab 1: Terokai Peta (ExploreView) — FULL BLEED EDGE-TO-EDGE UNDER FLOATING SIDEBAR!
                      pages[1],
                      // Tab 2: Ngam Feed (Reels) — FULL BLEED EDGE-TO-EDGE UNDER FLOATING SIDEBAR!
                      pages[2],
                      // Tab 3: Mesej (Chat)
                      _buildDesktopPaddedPage(3, pages[3]),
                      // Tab 4: Profil Saya (Profile)
                      _buildDesktopPaddedPage(4, pages[4]),
                    ],
                  ),
                ),

                // Desktop sidebar floats cleanly over Ngam Business obsidian #0C0C0C dark background

                // 2. Floating Glassmorphic Sidebar (Floats right on top of the edge-to-edge map!)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  child: SafeArea(
                    bottom: false,
                    child: CustomerDesktopSidebar(
                      selectedIndex: _currentIndex,
                      onNavTap: _onTabTapped,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        // Mobile Layout (<800px): Floating BottomNavCustomer
        return Scaffold(
          backgroundColor: navBg,
          extendBody: true,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              IndexedStack(
                index: _currentIndex,
                children: pages,
              ),
              ValueListenableBuilder<bool>(
                valueListenable: BottomNavCustomer.isVisible,
                builder: (context, isVisible, child) {
                  return AnimatedPositioned(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    left: 0,
                    right: 0,
                    bottom: isVisible ? 0 : -120,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: isVisible ? 1.0 : 0.0,
                      child: IgnorePointer(
                        ignoring: !isVisible,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 540),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: BottomNavCustomer(
                  currentIndex: _currentIndex,
                  onTap: _onTabTapped,
                  forceDark: isFeedTab,
                ),
              ),
            ],
          ),
        );
      },
    ),
  ),
);
}
}
