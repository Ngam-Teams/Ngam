import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

/// ============================================================================
/// Ngam Aurora Auth Shell — 2-Column Desktop + Compact Mobile Glassmorphism
/// ============================================================================
/// Shared across Ngam, Ngam Business, Ngam Teams & Ngam Admin.
/// - Seamless full-canvas Positioned.fill Aurora (Teal · Sky · Violet, 70% height,
///   40% alpha) — ZERO vertical clipping seams!
/// - User-tuned Glassmorphism (Blur 5px; Dark: 5% white / 10% border / 10% input;
///   Light: 20% white / 10% border / 40% input)
/// - Real Ngam logo (`assets/app.png`) + clean product title (`Ngam`/`Business`/`Teams`/`Admin`)
/// - Pinned bottom 2-line copyright (never moves when switching auth views)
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
      ? Colors.white.withValues(alpha: 0.05)
      : Colors.white.withValues(alpha: 0.20);

  Color get cardBorder => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : const Color(0xFF0F172A).withValues(alpha: 0.10);

  Color get inputFill => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : Colors.white.withValues(alpha: 0.40);

  Color get inputBorder => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : const Color(0xFF0F172A).withValues(alpha: 0.12);

  Color get textPrimary =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0F172A);

  Color get textSecondary =>
      isDark ? const Color(0xFFB8B8C2) : const Color(0xFF475569);

  Color get textMuted =>
      isDark ? const Color(0xFF8E8E99) : const Color(0xFF64748B);

  Color get dividerColor => isDark
      ? Colors.white.withValues(alpha: 0.12)
      : const Color(0xFF0F172A).withValues(alpha: 0.10);

  Color get secondaryBtnBg => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : Colors.white.withValues(alpha: 0.40);

  Color get secondaryBtnBorder => isDark
      ? Colors.white.withValues(alpha: 0.12)
      : const Color(0xFF0F172A).withValues(alpha: 0.12);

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

/// Seamless full-canvas Aurora (Teal · Sky · Violet, 70% height, 40% alpha).
/// Uses full-screen `Positioned.fill` gradients so there are ZERO clipped box edges.
class NgamAuroraBackground extends StatelessWidget {
  final bool isDark;

  const NgamAuroraBackground({
    super.key,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final baseBg = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7);

    // Preset: Teal (#0D9488) · Sky (#38BDF8) · Violet (#A855F7)
    // Height: 70% | Alpha: 40%
    const Color teal = Color(0xFF0D9488);
    const Color sky = Color(0xFF38BDF8);
    const Color violet = Color(0xFFA855F7);

    return RepaintBoundary(
      child: ColoredBox(
        color: baseBg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Teal plume (bottom-left) — full-canvas radial, zero box clipping
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.72, 0.88),
                      radius: 1.18,
                      colors: [
                        teal.withValues(alpha: 0.40),
                        teal.withValues(alpha: 0.14),
                        teal.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.46, 0.86],
                    ),
                  ),
                ),
              ),
            ),

            // 2. Sky Blue plume (bottom-center) — full-canvas radial
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.04, 0.96),
                      radius: 1.15,
                      colors: [
                        sky.withValues(alpha: 0.35),
                        sky.withValues(alpha: 0.12),
                        sky.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.46, 0.86],
                    ),
                  ),
                ),
              ),
            ),

            // 3. Violet plume (bottom-right) — full-canvas radial
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.76, 0.86),
                      radius: 1.18,
                      colors: [
                        violet.withValues(alpha: 0.40),
                        violet.withValues(alpha: 0.14),
                        violet.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.46, 0.86],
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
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
          if (onToggleLanguage != null && onToggleTheme != null)
            const SizedBox(width: 8),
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

  /// Real Ngam app icon + clean product text (`Ngam` / `Business` / `Teams` / `Admin`).
  Widget _buildBrandLockup(NgamAuthPalette palette, {required bool compact}) {
    final bool hasProduct = productPill.trim().isNotEmpty;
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
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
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
                color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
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
