import 'package:flutter/material.dart';

/// Crash/blank-gap-proof masonry sliver.
///
/// `SliverMasonryGrid` caches per-tile geometry. When a tile changes height
/// AFTER first layout (natural image aspect resolves, retry placeholder swaps,
/// resume-epoch rebuild...) the cached geometry can go stale and leave a
/// "reserved" EMPTY slot that is not tappable. This widget lays the columns
/// out with ordinary `Column`s inside a `SliverToBoxAdapter`, so every size
/// change simply re-flows. Items are always built (paged feeds are small).
///
/// [estimateHeight] (optional) lets columns balance by expected height
/// (shortest column first); without it items are dealt round-robin.
class SliverStableMasonry extends StatelessWidget {
  final int crossAxisCount;
  final double mainAxisSpacing;
  final double crossAxisSpacing;
  final int childCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final double Function(int index)? estimateHeight;

  const SliverStableMasonry({
    super.key,
    required this.crossAxisCount,
    required this.childCount,
    required this.itemBuilder,
    this.mainAxisSpacing = 0,
    this.crossAxisSpacing = 0,
    this.estimateHeight,
  });

  @override
  Widget build(BuildContext context) {
    final cols = crossAxisCount < 1 ? 1 : crossAxisCount;
    final buckets = List.generate(cols, (_) => <int>[]);
    final heights = List<double>.filled(cols, 0);
    for (int i = 0; i < childCount; i++) {
      int target = i % cols;
      if (estimateHeight != null) {
        target = 0;
        for (int c = 1; c < cols; c++) {
          if (heights[c] < heights[target]) target = c;
        }
        heights[target] += estimateHeight!(i) + mainAxisSpacing;
      }
      buckets[target].add(i);
    }

    return SliverToBoxAdapter(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int c = 0; c < cols; c++) ...[
            if (c > 0) SizedBox(width: crossAxisSpacing),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int k = 0; k < buckets[c].length; k++) ...[
                    if (k > 0) SizedBox(height: mainAxisSpacing),
                    KeyedSubtree(
                      key: ValueKey('masonry_${buckets[c][k]}'),
                      child: itemBuilder(context, buckets[c][k]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
