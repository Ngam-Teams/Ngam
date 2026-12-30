import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ngam/widgets/glass_box.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shimmer/shimmer.dart';
import '../../models/product_model.dart';
import '../../services/store_cart_service.dart';
import '../../widgets/ngam_network_image.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/glass_toast.dart';
import 'product_detail_screen.dart';
import 'store_cart_view.dart';

// ============================================================
// BusinessProductsView — Full product search & browse page
// Glassmorphism matching Ngam default style (LiquidGlass)
// ============================================================

class BusinessProductsView extends StatefulWidget {
  final String shopId;
  final String shopName;
  final String initialSearchQuery;
  final Map<String, dynamic>? shop;
  final void Function(
    ProductModel product, {
    String? selectedOption,
    String? itemNote,
    double optionExtraPrice,
  })? onAddToCart;
  final void Function(ProductModel product)? onBuyNow;

  const BusinessProductsView({
    super.key,
    required this.shopId,
    required this.shopName,
    this.initialSearchQuery = '',
    this.shop,
    this.onAddToCart,
    this.onBuyNow,
  });

  @override
  State<BusinessProductsView> createState() => _BusinessProductsViewState();
}

class _BusinessProductsViewState extends State<BusinessProductsView>
    with TickerProviderStateMixin {
  static const String _allCategoryKey = '__all__';

  final SupabaseClient _supabase = Supabase.instance.client;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  List<ProductModel> _allProducts = [];
  List<ProductModel> _filteredProducts = [];
  bool _isLoading = true;
  String _searchQuery = '';
  String _selectedCategory = _allCategoryKey;
  String _sortBy = 'default'; // 'default', 'price_asc', 'price_desc'
  bool _inStockOnly = false;

  StreamSubscription? _productSub;
  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;

  bool get _hasActiveSortOrFilter => _sortBy != 'default' || _inStockOnly;

  List<String> get _categories {
    final cats = _allProducts
        .map((e) => e.category)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    cats.sort();
    return [_allCategoryKey, ...cats];
  }

  @override
  void initState() {
    super.initState();
    _searchQuery = widget.initialSearchQuery;
    _searchCtrl.text = widget.initialSearchQuery;
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    _initStream();
  }

  @override
  void dispose() {
    _productSub?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  void _initStream() {
    final shopId = widget.shopId;
    if (shopId.isEmpty) {
      if (mounted) {
        setState(() {
          _allProducts = [];
          _applyFiltersLocked();
          _isLoading = false;
        });
        _fadeCtrl.forward();
      }
      return;
    }

    _productSub?.cancel();
    _productSub = _supabase
        .from('business_products')
        .stream(primaryKey: ['id'])
        .eq('shop_id', shopId)
        .order('created_at', ascending: false)
        .listen(
      (data) {
        final activeProducts = data
            .where((item) =>
                item['is_active'] == true || item['is_active'] == null)
            .map((json) => ProductModel.fromJson(json))
            .toList();

        if (mounted) {
          setState(() {
            _allProducts = activeProducts;
            _applyFiltersLocked();
            _isLoading = false;
          });
          _fadeCtrl.forward();
        }
      },
      onError: (err) {
        debugPrint('Error streaming products for shop $shopId: $err');
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
          _fadeCtrl.forward();
        }
      },
    );
  }

  void _applyFiltersLocked() {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = _allProducts.where((p) {
      final matchesSearch = q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.category.toLowerCase().contains(q);
      final matchesCategory =
          _selectedCategory == _allCategoryKey || p.category == _selectedCategory;
      final matchesStock = !_inStockOnly || !p.isOutOfStock;
      return matchesSearch && matchesCategory && matchesStock;
    }).toList();

    if (_sortBy == 'price_asc') {
      filtered.sort((a, b) => a.minPrice.compareTo(b.minPrice));
    } else if (_sortBy == 'price_desc') {
      filtered.sort((a, b) => b.minPrice.compareTo(a.minPrice));
    }
    _filteredProducts = filtered;
  }

  void _filterProducts() {
    setState(_applyFiltersLocked);
  }

  // ── Glass helpers matching Ngam style ────────────────────────

  LiquidGlassSettings _glassSettings(bool isDark, {double blur = 2.0}) {
    return LiquidGlassSettings(
      thickness: 0.1,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: isDark ? 0.1 : 0.2,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    );
  }

  Widget _liquidGlassBox({
    required bool isDark,
    required Widget child,
    double radius = 20,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: _glassSettings(isDark),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.4),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.15 : 0.5),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  void _openCart(List<CartItem> cartItems) {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showGlassToast(
        context,
        'store.login_to_view_cart'.tr(),
        isError: true,
      );
      Navigator.pushNamed(context, '/login');
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreCartView(
          shop: widget.shop ??
              {
                'id': widget.shopId,
                'name': widget.shopName,
                'business_name': widget.shopName,
              },
          cartItems: cartItems,
          onUpdateQuantity: (prod, delta) =>
              StoreCartService.updateQuantity(widget.shopId, prod, delta),
          onClearCart: () => StoreCartService.clearShop(widget.shopId),
        ),
      ),
    );
  }

  void _showSortFilterSheet(bool isDark) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    String tempSort = _sortBy;
    bool tempInStock = _inStockOnly;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Widget sortOption(String id, String label, dynamic icon) {
              final selected = tempSort == id;
              return GestureDetector(
                onTap: () => setSheetState(() => tempSort = id),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.20 : 0.12)
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.05)
                            : Colors.black.withValues(alpha: 0.035)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFF3B82F6)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : Colors.black.withValues(alpha: 0.07)),
                    ),
                  ),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: icon,
                        size: 18,
                        color: selected ? const Color(0xFF3B82F6) : textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: textPrimary,
                            fontSize: 13.5,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (selected)
                        const HugeIcon(
                          icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                          size: 18,
                          color: Color(0xFF3B82F6),
                        ),
                    ],
                  ),
                ),
              );
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                14,
                0,
                14,
                14 + MediaQuery.of(ctx).padding.bottom,
              ),
              child: GlassContainer(
                useOwnLayer: true,
                quality: GlassQuality.standard,
                shape: const LiquidRoundedSuperellipse(borderRadius: 28.0),
                settings: LiquidGlassSettings(
                  thickness: 0.1,
                  blur: 14.0,
                  glassColor: isDark
                      ? const Color(0xFF141822).withValues(alpha: 0.85)
                      : Colors.white.withValues(alpha: 0.90),
                  lightIntensity: isDark ? 0.3 : 1.0,
                  ambientStrength: isDark ? 0.15 : 0.4,
                  saturation: 1.0,
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28.0),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.15)
                          : Colors.white.withValues(alpha: 0.6),
                      width: 0.9,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white24 : Colors.black12,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'store.sort_filter_title'.tr(),
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (tempSort != 'default' || tempInStock)
                            TextButton(
                              onPressed: () {
                                setSheetState(() {
                                  tempSort = 'default';
                                  tempInStock = false;
                                });
                              },
                              child: Text(
                                'search.reset_filters'.tr(),
                                style: const TextStyle(
                                  color: Color(0xFF3B82F6),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      sortOption(
                        'default',
                        'store.sort_default'.tr(),
                        HugeIcons.strokeRoundedSorting01,
                      ),
                      sortOption(
                        'price_asc',
                        'search.sort_price_low'.tr(),
                        HugeIcons.strokeRoundedSortByUp01,
                      ),
                      sortOption(
                        'price_desc',
                        'search.sort_price_high'.tr(),
                        HugeIcons.strokeRoundedSortByDown01,
                      ),
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: () => setSheetState(() => tempInStock = !tempInStock),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: tempInStock
                                ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.18 : 0.11)
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : Colors.black.withValues(alpha: 0.035)),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: tempInStock
                                  ? const Color(0xFF10B981)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.07)),
                            ),
                          ),
                          child: Row(
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedCheckmarkBadge01,
                                size: 18,
                                color: tempInStock
                                    ? const Color(0xFF10B981)
                                    : textSecondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'store.filter_in_stock_only'.tr(),
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              HugeIcon(
                                icon: tempInStock
                                    ? HugeIcons.strokeRoundedCheckmarkCircle02
                                    : HugeIcons.strokeRoundedCircle,
                                size: 20,
                                color: tempInStock
                                    ? const Color(0xFF10B981)
                                    : textSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            setState(() {
                              _sortBy = tempSort;
                              _inStockOnly = tempInStock;
                              _applyFiltersLocked();
                            });
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF3B82F6),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            'search.apply_filters'.tr(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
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
      },
    );
  }

  void _showProductDetails(ProductModel product, bool isDark) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductDetailScreen(
          product: product,
          shop: widget.shop ?? {
            'id': widget.shopId,
            'name': widget.shopName,
          },
          onAddToCart: (prod, {selectedOption, itemNote, optionExtraPrice = 0.0}) {
            if (widget.onAddToCart != null) {
              widget.onAddToCart!(
                prod,
                selectedOption: selectedOption,
                itemNote: itemNote,
                optionExtraPrice: optionExtraPrice,
              );
              return;
            }
            final user = _supabase.auth.currentUser;
            if (user == null) {
              showGlassToast(
                context,
                'store.login_to_add_cart'.tr(),
                isError: true,
              );
              Navigator.pushNamed(context, '/login');
              return;
            }
            StoreCartService.addItem(
              widget.shopId,
              prod,
              quantity: 1,
              selectedOption: selectedOption,
              itemNote: itemNote,
              optionExtraPrice: optionExtraPrice,
              shopMeta: widget.shop ??
                  {
                    'id': widget.shopId,
                    'name': widget.shopName,
                    'business_name': widget.shopName,
                  },
            );
            showGlassToast(
              context,
              'store.added_to_cart'.tr(args: [prod.name]),
            );
          },
          onBuyNow: widget.onBuyNow,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textPrimary = isDark ? Colors.white : const Color(0xFF1C1C1E);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        resizeToAvoidBottomInset: false,
        body: SizedBox.expand(
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 68),

              // ── SEARCH BAR ──────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: GlassContainer(
                        useOwnLayer: true,
                        quality: GlassQuality.standard,
                        shape: LiquidRoundedSuperellipse(borderRadius: 26),
                        settings: _glassSettings(isDark),
                        child: Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.white.withValues(alpha: 0.28),
                          ),
                          child: Row(
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedSearch01,
                                color: isDark
                                    ? Colors.white54
                                    : const Color(0xFF3A3A3C)
                                        .withValues(alpha: 0.5),
                                size: 19,
                                strokeWidth: 2.0,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _searchCtrl,
                                  focusNode: _searchFocus,
                                  onChanged: (val) {
                                    _searchQuery = val;
                                    _filterProducts();
                                  },
                                  style: TextStyle(
                                    color: textPrimary,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 13.5,
                                  ),
                                  cursorColor: textPrimary,
                                    decoration: InputDecoration(
                                      hintText: 'store.search_products_hint'.tr(),
                                      hintStyle: TextStyle(
                                        color: isDark
                                            ? Colors.white38
                                            : const Color(0xFF3A3A3C)
                                                .withValues(alpha: 0.45),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w400,
                                      ),
                                      border: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      errorBorder: InputBorder.none,
                                      disabledBorder: InputBorder.none,
                                      focusedErrorBorder: InputBorder.none,
                                      filled: false,
                                      fillColor: Colors.transparent,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                if (_searchQuery.isNotEmpty)
                                  GestureDetector(
                                    onTap: () {
                                      _searchCtrl.clear();
                                      _searchQuery = '';
                                      _filterProducts();
                                    },
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedCancel01,
                                      size: 18,
                                      color: isDark ? Colors.white54 : Colors.black54,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      GestureDetector(
                        onTap: () => _showSortFilterSheet(isDark),
                        child: _liquidGlassBox(
                          isDark: isDark,
                          radius: 100,
                          child: SizedBox(
                            width: 50,
                            height: 50,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedMoreHorizontal,
                                  color: _hasActiveSortOrFilter
                                      ? const Color(0xFF3B82F6)
                                      : (isDark ? Colors.white70 : Colors.black87),
                                  size: 22,
                                  strokeWidth: 2.0,
                                ),
                                if (_hasActiveSortOrFilter)
                                  Positioned(
                                    top: 10,
                                    right: 10,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF3B82F6),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // ── CATEGORY CHIPS ──────────────────────────────────
                if (_categories.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 20),
                    child: SizedBox(
                      height: 38,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: _categories.length,
                        itemBuilder: (context, index) {
                          final cat = _categories[index];
                          final catLabel =
                              cat == _allCategoryKey ? 'search.tab_all'.tr() : cat;
                          final isSelected = _selectedCategory == cat;
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedCategory = cat;
                                _applyFiltersLocked();
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeOut,
                              margin: const EdgeInsets.only(right: 10),
                              child: isSelected
                                  ? _liquidGlassBox(
                                      isDark: isDark,
                                      radius: 20,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        catLabel,
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF1C1C1E),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    )
                                  : Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        catLabel,
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white54
                                              : const Color(
                                                  0xFF3A3A3C,
                                                ).withValues(alpha: 0.55),
                                          fontWeight: FontWeight.w500,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                if (_categories.length > 1) const SizedBox(height: 16),

                // ── MASONRY GRID ─────────────────────────────────────
                Expanded(
                  child: _isLoading
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: MasonryGridView.count(
                            crossAxisCount: 2,
                            mainAxisSpacing: 14,
                            crossAxisSpacing: 14,
                            itemCount: 6,
                            itemBuilder: (context, index) {
                              final double height = index.isEven ? 200.0 : 250.0;
                              return Shimmer.fromColors(
                                baseColor: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : Colors.black.withValues(alpha: 0.05),
                                highlightColor: isDark
                                    ? Colors.white.withValues(alpha: 0.1)
                                    : Colors.black.withValues(alpha: 0.1),
                                child: Container(
                                  height: height,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                ),
                              );
                            },
                          ),
                        )
                      : _filteredProducts.isEmpty
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                              child: Text(
                                'store.found_results_header'.tr(args: ['0']),
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w900,
                                  height: 1.1,
                                  letterSpacing: -1.0,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    HugeIcon(
                                      icon: HugeIcons.strokeRoundedSearchRemove,
                                      color: isDark ? Colors.white24 : Colors.black26,
                                      size: 48,
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      'store.no_products_found'.tr(),
                                      style: TextStyle(
                                        color: isDark ? Colors.white54 : Colors.black54,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        )
                      : FadeTransition(
                          opacity: _fadeAnim,
                          child: MasonryGridView.count(
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
                            crossAxisCount: 2,
                            mainAxisSpacing: 14,
                            crossAxisSpacing: 14,
                            itemCount: _filteredProducts.length + 1,
                            itemBuilder: (context, index) {
                              if (index == 0) {
                                return Padding(
                                  padding: const EdgeInsets.only(
                                    top: 10,
                                    bottom: 20,
                                  ),
                                  child: Text(
                                    'store.found_results_header'.tr(
                                      args: ['${_filteredProducts.length}'],
                                    ),
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 32,
                                      fontWeight: FontWeight.w900,
                                      height: 1.1,
                                      letterSpacing: -1.0,
                                    ),
                                  ),
                                );
                              }
                              final product = _filteredProducts[index - 1];
                              return GestureDetector(
                                onTap: () => _showProductDetails(product, isDark),
                                child: GlassContainer(
                                  useOwnLayer: true,
                                  quality: GlassQuality.standard,
                                  shape: LiquidRoundedSuperellipse(
                                    borderRadius: 24,
                                  ),
                                  settings: _glassSettings(isDark),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(24),
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.04)
                                          : Colors.white.withValues(alpha: 0.28),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: isDark ? 0.12 : 0.7,
                                        ),
                                        width: 1.0,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: isDark ? 0.15 : 0.06,
                                          ),
                                          blurRadius: 20,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(16),
                                            child: LayoutBuilder(
                                              builder: (context, constraints) {
                                                final width = constraints.maxWidth;
                                                final minH = width * 0.75;
                                                final maxH = width * 1.5;

                                                return ConstrainedBox(
                                                  constraints: BoxConstraints(
                                                    minHeight: minH,
                                                    maxHeight: maxH,
                                                  ),
                                                  child: SizedBox(
                                                    width: double.infinity,
                                                    child: product.imageUrl.isNotEmpty
                                                        ? NgamNetworkImage(
                                                            imageUrl: product.imageUrl,
                                                            cacheWidth: 600,
                                                            fit: BoxFit.cover,
                                                            preserveTransparentCutout: true,
                                                            placeholderBuilder: (_) =>
                                                                _imgLoadingPlaceholder(isDark, minH),
                                                            errorBuilder: (_) =>
                                                                _imgFallback(isDark, minH),
                                                          )
                                                        : _imgFallback(isDark, minH),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            product.name,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          if (product.category.isNotEmpty)
                                            Text(
                                              product.category,
                                              style: TextStyle(
                                                color: Colors.blue.withValues(
                                                  alpha: 0.8,
                                                ),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          const SizedBox(height: 12),
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Expanded(
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment: Alignment.centerLeft,
                                                  child: Text(
                                                    product.formattedMinPrice,
                                                    maxLines: 1,
                                                    style: TextStyle(
                                                      color: textPrimary,
                                                      fontSize: 15,
                                                      fontWeight: FontWeight.w900,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
                  ],
                ),
                FloatingTopBar(
                  isDark: isDark,
                  fallbackRoute: '/customer-home',
                  title: widget.shopName,
                  actions: [
                    ValueListenableBuilder<List<CartItem>>(
                      valueListenable: StoreCartService.notifierForShop(widget.shopId),
                      builder: (context, cartItems, _) {
                        final cartCount = cartItems.fold<int>(
                          0,
                          (sum, item) => sum + item.quantity,
                        );
                        return GlassNavButton(
                          icon: HugeIcons.strokeRoundedShoppingCart02,
                          isDark: isDark,
                          size: 42,
                          iconSize: 20,
                          badge: cartCount > 0
                              ? Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF3B82F6),
                                    shape: BoxShape.circle,
                                  ),
                                  constraints: const BoxConstraints(
                                    minWidth: 16,
                                    minHeight: 16,
                                  ),
                                  child: Text(
                                    '$cartCount',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                )
                              : null,
                          onTap: () => _openCart(cartItems),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _imgFallback(bool isDark, [double? height]) {
    return Container(
      height: height ?? 140,
      width: double.infinity,
      color: isDark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.blue.withValues(alpha: 0.06),
      child: Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedImage01,
          color: isDark ? Colors.white24 : Colors.black26,
          size: 32,
        ),
      ),
    );
  }

  Widget _imgLoadingPlaceholder(bool isDark, [double? height]) {
    return Container(
      height: height ?? 140,
      width: double.infinity,
      color: isDark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.black.withValues(alpha: 0.04),
      child: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(
              isDark ? Colors.white24 : Colors.black26,
            ),
          ),
        ),
      ),
    );
  }
}
