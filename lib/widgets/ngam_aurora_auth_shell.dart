import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

/// ============================================================================
/// Ngam Aurora Auth Shell — 2-Column Desktop + Compact Mobile Glassmorphism
/// ============================================================================
/// Shared across Ngam, Ngam Business, Ngam Teams & Ngam Admin.
/// - Raised 3-layer bottom RadialGradient Aurora inside RepaintBoundary
/// - Authentic Glassmorphism auth card (frosted translucent glass + crisp rim)
/// - Real Ngam logo (`assets/app.png`) + clean product title (no pill, no dup)
/// - Full Light (`#F2F2F7`) & Dark (`#0C0C0C`) parity
/// - Compact mobile layout designed to fit 100% in viewport without scrolling
/// ============================================================================

class NgamAuthPalette {
  final bool isDark;
  const NgamAuthPalette(this.isDark);

  static const Color accentBlue = Color(0xFF2196F3);
  static const Color accentBlueHover = Color(0xFF42A5F5);
  static const Color errorRed = Color(0xFFEF4444);
  static const Color successGreen = Color(0xFF22C55E);

  Color get scaffoldBg =>
      isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);

  Color get cardBg => isDark
      ? const Color(0xFF1A1A1E).withValues(alpha: 0.62)
      : Colors.white.withValues(alpha: 0.68);

  Color get cardBorder => isDark
      ? Colors.white.withValues(alpha: 0.16)
      : Colors.white.withValues(alpha: 0.85);

  Color get inputFill => isDark
      ? Colors.white.withValues(alpha: 0.07)
      : Colors.black.withValues(alpha: 0.045);

  Color get inputBorder => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : Colors.black.withValues(alpha: 0.10);

  Color get textPrimary =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF111827);

  Color get textSecondary =>
      isDark ? const Color(0xFFB4B4BC) : const Color(0xFF52525B);

  Color get textMuted =>
      isDark ? const Color(0xFF8A8A94) : const Color(0xFF71717A);

  Color get dividerColor => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : Colors.black.withValues(alpha: 0.10);

  Color get secondaryBtnBg => isDark
      ? Colors.white.withValues(alpha: 0.06)
      : Colors.white.withValues(alpha: 0.55);

  Color get secondaryBtnBorder => isDark
      ? Colors.white.withValues(alpha: 0.16)
      : Colors.black.withValues(alpha: 0.10);

  InputDecoration inputDecoration({
    required String hintText,
    List<List<dynamic>>? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: GoogleFonts.inter(
        color: textMuted,
        fontSize: 13.5,
      ),
      filled: true,
      fillColor: inputFill,
      isDense: true,
      prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42),
      prefixIcon: prefixIcon != null
          ? UnconstrainedBox(
              child: HugeIcon(
                icon: prefixIcon,
                color: textSecondary,
                size: 18,
              ),
            )
          : null,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: inputBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: inputBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: accentBlue, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: errorRed, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: errorRed, width: 1.5),
      ),
    );
  }
}

/// A value bullet shown on the desktop left branding panel.
class NgamAuthFeatureItem {
  final List<List<dynamic>> icon;
  final String text;

  const NgamAuthFeatureItem({
    required this.icon,
    required this.text,
  });
}

/// Raised bottom Aurora radial glow canvas wrapped in a [RepaintBoundary].
class NgamAuroraBackground extends StatelessWidget {
  final bool isDark;

  const NgamAuroraBackground({
    super.key,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final baseBg = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);

    // Larger, raised orbs so the Aurora rises clearly behind the glass card
    final double orbSize = (size.width * 0.95).clamp(380.0, 860.0);

    return RepaintBoundary(
      child: ColoredBox(
        color: baseBg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Bottom-left Teal glow (raised)
            Positioned(
              left: -orbSize * 0.28,
              bottom: -orbSize * 0.14,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFF0D9488).withValues(alpha: 0.52),
                              const Color(0xFF0D9488).withValues(alpha: 0.22),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF2DD4BF).withValues(alpha: 0.38),
                              const Color(0xFF2DD4BF).withValues(alpha: 0.14),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.50, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-center Sky Blue glow (raised)
            Positioned(
              left: (size.width - orbSize) / 2,
              bottom: -orbSize * 0.18,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFF38BDF8).withValues(alpha: 0.44),
                              const Color(0xFF38BDF8).withValues(alpha: 0.18),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF38BDF8).withValues(alpha: 0.36),
                              const Color(0xFF38BDF8).withValues(alpha: 0.14),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.50, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-right Lavender / Violet glow (raised)
            Positioned(
              right: -orbSize * 0.28,
              bottom: -orbSize * 0.10,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFFA855F7).withValues(alpha: 0.54),
                              const Color(0xFFA855F7).withValues(alpha: 0.22),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFFC084FC).withValues(alpha: 0.40),
                              const Color(0xFFC084FC).withValues(alpha: 0.15),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.50, 1.0],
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
}

/// Complete responsive 2-column Desktop / compact centered Mobile Auth Shell.
class NgamAuroraAuthShell extends StatelessWidget {
  final bool isDark;
  final String productPill;
  final Color pillAccent;
  final String heroTitle;
  final String heroSubtitle;
  final List<NgamAuthFeatureItem> features;
  final String copyrightText;
  final Widget card;
  final Widget? topLeftAction;
  final VoidCallback? onToggleLanguage;
  final String? languageTooltip;
  final VoidCallback? onToggleTheme;
  final String? themeTooltip;
  final double desktopBreakpoint;

  const NgamAuroraAuthShell({
    super.key,
    required this.isDark,
    required this.productPill,
    this.pillAccent = NgamAuthPalette.accentBlue,
    required this.heroTitle,
    required this.heroSubtitle,
    required this.features,
    required this.copyrightText,
    required this.card,
    this.topLeftAction,
    this.onToggleLanguage,
    this.languageTooltip,
    this.onToggleTheme,
    this.themeTooltip,
    this.desktopBreakpoint = 900,
  });

  @override
  Widget build(BuildContext context) {
    final palette = NgamAuthPalette(isDark);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= desktopBreakpoint;

    return Stack(
      fit: StackFit.expand,
      children: [
        NgamAuroraBackground(isDark: isDark),
        SafeArea(
          child: Column(
            children: [
              _buildTopBar(palette),
              Expanded(
                child: isDesktop
                    ? _buildDesktopSplit(palette)
                    : _buildMobileCentered(palette),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTopBar(NgamAuthPalette palette) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(
        children: [
          if (topLeftAction != null) topLeftAction!,
          const Spacer(),
          if (onToggleLanguage != null)
            Tooltip(
              message: languageTooltip ?? '',
              child: IconButton(
                onPressed: onToggleLanguage,
                splashRadius: 20,
                visualDensity: VisualDensity.compact,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedTranslate,
                  color: palette.textPrimary,
                  size: 20,
                ),
              ),
            ),
          if (onToggleTheme != null)
            Tooltip(
              message: themeTooltip ?? '',
              child: IconButton(
                onPressed: onToggleTheme,
                splashRadius: 20,
                visualDensity: VisualDensity.compact,
                icon: HugeIcon(
                  icon: isDark
                      ? HugeIcons.strokeRoundedSun03
                      : HugeIcons.strokeRoundedMoon02,
                  color: palette.textPrimary,
                  size: 20,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Real Ngam app icon (already contains "Ngam") + clean product text (no pill).
  Widget _buildBrandLockup(NgamAuthPalette palette, {required bool compact}) {
    final double logoSize = compact ? 38 : 46;
    final double radius = compact ? 11 : 14;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: logoSize,
          height: logoSize,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.black.withValues(alpha: 0.08),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.10),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius - 1),
            child: Image.asset(
              'assets/app.png',
              width: logoSize,
              height: logoSize,
              fit: BoxFit.cover,
            ),
          ),
        ),
        if (productPill.isNotEmpty) ...[
          const SizedBox(width: 11),
          Text(
            productPill,
            style: GoogleFonts.outfit(
              fontSize: compact ? 22 : 26,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
              letterSpacing: -0.4,
              height: 1.0,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDesktopSplit(NgamAuthPalette palette) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(48, 8, 48, 28),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Left Branding Column
              Expanded(
                flex: 11,
                child: Padding(
                  padding: const EdgeInsets.only(right: 48),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildBrandLockup(palette, compact: false),
                      const SizedBox(height: 24),
                      Text(
                        heroTitle,
                        style: GoogleFonts.outfit(
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          color: palette.textPrimary,
                          height: 1.12,
                          letterSpacing: -0.8,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: Text(
                          heroSubtitle,
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            color: palette.textSecondary,
                            height: 1.55,
                          ),
                        ),
                      ),
                      if (features.isNotEmpty) ...[
                        const SizedBox(height: 26),
                        ...features.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: [
                                Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: pillAccent.withValues(
                                      alpha: isDark ? 0.16 : 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Center(
                                    child: HugeIcon(
                                      icon: item.icon,
                                      color: isDark
                                          ? Color.lerp(
                                              pillAccent, Colors.white, 0.25)!
                                          : pillAccent,
                                      size: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    item.text,
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                      color: palette.textPrimary
                                          .withValues(alpha: 0.90),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 26),
                      Text(
                        copyrightText,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: palette.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Right Glass Auth Card Column
              Expanded(
                flex: 10,
                child: Center(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: _buildGlassCard(palette, card, compact: false),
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

  Widget _buildMobileCentered(NgamAuthPalette palette) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 14).clamp(0.0, double.infinity),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildBrandLockup(palette, compact: true),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        heroSubtitle,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: palette.textSecondary,
                          height: 1.38,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildGlassCard(palette, card, compact: true),
                    const SizedBox(height: 12),
                    Text(
                      copyrightText,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        color: palette.textMuted,
                        height: 1.35,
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
  }

  Widget _buildGlassCard(
    NgamAuthPalette palette,
    Widget child, {
    required bool compact,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 20 : 26,
            vertical: compact ? 18 : 26,
          ),
          decoration: BoxDecoration(
            color: palette.cardBg,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: palette.cardBorder, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.07),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
