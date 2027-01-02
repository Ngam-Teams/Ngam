import 'dart:async';
import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../widgets/ngam_network_image.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ngam/widgets/glass_box.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import 'package:ngam/config/app_env_urls.dart';
import '../../models/product_model.dart';
import '../../services/chat_service.dart';
import '../../services/saved_service.dart';
import '../../services/store_cart_service.dart';
import '../../services/verified_review_service.dart';
import '../../services/voucher_service.dart';
import '../../utils/business_industry_helper.dart';
import '../../utils/glass_toast.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/hold_repeat_button.dart';
import '../../widgets/liquid_glass_compat.dart';
import '../../widgets/natural_aspect_image.dart';
import '../../widgets/ngam_solid_star_icon.dart';
import '../../widgets/property_reviews_section.dart';
import '../shared/chat_screen.dart';
import 'bookings_view.dart';
import 'business_store_view.dart';
import 'store_cart_view.dart';
import 'store_reviews_view.dart';

// =============================================================================
// ProductDetailScreen — Dedicated Shopee-Style Product & Service Details Screen
// Rich Hero Carousel, Rating & Sold Proof, Vouchers, Variation & Quantity Picker,
// Service Info, Merchant Card, Specs, Verified Customer Reviews, Floating Liquid
// Glass Action Bar: [Chat] [Cart] [Buy Now / Book Now]
// =============================================================================

class ProductDetailScreen extends StatefulWidget {
  final ProductModel product;
  final Map<String, dynamic> shop;
  final String? tableNumber;
  final String? promoCode;
  final void Function(
    ProductModel product, {
    String? selectedOption,
    String? itemNote,
    double optionExtraPrice,
  })? onAddToCart;
  final void Function(ProductModel product)? onBuyNow;

  const ProductDetailScreen({
    super.key,
    required this.product,
    required this.shop,
    this.tableNumber,
    this.promoCode,
    this.onAddToCart,
    this.onBuyNow,
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  late ProductModel _product;
  final PageController _imagePageCtrl = PageController();
  final ScrollController _scrollCtrl = ScrollController();
  int _currentImageIndex = 0;

  // Hero Video Showcase (Slide 0 when available)
  VideoPlayerController? _heroVideoCtrl;
  bool _heroVideoReady = false;
  bool _heroVideoPlaying = false;
  bool _heroVideoMuted = true;
  bool _heroVideoError = false;

  // Natural aspect ratio cache per gallery image URL (width / height)
  final Map<String, double> _slideAspectRatios = {};

  // Selections
  int _selectedVariantIndex = -1;
  String? _selectedTier1;
  String? _selectedTier2;
  final Set<int> _selectedModifierIndices = {};
  int _quantity = 1;
  final TextEditingController _noteCtrl = TextEditingController();

  // State
  bool _isSaved = false;
  bool _isDescriptionExpanded = false;

  // Related data
  BusinessReviewSummary _reviewSummary = const BusinessReviewSummary();
  List<Map<String, dynamic>> _vouchers = [];
  List<ProductModel> _moreProducts = [];
  int? _shopTotalProductsCount;
  Map<String, dynamic>? _shopDetails;

  final GlobalKey _heroKey = GlobalKey();
  bool _isScrolledPastHero = false;

  @override
  void initState() {
    super.initState();
    _product = widget.product;
    _isSaved = SavedService.isProductSaved(_product.id);
    _shopDetails = Map<String, dynamic>.from(widget.shop);

    _scrollCtrl.addListener(_onMainScroll);
    _resolveGalleryAspectRatios();
    _initHeroVideo();
    _initAsyncData();
  }

  void _onMainScroll() {
    if (!_scrollCtrl.hasClients || !mounted) return;
    bool passed;
    final box = _heroKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final double heroBottomY = box.localToGlobal(Offset(0, box.size.height)).dy;
      final double buttonCenterY = MediaQuery.of(context).padding.top + 10.0 + 21.0;
      passed = heroBottomY <= buttonCenterY;
    } else {
      final double fallbackHeroH = MediaQuery.of(context).size.width;
      final double buttonCenterY = MediaQuery.of(context).padding.top + 10.0 + 21.0;
      passed = _scrollCtrl.offset >= (fallbackHeroH - buttonCenterY);
    }
    if (passed != _isScrolledPastHero) {
      setState(() => _isScrolledPastHero = passed);
    }
  }

  void _resolveGalleryAspectRatios() {
    for (final url in _product.galleryImages) {
      final cached = NaturalImageAspectCache.get(url);
      if (cached != null) {
        _slideAspectRatios[url] = cached;
        continue;
      }
      NaturalImageAspectCache.resolve(url).then((ratio) {
        if (!mounted || ratio == null) return;
        if (_slideAspectRatios[url] != ratio) {
          setState(() => _slideAspectRatios[url] = ratio);
        }
      });
    }
  }

  Future<void> _initHeroVideo() async {
    final url = _product.videoUrl.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null) {
      if (mounted) setState(() => _heroVideoError = true);
      return;
    }
    try {
      final ctrl = VideoPlayerController.networkUrl(
        uri,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _heroVideoCtrl = ctrl;
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(0.0);
      if (_currentImageIndex == 0) {
        await ctrl.play();
      }
      if (mounted) {
        setState(() {
          _heroVideoReady = true;
          _heroVideoPlaying = _currentImageIndex == 0;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _heroVideoError = true);
    }
  }

  @override
  void dispose() {
    _heroVideoCtrl?.dispose();
    _imagePageCtrl.dispose();
    _scrollCtrl.removeListener(_onMainScroll);
    _scrollCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAsyncData() async {
    _fetchShopDetails();
    _fetchReviewSummary();
    _fetchVouchers();
    _fetchMoreProducts();

    await SavedService.init();
    if (mounted) {
      setState(() {
        _isSaved = SavedService.isProductSaved(_product.id);
      });
    }
  }

  String get _shopId {
    final sId = (_product.shopId.isNotEmpty)
        ? _product.shopId
        : (widget.shop['id'] ?? widget.shop['shopId'] ?? '').toString();
    return sId;
  }

  String get _shopName {
    final prodNameNorm = _product.name.trim().toLowerCase();
    final candidates = [
      _shopDetails?['business_name'],
      _shopDetails?['trading_name'],
      _shopDetails?['name'],
      widget.shop['business_name'],
      widget.shop['trading_name'],
      widget.shop['name'],
    ];
    for (final raw in candidates) {
      final s = raw?.toString().trim() ?? '';
      if (s.isNotEmpty && s.toLowerCase() != prodNameNorm) {
        return s;
      }
    }
    return 'customer.default_partner_name'.tr();
  }

  Map<String, dynamic> get _resolvedShopMap => {
        ...widget.shop,
        if (_shopDetails != null) ..._shopDetails!,
        'id': _shopId,
        'business_id': _shopId,
        'name': _shopName,
        'business_name': _shopName,
        if (_shopCover.isNotEmpty) 'cover': _shopCover,
        if (_shopCover.isNotEmpty) 'business_cover_url': _shopCover,
        if (_shopLogo.isNotEmpty) 'logo_url': _shopLogo,
        if (_shopLogo.isNotEmpty) 'business_logo_url': _shopLogo,
      };

  String get _shopLogo {
    return (_shopDetails?['logo_url'] ??
            _shopDetails?['business_logo_url'] ??
            widget.shop['logo_url'] ??
            widget.shop['business_logo_url'] ??
            widget.shop['image'] ??
            '')
        .toString();
  }

  String get _shopCover {
    return (_shopDetails?['cover'] ??
            _shopDetails?['business_cover_url'] ??
            widget.shop['business_cover_url'] ??
            widget.shop['cover'] ??
            '')
        .toString();
  }

  bool get _isStoreOpen {
    if (_shopDetails != null && _shopDetails!['is_open'] != null) {
      return _shopDetails!['is_open'] == true;
    }
    return widget.shop['is_open'] ?? true;
  }

  // ── Price, Stock & Weight calculations ─────────────────────────

  bool get _isTwoTier => _product.isTwoTierVariants;

  bool get _needsVariantSelection {
    if (_product.variants.isEmpty) return false;
    if (_isTwoTier) {
      return _product.findTwoTierVariant(_selectedTier1, _selectedTier2) == null;
    }
    return _selectedVariantIndex < 0 || _selectedVariantIndex >= _product.variants.length;
  }

  Map<String, dynamic>? get _selectedVariant {
    if (_product.variants.isEmpty) return null;
    if (_isTwoTier) {
      return _product.findTwoTierVariant(_selectedTier1, _selectedTier2);
    }
    if (_selectedVariantIndex >= 0 && _selectedVariantIndex < _product.variants.length) {
      return _product.variants[_selectedVariantIndex];
    }
    return null;
  }

  List<Map<String, dynamic>> get _matchingSubset {
    if (!_isTwoTier) return _product.variants;
    return _product.matchingVariants(tier1: _selectedTier1, tier2: _selectedTier2);
  }

  double get _selectedModifiersExtraPrice {
    if (_product.modifiers.isEmpty || _selectedModifierIndices.isEmpty) return 0.0;
    double sum = 0.0;
    for (final idx in _selectedModifierIndices) {
      if (idx >= 0 && idx < _product.modifiers.length) {
        final m = _product.modifiers[idx];
        sum += (m['price'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return sum;
  }

  double get _unitPrice {
    final baseOrVariant = _selectedVariant != null
        ? _product.variantEffectivePrice(_selectedVariant!)
        : _product.minPrice;
    return baseOrVariant + _selectedModifiersExtraPrice;
  }

  /// Compact Shopee price text without the `RM` prefix (e.g. `10.82 - 15.90` or `15.80`).
  (bool isRange, String valueText) get _activePriceDisplay {
    if (_selectedVariant != null || _product.variants.isEmpty) {
      return (false, _unitPrice.toStringAsFixed(2));
    }
    final subset = _matchingSubset;
    final prices = subset
        .map((v) => _product.variantEffectivePrice(v) + _selectedModifiersExtraPrice)
        .where((p) => p > 0)
        .toList();
    if (prices.isEmpty) {
      return (false, _unitPrice.toStringAsFixed(2));
    }
    final lo = prices.reduce((a, b) => a < b ? a : b);
    final hi = prices.reduce((a, b) => a > b ? a : b);
    if ((hi - lo).abs() >= 0.005) {
      return (true, '${lo.toStringAsFixed(2)} - ${hi.toStringAsFixed(2)}');
    }
    return (false, lo.toStringAsFixed(2));
  }

  int get _activeStock {
    if (_selectedVariant != null) {
      return _product.variantStock(_selectedVariant!) ?? _product.stock;
    }
    if (_isTwoTier && (_selectedTier1 != null || _selectedTier2 != null)) {
      return _product.totalStockForVariants(_matchingSubset);
    }
    return _product.effectiveTotalStock;
  }

  bool get _isActiveOutOfStock =>
      _product.isProduct && _product.trackInventory && _activeStock <= 0;

  bool get _isActiveLowStock =>
      _product.isProduct &&
      _product.trackInventory &&
      _activeStock > 0 &&
      _activeStock <= _product.lowStockThreshold;

  double get _activeWeightKg => _selectedVariant != null
      ? _product.variantWeightKg(_selectedVariant!)
      : _product.weightKg;

  String? get _selectedOptionName {
    final parts = <String>[];
    final selVar = _selectedVariant;
    if (selVar != null) {
      final vName = (selVar['name'] ?? '').toString().trim();
      if (vName.isNotEmpty) {
        parts.add(vName);
      } else if (_isTwoTier && _selectedTier1 != null && _selectedTier2 != null) {
        parts.add('$_selectedTier1 / $_selectedTier2');
      }
    }
    for (final idx in _selectedModifierIndices) {
      if (idx >= 0 && idx < _product.modifiers.length) {
        final mName = (_product.modifiers[idx]['name'] ?? '').toString().trim();
        if (mName.isNotEmpty) parts.add('+$mName');
      }
    }
    return parts.isEmpty ? null : parts.join(', ');
  }

  // ── Network Fetchers ───────────────────────────────────────────

  Future<void> _fetchShopDetails() async {
    final sId = _shopId;
    if (sId.isEmpty) return;
    try {
      final res = await Supabase.instance.client
          .from('businesses')
          .select('id, business_name, business_handle, business_logo_url, business_cover_url, business_industry, business_phone, is_open, total_reviews, rating')
          .eq('id', sId)
          .maybeSingle()
          .timeout(const Duration(seconds: 8));
      if (res != null && mounted) {
        setState(() {
          _shopDetails = {
            ...widget.shop,
            ...res,
            'name': res['business_name'] ?? widget.shop['name'],
          };
        });
      }
    } catch (e) {
      debugPrint('[ProductDetailScreen] _fetchShopDetails error: $e');
    }
  }

  Future<void> _fetchVouchers() async {
    try {
      final sId = _shopId;
      final available = await VoucherService.getAvailableVouchersForCheckout(
        businessId: sId.isNotEmpty ? sId : null,
        subtotal: _unitPrice,
        category: _product.category.isNotEmpty ? _product.category : null,
      );
      if (mounted) {
        setState(() {
          _vouchers = available.take(3).toList();
        });
      }
    } catch (e) {
      debugPrint('[ProductDetailScreen] _fetchVouchers error: $e');
    }
  }

  Future<void> _fetchMoreProducts() async {
    final sId = _shopId;
    if (sId.isEmpty) return;
    try {
      final results = await Future.wait([
        Supabase.instance.client
            .from('business_products')
            .select()
            .eq('shop_id', sId)
            .eq('is_active', true)
            .neq('id', _product.id)
            .order('created_at', ascending: false)
            .limit(6)
            .timeout(const Duration(seconds: 8)),
        Supabase.instance.client
            .from('business_products')
            .select('id')
            .eq('shop_id', sId)
            .eq('is_active', true)
            .timeout(const Duration(seconds: 8)),
      ]);

      final previewList = (results[0] as List)
          .map((json) => ProductModel.fromJson(Map<String, dynamic>.from(json)))
          .toList();
      final totalCount = (results[1] as List).length;

      if (mounted) {
        setState(() {
          _moreProducts = previewList;
          _shopTotalProductsCount = totalCount;
        });
      }
    } catch (e) {
      debugPrint('[ProductDetailScreen] _fetchMoreProducts error: $e');
    }
  }

  Future<void> _fetchReviewSummary() async {
    final sId = _shopId;
    if (sId.isEmpty) return;
    try {
      final summary = await VerifiedReviewService.fetchBusinessSummary(sId);
      if (mounted) {
        setState(() => _reviewSummary = summary);
      }
    } catch (e) {
      debugPrint('[ProductDetailScreen] _fetchReviewSummary error: $e');
    }
  }

  // ── Actions ───────────────────────────────────────────────────

  void _toggleSave() async {
    final nowSaved = await SavedService.toggleSaveProduct({
      'id': _product.id,
      'shopId': _shopId,
      'name': _product.name,
      'price': _product.minPrice,
      'imageUrl': _product.imageUrl,
      'category': _product.category,
      'itemType': _product.itemType,
      'shopName': _shopName,
    });
    if (mounted) {
      setState(() => _isSaved = nowSaved);
      showGlassToast(
        context,
        nowSaved
            ? 'product_detail.saved_toast'.tr()
            : 'product_detail.unsaved_toast'.tr(),
      );
    }
  }

  void _shareProduct() {
    final handle = _shopDetails?['business_handle']?.toString() ?? '';
    final url = AppEnvUrls.productUrl(
      handle: handle,
      shopId: _shopId,
      productId: _product.id,
    );
    Share.share(
      '${_product.name} (${_product.formattedPriceRange}) - $_shopName\n$url',
      subject: _product.name,
    );
  }

  Future<void> _openChat() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(context, 'chat.login_required'.tr(), isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    final sId = _shopId;
    if (sId.isEmpty) return;

    try {
      final conv = await ChatService.getOrCreateBusinessConversation(
        sId,
        contextType: _product.isService ? 'booking' : 'order',
        contextId: _product.id,
      );
      if (!mounted) return;

      final draft = 'product_detail.chat_prefill'.tr(
        args: [_product.name, _unitPrice.toStringAsFixed(2)],
      );

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatThreadScreen(
            conversation: conv,
            initialDraftMessage: draft,
          ),
        ),
      );
    } catch (e) {
      debugPrint('[ProductDetailScreen] _openChat failed: $e');
      if (mounted) {
        showGlassToast(context, 'chat.open_chat_failed'.tr(), isError: true);
      }
    }
  }

  void _onAddToCartPressed() {
    if (_needsVariantSelection) {
      _showVariationBottomSheet(buyNow: false);
      return;
    }
    if (_isActiveOutOfStock) {
      showGlassToast(context, 'product_detail.out_of_stock'.tr(), isError: true);
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(context, 'auth.sign_in_required'.tr(), isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    final effectiveProduct = _product.copyWith(
      stock: _activeStock,
      weightKg: _activeWeightKg,
    );
    final extra = _unitPrice - effectiveProduct.price;
    final opt = _selectedOptionName;
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();

    if (_product.isProduct && _product.trackInventory) {
      final inCart = StoreCartService.existingQtyFor(
        _shopId,
        effectiveProduct.id,
        selectedOption: opt,
        itemNote: note,
      );
      if (inCart + _quantity > _activeStock) {
        showGlassToast(
          context,
          'product_detail.max_stock_reached'.tr(args: ['$_activeStock']),
          isError: true,
        );
        return;
      }
    }

    final selectedPackQty =
        _selectedVariant != null ? _product.variantPackQty(_selectedVariant!) : 1;

    StoreCartService.addItem(
      _shopId,
      effectiveProduct,
      quantity: _quantity,
      selectedOption: opt,
      itemNote: note,
      optionExtraPrice: extra,
      packQty: selectedPackQty,
      shopMeta: {
        ...widget.shop,
        if (_shopDetails != null) ..._shopDetails!,
        'id': _shopId,
        'name': _shopName,
        'business_name': _shopName,
      },
    );
    showGlassToast(
      context,
      'product_detail.added_to_cart_toast'.tr(args: [_product.name]),
    );
  }

  void _onBuyNowPressed() {
    if (_product.isService) {
      _openBookingFlow();
      return;
    }

    if (_needsVariantSelection) {
      _showVariationBottomSheet(buyNow: true);
      return;
    }
    if (_isActiveOutOfStock) {
      showGlassToast(context, 'product_detail.out_of_stock'.tr(), isError: true);
      return;
    }

    if (_product.isProduct && _product.trackInventory && _quantity > _activeStock) {
      setState(() => _quantity = _activeStock.clamp(1, 999));
      showGlassToast(
        context,
        'product_detail.max_stock_reached'.tr(args: ['$_activeStock']),
        isError: true,
      );
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(context, 'auth.sign_in_required'.tr(), isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    final effectiveProduct = _product.copyWith(
      stock: _activeStock,
      weightKg: _activeWeightKg,
    );
    final extra = _unitPrice - effectiveProduct.price;
    final opt = _selectedOptionName;
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();

    final selectedPackQty =
        _selectedVariant != null ? _product.variantPackQty(_selectedVariant!) : 1;

    final item = CartItem(
      product: effectiveProduct,
      quantity: _quantity,
      selectedOption: opt,
      itemNote: note,
      optionExtraPrice: extra,
      packQty: selectedPackQty,
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreCartView(
          shop: {
            ...widget.shop,
            if (_shopDetails != null) ..._shopDetails!,
            'name': _shopName,
            'business_name': _shopName,
          },
          cartItems: [item],
          tableNumber: widget.tableNumber,
          promoCode: widget.promoCode,
        ),
      ),
    );
  }

  String get _shopCategory {
    final c = (_shopDetails?['business_industry'] ??
            _shopDetails?['category'] ??
            widget.shop['business_industry'] ??
            widget.shop['category'])
        ?.toString()
        .trim();
    if (c != null && c.isNotEmpty) return c;
    return _product.category.isNotEmpty ? _product.category : 'Servis';
  }

  void _openBookingFlow() {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      showGlassToast(context, 'auth.sign_in_required'.tr(), isError: true);
      Navigator.pushNamed(context, '/login');
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BookingsView(
          shopId: _shopId,
          shopName: _shopName,
          category: _shopCategory,
          shopImage: _shopCover.isNotEmpty
              ? _shopCover
              : (_shopLogo.isNotEmpty ? _shopLogo : _product.imageUrl),
          initialServiceId: _product.id,
          initialServiceName: _product.name,
        ),
      ),
    );
  }

  void _openStorefront() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BusinessStoreView(
          shop: {
            ...widget.shop,
            if (_shopDetails != null) ..._shopDetails!,
            'id': _shopId,
            'name': _shopName,
            'business_name': _shopName,
            'cover': _shopCover,
            'business_cover_url': _shopCover,
            'logo_url': _shopLogo,
            'business_logo_url': _shopLogo,
          },
          tableNumber: widget.tableNumber,
          promoCode: widget.promoCode,
        ),
      ),
    );
  }

  void _openAllReviews() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoreReviewsView(
          shop: {
            ..._resolvedShopMap,
            'reviews': _reviewSummary.totalReviews,
            'rating': _reviewSummary.totalReviews > 0
                ? _reviewSummary.averageRating
                : (_product.rating ?? 0.0),
          },
        ),
      ),
    ).then((_) {
      if (mounted) _fetchReviewSummary();
    });
  }

  // ── Glass Styling Helpers ──────────────────────────────────────

  LiquidGlassSettings _glassSettings(bool isDark, {double blur = 6.0}) {
    return LiquidGlassSettings(
      thickness: 0.15,
      blur: blur,
      refractiveIndex: 1.0,
      glassColor: Colors.transparent,
      lightAngle: 45.0,
      lightIntensity: isDark ? 0.12 : 0.22,
      ambientStrength: 1.0,
      saturation: 1.0,
      chromaticAberration: 0.0,
    );
  }

  Widget _liquidCard({
    required bool isDark,
    required Widget child,
    double radius = 24,
    EdgeInsetsGeometry? padding,
    EdgeInsetsGeometry? margin,
  }) {
    return Container(
      margin: margin,
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        shape: LiquidRoundedSuperellipse(borderRadius: radius),
        settings: _glassSettings(isDark),
        child: Container(
          padding: padding ?? const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.white.withValues(alpha: 0.55),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.7),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  // ── Build Method ───────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF6B7280);
    final bgColor = isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF3F4F6);
    final screenW = MediaQuery.of(context).size.width;
    final bool isDesktop = screenW >= 900;

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          // ── Scrollable Body ──
          if (isDesktop)
            _buildDesktopShopeeBody(
              isDark: isDark,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            )
          else
            CustomScrollView(
              controller: _scrollCtrl,
              physics: const BouncingScrollPhysics(),
              slivers: [
                // 1. Hero Image Gallery Slider
                SliverToBoxAdapter(
                  child: KeyedSubtree(
                    key: _heroKey,
                    child: _buildHeroImageSlider(isDark),
                  ),
                ),

                // 2. Main Content Card: Price, Name, Badges, Rating & Sold Count
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: _buildPriceAndHeaderCard(isDark, textPrimary, textSecondary),
                  ),
                ),

                // 3. Shop Vouchers Row (if available)
                if (_vouchers.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: _buildVouchersRow(isDark, textPrimary, textSecondary),
                    ),
                  ),

                // 4. Variations / Options Picker (if product has variants or modifiers)
                if (_product.variants.isNotEmpty || _product.modifiers.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: _buildVariationsCard(isDark, textPrimary, textSecondary),
                    ),
                  ),

                // 5. Quantity & Note Selector (only for physical products; services use BookingsView)
                if (!_product.isService)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: _buildQuantityAndNoteCard(isDark, textPrimary, textSecondary),
                    ),
                  ),

                // 6. Service Highlights Card (if item is a service)
                if (_product.isService)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: _buildServiceInfoCard(isDark, textPrimary, textSecondary),
                    ),
                  ),

                // 7. Merchant / Shop Profile Card
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildShopProfileCard(isDark, textPrimary, textSecondary),
                  ),
                ),

                // 8. Specifications Card
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildSpecCard(isDark, textPrimary, textSecondary),
                  ),
                ),

                // 9. Full Description Card
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildDescriptionCard(isDark, textPrimary, textSecondary),
                  ),
                ),

                // 10. Verified Customer Reviews Section
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildReviewsSection(isDark, textPrimary, textSecondary),
                  ),
                ),

                // 11. "More From This Shop" Carousel / Grid
                if (_moreProducts.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: _buildMoreProductsSection(isDark, textPrimary, textSecondary),
                    ),
                  ),

                // Bottom safe spacer so content is never covered by the floating bar
                const SliverToBoxAdapter(
                  child: SizedBox(height: 118),
                ),
              ],
            ),

          // ── Soft Top Gradient Scrim so scrolled content dissolves cleanly behind the floating header ──
          if (_isScrolledPastHero || isDesktop)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.of(context).padding.top + 74,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.62, 1.0],
                      colors: [
                        bgColor.withValues(alpha: 0.94),
                        bgColor.withValues(alpha: 0.68),
                        bgColor.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // ── Sticky Top Floating Bar (Back, Scrolled Title Pill, Share, Like, Cart) ──
          _buildFloatingTopBar(isDark, isDesktop: isDesktop),

          // ── 1:1 Liquid Glass Floating Bottom Action Pill (Mobile only; Desktop uses inline action bar) ──
          if (!isDesktop)
            Positioned(
              left: 14,
              right: 14,
              bottom: MediaQuery.of(context).padding.bottom > 0
                  ? MediaQuery.of(context).padding.bottom * 0.5 + 8
                  : 12,
              child: _buildStickyBottomActionBar(isDark, textPrimary),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopShopeeBody({
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final topInset = MediaQuery.of(context).padding.top + 68.0;
    final images = _product.galleryImages;
    final hasVideo = _product.videoUrl.isNotEmpty;
    final totalSlides = (hasVideo ? 1 : 0) + images.length;

    return SingleChildScrollView(
      controller: _scrollCtrl,
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(24, topInset, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Top 2-Column Shopee Desktop Split: Left Full Gallery | Right Details & Buy ──
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // LEFT COLUMN: Full-bleed Product Image / Video Gallery + Thumbnails
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LayoutBuilder(
                          builder: (ctx, constraints) {
                            return Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.7),
                                  width: 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
                                    blurRadius: 24,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(23),
                                child: _buildHeroImageSlider(
                                  isDark,
                                  availableWidth: constraints.maxWidth,
                                  isDesktopLayout: true,
                                ),
                              ),
                            );
                          },
                        ),
                        if (totalSlides > 1) ...[
                          const SizedBox(height: 12),
                          _buildDesktopThumbnailStrip(isDark, images, hasVideo),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(width: 24),

                  // RIGHT COLUMN: Price, Vouchers, Variations, Quantity, Service Info & Action Buttons
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildPriceAndHeaderCard(isDark, textPrimary, textSecondary),
                        if (_vouchers.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _buildVouchersRow(isDark, textPrimary, textSecondary),
                        ],
                        if (_product.variants.isNotEmpty || _product.modifiers.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _buildVariationsCard(isDark, textPrimary, textSecondary),
                        ],
                        if (!_product.isService) ...[
                          const SizedBox(height: 12),
                          _buildQuantityAndNoteCard(isDark, textPrimary, textSecondary),
                        ],
                        if (_product.isService) ...[
                          const SizedBox(height: 12),
                          _buildServiceInfoCard(isDark, textPrimary, textSecondary),
                        ],
                        const SizedBox(height: 16),
                        _buildStickyBottomActionBar(
                          isDark,
                          textPrimary,
                          isInlineDesktop: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // ── Lower Full-Width Sections ──
              const SizedBox(height: 20),
              _buildShopProfileCard(isDark, textPrimary, textSecondary),
              const SizedBox(height: 14),
              _buildSpecCard(isDark, textPrimary, textSecondary),
              const SizedBox(height: 14),
              _buildDescriptionCard(isDark, textPrimary, textSecondary),
              const SizedBox(height: 14),
              _buildReviewsSection(isDark, textPrimary, textSecondary),
              if (_moreProducts.isNotEmpty) ...[
                const SizedBox(height: 18),
                _buildMoreProductsSection(isDark, textPrimary, textSecondary),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopThumbnailStrip(
    bool isDark,
    List<String> images,
    bool hasVideo,
  ) {
    final totalSlides = (hasVideo ? 1 : 0) + images.length;
    return SizedBox(
      height: 74,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: totalSlides,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, idx) {
          final bool isSelected = _currentImageIndex == idx;
          final bool isVideoThumb = hasVideo && idx == 0;
          final String thumbUrl = isVideoThumb
              ? (images.isNotEmpty ? images.first : '')
              : images[hasVideo ? idx - 1 : idx];

          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () {
                _imagePageCtrl.animateToPage(
                  idx,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                );
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF38BDF8)
                        : Colors.white.withValues(alpha: isDark ? 0.14 : 0.65),
                    width: isSelected ? 2.2 : 1.0,
                  ),
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thumbUrl.isNotEmpty)
                        NgamNetworkImage(
                          imageUrl: thumbUrl,
                          cacheWidth: 240,
                          fit: BoxFit.cover,
                          preserveTransparentCutout: true,
                          errorBuilder: (_) => _buildFallbackHero(isDark),
                        )
                      else
                        Container(color: Colors.black87),
                      if (isVideoThumb)
                        Container(
                          color: Colors.black.withValues(alpha: 0.42),
                          child: const Center(
                            child: HugeIcon(icon: HugeIcons.strokeRoundedPlayCircle,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Hero Gallery Slider ────────────────────────────────────────

  double _activeHeroAspectRatio(List<String> images, bool hasVideo) {
    if (hasVideo && _currentImageIndex == 0) {
      final ctrl = _heroVideoCtrl;
      if (_heroVideoReady && ctrl != null && ctrl.value.aspectRatio > 0) {
        return ctrl.value.aspectRatio;
      }
      return 1.0;
    }
    if (images.isNotEmpty) {
      final imgIdx =
          (hasVideo ? _currentImageIndex - 1 : _currentImageIndex)
              .clamp(0, images.length - 1);
      final url = images[imgIdx];
      return _slideAspectRatios[url] ??
          NaturalImageAspectCache.get(url) ??
          1.0;
    }
    return 1.0;
  }

  Widget _buildHeroImageSlider(
    bool isDark, {
    double? availableWidth,
    bool isDesktopLayout = false,
  }) {
    final images = _product.galleryImages;
    final hasVideo = _product.videoUrl.isNotEmpty;
    final totalSlides = (hasVideo ? 1 : 0) + images.length;
    final mediaSize = MediaQuery.of(context).size;
    final screenW = availableWidth ?? mediaSize.width;
    final screenH = mediaSize.height;
    final double activeRatio =
        _activeHeroAspectRatio(images, hasVideo).clamp(0.42, 2.4);
    final double maxHeroH = isDesktopLayout
        ? (screenH * 0.72).clamp(440.0, 720.0)
        : (screenH * 0.85).clamp(420.0, 920.0);
    final double minHeroH = isDesktopLayout ? 340.0 : 220.0;
    final double sliderH = (screenW / activeRatio).clamp(minHeroH, maxHeroH);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      height: sliderH,
      width: double.infinity,
      color: Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Carousel (Video Slide 0 + Photo Slides)
          if (totalSlides > 0)
            PageView.builder(
              controller: _imagePageCtrl,
              itemCount: totalSlides,
              onPageChanged: (i) {
                setState(() => _currentImageIndex = i);
                if (hasVideo && _heroVideoCtrl != null && _heroVideoReady) {
                  if (i == 0) {
                    _heroVideoCtrl!.play();
                    setState(() => _heroVideoPlaying = true);
                  } else {
                    _heroVideoCtrl!.pause();
                    setState(() => _heroVideoPlaying = false);
                  }
                }
              },
              itemBuilder: (context, idx) {
                if (hasVideo && idx == 0) {
                  return _buildHeroVideoSlide(isDark);
                }
                final imgIdx = hasVideo ? idx - 1 : idx;
                return NgamNetworkImage(
                  imageUrl: images[imgIdx],
                  width: double.infinity,
                  height: double.infinity,
                  cacheWidth: 1080,
                  fit: BoxFit.contain,
                  placeholderBuilder: (_) => const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                  errorBuilder: (_) => _buildFallbackHero(isDark),
                );
              },
            )
          else
            _buildFallbackHero(isDark),

          // Option 1: Subtle top gradient scrim so white glass icons stay 100% legible over bright/white photos
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 84,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.24),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Bottom gradient overlay only on video slide so transparent product PNGs stay 100% clean
          if (hasVideo && _currentImageIndex == 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 80,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.5),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Shopee-style [ Video | Photos ] Switcher at Bottom-Left
          if (hasVideo && images.isNotEmpty)
            Positioned(
              left: 16,
              bottom: 16,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.58),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white24, width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildMediaModeChip(
                      icon: HugeIcons.strokeRoundedPlay,
                      label: 'product_detail.video_tab'.tr(),
                      selected: _currentImageIndex == 0,
                      onTap: () => _imagePageCtrl.animateToPage(
                        0,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                      ),
                    ),
                    const SizedBox(width: 2),
                    _buildMediaModeChip(
                      icon: HugeIcons.strokeRoundedImage02,
                      label: 'product_detail.photos_tab'.tr(),
                      selected: _currentImageIndex > 0,
                      onTap: () => _imagePageCtrl.animateToPage(
                        1,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Slide indicator pill: "1 / 4" + Mute toggle when on Video
          if (totalSlides > 1 || hasVideo)
            Positioned(
              right: 16,
              bottom: 16,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasVideo && _currentImageIndex == 0 && _heroVideoReady) ...[
                    GestureDetector(
                      onTap: () {
                        final ctrl = _heroVideoCtrl;
                        if (ctrl == null) return;
                        final nextMute = !_heroVideoMuted;
                        ctrl.setVolume(nextMute ? 0.0 : 1.0);
                        setState(() => _heroVideoMuted = nextMute);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white24, width: 0.8),
                        ),
                        child: HugeIcon(
                          icon: _heroVideoMuted
                              ? HugeIcons.strokeRoundedVolumeOff
                              : HugeIcons.strokeRoundedVolumeHigh,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                    if (totalSlides > 1) const SizedBox(width: 8),
                  ],
                  if (totalSlides > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white24, width: 0.8),
                      ),
                      child: Text(
                        '${_currentImageIndex + 1} / $totalSlides',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMediaModeChip({
    required List<List<dynamic>> icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: icon,
              size: 13,
              color: selected ? Colors.black87 : Colors.white70,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.black87 : Colors.white70,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroVideoSlide(bool isDark) {
    final ctrl = _heroVideoCtrl;
    return GestureDetector(
      onTap: () {
        if (ctrl == null || !_heroVideoReady) return;
        setState(() {
          if (ctrl.value.isPlaying) {
            ctrl.pause();
            _heroVideoPlaying = false;
          } else {
            ctrl.play();
            _heroVideoPlaying = true;
          }
        });
      },
      child: Container(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (_heroVideoReady && ctrl != null)
              SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: ctrl.value.size.width > 0
                        ? ctrl.value.size.width
                        : 720,
                    height: ctrl.value.size.height > 0
                        ? ctrl.value.size.height
                        : 720,
                    child: IgnorePointer(child: VideoPlayer(ctrl)),
                  ),
                ),
              )
            else if (_heroVideoError)
              _buildFallbackHero(isDark)
            else
              const Center(
                child: CircularProgressIndicator(
                    color: Colors.white70, strokeWidth: 2.2),
              ),
            if (_heroVideoReady && !_heroVideoPlaying)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white30),
                ),
                child: const HugeIcon(icon: HugeIcons.strokeRoundedPlay,
                  color: Colors.white,
                  size: 36,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFallbackHero(bool isDark) {
    return Container(
      color: isDark ? const Color(0xFF1E1E1E) : const Color(0xFFE2E8F0),
      child: Center(
        child: HugeIcon(
          icon: _product.isService
              ? HugeIcons.strokeRoundedCalendar03
              : HugeIcons.strokeRoundedShoppingCart02,
          color: isDark ? Colors.white24 : Colors.black26,
          size: 72,
        ),
      ),
    );
  }

  // ── Floating Top Bar (100% 1:1 Navbar glassmorphism + Compact + Smart Auto-Contrast) ──

  Widget _buildNavbarGlassShell({
    required bool isDark,
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
      settings: LiquidGlassSettings(
        thickness: 0.1,
        blur: 2.0,
        refractiveIndex: 1.0,
        glassColor: Colors.transparent,
        lightAngle: 45.0,
        lightIntensity: isDark ? 0.1 : 0.2,
        ambientStrength: 1.0,
        saturation: 1.0,
        chromaticAberration: 0.0,
      ),
      child: Container(
        height: 44.0,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(50),
          border: Border.all(
            color: Colors.white.withValues(
              alpha: isDark ? 0.15 : 0.4,
            ),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: isDark ? 0.2 : 0.05,
              ),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  Widget _buildNavbarGlassIconTap({
    required bool useWhiteIcon,
    required dynamic icon,
    required VoidCallback onTap,
    double width = 36.0,
    Color? iconColor,
    Widget? badge,
  }) {
    final Color effectiveColor = iconColor ??
        (useWhiteIcon ? Colors.white.withValues(alpha: 0.96) : const Color(0xFF1E293B));
    Widget iconWidget = Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (useWhiteIcon && iconColor == null)
            Transform.translate(
              offset: const Offset(0, 1),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                child: HugeIcon(
                  icon: icon,
                  size: 19,
                  color: Colors.black.withValues(alpha: 0.45),
                ),
              ),
            ),
          icon is IconData
              ? Icon(icon,
                  size: 21,
                  color: effectiveColor,
                )
              : HugeIcon(
                  icon: icon,
                  size: 19,
                  color: effectiveColor,
                ),
        ],
      ),
    );
    if (badge != null) {
      iconWidget = Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          iconWidget,
          Positioned(top: 4, right: 2, child: badge),
        ],
      );
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(50),
        splashColor: useWhiteIcon ? Colors.white12 : Colors.black12,
        highlightColor: useWhiteIcon ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
        child: SizedBox(
          width: width,
          height: 42.0,
          child: iconWidget,
        ),
      ),
    );
  }

  Widget _buildFloatingTopBar(bool isDark, {bool isDesktop = false}) {
    final topPadding = MediaQuery.of(context).padding.top;
    // Crisp white icons with subtle drop shadow over hero image; matches page theme once scrolled past hero
    final bool showTitlePill = _isScrolledPastHero || isDesktop;
    final bool useWhiteIcons = !showTitlePill || isDark;

    return Positioned(
      top: topPadding + 10.0,
      left: isDesktop ? 24.0 : 16.0,
      right: isDesktop ? 24.0 : 16.0,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isDesktop ? 1280 : double.infinity,
          ),
          child: ValueListenableBuilder<List<CartItem>>(
            valueListenable: StoreCartService.notifierForShop(_shopId),
            builder: (context, cartItems, _) {
              final int cartCount =
                  cartItems.fold(0, (sum, item) => sum + item.quantity);
              return Row(
                children: [
                  // Back Button (1:1 Navbar Glassmorphism)
                  _buildNavbarGlassShell(
                    isDark: isDark,
                    child: _buildNavbarGlassIconTap(
                      useWhiteIcon: useWhiteIcons,
                      width: 44.0,
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      onTap: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Smooth Scrolled Liquid Glass Title Pill (Shop Name + Item Title)
                  Expanded(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      opacity: showTitlePill ? 1.0 : 0.0,
                      child: IgnorePointer(
                        ignoring: !showTitlePill,
                        child: GlassTitlePill(
                          title: _product.name,
                          subtitle: _shopName,
                          isDark: isDark,
                          centerTitle: false,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Compact Share + Like + Cart Pill (1:1 Navbar Glassmorphism)
                  _buildNavbarGlassShell(
                    isDark: isDark,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildNavbarGlassIconTap(
                          useWhiteIcon: useWhiteIcons,
                          width: 36.0,
                          icon: HugeIcons.strokeRoundedShare01,
                          onTap: _shareProduct,
                        ),
                        _buildNavbarGlassIconTap(
                          useWhiteIcon: useWhiteIcons,
                          width: 36.0,
                          icon: HugeIcons.strokeRoundedFavourite,
                          iconColor: _isSaved ? const Color(0xFFFE2C55) : null,
                          onTap: _toggleSave,
                        ),
                        if (!_product.isService)
                          _buildNavbarGlassIconTap(
                            useWhiteIcon: useWhiteIcons,
                            width: 36.0,
                            icon: HugeIcons.strokeRoundedShoppingCart02,
                            badge: cartCount > 0
                                ? Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: const BoxDecoration(
                                      color: Colors.blue,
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
                            onTap: () {
                              final user = Supabase.instance.client.auth.currentUser;
                              if (user == null) {
                                showGlassToast(
                                  context,
                                  'auth.sign_in_required'.tr(),
                                  isError: true,
                                );
                                Navigator.pushNamed(context, '/login');
                                return;
                              }
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => StoreCartView(
                                    shop: _resolvedShopMap,
                                    cartItems: cartItems,
                                    tableNumber: widget.tableNumber,
                                    promoCode: widget.promoCode,
                                    onUpdateQuantity: (product, delta) =>
                                        StoreCartService.updateQuantity(
                                            _shopId, product, delta),
                                    onClearCart: () =>
                                        StoreCartService.clearShop(_shopId),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ── Price & Header Card ────────────────────────────────────────

  Widget _buildPriceAndHeaderCard(bool isDark, Color textPrimary, Color textSecondary) {
    final bool hasReviews = _reviewSummary.totalReviews > 0;
    final double displayRating = hasReviews
        ? _reviewSummary.averageRating
        : ((_shopDetails?['rating'] as num?)?.toDouble() ??
            (_product.rating ?? 0.0));
    final int displayReviewCount = hasReviews
        ? _reviewSummary.totalReviews
        : ((_shopDetails?['total_reviews'] as num?)?.toInt() ?? 0);

    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Price (Shopee-style live range narrowed by selected tier, exact once fully selected)
          Builder(
            builder: (_) {
              final (showRange, priceValueText) = _activePriceDisplay;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'RM',
                            style: TextStyle(
                              color: Color(0xFF3B82F6),
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            priceValueText,
                            style: TextStyle(
                              color: const Color(0xFF3B82F6),
                              fontSize: showRange ? 23 : 28,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_product.hasDiscount && !showRange) ...[
                    const SizedBox(width: 8),
                    Text(
                      'RM ${_product.compareAtPrice!.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'product_detail.off_badge'.tr(args: [_product.discountPercent.toString()]),
                        style: const TextStyle(
                          color: Color(0xFFEF4444),
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 10),

          // Badges: SERVICE / PRODUCT, HALAL, FEATURED, STOCK
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildBadge(
                label: _product.isService
                    ? 'product_detail.service_badge'.tr()
                    : 'product_detail.product_badge'.tr(),
                color: _product.isService ? const Color(0xFF8B5CF6) : const Color(0xFF3B82F6),
              ),
              if (_product.isHalal)
                _buildBadge(
                  label: 'product_detail.halal_badge'.tr(),
                  color: const Color(0xFF10B981),
                ),
              if (_product.isFeatured)
                _buildBadge(
                  label: 'product_detail.featured_badge'.tr(),
                  color: const Color(0xFFF59E0B),
                ),
              if (_isActiveOutOfStock)
                _buildBadge(
                  label: 'product_detail.out_of_stock'.tr(),
                  color: const Color(0xFFEF4444),
                )
              else if (_isActiveLowStock)
                _buildBadge(
                  label: 'product_detail.low_stock'.tr(args: [_activeStock.toString()]),
                  color: const Color(0xFFF97316),
                )
              else if (_product.isProduct && _product.trackInventory && _activeStock > 0)
                _buildBadge(
                  label: 'product_detail.stock_available'.tr(args: [_activeStock.toString()]),
                  color: const Color(0xFF10B981),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // Title
          Text(
            _product.name,
            style: TextStyle(
              color: textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 12),

          // Social Proof Row: Real Verified Rating, Reviews Count, and Actual Sold Count
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GestureDetector(
                onTap: _openAllReviews,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const NgamSolidStarIcon(color: Color(0xFFF59E0B), size: 16),
                    const SizedBox(width: 4),
                    Text(
                      displayReviewCount > 0 && displayRating > 0
                          ? displayRating.toStringAsFixed(1)
                          : 'review.new_listing_badge'.tr(),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      displayReviewCount > 0
                          ? 'product_detail.reviews_count_only'
                              .tr(args: [displayReviewCount.toString()])
                          : 'product_detail.no_reviews_yet'.tr(),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 12.5,
                        decoration: displayReviewCount > 0
                            ? TextDecoration.underline
                            : TextDecoration.none,
                      ),
                    ),
                  ],
                ),
              ),
              if (_product.soldCount > 0) ...[
                Container(
                  width: 1,
                  height: 12,
                  color: isDark ? Colors.white24 : Colors.black12,
                ),
                Text(
                  'product_detail.sold_count'
                      .tr(args: [_product.soldCount.toString()]),
                  style: TextStyle(color: textSecondary, fontSize: 12.5),
                ),
              ],
            ],
          ),

          const SizedBox(height: 14),
          Divider(height: 1, color: isDark ? Colors.white12 : Colors.black12),
          const SizedBox(height: 12),

          // Guarantees Row: Verified Merchant, Protected Checkout
          Row(
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedShield01,
                color: Color(0xFF10B981),
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'product_detail.guarantee_verified'.tr(),
                  style: TextStyle(
                    color: textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const HugeIcon(
                icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                color: Color(0xFF3B82F6),
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                'product_detail.guarantee_instant'.tr(),
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBadge({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  // ── Shop Vouchers Row ──────────────────────────────────────────

  Widget _buildVouchersRow(bool isDark, Color textPrimary, Color textSecondary) {
    return _liquidCard(
      isDark: isDark,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const HugeIcon(
            icon: HugeIcons.strokeRoundedTicket02,
            color: Color(0xFFF59E0B),
            size: 20,
          ),
          const SizedBox(width: 10),
          Text(
            'product_detail.vouchers_title'.tr(),
            style: TextStyle(
              color: textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: _vouchers.map((v) {
                  final code = (v['code'] ?? 'PROMO').toString();
                  return Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      code,
                      style: const TextStyle(
                        color: Color(0xFFF59E0B),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          const HugeIcon(icon: HugeIcons.strokeRoundedArrowRight01, color: Colors.grey, size: 20),
        ],
      ),
    );
  }

  // ── Variations / Options Picker (Shopee 1-Tier & 2-Tier) ───────

  Widget _buildVariantChip({
    required String label,
    String? priceTag,
    String? imageUrl,
    required bool isSelected,
    required bool isDisabled,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required VoidCallback? onTap,
    double minWidth = 0,
  }) {
    final hasThumb = imageUrl != null && imageUrl.trim().isNotEmpty;
    return GestureDetector(
      onTap: isDisabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        constraints: minWidth > 0 ? BoxConstraints(minWidth: minWidth) : null,
        padding: EdgeInsets.fromLTRB(
          hasThumb ? 6 : 13,
          hasThumb ? 5 : 8,
          13,
          hasThumb ? 5 : 8,
        ),
        decoration: BoxDecoration(
          color: isDisabled
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.02)
                  : Colors.black.withValues(alpha: 0.02))
              : isSelected
                  ? const Color(0xFF3B82F6).withValues(alpha: 0.16)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.035)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDisabled
                ? (isDark ? Colors.white10 : Colors.black12)
                : isSelected
                    ? const Color(0xFF3B82F6)
                    : (isDark ? Colors.white12 : Colors.black12),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (hasThumb) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Opacity(
                  opacity: isDisabled ? 0.4 : 1.0,
                  child: NgamNetworkImage(
                    imageUrl: imageUrl,
                    width: 26,
                    height: 26,
                    cacheWidth: 160,
                    fit: BoxFit.cover,
                    errorBuilder: (_) => const SizedBox.shrink(),
                  ),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isDisabled
                      ? textSecondary.withValues(alpha: 0.4)
                      : (isSelected ? const Color(0xFF3B82F6) : textPrimary),
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                ),
              ),
            ),
            if (priceTag != null && priceTag.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                priceTag,
                style: TextStyle(
                  color: isDisabled
                      ? textSecondary.withValues(alpha: 0.35)
                      : (isSelected ? const Color(0xFF3B82F6) : textSecondary),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildVariantSelectors({
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
    required int selectedVariantIndex,
    required String? selectedTier1,
    required String? selectedTier2,
    required void Function(int idx) onSelectSingle,
    required void Function(String? t1) onSelectTier1,
    required void Function(String? t2) onSelectTier2,
  }) {
    if (_product.variants.isEmpty) return const SizedBox.shrink();

    if (_isTwoTier) {
      final t1Title = _product.tier1Label.isNotEmpty
          ? _product.tier1Label
          : 'product_detail.tier1_default_label'.tr();
      final t2Title = _product.tier2Label.isNotEmpty
          ? _product.tier2Label
          : 'product_detail.tier2_default_label'.tr();
      final t1Values = _product.tier1Values;
      final t2Values = _product.tier2Values;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tier 1 (e.g. Color)
          Row(
            children: [
              Text(
                '$t1Title:',
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  selectedTier1 ?? 'product_detail.select_tier_hint'.tr(args: [t1Title]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selectedTier1 != null
                        ? const Color(0xFF3B82F6)
                        : const Color(0xFFF59E0B),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: t1Values.map((val) {
              final isSelected = selectedTier1 == val;
              final available = _product.isTierOptionAvailable(
                tier1: val,
                tier2: selectedTier2,
              );
              final thumb = _product.tier1ImageUrl(val);
              return _buildVariantChip(
                label: val,
                imageUrl: thumb,
                isSelected: isSelected,
                isDisabled: !available,
                isDark: isDark,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                onTap: () => onSelectTier1(isSelected ? null : val),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),

          // Tier 2 (e.g. Size)
          Row(
            children: [
              Text(
                '$t2Title:',
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  selectedTier2 ?? 'product_detail.select_tier_hint'.tr(args: [t2Title]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selectedTier2 != null
                        ? const Color(0xFF3B82F6)
                        : const Color(0xFFF59E0B),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: t2Values.map((val) {
              final isSelected = selectedTier2 == val;
              final available = _product.isTierOptionAvailable(
                tier1: selectedTier1,
                tier2: val,
              );
              return _buildVariantChip(
                label: val,
                minWidth: 56,
                isSelected: isSelected,
                isDisabled: !available,
                isDark: isDark,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                onTap: () => onSelectTier2(isSelected ? null : val),
              );
            }).toList(),
          ),
        ],
      );
    }

    // 1-Tier Variants (e.g. 400g / 2kg / 4kg / 10kg)
    final selectedName = (selectedVariantIndex >= 0 &&
            selectedVariantIndex < _product.variants.length)
        ? (_product.variants[selectedVariantIndex]['name'] ?? '').toString()
        : null;
    final headerTitle = _product.tier1Label.isNotEmpty
        ? _product.tier1Label
        : 'product_detail.variations_title'.tr();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                headerTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (selectedName != null && selectedName.isNotEmpty)
              Flexible(
                child: Text(
                  selectedName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF3B82F6),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            else
              Text(
                'product_detail.please_select_variation'.tr(),
                style: const TextStyle(
                  color: Color(0xFFF59E0B),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: List.generate(_product.variants.length, (idx) {
            final v = _product.variants[idx];
            final name = (v['name'] ?? '').toString();
            final effectivePrice = _product.variantEffectivePrice(v);
            final vStock = _product.variantStock(v);
            final vOutOfStock = _product.isProduct &&
                _product.trackInventory &&
                vStock != null &&
                vStock <= 0;
            final isSelected = selectedVariantIndex == idx;
            return _buildVariantChip(
              label: name,
              priceTag: effectivePrice > 0 ? 'RM ${effectivePrice.toStringAsFixed(2)}' : null,
              imageUrl: _product.variantImageUrl(v),
              isSelected: isSelected,
              isDisabled: vOutOfStock,
              isDark: isDark,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
              onTap: () => onSelectSingle(isSelected ? -1 : idx),
            );
          }),
        ),
      ],
    );
  }

  Future<void> _showVariationBottomSheet({required bool buyNow}) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    int tempIdx = _selectedVariantIndex;
    String? tempT1 = _selectedTier1;
    String? tempT2 = _selectedTier2;
    int tempQty = _quantity;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final Map<String, dynamic>? currentVariant = _isTwoTier
                ? _product.findTwoTierVariant(tempT1, tempT2)
                : (tempIdx >= 0 && tempIdx < _product.variants.length
                    ? _product.variants[tempIdx]
                    : null);
            final bool isComplete = currentVariant != null;
            final subset = _isTwoTier
                ? _product.matchingVariants(tier1: tempT1, tier2: tempT2)
                : _product.variants;

            final String priceLabel = currentVariant != null
                ? 'RM ${(_product.variantEffectivePrice(currentVariant) + _selectedModifiersExtraPrice).toStringAsFixed(2)}'
                : _product.formattedRangeForVariants(
                    subset,
                    extraPrice: _selectedModifiersExtraPrice,
                  );

            final int displayStock = currentVariant != null
                ? (_product.variantStock(currentVariant) ?? _product.stock)
                : (_isTwoTier && (tempT1 != null || tempT2 != null)
                    ? _product.totalStockForVariants(subset)
                    : _product.effectiveTotalStock);
            final bool isOut = _product.isProduct && _product.trackInventory && displayStock <= 0;

            String thumbUrl = _product.imageUrl;
            if (currentVariant != null) {
              thumbUrl = _product.variantImageUrl(currentVariant) ?? thumbUrl;
            } else if (_isTwoTier && tempT1 != null) {
              thumbUrl = _product.tier1ImageUrl(tempT1!) ?? thumbUrl;
            }

            final int maxQty = (_product.isProduct && _product.trackInventory)
                ? displayStock.clamp(0, 999)
                : 99;
            if (maxQty > 0 && tempQty > maxQty) tempQty = maxQty;
            if (tempQty < 1) tempQty = 1;

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.84,
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                child: Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1E1E1E).withValues(alpha: 0.94)
                          : Colors.white.withValues(alpha: 0.96),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                      border: Border(
                        top: BorderSide(
                          color: isDark ? Colors.white12 : Colors.black12,
                        ),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Drag handle
                          Center(
                            child: Container(
                              margin: const EdgeInsets.only(top: 10, bottom: 6),
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isDark ? Colors.white24 : Colors.black12,
                                borderRadius: BorderRadius.circular(100),
                              ),
                            ),
                          ),
                          // Header: Thumbnail + Live Price + Live Stock + Close
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 6, 12, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: thumbUrl.isNotEmpty
                                      ? NgamNetworkImage(
                                          imageUrl: thumbUrl,
                                          width: 84,
                                          height: 84,
                                          cacheWidth: 240,
                                          fit: BoxFit.cover,
                                          preserveTransparentCutout: true,
                                          errorBuilder: (_) => Container(
                                            width: 84,
                                            height: 84,
                                            color: isDark ? Colors.white10 : Colors.black12,
                                            child: const HugeIcon(icon: HugeIcons.strokeRoundedImageNotFound01),
                                          ),
                                        )
                                      : Container(
                                          width: 84,
                                          height: 84,
                                          color: isDark ? Colors.white10 : Colors.black12,
                                          child: const HugeIcon(icon: HugeIcons.strokeRoundedPackage),
                                        ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const SizedBox(height: 6),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          priceLabel,
                                          maxLines: 1,
                                          style: const TextStyle(
                                            color: Color(0xFF3B82F6),
                                            fontSize: 22,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      if (_product.isProduct && _product.trackInventory)
                                        Text(
                                          isOut
                                              ? 'product_detail.out_of_stock'.tr()
                                              : 'product_detail.stock_label'
                                                  .tr(args: ['$displayStock']),
                                          style: TextStyle(
                                            color: isOut ? Colors.redAccent : textSecondary,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      if (currentVariant != null) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          (currentVariant['name'] ?? '').toString(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => Navigator.pop(sheetCtx),
                                  icon: HugeIcon(icon: HugeIcons.strokeRoundedCancel01, color: textSecondary),
                                ),
                              ],
                            ),
                          ),
                          Divider(
                            height: 1,
                            color: isDark ? Colors.white10 : Colors.black12,
                          ),
                          // Scrollable Variation Selectors + Quantity
                          Flexible(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildVariantSelectors(
                                    isDark: isDark,
                                    textPrimary: textPrimary,
                                    textSecondary: textSecondary,
                                    selectedVariantIndex: tempIdx,
                                    selectedTier1: tempT1,
                                    selectedTier2: tempT2,
                                    onSelectSingle: (idx) => setSheetState(() => tempIdx = idx),
                                    onSelectTier1: (t1) => setSheetState(() => tempT1 = t1),
                                    onSelectTier2: (t2) => setSheetState(() => tempT2 = t2),
                                  ),
                                  const SizedBox(height: 18),
                                  Divider(
                                    height: 1,
                                    color: isDark ? Colors.white10 : Colors.black12,
                                  ),
                                  const SizedBox(height: 14),
                                  // Quantity Row
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'product_detail.quantity_label'.tr(),
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Container(
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.white.withValues(alpha: 0.06)
                                              : Colors.black.withValues(alpha: 0.04),
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(
                                            color: isDark ? Colors.white12 : Colors.black12,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            HoldRepeatButton(
                                              enabled: tempQty > 1,
                                              onStep: () => setSheetState(() {
                                                if (tempQty > 1) tempQty--;
                                              }),
                                              child: SizedBox(
                                                width: 34,
                                                height: 34,
                                                child: Center(
                                                  child: HugeIcon(icon: HugeIcons.strokeRoundedRemove01,
                                                    size: 16,
                                                    color: tempQty > 1
                                                        ? textPrimary
                                                        : textSecondary.withValues(alpha: 0.35),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            Padding(
                                              padding: const EdgeInsets.symmetric(horizontal: 10),
                                              child: Text(
                                                '$tempQty',
                                                style: TextStyle(
                                                  color: textPrimary,
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                            HoldRepeatButton(
                                              enabled: tempQty < maxQty,
                                              onStep: () => setSheetState(() {
                                                if (tempQty < maxQty) tempQty++;
                                              }),
                                              onDisabledTap: () {
                                                if (_product.isProduct && _product.trackInventory) {
                                                  showGlassToast(
                                                    context,
                                                    'product_detail.max_stock_reached'
                                                        .tr(args: ['$displayStock']),
                                                    isError: true,
                                                  );
                                                }
                                              },
                                              child: SizedBox(
                                                width: 34,
                                                height: 34,
                                                child: Center(
                                                  child: HugeIcon(icon: HugeIcons.strokeRoundedAdd01,
                                                    size: 16,
                                                    color: tempQty < maxQty
                                                        ? textPrimary
                                                        : textSecondary.withValues(alpha: 0.35),
                                                  ),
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
                          ),
                          // Bottom CTA Button
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                            child: SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: ElevatedButton(
                                onPressed: (isComplete && !isOut)
                                    ? () {
                                        setState(() {
                                          _selectedVariantIndex = tempIdx;
                                          _selectedTier1 = tempT1;
                                          _selectedTier2 = tempT2;
                                          _quantity = tempQty;
                                        });
                                        Navigator.pop(sheetCtx);
                                        if (buyNow) {
                                          _onBuyNowPressed();
                                        } else {
                                          _onAddToCartPressed();
                                        }
                                      }
                                    : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF3B82F6),
                                  disabledBackgroundColor: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.08),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: Text(
                                  buyNow
                                      ? 'product_detail.buy_now'.tr()
                                      : 'product_detail.add_to_cart'.tr(),
                                  style: TextStyle(
                                    color: (isComplete && !isOut)
                                        ? Colors.white
                                        : textSecondary.withValues(alpha: 0.5),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVariationsCard(bool isDark, Color textPrimary, Color textSecondary) {
    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_product.variants.isNotEmpty)
            _buildVariantSelectors(
              isDark: isDark,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
              selectedVariantIndex: _selectedVariantIndex,
              selectedTier1: _selectedTier1,
              selectedTier2: _selectedTier2,
              onSelectSingle: (idx) => setState(() {
                _selectedVariantIndex = idx;
                if (_product.isProduct &&
                    _product.trackInventory &&
                    _activeStock > 0 &&
                    _quantity > _activeStock) {
                  _quantity = _activeStock;
                }
              }),
              onSelectTier1: (t1) => setState(() {
                _selectedTier1 = t1;
                if (_product.isProduct &&
                    _product.trackInventory &&
                    _activeStock > 0 &&
                    _quantity > _activeStock) {
                  _quantity = _activeStock;
                }
              }),
              onSelectTier2: (t2) => setState(() {
                _selectedTier2 = t2;
                if (_product.isProduct &&
                    _product.trackInventory &&
                    _activeStock > 0 &&
                    _quantity > _activeStock) {
                  _quantity = _activeStock;
                }
              }),
            ),

          // 2. Modifiers (Multiple Selection: Topping / Add-on)
          if (_product.modifiers.isNotEmpty) ...[
            if (_product.variants.isNotEmpty) const SizedBox(height: 16),
            Text(
              'product_detail.addons_title'.tr(),
              style: TextStyle(
                color: textPrimary,
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(_product.modifiers.length, (idx) {
                final m = _product.modifiers[idx];
                final name = (m['name'] ?? '').toString();
                final price = (m['price'] as num?)?.toDouble() ?? 0.0;
                final isSelected = _selectedModifierIndices.contains(idx);

                return GestureDetector(
                  onTap: () {
                    setState(() {
                      if (isSelected) {
                        _selectedModifierIndices.remove(idx);
                      } else {
                        _selectedModifierIndices.add(idx);
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFF10B981).withValues(alpha: 0.15)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.04)
                              : Colors.black.withValues(alpha: 0.03)),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected
                            ? const Color(0xFF10B981)
                            : (isDark ? Colors.white12 : Colors.black12),
                        width: isSelected ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        HugeIcon(icon: isSelected ? HugeIcons.strokeRoundedCheckmarkCircle02 : HugeIcons.strokeRoundedAddCircle,
                          size: 14,
                          color: isSelected ? const Color(0xFF10B981) : textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          name,
                          style: TextStyle(
                            color: isSelected ? const Color(0xFF10B981) : textPrimary,
                            fontSize: 13,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                          ),
                        ),
                        if (price > 0) ...[
                          const SizedBox(width: 4),
                          Text(
                            '(+RM${price.toStringAsFixed(2)})',
                            style: TextStyle(
                              color: isSelected ? const Color(0xFF10B981) : textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ),
          ],
        ],
      ),
    );
  }

  // ── Quantity & Special Note Card ───────────────────────────────

  Widget _buildQuantityAndNoteCard(bool isDark, Color textPrimary, Color textSecondary) {
    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'product_detail.quantity_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              // Plus Minus Counter
              Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? Colors.white12 : Colors.black12,
                  ),
                ),
                child: Row(
                  children: [
                    HoldRepeatButton(
                      enabled: _quantity > 1,
                      onStep: () => setState(() {
                        if (_quantity > 1) _quantity -= 1;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: HugeIcon(icon: HugeIcons.strokeRoundedRemove01,
                          size: 18,
                          color: _quantity > 1
                              ? textPrimary
                              : textSecondary.withValues(alpha: 0.35),
                        ),
                      ),
                    ),
                    Container(
                      constraints: const BoxConstraints(minWidth: 32),
                      alignment: Alignment.center,
                      child: Text(
                        _quantity.toString(),
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Builder(
                      builder: (_) {
                        final bool canIncrease = _product.isService ||
                            !_product.trackInventory ||
                            _quantity < _activeStock;
                        return HoldRepeatButton(
                          enabled: canIncrease,
                          onStep: () => setState(() {
                            if (_product.isService ||
                                !_product.trackInventory ||
                                _quantity < _activeStock) {
                              _quantity += 1;
                            }
                          }),
                          onDisabledTap: () => showGlassToast(
                            context,
                            'product_detail.max_stock_reached'
                                .tr(args: ['$_activeStock']),
                            isError: true,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: HugeIcon(icon: HugeIcons.strokeRoundedAdd01,
                              size: 18,
                              color: canIncrease
                                  ? textPrimary
                                  : textSecondary.withValues(alpha: 0.35),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Note Field
          TextField(
            controller: _noteCtrl,
            maxLines: 2,
            style: TextStyle(color: textPrimary, fontSize: 13),
            decoration: InputDecoration(
              labelText: 'product_detail.note_label'.tr(),
              labelStyle: TextStyle(color: textSecondary, fontSize: 12),
              hintText: BusinessIndustryHelper.isFnb(
                industry: (_shopDetails?['business_industry'] ??
                        widget.shop['business_industry'])
                    ?.toString(),
                category: _shopCategory,
                shopName: _shopName,
              )
                  ? 'product_detail.note_hint'.tr()
                  : 'product_detail.note_hint_product'.tr(),
              hintStyle: TextStyle(
                color: isDark ? Colors.white30 : Colors.black26,
                fontSize: 12,
              ),
              filled: true,
              fillColor: isDark
                  ? Colors.white.withValues(alpha: 0.03)
                  : Colors.black.withValues(alpha: 0.02),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.white12 : Colors.black12,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: isDark ? Colors.white12 : Colors.black12,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF3B82F6)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Service Highlights Card ────────────────────────────────────

  Widget _buildServiceInfoCard(bool isDark, Color textPrimary, Color textSecondary) {
    String locText = 'product_detail.location_in_store'.tr();
    if (_product.serviceLocation == 'mobile_service') {
      locText = 'product_detail.location_mobile'.tr();
    } else if (_product.serviceLocation == 'online') {
      locText = 'product_detail.location_online'.tr();
    }

    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'product_detail.service_info_title'.tr(),
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              GestureDetector(
                onTap: _openBookingFlow,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFF8B5CF6).withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const HugeIcon(
                        icon: HugeIcons.strokeRoundedCalendar03,
                        color: Color(0xFF8B5CF6),
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'product_detail.book_slot_chip'.tr(),
                        style: const TextStyle(
                          color: Color(0xFF8B5CF6),
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Duration & Location Grid
          Row(
            children: [
              Expanded(
                child: _buildServiceHighlightItem(
                  icon: HugeIcons.strokeRoundedClock01,
                  color: const Color(0xFF3B82F6),
                  title: 'product_detail.duration_label'.tr(),
                  value: 'product_detail.duration_mins'.tr(args: [_product.durationMinutes.toString()]),
                  isDark: isDark,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildServiceHighlightItem(
                  icon: HugeIcons.strokeRoundedLocation01,
                  color: const Color(0xFF10B981),
                  title: 'product_detail.location_label'.tr(),
                  value: locText,
                  isDark: isDark,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildServiceHighlightItem(
                  icon: HugeIcons.strokeRoundedUserGroup,
                  color: const Color(0xFFF59E0B),
                  title: 'product_detail.max_pax_label'.tr(),
                  value: 'product_detail.pax_count'.tr(args: [_product.maxPax.toString()]),
                  isDark: isDark,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildServiceHighlightItem(
                  icon: HugeIcons.strokeRoundedCreditCard,
                  color: const Color(0xFFEC4899),
                  title: 'product_detail.deposit_label'.tr(),
                  value: _product.depositAmount > 0
                      ? 'RM ${_product.depositAmount.toStringAsFixed(2)}'
                      : 'product_detail.no_deposit'.tr(),
                  isDark: isDark,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildServiceHighlightItem({
    required dynamic icon,
    required Color color,
    required String title,
    required String value,
    required bool isDark,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black12,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: HugeIcon(icon: icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: textSecondary, fontSize: 11),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Shop Profile Card ──────────────────────────────────────────

  Widget _buildShopProfileCard(bool isDark, Color textPrimary, Color textSecondary) {
    return _liquidCard(
      isDark: isDark,
      child: Column(
        children: [
          Row(
            children: [
              // Avatar
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: _shopLogo.isNotEmpty
                    ? NgamNetworkImage(
                        imageUrl: _shopLogo,
                        width: 52,
                        height: 52,
                        cacheWidth: 200,
                        fit: BoxFit.cover,
                        errorBuilder: (_) => _buildAvatarFallback(isDark),
                      )
                    : _buildAvatarFallback(isDark),
              ),
              const SizedBox(width: 12),

              // Name + Open Status
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _shopName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: _isStoreOpen
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFEF4444),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _isStoreOpen
                                  ? 'product_detail.store_open_now'.tr()
                                  : 'product_detail.store_closed'.tr(),
                              style: TextStyle(
                                color: _isStoreOpen
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFEF4444),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        if ((_shopTotalProductsCount ?? 0) > 0 || _moreProducts.isNotEmpty) ...[
                          Text('•', style: TextStyle(color: textSecondary, fontSize: 12)),
                          Text(
                            'product_detail.store_products_count'.tr(
                              args: [
                                (_shopTotalProductsCount ?? (_moreProducts.length + 1))
                                    .toString(),
                              ],
                            ),
                            style: TextStyle(color: textSecondary, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),

              // Visit Shop Outlined Button
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF3B82F6),
                  side: const BorderSide(color: Color(0xFF3B82F6)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _openStorefront,
                child: Text(
                  'product_detail.store_visit_btn'.tr(),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarFallback(bool isDark) {
    return Container(
      width: 52,
      height: 52,
      color: const Color(0xFF3B82F6).withValues(alpha: 0.15),
      child: const Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedStore01,
          color: Color(0xFF3B82F6),
          size: 24,
        ),
      ),
    );
  }

  // ── Specifications Card ────────────────────────────────────────

  Widget _buildSpecCard(bool isDark, Color textPrimary, Color textSecondary) {
    final specs = <MapEntry<String, String>>[];
    specs.add(MapEntry('product_detail.spec_type'.tr(), _product.isService ? 'product_detail.spec_type_service'.tr() : 'product_detail.spec_type_product'.tr()));
    if (_product.category.isNotEmpty) {
      specs.add(MapEntry('product_detail.spec_category'.tr(), _product.category));
    }
    if (_product.subCategory.isNotEmpty) {
      specs.add(MapEntry('product_detail.spec_subcategory'.tr(), _product.subCategory));
    }
    if (_product.unit.isNotEmpty && _product.isProduct) {
      specs.add(MapEntry('product_detail.spec_unit'.tr(), _product.unit));
    }
    if (_product.sku.isNotEmpty) {
      specs.add(MapEntry('product_detail.spec_sku'.tr(), _product.sku));
    }
    if (_product.isProduct && _product.trackInventory) {
      specs.add(MapEntry(
        'product_detail.spec_stock'.tr(),
        _activeStock > 0
            ? _activeStock.toString()
            : 'product_detail.out_of_stock'.tr(),
      ));
    }

    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'product_detail.specs_title'.tr(),
            style: TextStyle(
              color: textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: specs.length,
            separatorBuilder: (_, __) => Divider(
              height: 14,
              color: isDark ? Colors.white12 : Colors.black12,
            ),
            itemBuilder: (_, idx) {
              final e = specs[idx];
              return Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: Text(
                      e.key,
                      style: TextStyle(color: textSecondary, fontSize: 13),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      e.value,
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // ── Description Card ───────────────────────────────────────────

  Widget _buildDescriptionCard(bool isDark, Color textPrimary, Color textSecondary) {
    final desc = _product.description.trim().isEmpty
        ? 'product_detail.description_empty'.tr()
        : _product.description.trim();

    return _liquidCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'product_detail.description_title'.tr(),
            style: TextStyle(
              color: textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            desc,
            maxLines: _isDescriptionExpanded ? null : 4,
            overflow: _isDescriptionExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: TextStyle(
              color: isDark ? Colors.white.withValues(alpha: 0.85) : Colors.black87,
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
          if (desc.length > 180) ...[
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () => setState(() => _isDescriptionExpanded = !_isDescriptionExpanded),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _isDescriptionExpanded
                        ? 'product_detail.show_less'.tr()
                        : 'product_detail.read_more'.tr(),
                    style: const TextStyle(
                      color: Color(0xFF3B82F6),
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  HugeIcon(
                    icon: _isDescriptionExpanded
                        ? HugeIcons.strokeRoundedArrowUp01
                        : HugeIcons.strokeRoundedArrowDown01,
                    color: const Color(0xFF3B82F6),
                    size: 18,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Verified Customer Reviews Section (1:1 Stay Details Standard) ──

  Widget _buildReviewsSection(bool isDark, Color textPrimary, Color textSecondary) {
    final bid = _shopId.trim();
    if (bid.isEmpty) return const SizedBox.shrink();
    return PropertyReviewsSection(
      businessId: bid,
      businessName: _shopName,
      shop: _resolvedShopMap,
      accentColor: _product.isService
          ? const Color(0xFF8B5CF6)
          : const Color(0xFF3B82F6),
      maxPreviewReviews: 3,
      onReviewSubmitted: _fetchReviewSummary,
    );
  }

  // ── "More From This Shop" Carousel ─────────────────────────────

  Widget _buildMoreProductsSection(bool isDark, Color textPrimary, Color textSecondary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'product_detail.more_from_shop_title'.tr(),
          style: TextStyle(
            color: textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 190,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: _moreProducts.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, idx) {
              final item = _moreProducts[idx];
              return GestureDetector(
                onTap: () {
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProductDetailScreen(
                        product: item,
                        shop: _resolvedShopMap,
                        tableNumber: widget.tableNumber,
                        promoCode: widget.promoCode,
                        onAddToCart: widget.onAddToCart,
                        onBuyNow: widget.onBuyNow,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 136,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E1E1E)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                        child: item.imageUrl.isNotEmpty
                            ? NgamNetworkImage(
                                imageUrl: item.imageUrl,
                                width: 136,
                                height: 105,
                                cacheWidth: 360,
                                fit: BoxFit.cover,
                                preserveTransparentCutout: true,
                                errorBuilder: (_) => Container(
                                  width: 136,
                                  height: 105,
                                  color: isDark ? Colors.white12 : Colors.black12,
                                  child: const Center(
                                    child: HugeIcon(
                                      icon: HugeIcons.strokeRoundedImage01,
                                      size: 24,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ),
                              )
                            : Container(
                                width: 136,
                                height: 105,
                                color: isDark ? Colors.white12 : Colors.black12,
                                child: const Center(
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedImage01,
                                    size: 24,
                                    color: Colors.grey,
                                  ),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                item.formattedMinPrice,
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Color(0xFF3B82F6),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ── 1:1 Liquid Glass Floating Bottom Action Pill ────────────────
  // Product: [Chat compact] | [Cart tinted pill] [Buy Now gradient pill]
  // Service: [Chat compact] | [Book Now wide gradient pill]

  Widget _buildCompactIconAction({
    required bool isDark,
    required dynamic icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final iconColor = isDark ? Colors.white.withValues(alpha: 0.90) : const Color(0xFF0F172A);
    final labelColor = isDark ? Colors.white.withValues(alpha: 0.68) : const Color(0xFF475569);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: SizedBox(
          width: 54,
          height: 46,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HugeIcon(icon: icon, color: iconColor, size: 19),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: labelColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStickyBottomActionBar(
    bool isDark,
    Color textPrimary, {
    bool isInlineDesktop = false,
  }) {
    final bool isService = _product.isService;

    final Widget actionRow = Row(
      children: [
        // Compact borderless Chat button
        _buildCompactIconAction(
          isDark: isDark,
          icon: HugeIcons.strokeRoundedChatting01,
          label: 'product_detail.bottom_chat'.tr(),
          onTap: _openChat,
        ),

        // Hairline divider
        Container(
          width: 1,
          height: 26,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.08),
        ),

        if (!isService) ...[
          // Secondary tinted pill: Add to Cart
          Expanded(
            flex: 4,
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF007AFF).withValues(alpha: 0.16)
                    : const Color(0xFF007AFF).withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: const Color(0xFF007AFF)
                      .withValues(alpha: isDark ? 0.35 : 0.25),
                  width: 1.0,
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _onAddToCartPressed,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedShoppingCart02,
                        color: isDark
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFF007AFF),
                        size: 17,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'product_detail.bottom_add_to_cart'.tr(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark
                                ? const Color(0xFF93C5FD)
                                : const Color(0xFF007AFF),
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],

        // Primary full-pill gradient CTA: Buy Now / Book Now
        Expanded(
          flex: isService ? 1 : 5,
          child: Container(
            height: 46,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isService
                    ? const [Color(0xFF8B5CF6), Color(0xFF6366F1)]
                    : const [Color(0xFF0A84FF), Color(0xFF2563EB)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: (isService
                          ? const Color(0xFF8B5CF6)
                          : const Color(0xFF0A84FF))
                      .withValues(alpha: isDark ? 0.32 : 0.26),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _onBuyNowPressed,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    HugeIcon(
                      icon: isService
                          ? HugeIcons.strokeRoundedCalendar03
                          : HugeIcons.strokeRoundedFlash,
                      color: Colors.white,
                      size: 17,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        isService
                            ? 'product_detail.bottom_book_now'.tr()
                            : 'product_detail.bottom_buy_now'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (isInlineDesktop) {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: actionRow,
      );
    }

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: GlassContainer(
          useOwnLayer: true,
          quality: GlassQuality.standard,
          shape: const LiquidRoundedSuperellipse(borderRadius: 50.0),
          settings: LiquidGlassSettings(
            thickness: 0.1,
            blur: 2.0,
            glassColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.15),
            lightIntensity: isDark ? 0.3 : 1.0,
            ambientStrength: isDark ? 0.15 : 0.4,
            saturation: 1.0,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(50.0),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.15)
                    : Colors.white.withValues(alpha: 0.4),
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: actionRow,
          ),
        ),
      ),
    );
  }
}
