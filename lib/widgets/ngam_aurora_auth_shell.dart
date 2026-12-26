import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

/// ============================================================================
/// Ngam Aurora Auth Shell — 2-Column Desktop + Compact Mobile Glassmorphism
/// ============================================================================
/// Shared across Ngam, Ngam Business, Ngam Teams & Ngam Admin.
/// - Elongated full-bottom Aurora rising smoothly behind the glass card
/// - Crisp Glassmorphism in BOTH Dark (`#0C0C0C`) & Light (`#F4F6FA`) modes
/// - Real Ngam logo (`assets/app.png`) + clean product name (Business/Teams/Admin)
/// - Pinned bottom copyright (never shifts when switching auth views)
/// ============================================================================

class NgamAuthPalette {
  final bool isDark;
  const NgamAuthPalette(this.isDark);

  static const Color accentBlue = Color(0xFF2196F3);
  static const Color accentBlueHover = Color(0xFF42A5F5);
  static const Color errorRed = Color(0xFFEF4444);
  static const Color successGreen = Color(0xFF22C55E);

  Color get scaffoldBg =>
      isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF4F6FA);

  Color get cardBg => isDark
      ? const Color(0xFF18181D).withValues(alpha: 0.64)
      : Colors.white.withValues(alpha: 0.78);

  Color get cardBorder => isDark
      ? Colors.white.withValues(alpha: 0.16)
      : Colors.black.withValues(alpha: 0.08);

  Color get inputFill => isDark
      ? Colors.white.withValues(alpha: 0.07)
      : Colors.white.withValues(alpha: 0.88);

  Color get inputBorder => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : const Color(0xFFDCE1EA);

  Color get textPrimary =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0F172A);

  Color get textSecondary =>
      isDark ? const Color(0xFFB4B4BC) : const Color(0xFF475569);

  Color get textMuted =>
      isDark ? const Color(0xFF8A8A94) : const Color(0xFF64748B);

  Color get dividerColor => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : Colors.black.withValues(alpha: 0.09);

  Color get secondaryBtnBg => isDark
      ? Colors.white.withValues(alpha: 0.06)
      : Colors.white.withValues(alpha: 0.88);

  Color get secondaryBtnBorder => isDark
      ? Colors.white.withValues(alpha: 0.16)
      : const Color(0xFFDCE1EA);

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

/// Full-bottom elongated Aurora glow rising smoothly from the bottom edge
/// up behind the glass card (zero bottom gap, RepaintBoundary-isolated).
class NgamAuroraBackground extends StatelessWidget {
  final bool isDark;

  const NgamAuroraBackground({
    super.key,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final baseBg = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF4F6FA);

    // Tall aurora band anchored at the very bottom so there's never a dead gap
    final double auroraHeight = (size.height * 0.72).clamp(420.0, 760.0);
    final double orbWidth = (size.width * 0.95).clamp(360.0, 900.0);

    return RepaintBoundary(
      child: ColoredBox(
        color: baseBg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Continuous bottom-edge aurora wash (prevents any dark gap at bottom)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: auroraHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? [
                              const Color(0xFF0D9488).withValues(alpha: 0.34),
                              const Color(0xFF0284C7).withValues(alpha: 0.28),
                              const Color(0xFF9333EA).withValues(alpha: 0.36),
                            ]
                          : [
                              const Color(0xFF14B8A6).withValues(alpha: 0.20),
                              const Color(0xFF38BDF8).withValues(alpha: 0.20),
                              const Color(0xFFA855F7).withValues(alpha: 0.20),
                            ],
                    ),
                  ),
                ),
              ),
            ),

            // 2. Smooth top-fade mask so the aurora melts cleanly into baseBg upwards
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: auroraHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        baseBg,
                        baseBg.withValues(alpha: 0.72),
                        baseBg.withValues(alpha: 0.18),
                        baseBg.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.34, 0.70, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // 3. Soft vertical Teal plume (left)
            Positioned(
              left: -orbWidth * 0.30,
              bottom: -auroraHeight * 0.18,
              child: IgnorePointer(
                child: Container(
                  width: orbWidth,
                  height: auroraHeight * 1.05,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.0, 0.35),
                      radius: 0.78,
                      colors: isDark
                          ? [
                              const Color(0xFF14B8A6).withValues(alpha: 0.40),
                              const Color(0xFF0D9488).withValues(alpha: 0.14),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF2DD4BF).withValues(alpha: 0.26),
                              const Color(0xFF2DD4BF).withValues(alpha: 0.08),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // 4. Soft vertical Sky Blue plume (center)
            Positioned(
              left: (size.width - orbWidth) / 2,
              bottom: -auroraHeight * 0.14,
              child: IgnorePointer(
                child: Container(
                  width: orbWidth,
                  height: auroraHeight * 1.05,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.0, 0.30),
                      radius: 0.75,
                      colors: isDark
                          ? [
                              const Color(0xFF38BDF8).withValues(alpha: 0.34),
                              const Color(0xFF38BDF8).withValues(alpha: 0.12),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF38BDF8).withValues(alpha: 0.24),
                              const Color(0xFF38BDF8).withValues(alpha: 0.08),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // 5. Soft vertical Violet plume (right)
            Positioned(
              right: -orbWidth * 0.30,
              bottom: -auroraHeight * 0.16,
              child: IgnorePointer(
                child: Container(
                  width: orbWidth,
                  height: auroraHeight * 1.05,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.0, 0.35),
                      radius: 0.78,
                      colors: isDark
                          ? [
                              const Color(0xFFA855F7).withValues(alpha: 0.44),
                              const Color(0xFFA855F7).withValues(alpha: 0.16),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFFC084FC).withValues(alpha: 0.26),
                              const Color(0xFFC084FC).withValues(alpha: 0.09),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.52, 1.0],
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
              if (!isDesktop) _buildPinnedBottomCopyright(palette),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPinnedBottomCopyright(NgamAuthPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      child: Text(
        copyrightText,
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: 10.5,
          color: palette.textMuted,
          height: 1.38,
        ),
      ),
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

  /// Real Ngam app icon (already says "Ngam").
  /// When [productPill] is empty (Ngam main app), renders the icon cleanly solo;
  /// otherwise shows `[assets/app.png]` + clean product title (`Business` / `Teams` / `Admin`).
  Widget _buildBrandLockup(NgamAuthPalette palette, {required bool compact}) {
    final bool hasProduct = productPill.trim().isNotEmpty;
    final double logoSize = hasProduct
        ? (compact ? 38 : 46)
        : (compact ? 44 : 52);
    final double radius = compact ? 12 : 14;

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
        if (hasProduct) ...[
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
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 10).clamp(0.0, double.infinity),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildBrandLockup(palette, compact: true),
                    const SizedBox(height: 8),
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
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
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
                color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.06),
                blurRadius: 32,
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
