import 'package:flutter/material.dart';

/// Reusable, lightweight GPU-friendly Skeleton Shimmer matching Ngam's
/// dark/light glass aesthetic. Replaces plain full-page CircularProgressIndicator
/// spinners across discovery, bookings, saved, vouchers, and reviews screens.
class NgamSkeletonShimmer extends StatefulWidget {
  final Widget child;

  const NgamSkeletonShimmer({super.key, required this.child});

  /// Single rounded shimmer rectangle.
  static Widget box({
    double? width,
    required double height,
    double radius = 12,
    required bool isDark,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  /// Horizontal Booking.com / Trip.com style Stay property list skeleton.
  static Widget stayList({int count = 4, EdgeInsetsGeometry? padding}) {
    return Builder(
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final cardBg = isDark ? const Color(0xFF141827) : Colors.white;
        final border = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);

        return NgamSkeletonShimmer(
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            padding: padding ?? const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: count,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (_, __) => Container(
              height: 152,
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(19),
                    ),
                    child: box(width: 122, height: 152, radius: 0, isDark: isDark),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              box(width: 150, height: 15, radius: 6, isDark: isDark),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  box(width: 56, height: 16, radius: 6, isDark: isDark),
                                  const SizedBox(width: 8),
                                  box(width: 84, height: 12, radius: 6, isDark: isDark),
                                ],
                              ),
                              const SizedBox(height: 8),
                              box(width: 125, height: 11, radius: 5, isDark: isDark),
                              const SizedBox(height: 6),
                              box(width: 170, height: 11, radius: 5, isDark: isDark),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                box(width: 72, height: 10, radius: 4, isDark: isDark),
                                const SizedBox(height: 4),
                                box(width: 92, height: 18, radius: 6, isDark: isDark),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Generic vertical card list skeleton (for My Bookings, Saved, Vouchers,
  /// Sports Hub, Disputes, Reviews, etc.).
  static Widget cardList({
    int count = 5,
    double cardHeight = 104,
    EdgeInsetsGeometry? padding,
  }) {
    return Builder(
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final cardBg = isDark ? const Color(0xFF141827) : Colors.white;
        final border = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);

        return NgamSkeletonShimmer(
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            padding: padding ?? const EdgeInsets.fromLTRB(16, 16, 16, 24),
            itemCount: count,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (_, __) => Container(
              height: cardHeight,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border),
              ),
              child: Row(
                children: [
                  box(
                    width: cardHeight - 28,
                    height: cardHeight - 28,
                    radius: 14,
                    isDark: isDark,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        box(width: 145, height: 14, radius: 6, isDark: isDark),
                        const SizedBox(height: 8),
                        box(width: 190, height: 11, radius: 5, isDark: isDark),
                        const SizedBox(height: 8),
                        box(width: 90, height: 12, radius: 6, isDark: isDark),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  State<NgamSkeletonShimmer> createState() => _NgamSkeletonShimmerState();
}

class _NgamSkeletonShimmerState extends State<NgamSkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (_, child) {
        final slide = _controller.value * 2.0 - 0.5;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return LinearGradient(
              begin: Alignment(-1.2 + slide, -0.3),
              end: Alignment(0.2 + slide, 0.3),
              colors: isDark
                  ? [
                      Colors.white.withValues(alpha: 0.0),
                      Colors.white.withValues(alpha: 0.09),
                      Colors.white.withValues(alpha: 0.0),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.0),
                      Colors.white.withValues(alpha: 0.55),
                      Colors.white.withValues(alpha: 0.0),
                    ],
            ).createShader(bounds);
          },
          child: child,
        );
      },
    );
  }
}
