import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'natural_aspect_image.dart';

/// Standard resilient network image widget for Ngam App.
///
/// Features:
/// - Memory-safe WebGL decoding via [cacheWidth] (prevents Chrome mobile OOM/eviction)
/// - Automatic repaint on Chrome/PWA resume via [NaturalImageAspectCache.resumeEpoch]
/// - Automatic 2x retry with cache eviction on transient network/tab-switch errors
/// - Transparent PNG/WebP friendly (`BoxFit.contain` when [preserveTransparentCutout] is true)
class NgamNetworkImage extends StatefulWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final int cacheWidth;
  final BoxFit fit;
  final bool preserveTransparentCutout;
  final WidgetBuilder? placeholderBuilder;
  final WidgetBuilder? errorBuilder;

  const NgamNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.cacheWidth = 600,
    this.fit = BoxFit.cover,
    this.preserveTransparentCutout = false,
    this.placeholderBuilder,
    this.errorBuilder,
  });

  @override
  State<NgamNetworkImage> createState() => _NgamNetworkImageState();
}

class _NgamNetworkImageState extends State<NgamNetworkImage> {
  int _retryCount = 0;
  Timer? _retryTimer;

  @override
  void didUpdateWidget(covariant NgamNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _retryCount = 0;
      _retryTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (_retryCount >= 2 || _retryTimer?.isActive == true) return;
    _retryTimer = Timer(const Duration(milliseconds: 750), () {
      if (!mounted) return;
      final url = widget.imageUrl.trim();
      if (url.isNotEmpty) {
        ResizeImage.resizeIfNeeded(widget.cacheWidth, null, NetworkImage(url))
            .evict();
      }
      setState(() => _retryCount++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.imageUrl.trim();
    if (url.isEmpty) {
      return widget.errorBuilder?.call(context) ?? const SizedBox.shrink();
    }

    final lower = url.split('?').first.toLowerCase();
    final isTransparent = lower.endsWith('.png') || lower.endsWith('.webp');
    final effectiveFit =
        (widget.preserveTransparentCutout && isTransparent)
            ? BoxFit.contain
            : widget.fit;

    return ValueListenableBuilder<int>(
      valueListenable: NaturalImageAspectCache.resumeEpoch,
      builder: (context, epoch, _) {
        if (kIsWeb) {
          return Image.network(
            url,
            key: ValueKey('${url}_${epoch}_$_retryCount'),
            width: widget.width,
            height: widget.height,
            cacheWidth: widget.cacheWidth,
            fit: effectiveFit,
            gaplessPlayback: true,
            frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return child;
              return widget.placeholderBuilder?.call(ctx) ??
                  const SizedBox.shrink();
            },
            errorBuilder: (ctx, _, __) {
              _scheduleRetry();
              if (_retryCount < 2 && widget.placeholderBuilder != null) {
                return widget.placeholderBuilder!(ctx);
              }
              return widget.errorBuilder?.call(ctx) ?? const SizedBox.shrink();
            },
          );
        }

        return CachedNetworkImage(
          imageUrl: url,
          width: widget.width,
          height: widget.height,
          memCacheWidth: widget.cacheWidth,
          fit: effectiveFit,
          fadeInDuration: const Duration(milliseconds: 160),
          placeholder: (ctx, _) =>
              widget.placeholderBuilder?.call(ctx) ?? const SizedBox.shrink(),
          errorWidget: (ctx, _, __) =>
              widget.errorBuilder?.call(ctx) ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
