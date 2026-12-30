import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart'
    show FlutterError, FlutterErrorDetails, TargetPlatform, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_update_service.dart';

/// Lightweight, zero-bloat production error & crash reporter for Ngam Customer.
/// Logs deduplicated, rate-limited uncaught Flutter/platform exceptions to
/// Supabase `public.client_error_logs` via the hardened `log_client_error` RPC.
class NgamErrorReporter {
  NgamErrorReporter._();

  static const int _maxReportsPerSession = 10;
  static const Duration _dedupeWindow = Duration(seconds: 60);

  static bool _installed = false;
  static int _sessionCount = 0;
  static final Map<String, DateTime> _recentSignatures = {};

  static String get _platformName {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.windows:
        return 'windows';
      case TargetPlatform.linux:
        return 'linux';
      default:
        return 'unknown';
    }
  }

  /// Installs global `FlutterError.onError` and `PlatformDispatcher.onError` hooks.
  static void install() {
    if (_installed) return;
    _installed = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      previousFlutterError?.call(details);
      captureFlutterError(details);
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      captureException(error, stack, errorType: 'platform');
      if (previousPlatformError != null) {
        return previousPlatformError(error, stack);
      }
      return !kDebugMode;
    };
  }

  static void captureFlutterError(FlutterErrorDetails details) {
    final msg = details.exceptionAsString();
    // Skip benign image-load / network-image decode noise
    if (msg.contains('NetworkImageLoadException') ||
        msg.contains('HTTP request failed') ||
        msg.contains('Failed host lookup') ||
        msg.contains('Codec disposed during getNextFrame')) {
      return;
    }
    captureException(
      details.exception,
      details.stack,
      errorType: 'flutter',
      route: details.context?.toDescription(),
    );
  }

  static void captureException(
    Object error,
    StackTrace? stack, {
    String errorType = 'runtime',
    String? route,
    Map<String, dynamic>? metadata,
  }) {
    // Only report in release/profile builds so local debugging stays clean
    if (kDebugMode) return;
    if (_sessionCount >= _maxReportsPerSession) return;

    final message = error.toString().trim();
    if (message.isEmpty) return;

    final signature = '$errorType:${message.length > 140 ? message.substring(0, 140) : message}';
    final now = DateTime.now();
    final lastSeen = _recentSignatures[signature];
    if (lastSeen != null && now.difference(lastSeen) < _dedupeWindow) {
      return;
    }
    _recentSignatures[signature] = now;
    _sessionCount++;

    final stackStr = stack?.toString();
    final version = AppUpdateService.versionNotifier.value.isNotEmpty
        ? AppUpdateService.versionNotifier.value
        : AppUpdateService.fallbackVersion;

    // Fire-and-forget RPC call; never throws or blocks UI
    Future<void>(() async {
      try {
        await Supabase.instance.client.rpc('log_client_error', params: {
          'p_app_name': 'ngam',
          'p_app_version': version,
          'p_platform': _platformName,
          'p_error_type': errorType,
          'p_error_message': message.length > 1000 ? message.substring(0, 1000) : message,
          'p_stack_trace': stackStr == null
              ? null
              : (stackStr.length > 4000 ? stackStr.substring(0, 4000) : stackStr),
          'p_route': route == null
              ? null
              : (route.length > 255 ? route.substring(0, 255) : route),
          'p_metadata': metadata ?? const <String, dynamic>{},
        });
      } catch (_) {
        // Silently ignore telemetry failures
      }
    });
  }
}
