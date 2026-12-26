// =============================================================================
// route_back_web.dart
// WASM-safe (dart:js_interop) browser/PWA back-gesture coordinator for Ngam.
//
// Keeps window.history 1:1 synchronized with Flutter's imperative Navigator
// stack and tab history using user-gesture-activated history entries so
// Android Chrome / PWA never skips entries or exits the app prematurely.
// =============================================================================

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window')
external JSObject get _window;

@JS('window.history')
external JSObject get _history;

@JS('window.location')
external JSObject get _location;

const String _kRouteIdKey = 'ngam_route_id';
const String _kTabStepKey = 'ngam_tab_step';
const String _kRootGuardKey = 'ngam_root_guard';

bool _listenerRegistered = false;
int _rootGuardCount = 0;
int _tabSentinelCount = 0;
int _ignoreNextPopStates = 0;
bool Function()? _onBrowserBackCallback;
bool Function()? _isAtRootCallback;

JSObject? _readCurrentState() {
  try {
    final state = _history.getProperty('state'.toJS);
    if (state != null && state.isA<JSObject>()) {
      return state as JSObject;
    }
  } catch (_) {}
  return null;
}

int? _readCurrentRouteId() {
  final state = _readCurrentState();
  if (state == null) return null;
  try {
    final raw = state.getProperty(_kRouteIdKey.toJS);
    if (raw != null && raw.isA<JSNumber>()) {
      return (raw as JSNumber).toDartInt;
    }
  } catch (_) {}
  return null;
}

bool _isCurrentStateGuarded() {
  final state = _readCurrentState();
  if (state == null) return false;
  try {
    final routeId = state.getProperty(_kRouteIdKey.toJS);
    if (routeId != null && routeId.isA<JSNumber>()) return true;
    final tabStep = state.getProperty(_kTabStepKey.toJS);
    if (tabStep != null && tabStep.isA<JSNumber>()) return true;
    final guard = state.getProperty(_kRootGuardKey.toJS);
    if (guard != null && guard.isA<JSBoolean>() && (guard as JSBoolean).toDart) {
      return true;
    }
  } catch (_) {}
  return false;
}

String _currentHref() {
  try {
    final href = _location.getProperty('href'.toJS);
    if (href != null && href.isA<JSString>()) {
      return (href as JSString).toDart;
    }
  } catch (_) {}
  return '/';
}

void _pushRootGuardState() {
  try {
    final stateObj = JSObject();
    stateObj.setProperty(_kRootGuardKey.toJS, true.toJS);
    _history.callMethod('pushState'.toJS, stateObj, ''.toJS, _currentHref().toJS);
  } catch (_) {}
}

void ensureNgamWebRootGuardIfUnprotected() {
  if (!_isCurrentStateGuarded() && _rootGuardCount == 0 && _tabSentinelCount == 0) {
    _pushRootGuardState();
  }
}

void onNgamWebRootPopConsumed() {
  if (_tabSentinelCount > 0) {
    _tabSentinelCount--;
  } else if (_rootGuardCount > 0) {
    _rootGuardCount--;
  }
  // Only inject a fallback non-gesture guard when all gesture-backed guards
  // have been consumed (landed back on entry0). Next pointerdown re-arms 2
  // genuine gesture-backed guards.
  if (_tabSentinelCount == 0 && _rootGuardCount == 0 && !_isCurrentStateGuarded()) {
    _pushRootGuardState();
  }
}

void registerNgamWebBackListener(
  bool Function() onBrowserBack, {
  bool Function()? isAtRoot,
}) {
  _onBrowserBackCallback = onBrowserBack;
  _isAtRootCallback = isAtRoot;
  if (_listenerRegistered) return;
  _listenerRegistered = true;

  // Arm up to 2 user-gesture-activated root guards on real user interactions
  // while at root so Chrome's History Manipulation Intervention never skips
  // them and even rapid double-back cannot exit the PWA.
  final gestureArm = ((JSAny? _) {
    if (!(_isAtRootCallback?.call() ?? true)) return;
    if (_rootGuardCount >= 2) return;
    _pushRootGuardState();
    _rootGuardCount++;
  }).toJS;

  try {
    _window.callMethod('addEventListener'.toJS, 'pointerdown'.toJS, gestureArm, true.toJS);
    _window.callMethod('addEventListener'.toJS, 'keydown'.toJS, gestureArm, true.toJS);
  } catch (_) {}

  // Capture-phase popstate listener runs BEFORE Flutter's default BrowserHistory
  // so Flutter never fires spurious didPushRouteInformation('/') on Back.
  final popListener = ((JSAny? event) {
    if (event != null && event.isA<JSObject>()) {
      (event as JSObject).callMethod('stopImmediatePropagation'.toJS);
    }

    if (_ignoreNextPopStates > 0) {
      _ignoreNextPopStates--;
      return;
    }

    _onBrowserBackCallback?.call();
  }).toJS;

  try {
    _window.callMethod('addEventListener'.toJS, 'popstate'.toJS, popListener, true.toJS);
  } catch (_) {}
}

void pushNgamWebRouteSentinel(int routeId) {
  try {
    // Ensure at least one root guard exists beneath the first pushed route.
    if (_rootGuardCount == 0 && !_isCurrentStateGuarded()) {
      _pushRootGuardState();
      _rootGuardCount = 1;
    }
    final stateObj = JSObject();
    stateObj.setProperty(_kRouteIdKey.toJS, routeId.toJS);
    _history.callMethod('pushState'.toJS, stateObj, ''.toJS, _currentHref().toJS);
  } catch (_) {}
}

void popNgamWebRouteSentinelIfTop(int routeId) {
  Future.microtask(() {
    try {
      if (_readCurrentRouteId() == routeId) {
        _ignoreNextPopStates++;
        _history.callMethod('back'.toJS);
      }
    } catch (_) {}
  });
}

void pushNgamWebTabSentinel(int tabStepId, String path) {
  try {
    if (_rootGuardCount == 0 && !_isCurrentStateGuarded()) {
      _pushRootGuardState();
      _rootGuardCount = 1;
    }
    final stateObj = JSObject();
    stateObj.setProperty(_kTabStepKey.toJS, tabStepId.toJS);
    _history.callMethod('pushState'.toJS, stateObj, ''.toJS, path.toJS);
    _tabSentinelCount++;
  } catch (_) {}
}

void replaceNgamWebUrl(String path) {
  try {
    final existing = _readCurrentState();
    final stateObj = existing ?? JSObject();
    if (!_isCurrentStateGuarded()) {
      stateObj.setProperty(_kRootGuardKey.toJS, true.toJS);
    }
    _history.callMethod('replaceState'.toJS, stateObj, ''.toJS, path.toJS);
  } catch (_) {}
}
