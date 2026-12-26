// =============================================================================
// route_back_web_stub.dart
// Non-web stub for Ngam browser-back & PWA history guard.
// =============================================================================

void registerNgamWebBackListener(
  bool Function() onBrowserBack, {
  bool Function()? isAtRoot,
}) {}

void pushNgamWebRouteSentinel(int routeId) {}

void popNgamWebRouteSentinelIfTop(int routeId) {}

void pushNgamWebTabSentinel(int tabStepId, String path) {}

void replaceNgamWebUrl(String path) {}

void ensureNgamWebRootGuardIfUnprotected() {}

void onNgamWebRootPopConsumed() {}
