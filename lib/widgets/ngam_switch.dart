import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';

import '../utils/app_theme.dart';

/// Standardized Ngam toggle switch matching the Profile Settings page 1:1
/// (`CupertinoSwitch` scaled `0.88` with consistent light/dark inactive track).
class NgamSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final double scale;
  final AlignmentGeometry alignment;

  const NgamSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.scale = 0.88,
    this.alignment = Alignment.centerRight,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Transform.scale(
      scale: scale,
      alignment: alignment,
      child: CupertinoSwitch(
        value: value,
        activeTrackColor: activeColor ?? AppTheme.primary,
        inactiveTrackColor:
            isDark ? Colors.grey.shade800 : Colors.grey.shade300,
        onChanged: onChanged,
      ),
    );
  }
}

/// Standardized toggle row using [NgamSwitch] so every settings / filter /
/// declaration toggle across Ngam matches Profile Settings seamlessly.
class NgamSwitchTile extends StatelessWidget {
  final String? title;
  final Widget? titleWidget;
  final String? subtitle;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final EdgeInsetsGeometry contentPadding;
  final TextStyle? titleStyle;
  final TextStyle? subtitleStyle;
  final BorderRadius? borderRadius;

  const NgamSwitchTile({
    super.key,
    this.title,
    this.titleWidget,
    this.subtitle,
    this.leading,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.contentPadding =
        const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
    this.titleStyle,
    this.subtitleStyle,
    this.borderRadius,
  }) : assert(title != null || titleWidget != null);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultTitleColor =
        isDark ? Colors.white : const Color(0xFF0F172A);
    final defaultSubtitleColor =
        isDark ? Colors.white60 : const Color(0xFF64748B);

    return InkWell(
      borderRadius: borderRadius ?? BorderRadius.circular(12),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: contentPadding,
        child: Row(
          crossAxisAlignment: subtitle != null
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.center,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  titleWidget ??
                      Text(
                        title!,
                        style: titleStyle ??
                            TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: defaultTitleColor,
                            ),
                      ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: subtitleStyle ??
                          TextStyle(
                            fontSize: 11.5,
                            color: defaultSubtitleColor,
                            height: 1.35,
                          ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            NgamSwitch(
              value: value,
              onChanged: onChanged,
              activeColor: activeColor,
            ),
          ],
        ),
      ),
    );
  }
}
