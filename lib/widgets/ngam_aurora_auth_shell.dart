import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

/// ============================================================================
/// Ngam Aurora Auth Shell — Zero-Lag 2-Column Desktop + Mobile Auth Layout
/// ============================================================================
/// Shared design language across Ngam, Ngam Business, Ngam Teams & Ngam Admin.
/// - Zero `BackdropFilter` on background/cards (60fps on budget mobile devices)
/// - `RepaintBoundary`-isolated 3-layer bottom `RadialGradient` Aurora glow
/// - Full Light (`#F2F2F7` / `#FFFFFF`) and Dark (`#0C0C0C` / `#1E1E1E`) parity
/// - Real Ngam app icon (`assets/app.png`) + aligned product pill & tagline
/// - Dedicated non-overlapping top bar for Home/Language/Theme controls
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

  Color get cardBg =>
      isDark ? const Color(0xFF1E1E1E) : const Color(0xFFFFFFFF);

  Color get cardBorder => isDark
      ? Colors.white.withValues(alpha: 0.09)
      : Colors.black.withValues(alpha: 0.06);

  Color get inputFill =>
      isDark ? const Color(0xFF2A2A2A) : const Color(0xFFF2F2F7);

  Color get inputBorder => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : const Color(0xFFE5E5EA);

  Color get textPrimary =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF111827);

  Color get textSecondary =>
      isDark ? const Color(0xFFA3A3A3) : const Color(0xFF6B7280);

  Color get textMuted =>
      isDark ? const Color(0xFF737373) : const Color(0xFF9CA3AF);

  Color get dividerColor => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : Colors.black.withValues(alpha: 0.08);

  Color get secondaryBtnBg =>
      isDark ? const Color(0xFF262626) : const Color(0xFFF9FAFB);

  Color get secondaryBtnBorder => isDark
      ? Colors.white.withValues(alpha: 0.12)
      : const Color(0xFFE5E5EA);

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
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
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

/// Zero-lag bottom Aurora radial glow canvas wrapped in a [RepaintBoundary].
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

    // 3 soft overlapping RadialGradient orbs rising from the bottom edge
    final double orbSize = (size.width * 0.72).clamp(320.0, 760.0);

    return RepaintBoundary(
      child: ColoredBox(
        color: baseBg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Bottom-left Teal glow
            Positioned(
              left: -orbSize * 0.25,
              bottom: -orbSize * 0.42,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFF0D9488).withValues(alpha: 0.42),
                              const Color(0xFF0D9488).withValues(alpha: 0.14),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF2DD4BF).withValues(alpha: 0.26),
                              const Color(0xFF2DD4BF).withValues(alpha: 0.08),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.48, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-center Sky Blue glow
            Positioned(
              left: (size.width - orbSize) / 2,
              bottom: -orbSize * 0.48,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFF38BDF8).withValues(alpha: 0.36),
                              const Color(0xFF38BDF8).withValues(alpha: 0.14),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF38BDF8).withValues(alpha: 0.26),
                              const Color(0xFF38BDF8).withValues(alpha: 0.09),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.48, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-right Lavender / Violet glow
            Positioned(
              right: -orbSize * 0.25,
              bottom: -orbSize * 0.40,
              child: IgnorePointer(
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: isDark
                          ? [
                              const Color(0xFFA855F7).withValues(alpha: 0.44),
                              const Color(0xFFA855F7).withValues(alpha: 0.16),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFFC084FC).withValues(alpha: 0.30),
                              const Color(0xFFC084FC).withValues(alpha: 0.10),
                              Colors.transparent,
                            ],
                      stops: const [0.0, 0.48, 1.0],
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

/// Complete responsive 2-column Desktop / centered Mobile Auth Shell.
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
  final Widget? footerExtra;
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
    this.footerExtra,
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
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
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

  Widget _buildBrandLockup(NgamAuthPalette palette, {required bool compact}) {
    final double logoSize = compact ? 40 : 46;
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
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.08),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.10),
                blurRadius: 14,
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
        const SizedBox(width: 12),
        Text(
          'Ngam',
          style: GoogleFonts.outfit(
            fontSize: compact ? 22 : 26,
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
            letterSpacing: -0.5,
            height: 1.0,
          ),
        ),
        if (productPill.isNotEmpty) ...[
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: pillAccent.withValues(alpha: isDark ? 0.16 : 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: pillAccent.withValues(alpha: isDark ? 0.35 : 0.25),
                width: 1,
              ),
            ),
            child: Text(
              productPill,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? Color.lerp(pillAccent, Colors.white, 0.25)!
                    : pillAccent,
                letterSpacing: 0.4,
              ),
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
          padding: const EdgeInsets.fromLTRB(48, 8, 48, 32),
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
                      const SizedBox(height: 28),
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
                      const SizedBox(height: 14),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: Text(
                          heroSubtitle,
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            color: palette.textSecondary,
                            height: 1.6,
                          ),
                        ),
                      ),
                      if (features.isNotEmpty) ...[
                        const SizedBox(height: 28),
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
                                      alpha: isDark ? 0.14 : 0.10,
                                    ),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Center(
                                    child: HugeIcon(
                                      icon: item.icon,
                                      color: isDark
                                          ? Color.lerp(
                                              pillAccent, Colors.white, 0.2)!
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
                                          .withValues(alpha: 0.88),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      Text(
                        copyrightText,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: palette.textMuted,
                          height: 1.5,
                        ),
                      ),
                      if (footerExtra != null) ...[
                        const SizedBox(height: 10),
                        footerExtra!,
                      ],
                    ],
                  ),
                ),
              ),

              // Right Auth Card Column
              Expanded(
                flex: 10,
                child: Center(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: _buildCardContainer(palette, card),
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
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildBrandLockup(palette, compact: true),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  heroSubtitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: palette.textSecondary,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              _buildCardContainer(palette, card),
              if (footerExtra != null) ...[
                const SizedBox(height: 16),
                footerExtra!,
              ],
              const SizedBox(height: 10),
              Text(
                copyrightText,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: palette.textMuted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardContainer(NgamAuthPalette palette, Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 28),
      decoration: BoxDecoration(
        color: palette.cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: palette.cardBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
            blurRadius: isDark ? 36 : 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: child,
    );
  }
}
