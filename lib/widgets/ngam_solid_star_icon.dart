import 'dart:math' as math;
import 'package:flutter/material.dart';

/// WASM-safe crisp solid rounded 5-point star icon.
class NgamSolidStarIcon extends StatelessWidget {
  final double size;
  final Color color;

  const NgamSolidStarIcon({
    super.key,
    required this.size,
    this.color = const Color(0xFFF59E0B),
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _NgamSolidStarPainter(color: color),
      ),
    );
  }
}

class _NgamSolidStarPainter extends CustomPainter {
  final Color color;

  const _NgamSolidStarPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + size.height * 0.03;
    final outerR = size.width * 0.46;
    final innerR = outerR * 0.46;
    const points = 5;

    final pts = <Offset>[];
    for (int i = 0; i < points * 2; i++) {
      final r = i.isEven ? outerR : innerR;
      final angle = -math.pi / 2 + (i * math.pi / points);
      pts.add(Offset(cx + r * math.cos(angle), cy + r * math.sin(angle)));
    }

    final path = Path();
    const cornerFraction = 0.22;
    for (int i = 0; i < pts.length; i++) {
      final prev = pts[(i - 1 + pts.length) % pts.length];
      final curr = pts[i];
      final next = pts[(i + 1) % pts.length];

      final start = Offset.lerp(curr, prev, cornerFraction)!;
      final end = Offset.lerp(curr, next, cornerFraction)!;
      if (i == 0) {
        path.moveTo(start.dx, start.dy);
      } else {
        path.lineTo(start.dx, start.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }
    path.close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _NgamSolidStarPainter oldDelegate) =>
      oldDelegate.color != color;
}
