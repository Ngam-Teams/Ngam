import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

class GlassPopoverMenuItem {
  final dynamic icon;
  final String label;
  final Color? iconColor;
  final Color? textColor;
  final VoidCallback onTap;

  const GlassPopoverMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.textColor,
  });
}

/// Papar popover terapung satu lapisan glassmorphism (edgeless + highlight hover/tekan)
/// yang berpaut pada butang 3-titik ([anchorContext] atau [topOffset]) dan ditutup bila tekan luar / Back.
Future<void> showGlassPopoverMenu({
  required BuildContext context,
  BuildContext? anchorContext,
  double? topOffset,
  required List<GlassPopoverMenuItem> items,
  double menuWidth = 210.0,
  bool isDark = true,
}) {
  final screenSize = MediaQuery.of(context).size;
  final double estimatedHeight = (items.length * 42.0) + 16.0;

  double left = screenSize.width - menuWidth - 16.0;
  double top = topOffset ?? (MediaQuery.paddingOf(context).top + 64.0);

  if (anchorContext != null) {
    final renderBox = anchorContext.findRenderObject() as RenderBox?;
    if (renderBox != null) {
      final offset = renderBox.localToGlobal(Offset.zero);
      final size = renderBox.size;
      left = (offset.dx + size.width - menuWidth).clamp(12.0, screenSize.width - menuWidth - 12.0);
      final belowTop = offset.dy + size.height + 6.0;
      if (belowTop + estimatedHeight <= screenSize.height - 20.0) {
        top = belowTop;
      } else {
        top = (offset.dy - estimatedHeight - 6.0).clamp(24.0, screenSize.height - estimatedHeight - 20.0);
      }
    }
  }

  final defaultTextColor = isDark ? Colors.white : const Color(0xFF0F172A);

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tutup menu',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (ctx, _, __) {
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: menuWidth,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20.0),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF0B0E1A).withValues(alpha: 0.40)
                            : Colors.white.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(20.0),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.20)
                              : Colors.black.withValues(alpha: 0.10),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: items.map((item) {
                          final effectiveText = item.textColor ?? defaultTextColor;
                          final effectiveIcon = item.iconColor ?? effectiveText;
                          return Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () {
                                Navigator.of(ctx).pop();
                                item.onTap();
                              },
                              borderRadius: BorderRadius.circular(13),
                              hoverColor: isDark
                                  ? Colors.white.withValues(alpha: 0.14)
                                  : Colors.black.withValues(alpha: 0.06),
                              highlightColor: isDark
                                  ? Colors.white.withValues(alpha: 0.16)
                                  : Colors.black.withValues(alpha: 0.08),
                              splashColor: isDark
                                  ? Colors.white.withValues(alpha: 0.12)
                                  : Colors.black.withValues(alpha: 0.06),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                child: Row(
                                  children: [
                                    HugeIcon(icon: item.icon, color: effectiveIcon, size: 17),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Text(
                                        item.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: effectiveText,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          alignment: Alignment.topRight,
          child: child,
        ),
      );
    },
  );
}
