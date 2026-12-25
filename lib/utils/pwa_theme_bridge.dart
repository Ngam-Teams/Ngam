// =============================================================================
// pwa_theme_bridge.dart
// Unified bridge to dynamically adjust status bar and navigation bar colors
// across native mobile (SystemChrome) and PWA Web (meta theme-color).
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'pwa_theme_stub.dart'
    if (dart.library.js_interop) 'pwa_theme_web.dart';

void applyAppThemeOverlay(bool isDark) {
  final Color bg = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);
  final Brightness iconBrightness = isDark ? Brightness.light : Brightness.dark;

  try {
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: bg,
        systemNavigationBarIconBrightness: iconBrightness,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );
  } catch (_) {}

  try {
    syncPwaThemeColor(isDark);
  } catch (_) {}
}
