import 'dart:ui';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../providers/auth_provider.dart';
import '../../widgets/glass_nav_button.dart';

class MyStampCardsScreen extends StatefulWidget {
  const MyStampCardsScreen({super.key});

  @override
  State<MyStampCardsScreen> createState() => _MyStampCardsScreenState();
}

class _MyStampCardsScreenState extends State<MyStampCardsScreen> {
  final _supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _myCards = [];
  bool _isLoading = true;

  static const List<Color> _cardAccents = [
    Color(0xFF6366F1),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFF42A5F5),
    Color(0xFFEC4899),
  ];

  @override
  void initState() {
    super.initState();
    _loadRealStampCards();
  }

  Future<void> _loadRealStampCards() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      if (mounted) {
        setState(() {
          _myCards = [];
          _isLoading = false;
        });
      }
      return;
    }

    try {
      final rows = await _supabase
          .from('customer_loyalty_cards')
          .select('id, business_id, current_stamps, last_stamped_at, created_at')
          .eq('user_id', user.id)
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 6));

      final cardRows = List<Map<String, dynamic>>.from(rows as List);
      if (cardRows.isEmpty) {
        if (mounted) {
          setState(() {
            _myCards = [];
            _isLoading = false;
          });
        }
        return;
      }

      final bizIds = cardRows
          .map((r) => r['business_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      final Map<String, String> bizNames = {};
      final Map<String, Map<String, dynamic>> bizSettings = {};
      final Map<String, Map<String, dynamic>> progByBiz = {};

      if (bizIds.isNotEmpty) {
        await Future.wait([
          _supabase
              .from('businesses')
              .select('id, business_name')
              .inFilter('id', bizIds)
              .timeout(const Duration(seconds: 5))
              .then((res) {
                for (final b in (res as List)) {
                  final id = b['id']?.toString() ?? '';
                  final name = b['business_name']?.toString().trim() ?? '';
                  if (id.isNotEmpty && name.isNotEmpty) bizNames[id] = name;
                }
              })
              .catchError((_) {}),
          _supabase
              .from('business_settings')
              .select('business_id, operating_hours')
              .inFilter('business_id', bizIds)
              .timeout(const Duration(seconds: 5))
              .then((res) {
                for (final s in (res as List)) {
                  final bid = s['business_id']?.toString() ?? '';
                  if (bid.isNotEmpty && s['operating_hours'] is Map) {
                    bizSettings[bid] = Map<String, dynamic>.from(s['operating_hours'] as Map);
                  }
                }
              })
              .catchError((_) {}),
          _supabase
              .from('loyalty_programs')
              .select('business_id, title, stamps_required, reward_description')
              .inFilter('business_id', bizIds)
              .timeout(const Duration(seconds: 5))
              .then((res) {
                for (final p in (res as List)) {
                  final bid = p['business_id']?.toString() ?? '';
                  if (bid.isNotEmpty) {
                    progByBiz[bid] = Map<String, dynamic>.from(p as Map);
                  }
                }
              })
              .catchError((_) {}),
        ]);
      }

      final List<Map<String, dynamic>> mapped = [];
      for (int i = 0; i < cardRows.length; i++) {
        final r = cardRows[i];
        final bid = r['business_id']?.toString() ?? '';
        final settings = bizSettings[bid];
        final mode = settings?['membership_mode']?.toString();
        // Hanya papar kedai yang mengaktifkan mod Kad Cop (stamps) pada skrin Kad Cop Digital Saya
        if (settings != null && settings['enable_membership'] == false) continue;
        if (mode != null && mode != 'stamps') continue;
        if (mode == null && !progByBiz.containsKey(bid)) continue;

        final prog = progByBiz[bid];
        final totalStamps = ((prog?['stamps_required'] as num?)?.toInt() ?? 5).clamp(1, 20);
        final currentStamps = ((r['current_stamps'] as num?)?.toInt() ?? 0).clamp(0, totalStamps);
        mapped.add({
          'id': r['id']?.toString() ?? '$i',
          'businessId': bid,
          'shopName': bizNames[bid] ?? 'Ngam',
          'programTitle': (prog?['title']?.toString().trim().isNotEmpty == true)
              ? prog!['title'].toString().trim()
              : 'stamp.default_program'.tr(),
          'totalStamps': totalStamps,
          'currentStamps': currentStamps,
          'rewardTitle': (prog?['reward_description']?.toString().trim().isNotEmpty == true)
              ? prog!['reward_description'].toString().trim()
              : 'stamp.default_reward'.tr(),
          'accentColor': _cardAccents[mapped.length % _cardAccents.length],
        });
      }

      if (mounted) {
        setState(() {
          _myCards = mapped;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[MyStampCardsScreen] load error: $e');
      if (mounted) {
        setState(() {
          _myCards = [];
          _isLoading = false;
        });
      }
    }
  }

  void _showCustomerQrSheet(String phone, String name) {
    final userId = _supabase.auth.currentUser?.id ?? '';
    final qrPayload = phone.isNotEmpty ? phone : (userId.isNotEmpty ? userId : 'NGAM');
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.25),
      builder: (ctx) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
              decoration: BoxDecoration(
                color: const Color(0xFF0C0C0C).withValues(alpha: 0.40),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 1.0),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'stamp.show_to_cashier'.tr(),
                    style: GoogleFonts.outfit(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'stamp.cashier_scan_desc'.tr(),
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: QrImageView(
                      data: qrPayload,
                      size: 156,
                      version: QrVersions.auto,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (phone.isNotEmpty)
                    Text(
                      phone,
                      style: GoogleFonts.outfit(
                        color: const Color(0xFF42A5F5),
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                  Text(
                    name.isNotEmpty ? name : 'stamp.ngam_customer'.tr(),
                    style: const TextStyle(color: Colors.white70, fontSize: 13.5),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = Provider.of<AuthProvider>(context).user;
    final phone = (user?.userPhone ?? '').trim();
    final rawName = (user?.userName ?? '').trim();
    final name = rawName.isNotEmpty ? rawName : 'stamp.loyal_customer'.tr();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        GlassNavButton.safeNavBack(context, fallbackRoute: '/tab/profile');
      },
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF0C0C0C) : const Color(0xFFF8FAFC),
        body: SafeArea(
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: _loadRealStampCards,
                color: const Color(0xFF42A5F5),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 68, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPassIdBanner(phone, name),
                      const SizedBox(height: 20),
                      Text(
                        'stamp.active_cards'.tr(args: [_myCards.length.toString()]),
                        style: GoogleFonts.outfit(
                          color: isDark ? Colors.white : Colors.black87,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 48),
                          child: Center(
                            child: CircularProgressIndicator(color: Color(0xFF42A5F5)),
                          ),
                        )
                      else if (_myCards.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                          ),
                          child: Column(
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedGift,
                                color: isDark ? Colors.white30 : Colors.black26,
                                size: 36,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'stamp.empty'.tr(),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: isDark ? Colors.white60 : Colors.black54,
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ..._myCards.map((card) => _buildStampCardItem(card, isDark)),
                    ],
                  ),
                ),
              ),
              FloatingTopBar(
                isDark: isDark,
                title: 'stamp.my_stamps'.tr(),
                fallbackRoute: '/tab/profile',
                actions: [
                  GlassNavButton(
                    icon: HugeIcons.strokeRoundedQrCode,
                    iconColor: const Color(0xFF42A5F5),
                    tooltip: 'stamp.show_my_qr'.tr(),
                    isDark: isDark,
                    size: 42,
                    iconSize: 22,
                    onTap: () => _showCustomerQrSheet(phone, name),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPassIdBanner(String phone, String name) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1D3461), Color(0xFF11182E)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2563EB).withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const HugeIcon(icon: HugeIcons.strokeRoundedCheckmarkBadge01, color: Color(0xFF67E8F9), size: 14),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'stamp.loyalty_pass'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          color: const Color(0xFF67E8F9),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  name,
                  style: GoogleFonts.outfit(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    phone,
                    style: const TextStyle(color: Colors.white60, fontSize: 12.5, fontFamily: 'monospace'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: () => _showCustomerQrSheet(phone, name),
            child: Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const HugeIcon(icon: HugeIcons.strokeRoundedQrCode, color: Color(0xFF0F172A), size: 22),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStampCardItem(Map<String, dynamic> card, bool isDark) {
    final int total = card['totalStamps'] as int;
    final int current = card['currentStamps'] as int;
    final bool isReady = current >= total;
    final Color accent = card['accentColor'] as Color;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isReady
              ? const Color(0xFF10B981).withValues(alpha: 0.7)
              : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black12),
          width: isReady ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card['shopName'] as String,
                      style: GoogleFonts.outfit(
                        color: isDark ? Colors.white : Colors.black87,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      card['programTitle'] as String,
                      style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isReady)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF10B981)),
                  ),
                  child: Text(
                    'stamp.ready_to_redeem'.tr(),
                    style: const TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.w900),
                  ),
                )
              else
                Text(
                  'stamp.stamps_progress'.tr(args: [current.toString(), total.toString()]),
                  style: GoogleFonts.outfit(
                    color: isDark ? Colors.white70 : Colors.black54,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Stamp circles (Wrap prevents overflow on narrow screens)
          Center(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: List.generate(total, (index) {
                final isStamped = index < current;
                final isRewardSlot = index == total - 1;

                return Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: isStamped
                        ? (isRewardSlot ? const Color(0xFFF59E0B) : accent)
                        : (isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF1F5F9)),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isStamped ? Colors.white : (isDark ? Colors.white24 : Colors.black12),
                      width: 1.5,
                    ),
                  ),
                  child: Center(
                    child: isStamped
                        ? HugeIcon(
                            icon: isRewardSlot ? HugeIcons.strokeRoundedGift : HugeIcons.strokeRoundedTick01,
                            color: Colors.white,
                            size: 17,
                          )
                        : Text(
                            '${index + 1}',
                            style: TextStyle(
                              color: isDark ? Colors.white38 : Colors.black38,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 16),

          // Reward description bar
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isReady
                  ? const Color(0xFF10B981).withValues(alpha: 0.15)
                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedGift,
                  color: isReady ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isReady
                        ? 'stamp.congrats_redeem'.tr(args: [card['rewardTitle'].toString()])
                        : 'stamp.reward'.tr(args: [card['rewardTitle'].toString()]),
                    style: TextStyle(
                      color: isReady ? const Color(0xFF10B981) : (isDark ? Colors.white70 : Colors.black87),
                      fontSize: 12,
                      fontWeight: isReady ? FontWeight.bold : FontWeight.w600,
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
}
