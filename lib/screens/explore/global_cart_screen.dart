import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/store_cart_service.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import 'store_cart_view.dart';

/// Shopee-style Global Multi-Shop Product Cart screen.
/// Groups all active product cart items by store with per-shop checkout,
/// live quantity steppers, pack multiplier badges, and 1:1 Ngam GlassScaffold.
class GlobalCartScreen extends StatefulWidget {
  const GlobalCartScreen({super.key});

  @override
  State<GlobalCartScreen> createState() => _GlobalCartScreenState();
}

class _GlobalCartScreenState extends State<GlobalCartScreen> {
  final Set<String> _fetchingShops = {};

  @override
  void initState() {
    super.initState();
    _hydrateMissingShopMetadata();
  }

  Future<void> _hydrateMissingShopMetadata() async {
    final ids = StoreCartService.activeShopIds();
    for (final shopId in ids) {
      if (shopId == '_default_shop' || _fetchingShops.contains(shopId)) continue;
      final meta = StoreCartService.shopMetaFor(shopId);
      final hasName = (meta?['name'] ?? meta?['business_name'] ?? '').toString().trim().isNotEmpty;
      if (hasName) continue;

      _fetchingShops.add(shopId);
      try {
        final row = await Supabase.instance.client
            .from('businesses')
            .select('id, business_name, business_handle, business_logo_url, business_industry, is_open')
            .eq('id', shopId)
            .maybeSingle();
        if (row != null && mounted) {
          StoreCartService.registerShopMeta(shopId, {
            ...row,
            'name': row['business_name'],
          });
          setState(() {});
        }
      } catch (_) {
      } finally {
        _fetchingShops.remove(shopId);
      }
    }
  }

  Future<void> _confirmClearAll(bool isDark) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF14141F) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black12,
          ),
        ),
        title: Text(
          'global_cart.clear_all_title'.tr(),
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'global_cart.clear_all_desc'.tr(),
          style: TextStyle(
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'common.cancel'.tr(),
              style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('global_cart.clear_confirm_btn'.tr()),
          ),
        ],
      ),
    );
    if (confirm == true) {
      StoreCartService.clearAll();
    }
  }

  Future<void> _confirmClearShop(String shopId, String shopName, bool isDark) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF14141F) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black12,
          ),
        ),
        title: Text(
          'global_cart.clear_shop_title'.tr(),
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'global_cart.clear_shop_desc'.tr(args: [shopName]),
          style: TextStyle(
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'common.cancel'.tr(),
              style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('global_cart.remove_btn'.tr()),
          ),
        ],
      ),
    );
    if (confirm == true) {
      StoreCartService.clearShop(shopId);
    }
  }

  void _checkoutShop(String shopId, Map<String, dynamic> shopMeta, List<CartItem> items) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreCartView(
          shop: {
            'id': shopId,
            ...shopMeta,
          },
          cartItems: List<CartItem>.from(items),
          onUpdateQuantity: (prod, delta) =>
              StoreCartService.updateQuantity(shopId, prod, delta),
          onClearCart: () => StoreCartService.clearShop(shopId),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = Theme.of(context).scaffoldBackgroundColor;
    final cardBg = isDark ? const Color(0xFF14141F) : Colors.white;
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final currency = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

    return ValueListenableBuilder<int>(
      valueListenable: StoreCartService.globalVersionNotifier,
      builder: (context, _, __) {
        final shopIds = StoreCartService.activeShopIds();
        final totalItems = StoreCartService.totalCountNotifier.value;

        return GlassScaffold(
          backgroundColor: pageBg,
          isDark: isDark,
          title: 'global_cart.title'.tr(),
          subtitle: shopIds.isEmpty
              ? 'global_cart.subtitle_empty'.tr()
              : 'global_cart.subtitle'.tr(args: ['$totalItems', '${shopIds.length}']),
          actionItems: [
            if (shopIds.isNotEmpty)
              GlassNavPillItem(
                icon: HugeIcons.strokeRoundedDelete02,
                tooltip: 'global_cart.clear_all_tooltip'.tr(),
                onTap: () => _confirmClearAll(isDark),
              ),
          ],
          body: shopIds.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 76, 32, 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 78,
                          height: 78,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF00B8D4).withValues(alpha: 0.12),
                          ),
                          child: const Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedShoppingCart02,
                              color: Color(0xFF00B8D4),
                              size: 36,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'global_cart.empty_title'.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'global_cart.empty_desc'.tr(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: textSecondary,
                            fontSize: 13,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 22),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00B8D4),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context),
                          icon: const HugeIcon(
                            icon: HugeIcons.strokeRoundedStore01,
                            color: Colors.white,
                            size: 18,
                          ),
                          label: Text(
                            'global_cart.explore_btn'.tr(),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    ((MediaQuery.sizeOf(context).width - 840.0) / 2).clamp(16.0, double.infinity),
                    76,
                    ((MediaQuery.sizeOf(context).width - 840.0) / 2).clamp(16.0, double.infinity),
                    32,
                  ),
                  itemCount: shopIds.length,
                  itemBuilder: (context, idx) {
                    final shopId = shopIds[idx];
                    final items = StoreCartService.itemsForShop(shopId);
                    if (items.isEmpty) return const SizedBox.shrink();

                    final meta = StoreCartService.shopMetaFor(shopId) ??
                        <String, dynamic>{'id': shopId};
                    final shopName = (meta['business_name'] ??
                            meta['name'] ??
                            'global_cart.default_shop_name'.tr())
                        .toString();
                    final shopLogo =
                        (meta['business_logo_url'] ?? meta['logo'] ?? meta['image'] ?? '')
                            .toString();
                    final shopSubtotal =
                        items.fold<double>(0.0, (s, item) => s + item.totalPrice);
                    final shopQtyCount =
                        items.fold<int>(0, (s, item) => s + item.quantity);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Shop Header Row
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: shopLogo.startsWith('http')
                                      ? NgamNetworkImage(
                                          imageUrl: shopLogo,
                                          width: 34,
                                          height: 34,
                                          cacheWidth: 160,
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          width: 34,
                                          height: 34,
                                          color: const Color(0xFF00B8D4).withValues(alpha: 0.14),
                                          child: const Center(
                                            child: HugeIcon(
                                              icon: HugeIcons.strokeRoundedStore01,
                                              color: Color(0xFF00B8D4),
                                              size: 18,
                                            ),
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        shopName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      Text(
                                        'global_cart.items_count'.tr(args: ['$shopQtyCount']),
                                        style: TextStyle(
                                          color: textSecondary,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      _confirmClearShop(shopId, shopName, isDark),
                                  icon: HugeIcon(icon: HugeIcons.strokeRoundedDelete02,
                                    color: textSecondary,
                                    size: 19,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, thickness: 0.8, color: cardBorder),

                          // Shop Items List
                          ...items.map((item) {
                            final imgUrl = item.product.imageUrl;
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      width: 58,
                                      height: 58,
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.05)
                                          : const Color(0xFFF1F5F9),
                                      child: imgUrl.startsWith('http')
                                          ? NgamNetworkImage(
                                              imageUrl: imgUrl,
                                              width: 58,
                                              height: 58,
                                              cacheWidth: 180,
                                              fit: BoxFit.cover,
                                            )
                                          : Center(
                                              child: HugeIcon(
                                                icon: HugeIcons.strokeRoundedPackage,
                                                color: textSecondary,
                                                size: 24,
                                              ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.product.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            height: 1.25,
                                          ),
                                        ),
                                        if (item.selectedOption != null &&
                                            item.selectedOption!.trim().isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? Colors.white.withValues(alpha: 0.06)
                                                  : Colors.black.withValues(alpha: 0.05),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              item.packQty > 1
                                                  ? '${item.selectedOption} (×${item.packQty})'
                                                  : item.selectedOption!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: textSecondary,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                currency.format(item.unitPriceWithOption),
                                                style: const TextStyle(
                                                  color: Color(0xFF00B8D4),
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                            // Compact Quantity Stepper
                                            Container(
                                              decoration: BoxDecoration(
                                                color: isDark
                                                    ? Colors.white.withValues(alpha: 0.06)
                                                    : const Color(0xFFF1F5F9),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  InkWell(
                                                    borderRadius: BorderRadius.circular(10),
                                                    onTap: () => StoreCartService.updateQuantity(
                                                      shopId,
                                                      item.product,
                                                      -1,
                                                      selectedOption: item.selectedOption,
                                                      itemNote: item.itemNote,
                                                    ),
                                                    child: Padding(
                                                      padding: const EdgeInsets.symmetric(
                                                        horizontal: 9,
                                                        vertical: 5,
                                                      ),
                                                      child: HugeIcon(
                                                        icon: item.quantity <= 1
                                                            ? HugeIcons.strokeRoundedDelete02
                                                            : HugeIcons.strokeRoundedRemove01,
                                                        size: 15,
                                                        color: item.quantity <= 1
                                                            ? Colors.redAccent
                                                            : textPrimary,
                                                      ),
                                                    ),
                                                  ),
                                                  Padding(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                    ),
                                                    child: Text(
                                                      '${item.quantity}',
                                                      style: TextStyle(
                                                        color: textPrimary,
                                                        fontSize: 13,
                                                        fontWeight: FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                                  InkWell(
                                                    borderRadius: BorderRadius.circular(10),
                                                    onTap: () => StoreCartService.updateQuantity(
                                                      shopId,
                                                      item.product,
                                                      1,
                                                      selectedOption: item.selectedOption,
                                                      itemNote: item.itemNote,
                                                    ),
                                                    child: Padding(
                                                      padding: const EdgeInsets.symmetric(
                                                        horizontal: 9,
                                                        vertical: 5,
                                                      ),
                                                      child: HugeIcon(icon: HugeIcons.strokeRoundedAdd01,
                                                        size: 15,
                                                        color: textPrimary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),

                          Divider(height: 1, thickness: 0.8, color: cardBorder),

                          // Shop Footer: Subtotal + Checkout Button
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'global_cart.subtotal_label'.tr(),
                                        style: TextStyle(
                                          color: textSecondary,
                                          fontSize: 11,
                                        ),
                                      ),
                                      Text(
                                        currency.format(shopSubtotal),
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF00B8D4),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  onPressed: () => _checkoutShop(shopId, meta, items),
                                  icon: const HugeIcon(
                                    icon: HugeIcons.strokeRoundedShoppingBag02,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                  label: Text(
                                    'global_cart.checkout_shop_btn'.tr(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
