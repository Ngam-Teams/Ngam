import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/product_model.dart';
import '../screens/explore/store_cart_view.dart';
import 'home_personalization_service.dart';

/// Shared reactive multi-shop cart store keyed by shop ID so BusinessStoreView,
/// ProductDetailScreen, GlobalCartScreen, and StoreCartView stay in real-time sync.
class StoreCartService {
  StoreCartService._();

  static final Map<String, ValueNotifier<List<CartItem>>> _shopCarts = {};
  static final Map<String, Map<String, dynamic>> _shopMeta = {};

  /// Reactive total item count across ALL shops (used by Home header badge).
  static final ValueNotifier<int> totalCountNotifier = ValueNotifier<int>(0);

  /// Bumps whenever any shop cart or metadata changes (used by GlobalCartScreen).
  static final ValueNotifier<int> globalVersionNotifier = ValueNotifier<int>(0);

  static String _keyFor(String shopId) =>
      shopId.trim().isEmpty ? '_default_shop' : shopId.trim();

  static void _notifyGlobal() {
    int total = 0;
    for (final notifier in _shopCarts.values) {
      for (final item in notifier.value) {
        total += item.quantity;
      }
    }
    totalCountNotifier.value = total;
    globalVersionNotifier.value = globalVersionNotifier.value + 1;
  }

  static void registerShopMeta(String shopId, Map<String, dynamic> shop) {
    final key = _keyFor(shopId);
    final existing = _shopMeta[key] ?? <String, dynamic>{};
    _shopMeta[key] = {
      ...existing,
      ...shop,
      'id': shop['id'] ?? shopId,
    };
  }

  static Map<String, dynamic>? shopMetaFor(String shopId) =>
      _shopMeta[_keyFor(shopId)];

  static List<String> activeShopIds() {
    return _shopCarts.entries
        .where((e) => e.value.value.isNotEmpty)
        .map((e) => e.key)
        .toList();
  }

  static ValueNotifier<List<CartItem>> notifierForShop(String shopId) {
    final key = _keyFor(shopId);
    return _shopCarts.putIfAbsent(key, () => ValueNotifier<List<CartItem>>([]));
  }

  static List<CartItem> itemsForShop(String shopId) {
    return notifierForShop(shopId).value;
  }

  static int countForShop(String shopId) {
    return itemsForShop(shopId).fold(0, (sum, item) => sum + item.quantity);
  }

  static int existingQtyFor(
    String shopId,
    String productId, {
    String? selectedOption,
    String? itemNote,
  }) {
    final items = itemsForShop(shopId);
    final idx = items.indexWhere((c) =>
        c.product.id == productId &&
        (c.selectedOption ?? '') == (selectedOption ?? '') &&
        (c.itemNote ?? '') == (itemNote ?? ''));
    return idx >= 0 ? items[idx].quantity : 0;
  }

  static void addItem(
    String shopId,
    ProductModel product, {
    int quantity = 1,
    String? selectedOption,
    String? itemNote,
    double optionExtraPrice = 0.0,
    int packQty = 1,
    Map<String, dynamic>? shopMeta,
  }) {
    if (quantity <= 0) return;
    if (shopMeta != null) {
      registerShopMeta(shopId, shopMeta);
    }
    final bool hasCap = product.isProduct && product.trackInventory;
    final int maxStock = product.stock;
    if (hasCap && maxStock <= 0) return;

    final notifier = notifierForShop(shopId);
    final updated = List<CartItem>.from(notifier.value);
    final index = updated.indexWhere((c) =>
        c.product.id == product.id &&
        (c.selectedOption ?? '') == (selectedOption ?? '') &&
        (c.itemNote ?? '') == (itemNote ?? ''));
    if (index >= 0) {
      final nextQty = updated[index].quantity + quantity;
      updated[index].quantity = hasCap ? nextQty.clamp(1, maxStock) : nextQty;
      updated[index].packQty = packQty < 1 ? 1 : packQty;
    } else {
      final initQty = hasCap ? quantity.clamp(1, maxStock) : quantity;
      updated.add(CartItem(
        product: product,
        quantity: initQty,
        selectedOption: selectedOption,
        itemNote: itemNote,
        optionExtraPrice: optionExtraPrice,
        packQty: packQty < 1 ? 1 : packQty,
      ));
    }
    notifier.value = updated;
<<<<<<< Updated upstream
    _notifyGlobal();
=======
    unawaited(HomePersonalizationService.instance.recordAddToCart(product));
>>>>>>> Stashed changes
  }

  static void updateQuantity(
    String shopId,
    ProductModel product,
    int delta, {
    String? selectedOption,
    String? itemNote,
  }) {
    final notifier = notifierForShop(shopId);
    final updated = List<CartItem>.from(notifier.value);
    final index = (selectedOption != null || itemNote != null)
        ? updated.indexWhere((c) =>
            c.product.id == product.id &&
            (c.selectedOption ?? '') == (selectedOption ?? '') &&
            (c.itemNote ?? '') == (itemNote ?? ''))
        : updated.indexWhere((c) => c.product.id == product.id);
    if (index >= 0) {
      final item = updated[index];
      final bool hasCap = item.product.isProduct && item.product.trackInventory;
      final nextQty = item.quantity + delta;
      if (nextQty <= 0) {
        updated.removeAt(index);
      } else if (hasCap && item.product.stock > 0) {
        item.quantity = nextQty.clamp(1, item.product.stock);
      } else if (!hasCap) {
        item.quantity = nextQty;
      }
      notifier.value = updated;
      _notifyGlobal();
    }
  }

  static void removeItem(String shopId, CartItem target) {
    final notifier = notifierForShop(shopId);
    final updated = List<CartItem>.from(notifier.value)
      ..removeWhere((c) =>
          c.product.id == target.product.id &&
          (c.selectedOption ?? '') == (target.selectedOption ?? '') &&
          (c.itemNote ?? '') == (target.itemNote ?? ''));
    notifier.value = updated;
    _notifyGlobal();
  }

  static void clearShop(String shopId) {
    notifierForShop(shopId).value = [];
    _notifyGlobal();
  }

  static void clearAll() {
    for (final notifier in _shopCarts.values) {
      notifier.value = [];
    }
    _notifyGlobal();
  }
}
