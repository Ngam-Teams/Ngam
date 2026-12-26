import 'package:flutter/material.dart';

/// Shared surface & text color tokens for Ngam (Graphite Neutral — IG/X style).
///
/// Regular content cards use pure layered surface shades with 0% outer border
/// and zero GPU blur. Floating chrome (Bottom Navbar, Floating Top Header,
/// Top Nav Buttons, Floating Action Bars) retain Ngam's signature Liquid Glass
/// (`GlassContainer`).
class NgamSurfaceTokens {
  NgamSurfaceTokens._();

  // Brand & Semantic Colors
  static const Color primary = Color(0xFF2196F3);
  static const Color accent = Color(0xFF42A5F5);
  static const Color success = Color(0xFF10B981);
  static const Color warning = Color(0xFFF59E0B);
  static const Color error = Color(0xFFEF4444);

  // Dark Mode (Graphite Neutral)
  static const Color darkScaffold = Color(0xFF0C0C0C);
  static const Color darkCard = Color(0xFF1E1E1E);
  static const Color darkSubCard = Color(0xFF303030);

  // Light Mode (Graphite Neutral — soft neutral grey, easy on the eyes)
  static const Color lightScaffold = Color(0xFFF2F2F7);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightSubCard = Color(0xFFE5E5EA);

  static Color scaffoldBg(bool isDark) => isDark ? darkScaffold : lightScaffold;
  static Color cardBg(bool isDark) => isDark ? darkCard : lightCard;
  static Color subCardBg(bool isDark) => isDark ? darkSubCard : lightSubCard;

  // Convenient short aliases
  static Color scaffold(bool isDark) => scaffoldBg(isDark);
  static Color card(bool isDark) => cardBg(isDark);
  static Color subCard(bool isDark) => subCardBg(isDark);

  // High-contrast neutral text tokens
  static Color textPrimary(bool isDark) =>
      isDark ? Colors.white : const Color(0xFF1C1C1E);
  static Color textSecondary(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.65) : const Color(0xFF636366);
  static Color textMuted(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.42) : const Color(0xFF8E8E93);
  static Color iconMuted(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.55) : const Color(0xFF636366);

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
      boxShadow: isDark
          ? null
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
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

  /// Computes horizontal padding that centers content within [maxWidth] on wide
  /// desktop/web screens while preserving full-viewport mouse-wheel scrolling.
  static double desktopHorizontalPadding(
    BuildContext context, {
    double maxWidth = 880.0,
    double minPadding = 16.0,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= maxWidth + (minPadding * 2)) return minPadding;
    return (width - maxWidth) / 2;
  }
}
