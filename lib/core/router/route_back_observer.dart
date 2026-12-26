// =============================================================================
// route_back_observer.dart
// Global NavigatorObserver for Ngam that synchronizes Flutter's Navigator stack
// (PageRoutes, BottomSheets, Dialogs) with Web/PWA browser history so pressing
// Android System Back always steps back cleanly to the previous page and never
// abruptly closes the app.
// =============================================================================

import 'package:flutter/material.dart';

import 'route_back_web_stub.dart'
    if (dart.library.js_interop) 'route_back_web.dart';

class NgamRouteBackObserver extends NavigatorObserver {
  NgamRouteBackObserver._() {
    registerNgamWebBackListener(
      _handleWebBrowserBack,
      isAtRoot: () => _pushedRoutes.isEmpty && !(navigator?.canPop() ?? false),
    );
  }

  static final NgamRouteBackObserver instance = NgamRouteBackObserver._();

  int _nextRouteId = 1;
  int _nextTabStepId = 1;
  bool _poppingViaBrowserBack = false;
  final List<({Route<dynamic> route, int id})> _pushedRoutes = [];
  VoidCallback? _rootBackHandler;

  bool get hasPushedRoutes => _pushedRoutes.isNotEmpty;

  void setRootBackHandler(VoidCallback? handler) {
    _rootBackHandler = handler;
  }

  /// Syncs the browser URL when switching tabs on CustomerHomeScreen.
  void onTabChanged(String path, {required bool recordHistory}) {
    if (recordHistory) {
      pushNgamWebTabSentinel(_nextTabStepId++, path);
    } else {
      replaceNgamWebUrl(path);
    }
  }

  bool _handleWebBrowserBack() {
    final nav = navigator;
    if (nav != null && (_pushedRoutes.isNotEmpty || nav.canPop())) {
      final topEntry = _pushedRoutes.isNotEmpty ? _pushedRoutes.last : null;
      _poppingViaBrowserBack = true;
      nav.maybePop().then((didPop) {
        _poppingViaBrowserBack = false;
        // If PopScope/non-dismissible dialog blocked the pop, re-push sentinel
        // so the next system back press stays inside the app.
        if (!didPop &&
            topEntry != null &&
            _pushedRoutes.any((e) => e.id == topEntry.id)) {
          pushNgamWebRouteSentinel(topEntry.id);
        } else if (!nav.canPop()) {
          ensureNgamWebRootGuardIfUnprotected();
        }
      }).catchError((_) {
        _poppingViaBrowserBack = false;
      });
      return true;
    }

    // At root route (CustomerHomeScreen): let root handler pop overlays/tabs
    // and track root-guard consumption so pressing Back never exits the PWA.
    _rootBackHandler?.call();
    onNgamWebRootPopConsumed();
    return true;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    // Only push browser sentinels for routes pushed ABOVE the initial root route
    if (previousRoute != null) {
      final id = _nextRouteId++;
      _pushedRoutes.add((route: route, id: id));
      pushNgamWebRouteSentinel(id);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute == null || newRoute == null) return;
    final idx = _pushedRoutes.lastIndexWhere((e) => e.route == oldRoute);
    if (idx >= 0) {
      final existingId = _pushedRoutes[idx].id;
      _pushedRoutes[idx] = (route: newRoute, id: existingId);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    final idx = _pushedRoutes.lastIndexWhere((e) => e.route == route);
    if (idx >= 0) {
      final entry = _pushedRoutes.removeAt(idx);
      if (!_poppingViaBrowserBack) {
        popNgamWebRouteSentinelIfTop(entry.id);
      }
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    final idx = _pushedRoutes.lastIndexWhere((e) => e.route == route);
    if (idx >= 0) {
      _pushedRoutes.removeAt(idx);
    }
  }
}
