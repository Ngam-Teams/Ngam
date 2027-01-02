import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// iOS-style draggable pill segment track.
/// Allows both tap AND horizontal finger-sliding of the active pill across
/// segments with live tracking, subtle scale feedback, and haptic ticks.
class DraggablePillTrack extends StatefulWidget {
  final int count;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final Widget Function(BuildContext context, bool isDragging, int activeIndex)
      pillBuilder;
  final Widget Function(BuildContext context, int activeIndex) childBuilder;
  final Duration duration;
  final Curve curve;

  const DraggablePillTrack({
    super.key,
    required this.count,
    required this.selectedIndex,
    required this.onChanged,
    required this.pillBuilder,
    required this.childBuilder,
    this.duration = const Duration(milliseconds: 280),
    this.curve = Curves.easeOutCubic,
  });

  @override
  State<DraggablePillTrack> createState() => _DraggablePillTrackState();
}

class _DraggablePillTrackState extends State<DraggablePillTrack> {
  double? _dragAlignX;
  int? _dragIndex;

  void _updateDrag(double localDx, double width) {
    if (widget.count <= 1 || width <= 0) return;
    final segW = width / widget.count;
    final clampedLeft = (localDx - segW / 2).clamp(0.0, width - segW);
    final maxTravel = width - segW;
    final frac = maxTravel > 0 ? (clampedLeft / maxTravel).clamp(0.0, 1.0) : 0.0;
    final alignX = -1.0 + (2.0 * frac);
    final idx = (localDx / segW).floor().clamp(0, widget.count - 1);
    if (_dragIndex != idx) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _dragAlignX = alignX;
      _dragIndex = idx;
    });
  }

  void _endDrag() {
    final target = _dragIndex;
    setState(() {
      _dragAlignX = null;
      _dragIndex = null;
    });
    if (target != null && target != widget.selectedIndex) {
      widget.onChanged(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    final activeIdx = (_dragIndex ?? widget.selectedIndex).clamp(0, count - 1);
    final isDragging = _dragAlignX != null;
    final restAlignX =
        count <= 1 ? 0.0 : -1.0 + (2.0 * widget.selectedIndex / (count - 1));
    final alignX = _dragAlignX ?? restAlignX;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => _updateDrag(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _updateDrag(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _endDrag(),
          onHorizontalDragCancel: _endDrag,
          child: Stack(
            children: [
              AnimatedAlign(
                duration: isDragging ? Duration.zero : widget.duration,
                curve: widget.curve,
                alignment: Alignment(alignX, 0),
                child: FractionallySizedBox(
                  widthFactor: count > 0 ? 1.0 / count : 1.0,
                  heightFactor: 1.0,
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 140),
                    scale: isDragging ? 0.97 : 1.0,
                    child: widget.pillBuilder(context, isDragging, activeIdx),
                  ),
                ),
              ),
              widget.childBuilder(context, activeIdx),
            ],
          ),
        );
      },
    );
  }
}
