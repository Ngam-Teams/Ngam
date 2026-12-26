import 'package:easy_localization/easy_localization.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'bookings_view.dart'; //  Make sure this points to your Bookings checkout screen!
import '../../widgets/glass_toast.dart';
import '../../widgets/glass_nav_button.dart';
import '../../widgets/ngam_network_image.dart';
import '../../services/saved_service.dart';
// Make sure this matches your Auth Screen file name!

class ShopDetailScreen extends StatelessWidget {
  final Map<String, dynamic> shop;

  const ShopDetailScreen({super.key, required this.shop});

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final String shopName = shop["name"] ?? "Unknown Shop";
    final String category = (shop["business_industry"] ?? shop["category"] ?? "SERVICE").toString();
    final String rating = shop["rating"]?.toString() ?? "0.0";
    final String reviews = shop["reviews"]?.toString() ?? "0";
    final String imgUrl = shop["image"] ?? "https://images.unsplash.com/photo-1517248135467-4c7edcad34c4?q=80&w=400";
    final String address = (shop["address"] ?? shop["location_address"] ?? '').toString().trim();
    final String hours = (shop["operating_hours"] ?? shop["hours"] ?? '').toString().trim();
    final String description = (shop["description"] ?? shop["about"] ?? '').toString().trim();
    final List<dynamic>? serviceList = shop["services"];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        safeNavBack(context, fallbackRoute: '/customer-home');
      },
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
        body: Stack(
        children: [
          // --- 1. HERO BACKGROUND IMAGE ---
          Positioned(
            top: 0, left: 0, right: 0,
            height: MediaQuery.sizeOf(context).height * 0.45,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NgamNetworkImage(
                  imageUrl: imgUrl,
                  fit: BoxFit.cover,
                  cacheWidth: 960,
                ),
                // Gradient fade to blend image into the background
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.4),
                        Colors.transparent,
                        isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // --- 2. MAIN SCROLLABLE CONTENT ---
          SafeArea(
            bottom: false,
            child: Stack(
              children: [
                CustomScrollView(
                  physics: const BouncingScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: MediaQuery.sizeOf(context).height * 0.15 + 56,
                          left: 20, right: 20, bottom: 120, // Space for bottom button
                        ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        //  MAIN INFO GLASS CARD
                        _buildGlassCard(
                          isDark: isDark,
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(category, style: const TextStyle(color: Colors.blue, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
                                  Row(
                                    children: [
                                      const HugeIcon(icon: HugeIcons.strokeRoundedStar, color: Colors.amber, size: 16),
                                      const SizedBox(width: 4),
                                      Text(rating, style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 14, fontWeight: FontWeight.bold)),
                                      Text(" ($reviews)", style: TextStyle(color: isDark ? Colors.white54 : Colors.black54, fontSize: 12)),
                                    ],
                                  )
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(shopName, style: TextStyle(color: isDark ? Colors.white : Colors.black, fontSize: 28, fontWeight: FontWeight.w900, height: 1.1)),
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  HugeIcon(icon: HugeIcons.strokeRoundedLocation01, color: isDark ? Colors.white54 : Colors.black54, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      address.isNotEmpty ? address : 'shop.default_address'.tr(),
                                      style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, fontSize: 14),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  HugeIcon(icon: HugeIcons.strokeRoundedTime02, color: isDark ? Colors.white54 : Colors.black54, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      hours.isNotEmpty ? hours : 'shop.default_hours'.tr(),
                                      style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, fontSize: 14),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 24),
                        Text("booking.about".tr(), style: TextStyle(color: isDark ? Colors.white : Colors.black, fontSize: 20, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 12),
                        Text(
                          description.isNotEmpty ? description : 'shop.default_about'.tr(),
                          style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 15, height: 1.5),
                        ),

                        const SizedBox(height: 24),
                        Text("booking.services_available".tr(), style: TextStyle(color: isDark ? Colors.white : Colors.black, fontSize: 20, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 12),

                        //  SERVICES TAGS
                        if (serviceList != null)
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: serviceList.map((service) => _buildGlassCard(
                              isDark: isDark,
                              radius: 12,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              child: Text(service.toString(), style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
                            )).toList(),
                          )
                      ],
                    ),
                  ),
                ),
              ],
            ),
                Positioned(
                  top: 12,
                  left: 16,
                  right: 16,
                  child: Container(
                    color: Colors.transparent, // Explicitly transparent parent container
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        GlassNavButton.back(
                          context: context,
                          isDark: isDark,
                          fallbackRoute: '/customer-home',
                          size: 44,
                          iconSize: 20,
                        ),
                        ValueListenableBuilder<List<Map<String, dynamic>>>(
                          valueListenable: SavedService.savedShopsNotifier,
                          builder: (context, _, __) {
                            final String shopId = (shop['id'] ?? shop['shopId'] ?? '').toString();
                            final bool isSaved = SavedService.isShopSaved(shopId);
                            return GlassNavButton(
                              icon: isSaved ? Icons.bookmark_rounded : HugeIcons.strokeRoundedBookmark02,
                              iconColor: isSaved ? const Color(0xFFFBBF24) : null,
                              isDark: isDark,
                              size: 44,
                              iconSize: 20,
                              onTap: () async {
                                final nowSaved = await SavedService.toggleSaveShop(shop);
                                if (context.mounted) {
                                  showGlassToast(
                                    context,
                                    nowSaved
                                        ? 'saved.shop_saved'.tr()
                                        : 'saved.shop_removed'.tr(),
                                    icon: HugeIcons.strokeRoundedBookmark02,
                                  );
                                }
                              },
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // --- 3. STICKY BOTTOM BUTTON ---
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: Container(
              padding: EdgeInsets.only(
                left: 24, right: 24, top: 16,
                bottom: MediaQuery.of(context).padding.bottom + 16,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7),
                    (isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF2F2F7)).withValues(alpha: 0.0),
                  ],
                ),
              ),
              child: GestureDetector(
                onTap: () {
                  //  THE AUTH GUARD LOGIC
                  if (Supabase.instance.client.auth.currentUser != null) {
                    //  USER IS LOGGED IN: Proceed to checkout!
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => BookingsView(
                          shopId: shop["id"].toString(),
                          shopName: shopName,
                          category: category,
                          shopImage: imgUrl,
                        ),
                      ),
                    );
                  } else {
                    //  USER IS GUEST: Block them and send to Auth Screen
                    showGlassToast(
                        context,
                        "Please sign in or register to make a booking.",
                        isError: true
                    );

                    Navigator.pushNamed(context, '/login');
                  }
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    color: Colors.blue,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(color: Colors.blue.withValues(alpha: 0.4), blurRadius: 20, offset: const Offset(0, 8)),
                    ],
                  ),
                  child: Center(
                    child: Text("booking.book_now".tr(), style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1.0)),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  // --- UI HELPERS ---

  Widget _buildGlassCard({required bool isDark, required Widget child, EdgeInsetsGeometry? padding, double radius = 22}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(radius),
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
      child: child,
    );
  }
}