import 'dart:convert';
import 'dart:ui';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Resilient [AssetLoader] for Flutter Web/PWA and mobile that retries
/// transient `rootBundle.loadString` failures (common after a new web deploy
/// or stale Service Worker cache) and never crashes the app into a grey
/// "Unable to load asset: assets/translations/ms.json" error screen.
class ResilientAssetLoader extends AssetLoader {
  const ResilientAssetLoader();

  Future<Map<String, dynamic>?> _tryLoad(String assetPath) async {
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        if (attempt > 0) {
          rootBundle.evict(assetPath);
          await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
        }
        final raw = await rootBundle.loadString(assetPath, cache: attempt == 0);
        final decoded = json.decode(raw);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
      } catch (e) {
        debugPrint(
          '[ResilientAssetLoader] Attempt ${attempt + 1} failed for $assetPath: $e',
        );
      }
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final primaryPath = '$path/${locale.languageCode}.json';
    final primary = await _tryLoad(primaryPath);
    if (primary != null) return primary;

    // Fallback to alternate locale (ms <-> en) if primary failed transiently
    final fallbackLang = locale.languageCode == 'ms' ? 'en' : 'ms';
    final fallback = await _tryLoad('$path/$fallbackLang.json');
    if (fallback != null) return fallback;

    // Never throw to EasyLocalization errorWidget (prevents grey screen)
    return <String, dynamic>{};
  }
}
