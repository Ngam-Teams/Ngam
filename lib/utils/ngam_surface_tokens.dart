import 'package:flutter/material.dart';

/// Shared surface color tokens for Ngam (Graphite Neutral — IG/X style).
///
/// Regular content cards use pure layered surface shades with 0% outer border
/// and zero GPU blur. Floating chrome (Bottom Navbar, Floating Top Header,
/// Top Nav Buttons, Action Bars, Toasts, Popovers, Sheets & Dialogs) retain
/// Ngam's signature Liquid Glass (`GlassContainer`).
class NgamSurfaceTokens {
  NgamSurfaceTokens._();

  // Dark Mode (Graphite Neutral)
  static const Color darkScaffold = Color(0xFF0C0C0C);
  static const Color darkCard = Color(0xFF181818);
  static const Color darkSubCard = Color(0xFF242424);

  // Light Mode (Graphite Neutral — crisp contrast on laptop/desktop screens)
  static const Color lightScaffold = Color(0xFFECECEC);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightSubCard = Color(0xFFE4E4E4);

  static Color scaffoldBg(bool isDark) => isDark ? darkScaffold : lightScaffold;
  static Color cardBg(bool isDark) => isDark ? darkCard : lightCard;
  static Color subCardBg(bool isDark) => isDark ? darkSubCard : lightSubCard;

  static Color divider(bool isDark) => isDark
      ? Colors.white.withValues(alpha: 0.07)
      : Colors.black.withValues(alpha: 0.07);

  /// Standard borderless layered card decoration (0% outer border, no blur).
  static BoxDecoration cardDecoration({
    required bool isDark,
    double radius = 22.0,
  }) {
    return BoxDecoration(
      color: cardBg(isDark),
      borderRadius: BorderRadius.circular(radius),
    );
  }

  /// Standard borderless sub-card / inner tile decoration.
  static BoxDecoration subCardDecoration({
    required bool isDark,
    double radius = 14.0,
  }) {
    return BoxDecoration(
      color: subCardBg(isDark),
      borderRadius: BorderRadius.circular(radius),
    );
  }
}
