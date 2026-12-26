import 'package:flutter/material.dart';
import '../utils/ngam_surface_tokens.dart';
export 'liquid_glass_compat.dart';
export 'glass_card.dart';

/// Clean borderless Graphite Neutral card container (zero BackdropFilter blur lag).
/// Liquid Glassmorphism is reserved strictly for floating navbars, headers & buttons.
class GlassBox extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blur;
  final Color? color;
  final BoxBorder? border;
  final List<BoxShadow>? boxShadow;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;

  const GlassBox({
    super.key,
    required this.child,
    this.borderRadius = 22.0,
    this.blur = 0.0,
    this.color,
    this.border,
    this.boxShadow,
    this.padding,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? NgamSurfaceTokens.card(isDark),
        borderRadius: BorderRadius.circular(borderRadius),
        border: border,
        boxShadow: boxShadow ??
            (isDark
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ]),
      ),
      child: child,
    );
  }
}
