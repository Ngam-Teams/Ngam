import 'package:flutter/material.dart';
import '../utils/ngam_surface_tokens.dart';

/// Clean borderless Graphite Neutral card surface (zero BackdropFilter blur lag).
/// Liquid Glassmorphism is reserved strictly for floating navbars, headers & buttons.
class GlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  const GlassCard({
    super.key,
    required this.child,
    this.borderRadius = 22.0,
    this.padding = const EdgeInsets.all(20.0),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: NgamSurfaceTokens.card(isDark),
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: child,
    );
  }
}
