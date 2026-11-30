import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/product_model.dart';

/// Enjin pemperibadian susunan Home Ngam (Fasa 1 — tempatan melalui SharedPreferences).
///
/// Menggabungkan:
/// 1. Minat pengguna (kategori, kedai, jenis item produk/servis) dengan pereputan masa.
/// 2. Konteks hiper-lokal & masa (kedai sedang buka, jarak, kesesuaian waktu pagi/tengahari/petang/malam).
/// 3. Kualiti & bukti sosial (featured, diskaun, video, jualan, rating).
/// 4. Kepelbagaian kedai (anti-bosan: elak produk kedai sama berturutan) + kesegaran setiap sesi/refresh.
class HomePersonalizationService {
  HomePersonalizationService._();
  static final HomePersonalizationService instance = HomePersonalizationService._();

  static const String _storageKey = 'ngam_home_personalization_v1';
  static const int _maxTrackedEntries = 40;
  static const int _maxRecentProductIds = 24;

  bool _loaded = false;
  Map<String, double> _categoryScores = {};
  Map<String, double> _shopScores = {};
  Map<String, double> _itemTypeScores = {};
  Map<String, int> _recentProductMs = {};
  int _lastDecayMs = 0;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) {
        _lastDecayMs = DateTime.now().millisecondsSinceEpoch;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      _categoryScores = _parseDoubleMap(decoded['categories']);
      _shopScores = _parseDoubleMap(decoded['shops']);
      _itemTypeScores = _parseDoubleMap(decoded['itemTypes']);
      _recentProductMs = _parseIntMap(decoded['recent']);
      _lastDecayMs = (decoded['lastDecayMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;

      _applyTimeDecayIfNeeded();
    } catch (e) {
      debugPrint('[HomePersonalization] Load failed: $e');
    }
  }

  Map<String, double> _parseDoubleMap(dynamic raw) {
    if (raw is! Map) return {};
    final out = <String, double>{};
    raw.forEach((k, v) {
      final key = k.toString().trim().toLowerCase();
      final val = (v as num?)?.toDouble();
      if (key.isNotEmpty && val != null && val > 0.05) {
        out[key] = val;
      }
    });
    return out;
  }

  Map<String, int> _parseIntMap(dynamic raw) {
    if (raw is! Map) return {};
    final out = <String, int>{};
    raw.forEach((k, v) {
      final key = k.toString().trim();
      final val = (v as num?)?.toInt();
      if (key.isNotEmpty && val != null) {
        out[key] = val;
      }
    });
    return out;
  }

  void _applyTimeDecayIfNeeded() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lastDecayMs <= 0) {
      _lastDecayMs = nowMs;
      return;
    }
    final double daysElapsed = (nowMs - _lastDecayMs) / (1000 * 60 * 60 * 24);
    if (daysElapsed < 0.5) return;

    // Pereputan 6% sehari supaya minat lama pudar secara semula jadi
    final double factor = math.pow(0.94, daysElapsed.clamp(0.0, 60.0)).toDouble();
    _decayMap(_categoryScores, factor);
    _decayMap(_shopScores, factor);
    _decayMap(_itemTypeScores, factor);

    // Buang rekod baru dilihat yang melebihi 7 hari
    final cutoffMs = nowMs - const Duration(days: 7).inMilliseconds;
    _recentProductMs.removeWhere((_, ts) => ts < cutoffMs);
    _lastDecayMs = nowMs;
  }

  void _decayMap(Map<String, double> map, double factor) {
    final keysToRemove = <String>[];
    map.forEach((k, v) {
      final next = v * factor;
      if (next < 0.15) {
        keysToRemove.add(k);
      } else {
        map[k] = next;
      }
    });
    for (final k in keysToRemove) {
      map.remove(k);
    }
  }

  void _trimTopEntries(Map<String, double> map) {
    if (map.length <= _maxTrackedEntries) return;
    final sorted = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    map
      ..clear()
      ..addEntries(sorted.take(_maxTrackedEntries));
  }

  void _trimRecentProducts() {
    if (_recentProductMs.length <= _maxRecentProductIds) return;
    final sorted = _recentProductMs.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _recentProductMs
      ..clear()
      ..addEntries(sorted.take(_maxRecentProductIds));
  }

  Future<void> _save() async {
    try {
      _trimTopEntries(_categoryScores);
      _trimTopEntries(_shopScores);
      _trimRecentProducts();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode({
          'categories': _categoryScores,
          'shops': _shopScores,
          'itemTypes': _itemTypeScores,
          'recent': _recentProductMs,
          'lastDecayMs': _lastDecayMs,
        }),
      );
    } catch (e) {
      debugPrint('[HomePersonalization] Save failed: $e');
    }
  }

  String _norm(String raw) => raw.trim().toLowerCase();

  void _bump(Map<String, double> map, String rawKey, double delta) {
    final k = _norm(rawKey);
    if (k.isEmpty || k == 'all' || k == 'semua' || k == 'service' || k == 'other') {
      return;
    }
    map[k] = ((map[k] ?? 0.0) + delta).clamp(0.0, 100.0);
  }

  /// Rekod apabila pengguna menekan kad produk/servis di Home.
  Future<void> recordProductTap(
    ProductModel product, {
    Map<String, dynamic>? shop,
    double weight = 2.5,
  }) async {
    await ensureLoaded();
    _applyTimeDecayIfNeeded();

    _bump(_categoryScores, product.category, weight);
    _bump(_categoryScores, product.subCategory, weight * 0.85);
    if (shop != null) {
      _bump(_categoryScores, (shop['business_industry'] ?? '').toString(), weight * 0.7);
      _bump(_categoryScores, (shop['business_type'] ?? '').toString(), weight * 0.7);
      _bump(_categoryScores, (shop['category'] ?? '').toString(), weight * 0.6);
    }
    _bump(_shopScores, product.shopId, weight * 0.75);
    _bump(_itemTypeScores, product.isService ? 'service' : 'product', 1.0);
    _recentProductMs[product.id] = DateTime.now().millisecondsSinceEpoch;

    await _save();
  }

  /// Rekod apabila pengguna menekan ikon kategori di Home.
  Future<void> recordCategoryTap(String categoryKey) async {
    await ensureLoaded();
    _applyTimeDecayIfNeeded();
    _bump(_categoryScores, categoryKey, 2.0);
    await _save();
  }

  /// Rekod apabila pengguna melawat kedai daripada Home.
  Future<void> recordShopTap(Map<String, dynamic> shop) async {
    await ensureLoaded();
    _applyTimeDecayIfNeeded();
    final shopId = (shop['id'] ?? '').toString();
    _bump(_shopScores, shopId, 2.5);
    _bump(_categoryScores, (shop['business_industry'] ?? '').toString(), 1.5);
    _bump(_categoryScores, (shop['business_type'] ?? '').toString(), 1.5);
    _bump(_categoryScores, (shop['category'] ?? '').toString(), 1.2);
    await _save();
  }

  /// Susun senarai produk/servis mengikut skor pemperibadian + konteks lokal + kepelbagaian kedai.
  List<ProductModel> rankProducts(
    List<ProductModel> products, {
    required Map<String, Map<String, dynamic>> shopsById,
    required int sessionSeed,
    DateTime? now,
  }) {
    if (products.length <= 1) return List<ProductModel>.from(products);

    final DateTime current = now ?? DateTime.now();
    final int nowMs = current.millisecondsSinceEpoch;
    final int hour = current.hour;

    final double maxCatScore = _categoryScores.values.isEmpty
        ? 1.0
        : _categoryScores.values.reduce(math.max).clamp(1.0, 100.0);
    final double maxShopScore = _shopScores.values.isEmpty
        ? 1.0
        : _shopScores.values.reduce(math.max).clamp(1.0, 100.0);
    final double totalTypeScore =
        (_itemTypeScores['product'] ?? 0.0) + (_itemTypeScores['service'] ?? 0.0);

    final List<_ScoredItem> scored = [];
    for (int i = 0; i < products.length; i++) {
      final p = products[i];
      final shop = shopsById[p.shopId];

      // 1. Skor Minat Pengguna (sehingga ~35 mata)
      double affinity = 0.0;
      final catKey = _norm(p.category);
      final subCatKey = _norm(p.subCategory);
      final shopIndKey = _norm((shop?['business_industry'] ?? '').toString());
      final shopTypeKey = _norm((shop?['business_type'] ?? '').toString());

      final double bestCatMatch = [
        _categoryScores[catKey] ?? 0.0,
        _categoryScores[subCatKey] ?? 0.0,
        _categoryScores[shopIndKey] ?? 0.0,
        _categoryScores[shopTypeKey] ?? 0.0,
      ].reduce(math.max);

      if (bestCatMatch > 0) {
        affinity += (bestCatMatch / maxCatScore) * 20.0;
      }

      final double shopMatch = _shopScores[_norm(p.shopId)] ?? 0.0;
      if (shopMatch > 0) {
        affinity += (shopMatch / maxShopScore) * 11.0;
      }

      if (totalTypeScore >= 3.0) {
        final typeKey = p.isService ? 'service' : 'product';
        final double typeRatio = (_itemTypeScores[typeKey] ?? 0.0) / totalTypeScore;
        affinity += typeRatio * 4.0;
      }

      // 2. Konteks Hiper-Lokal & Masa (sehingga ~26 mata)
      double contextScore = 0.0;
      if (shop != null) {
        final bool isOpen = shop['is_open'] == true || shop['isOpen'] == true;
        final bool explicitlyClosed = shop['is_open'] == false || shop['isOpen'] == false;
        if (isOpen) {
          contextScore += 10.0;
        } else if (explicitlyClosed) {
          contextScore -= 4.0;
        }

        final double? distKm = (shop['distanceKm'] as num?)?.toDouble();
        if (distKm != null && distKm.isFinite && distKm >= 0) {
          if (distKm <= 2.0) {
            contextScore += 10.0;
          } else if (distKm <= 5.0) {
            contextScore += 7.0;
          } else if (distKm <= 12.0) {
            contextScore += 4.0;
          } else if (distKm <= 25.0) {
            contextScore += 2.0;
          }
        }
      }

      final String searchBlob =
          '${p.name} ${p.category} ${p.subCategory} ${p.tags.join(' ')} $shopIndKey $shopTypeKey'
              .toLowerCase();
      contextScore += _timeOfDayBoost(hour, searchBlob);

      // 3. Kualiti & Bukti Sosial (sehingga ~22 mata)
      double quality = 0.0;
      if (p.isFeatured) quality += 6.5;
      if (p.hasDiscount) quality += 5.0;
      if (p.videoUrl.isNotEmpty) quality += 4.0;
      if (p.soldCount > 0) {
        quality += (math.log(p.soldCount + 1) * 2.0).clamp(0.0, 6.0);
      }
      if ((p.rating ?? 0.0) >= 4.5) quality += 3.5;

      // 4. Kesegaran Sesi & Anti-Ulang (sehingga ~14 mata)
      // Guna hash deterministik berasaskan sessionSeed supaya stabil semasa scroll,
      // tetapi segar setiap kali buka app atau pull-to-refresh.
      final double jitter = _deterministicUnit(sessionSeed, p.id) * 12.0;
      double novelty = jitter;
      final int? lastTappedMs = _recentProductMs[p.id];
      if (lastTappedMs == null) {
        novelty += 2.5;
      } else {
        final int minsAgo = (nowMs - lastTappedMs) ~/ 60000;
        if (minsAgo < 30) {
          novelty -= 4.0; // Elak item yang baru sahaja dilihat terus melekat di #1
        }
      }

      scored.add(
        _ScoredItem(
          product: p,
          score: affinity + contextScore + quality + novelty,
          novelty: novelty,
        ),
      );
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    // 5. Susun Semula Kepelbagaian (Anti-Bosan):
    // Elak 2 kad berturutan daripada kedai yang sama apabila kedai lain tersedia,
    // dan selitkan ~20% slot penerokaan (setiap kad ke-5) supaya pengguna jumpa kedai baru.
    final List<ProductModel> result = [];
    final List<_ScoredItem> pool = List<_ScoredItem>.from(scored);
    String? lastShopId;
    String? prevShopId;

    while (pool.isNotEmpty) {
      final int slot = result.length;
      final bool isDiscoverySlot = slot >= 4 && slot % 5 == 4 && pool.length > 3;

      int chosenIdx = 0;
      if (isDiscoverySlot) {
        // Pilih item paling segar daripada kedai berbeza dalam separuh atas pool
        final int searchLimit = math.min(pool.length, math.max(6, pool.length ~/ 2));
        double bestNov = -9999.0;
        int bestIdx = -1;
        for (int k = 0; k < searchLimit; k++) {
          final cand = pool[k];
          if (cand.product.shopId != lastShopId && cand.product.shopId != prevShopId) {
            if (cand.novelty > bestNov) {
              bestNov = cand.novelty;
              bestIdx = k;
            }
          }
        }
        chosenIdx = bestIdx != -1 ? bestIdx : 0;
      } else {
        // Cari calon skor tertinggi yang bukan dari kedai sama dengan 2 kad terakhir
        int fallbackIdx = -1;
        bool foundDistinct = false;
        final int lookahead = math.min(pool.length, 10);
        for (int k = 0; k < lookahead; k++) {
          final sid = pool[k].product.shopId;
          if (sid != lastShopId && sid != prevShopId) {
            chosenIdx = k;
            foundDistinct = true;
            break;
          }
          if (fallbackIdx == -1 && sid != lastShopId) {
            fallbackIdx = k;
          }
        }
        if (!foundDistinct && fallbackIdx != -1) {
          chosenIdx = fallbackIdx;
        }
      }

      final picked = pool.removeAt(chosenIdx);
      result.add(picked.product);
      prevShopId = lastShopId;
      lastShopId = picked.product.shopId;
    }

    return result;
  }

  double _timeOfDayBoost(int hour, String blob) {
    if (hour >= 6 && hour < 11) {
      // Pagi: sarapan, kopi, roti, kafe
      if (_matchesAny(blob, const ['kopi', 'coffee', 'cafe', 'bakery', 'roti', 'breakfast', 'sarapan', 'nasi lemak', 'tea', 'teh'])) {
        return 6.0;
      }
    } else if (hour >= 11 && hour < 15) {
      // Tengahari: makanan berat, restoran, f&b
      if (_matchesAny(blob, const ['food', 'makan', 'restaurant', 'restoran', 'nasi', 'rice', 'mee', 'noodle', 'ayam', 'lauk', 'f&b', 'lunch'])) {
        return 6.0;
      }
    } else if (hour >= 15 && hour < 20) {
      // Petang: sukan, salon, barber, grooming, pet, kafe, pencuci mulut
      if (_matchesAny(blob, const ['futsal', 'badminton', 'sport', 'gym', 'salon', 'barber', 'spa', 'pet', 'cat', 'groom', 'dessert', 'tea', 'boba', 'cafe'])) {
        return 6.0;
      }
    } else {
      // Malam: supper, burger, dessert, kopi, sukan malam
      if (_matchesAny(blob, const ['burger', 'supper', 'dessert', 'cake', 'boba', 'coffee', 'kopi', 'futsal', 'badminton', 'makan', 'food'])) {
        return 5.5;
      }
    }
    return 0.0;
  }

  bool _matchesAny(String text, List<String> keywords) {
    for (final kw in keywords) {
      if (text.contains(kw)) return true;
    }
    return false;
  }

  double _deterministicUnit(int seed, String id) {
    int h = seed ^ 0x9E3779B9;
    for (int i = 0; i < id.length; i++) {
      h = ((h * 31) + id.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0x7FFFFFFF;
    h = (h ^ (h >> 16)) & 0x7FFFFFFF;
    return (h % 10000) / 10000.0;
  }
}

class _ScoredItem {
  final ProductModel product;
  final double score;
  final double novelty;

  const _ScoredItem({
    required this.product,
    required this.score,
    required this.novelty,
  });
}
