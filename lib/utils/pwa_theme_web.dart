// =============================================================================
// pwa_theme_web.dart
// Web/WASM implementation — calls window.updatePwaThemeColor via dart:js_interop
// so Android Chrome PWA status bar always matches the in-app Light/Dark theme.
// =============================================================================

import 'dart:js_interop';

@JS('updatePwaThemeColor')
external void _updatePwaThemeColor(JSBoolean isDark);

void syncPwaThemeColor(bool isDark) {
  try {
    _updatePwaThemeColor(isDark.toJS);
  } catch (_) {}
}
