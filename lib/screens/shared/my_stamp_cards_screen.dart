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
import '../../widgets/ngam_network_image.dart';
import '../explore/business_store_view.dart';
import 'voucher_screen.dart';

class MyStampCardsScreen extends StatefulWidget {
  const MyStampCardsScreen({super.key});

  @override
  State<MyStampCardsScreen> createState() => _MyStampCardsScreenState();
}

class _MyStampCardsScreenState extends State<MyStampCardsScreen> {
  final _supabase = Supabase.instance.client;
  final TextEditingController _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _myCards = [];
  bool _isLoading = true;
  String _selectedFilter = 'all'; // 'all' | 'stamps' | 'points' | 'member_only'
  String _searchQuery = '';
  bool _showSearchBar = false;

  // Ngam-tuned accents for stamp cards
  static const List<Color> _stampAccents = [
    Color(0xFF42A5F5), // Ngam Blue
    Color(0xFF6366F1), // Indigo
    Color(0xFF10B981), // Emerald
    Color(0xFFEC4899), // Rose
  ];

  // Gold/Amber palette for Points cards
  static const Color _pointsGold = Color(0xFFD97706);
  static const Color _pointsAmber = Color(0xFFF59E0B);

  // Obsidian/Platinum palette for Member Club VIP cards
  static const Color _vipObsidian = Color(0xFF14161A);
  static const Color _vipObsidianElevated = Color(0xFF1F2228);
  static const Color _vipObsidianBorder = Color(0xFF323640);
  static const Color _vipPlatinum = Color(0xFFE6E8ED);
  static const Color _vipPlatinumMuted = Color(0xFF9BA1AE);
  static const Color _vipPlatinumPill = Color(0xFF2A2E37);

  @override
  void initState() {
    super.initState();
    _loadMembershipCards();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Returns empty string for placeholder/invalid phone values like 'N/A', 'null', '-'
  static String _sanitizePhone(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    if (lower == 'n/a' ||
        lower == 'na' ||
        lower == 'null' ||
        lower == 'none' ||
        lower == '-' ||
        lower == 'undefined') {
      return '';
    }
    return trimmed;
  }

  static String _buildUniversalMemberId(String userId) {
    final clean = userId.replaceAll('-', '').trim().toUpperCase();
    if (clean.length >= 8) {
      return 'NGM-${clean.substring(0, 8)}';
    }
    if (clean.isNotEmpty) {
      return 'NGM-$clean';
    }
    return 'NGM-MEMBER';
  }

  List<Map<String, dynamic>> get _filteredCards {
    final q = _searchQuery.trim().toLowerCase();
    return _myCards.where((c) {
      if (_selectedFilter != 'all' && c['mode'] != _selectedFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final shopName = (c['shopName']?.toString() ?? '').toLowerCase();
        final programTitle = (c['programTitle']?.toString() ?? '').toLowerCase();
        final bizType = (c['businessType']?.toString() ?? '').toLowerCase();
        if (!shopName.contains(q) && !programTitle.contains(q) && !bizType.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  Future<void> _loadMembershipCards() async {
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
          .select('*')
          .eq('user_id', user.id)
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 7));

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

      final Map<String, Map<String, dynamic>> bizById = {};
      final Map<String, Map<String, dynamic>> bizSettings = {};
      final Map<String, Map<String, dynamic>> progByBiz = {};
      final Map<String, int> activeVouchersByBiz = {};

      if (bizIds.isNotEmpty) {
        await Future.wait([
          _supabase
              .from('businesses')
              .select('id, business_name, logo_url, cover_image_url, business_type, address, rating')
              .inFilter('id', bizIds)
              .timeout(const Duration(seconds: 5))
              .then((res) {
                for (final b in (res as List)) {
                  final id = b['id']?.toString() ?? '';
                  if (id.isNotEmpty) {
                    bizById[id] = Map<String, dynamic>.from(b as Map);
                  }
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
              .select('business_id, title, stamps_required, total_stamps, reward_description, reward_title')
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
          _supabase
              .from('vouchers')
              .select('business_id')
              .inFilter('business_id', bizIds)
              .eq('is_active', true)
              .timeout(const Duration(seconds: 5))
              .then((res) {
                for (final v in (res as List)) {
                  final bid = v['business_id']?.toString() ?? '';
                  if (bid.isNotEmpty) {
                    activeVouchersByBiz[bid] = (activeVouchersByBiz[bid] ?? 0) + 1;
                  }
                }
              })
              .catchError((_) {}),
        ]);
      }

      final List<Map<String, dynamic>> mapped = [];
      int stampColorIdx = 0;

      for (int i = 0; i < cardRows.length; i++) {
        final r = cardRows[i];
        final bid = r['business_id']?.toString() ?? '';
        if (bid.isEmpty) continue;

        final settings = bizSettings[bid];
        if (settings != null && settings['enable_membership'] == false) continue;

        final rawMode = settings?['membership_mode']?.toString().trim();
        final String mode;
        if (rawMode == 'stamps' || rawMode == 'points' || rawMode == 'member_only') {
          mode = rawMode!;
        } else {
          mode = progByBiz.containsKey(bid) ? 'stamps' : 'member_only';
        }

        final biz = bizById[bid] ?? const <String, dynamic>{};
        final shopName = (biz['business_name']?.toString().trim().isNotEmpty == true)
            ? biz['business_name'].toString().trim()
            : 'Ngam';
        final logoUrl = (biz['logo_url']?.toString().trim() ?? '');
        final coverUrl = (biz['cover_image_url']?.toString().trim() ?? '');
        final businessType = (biz['business_type']?.toString().trim() ?? '');
        final address = (biz['address']?.toString().trim() ?? '');
        final rating = (biz['rating'] as num?)?.toDouble() ?? 0.0;

        final prog = progByBiz[bid];
        final rawTotalStamps = (prog?['stamps_required'] as num?)?.toInt() ??
            (prog?['total_stamps'] as num?)?.toInt() ??
            (r['total_stamps_required'] as num?)?.toInt() ??
            5;
        final totalStamps = rawTotalStamps.clamp(1, 20);
        final currentStamps = ((r['current_stamps'] as num?)?.toInt() ?? 0).clamp(0, totalStamps);

        final rawReward = (prog?['reward_description']?.toString().trim().isNotEmpty == true)
            ? prog!['reward_description'].toString().trim()
            : ((prog?['reward_title']?.toString().trim().isNotEmpty == true)
                ? prog!['reward_title'].toString().trim()
                : 'stamp.default_reward'.tr());

        final rawProgramTitle = (prog?['title']?.toString().trim().isNotEmpty == true)
            ? prog!['title'].toString().trim()
            : 'stamp.default_program'.tr();

        final pointsBalance = ((r['points_balance'] as num?)?.toInt() ??
                (r['points'] as num?)?.toInt() ??
                0)
            .clamp(0, 9999999);
        final pointsPerRm = ((settings?['points_per_rm'] as num?)?.toInt() ?? 1).clamp(1, 100);
        final pointsRedeemRate = ((settings?['points_redeem_rate'] as num?)?.toInt() ?? 20).clamp(1, 1000);
        final minRedeemPts = (pointsRedeemRate * 5).clamp(20, 5000);

        final cardId = r['id']?.toString() ?? '$i';
        final rawCode = (r['member_code']?.toString().trim() ?? '');
        final memberCode = rawCode.isNotEmpty
            ? rawCode
            : 'NGM-${cardId.replaceAll('-', '').toUpperCase().padRight(6, '0').substring(0, 6)}';

        final tier = (r['tier']?.toString().trim().isNotEmpty == true)
            ? r['tier'].toString().trim()
            : 'Member';
        final totalVisits = ((r['total_visits'] as num?)?.toInt() ??
                (r['visits'] as num?)?.toInt() ??
                0)
            .clamp(0, 99999);
        final createdAtStr = r['created_at']?.toString();
        DateTime? joinedAt;
        if (createdAtStr != null && createdAtStr.isNotEmpty) {
          joinedAt = DateTime.tryParse(createdAtStr);
        }

        final accent = mode == 'stamps'
            ? _stampAccents[stampColorIdx++ % _stampAccents.length]
            : (mode == 'points' ? _pointsGold : _vipPlatinum);

        mapped.add({
          'id': cardId,
          'businessId': bid,
          'mode': mode,
          'shopName': shopName,
          'logoUrl': logoUrl,
          'coverUrl': coverUrl,
          'businessType': businessType,
          'address': address,
          'rating': rating,
          'programTitle': rawProgramTitle,
          'totalStamps': totalStamps,
          'currentStamps': currentStamps,
          'rewardTitle': rawReward,
          'pointsBalance': pointsBalance,
          'pointsPerRm': pointsPerRm,
          'pointsRedeemRate': pointsRedeemRate,
          'minRedeemPts': minRedeemPts,
          'memberCode': memberCode,
          'tier': tier,
          'totalVisits': totalVisits,
          'joinedAt': joinedAt,
          'activeVoucherCount': activeVouchersByBiz[bid] ?? 0,
          'accentColor': accent,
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

  void _openStore(Map<String, dynamic> card) {
    final bid = card['businessId']?.toString() ?? '';
    if (bid.isEmpty) return;
    final logoUrl = card['logoUrl']?.toString() ?? '';
    final coverUrl = card['coverUrl']?.toString() ?? '';
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BusinessStoreView(
          shop: {
            'id': bid,
            'business_id': bid,
            'name': card['shopName'],
            'business_name': card['shopName'],
            'category': card['businessType'],
            'business_industry': card['businessType'],
            'logo_url': logoUrl,
            'image': coverUrl.isNotEmpty ? coverUrl : logoUrl,
            'address': card['address'],
            'location': card['address'],
            'rating': card['rating'],
          },
        ),
      ),
    );
  }

  void _openVouchers() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const VoucherScreen()),
    );
  }

  void _showEnlargedQrModal({
    required String name,
    required String memberId,
    required String phone,
    required String qrPayload,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cleanPhone = _sanitizePhone(phone);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 28),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF14161A).withValues(alpha: 0.96)
                    : Colors.white.withValues(alpha: 0.98),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.black.withValues(alpha: 0.08),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black12,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'membership.qr_scan_counter'.tr(),
                                style: TextStyle(
                                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        GestureDetector(
                          onTap: () => Navigator.pop(ctx),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : const Color(0xFFF1F5F9),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isDark ? Colors.white12 : Colors.black12,
                              ),
                            ),
                            child: Center(
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedCancel01,
                                color: isDark ? Colors.white70 : const Color(0xFF334155),
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: isDark ? Colors.white24 : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: QrImageView(
                        data: qrPayload,
                        size: 220,
                        version: QrVersions.auto,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      memberId,
                      style: GoogleFonts.jetBrainsMono(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                    if (cleanPhone.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        cleanPhone,
                        style: GoogleFonts.outfit(
                          color: const Color(0xFF42A5F5),
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF42A5F5),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        child: Text(
                          'membership.done'.tr(),
                          style: GoogleFonts.outfit(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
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
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = Provider.of<AuthProvider>(context).user;
    final userId = _supabase.auth.currentUser?.id ?? '';
    final cleanPhone = _sanitizePhone(user?.userPhone);
    final rawName = (user?.userName ?? '').trim();
    final name = rawName.isNotEmpty ? rawName : 'stamp.loyal_customer'.tr();
    final memberId = _buildUniversalMemberId(userId);
    final qrPayload = userId.isNotEmpty
        ? 'NGAM-USER:$userId'
        : (cleanPhone.isNotEmpty ? cleanPhone : memberId);

    final visibleCards = _filteredCards;
    final countLabel = visibleCards.length == 1
        ? 'membership.active_count_one'.tr()
        : 'membership.active_count'.tr(args: [visibleCards.length.toString()]);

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
                onRefresh: _loadMembershipCards,
                color: const Color(0xFF42A5F5),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(18, 68, 18, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Single Big Universal Customer Member QR Pass at top
                      _buildUniversalQrPassCard(
                        isDark: isDark,
                        name: name,
                        memberId: memberId,
                        phone: cleanPhone,
                        qrPayload: qrPayload,
                      ),
                      const SizedBox(height: 18),

                      // 2. Collapsible Search Store Input (toggled via top search button or always accessible)
                      if (_showSearchBar) ...[
                        _buildSearchField(isDark),
                        const SizedBox(height: 12),
                      ],

                      // 3. Filter Chips + Active Count row (no duplicate "Memberships" title!)
                      Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  _buildFilterChip('all', 'membership.filter_all'.tr(), isDark),
                                  const SizedBox(width: 8),
                                  _buildFilterChip('stamps', 'membership.filter_stamps'.tr(), isDark),
                                  const SizedBox(width: 8),
                                  _buildFilterChip('points', 'membership.filter_points'.tr(), isDark),
                                  const SizedBox(width: 8),
                                  _buildFilterChip(
                                    'member_only',
                                    'membership.filter_member_only'.tr(),
                                    isDark,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            countLabel,
                            style: TextStyle(
                              color: isDark ? Colors.white54 : const Color(0xFF64748B),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 56),
                          child: Center(
                            child: CircularProgressIndicator(color: Color(0xFF42A5F5)),
                          ),
                        )
                      else if (visibleCards.isEmpty)
                        _buildEmptyState(isDark)
                      else
                        ...visibleCards.map((card) {
                          final mode = card['mode'] as String;
                          if (mode == 'points') {
                            return _buildPointsCardItem(card, isDark);
                          }
                          if (mode == 'member_only') {
                            return _buildMemberClubCardItem(card);
                          }
                          return _buildStampCardItem(card, isDark);
                        }),
                    ],
                  ),
                ),
              ),
              FloatingTopBar(
                isDark: isDark,
                title: 'membership.title'.tr(),
                fallbackRoute: '/tab/profile',
                actions: [
                  GlassNavButton(
                    icon: _showSearchBar
                        ? HugeIcons.strokeRoundedCancel01
                        : HugeIcons.strokeRoundedSearch01,
                    iconColor: _showSearchBar
                        ? const Color(0xFF42A5F5)
                        : (isDark ? Colors.white : const Color(0xFF0F172A)),
                    tooltip: 'membership.search_hint'.tr(),
                    isDark: isDark,
                    size: 42,
                    iconSize: 20,
                    onTap: () {
                      setState(() {
                        _showSearchBar = !_showSearchBar;
                        if (!_showSearchBar) {
                          _searchCtrl.clear();
                          _searchQuery = '';
                        }
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Large always-visible Universal Ngam Member QR Pass card at top of screen
  Widget _buildUniversalQrPassCard({
    required bool isDark,
    required String name,
    required String memberId,
    required String phone,
    required String qrPayload,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF1A2233), Color(0xFF11141C)]
              : const [Color(0xFF0F172A), Color(0xFF1E293B)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2563EB).withValues(alpha: isDark ? 0.18 : 0.16),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          // Top row: badge + user name
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const HugeIcon(
                          icon: HugeIcons.strokeRoundedCheckmarkBadge01,
                          color: Color(0xFF42A5F5),
                          size: 14,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'membership.universal_pass_badge'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(
                              color: const Color(0xFF60A5FA),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                ),
                child: Text(
                  memberId,
                  style: GoogleFonts.jetBrainsMono(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Big scannable QR right on screen
          GestureDetector(
            onTap: () => _showEnlargedQrModal(
              name: name,
              memberId: memberId,
              phone: phone,
              qrPayload: qrPayload,
            ),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: QrImageView(
                data: qrPayload,
                size: 172,
                version: QrVersions.auto,
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (phone.isNotEmpty) ...[
            Text(
              phone,
              style: GoogleFonts.outfit(
                color: const Color(0xFF60A5FA),
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 4),
          ],

          Text(
            'membership.universal_pass_desc'.tr(),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF181A20) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE2E8F0),
        ),
      ),
      child: TextField(
        controller: _searchCtrl,
        autofocus: true,
        onChanged: (val) => setState(() => _searchQuery = val),
        style: TextStyle(
          color: isDark ? Colors.white : const Color(0xFF0F172A),
          fontSize: 14,
        ),
        decoration: InputDecoration(
          hintText: 'membership.search_hint'.tr(),
          hintStyle: TextStyle(
            color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            fontSize: 13.5,
          ),
          prefixIcon: Padding(
            padding: const EdgeInsets.all(12),
            child: HugeIcon(
              icon: HugeIcons.strokeRoundedSearch01,
              color: isDark ? Colors.white54 : const Color(0xFF64748B),
              size: 18,
            ),
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                    size: 17,
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildFilterChip(String value, String label, bool isDark) {
    final selected = _selectedFilter == value;
    final bgColor = selected
        ? (isDark ? const Color(0xFF42A5F5) : const Color(0xFF0F172A))
        : (isDark ? const Color(0xFF1A1C22) : Colors.white);
    final textColor = selected
        ? Colors.white
        : (isDark ? Colors.white70 : const Color(0xFF475569));
    final borderColor = selected
        ? Colors.transparent
        : (isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE2E8F0));

    return GestureDetector(
      onTap: () {
        if (_selectedFilter == value) return;
        setState(() => _selectedFilter = value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: borderColor, width: 1),
        ),
        child: Text(
          label,
          style: GoogleFonts.outfit(
            color: textColor,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final isFiltered = _selectedFilter != 'all' && _myCards.isNotEmpty;
    final message = hasSearch
        ? 'membership.empty_search'.tr(args: [_searchQuery.trim()])
        : (isFiltered ? 'membership.empty_filtered'.tr() : 'membership.empty_all'.tr());

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 22),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF181A20) : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: const Color(0xFF42A5F5).withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: HugeIcon(
                icon: hasSearch
                    ? HugeIcons.strokeRoundedSearch01
                    : HugeIcons.strokeRoundedLoyaltyCard,
                color: const Color(0xFF42A5F5),
                size: 26,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isDark ? Colors.white60 : const Color(0xFF64748B),
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// Shared 44x44 store logo thumbnail with fallback icon
  Widget _buildStoreAvatar({
    required String logoUrl,
    required Color bgColor,
    required Color iconColor,
    required List<List<dynamic>> fallbackIcon,
    Color? borderColor,
  }) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: borderColor != null ? Border.all(color: borderColor, width: 1) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: logoUrl.isNotEmpty
          ? NgamNetworkImage(
              imageUrl: logoUrl,
              width: 44,
              height: 44,
              cacheWidth: 160,
              fit: BoxFit.cover,
              errorBuilder: (_) => Center(
                child: HugeIcon(icon: fallbackIcon, color: iconColor, size: 22),
              ),
            )
          : Center(
              child: HugeIcon(icon: fallbackIcon, color: iconColor, size: 22),
            ),
    );
  }

  /// Clean full-width "Buka Kedai" pill button (single QR is now at top)
  Widget _buildOpenStoreButton({
    required bool isDark,
    required VoidCallback onTap,
    bool forceVipSurface = false,
  }) {
    final bg = forceVipSurface
        ? _vipPlatinum
        : (isDark ? const Color(0xFF22252D) : const Color(0xFFF8FAFC));
    final border = forceVipSurface
        ? Colors.transparent
        : (isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE2E8F0));
    final fg = forceVipSurface
        ? _vipObsidian
        : (isDark ? Colors.white : const Color(0xFF0F172A));

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: double.infinity,
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedStore01,
                color: fg,
                size: 17,
              ),
              const SizedBox(width: 7),
              Text(
                'membership.open_store'.tr(),
                style: GoogleFonts.outfit(
                  color: fg,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. KAD COP DIGITAL (stamps)
  // ===========================================================================
  Widget _buildStampCardItem(Map<String, dynamic> card, bool isDark) {
    final int total = card['totalStamps'] as int;
    final int current = card['currentStamps'] as int;
    final int remaining = (total - current).clamp(0, total);
    final bool isReady = current >= total;
    final Color accent = card['accentColor'] as Color;
    final Color effectiveAccent = isReady ? const Color(0xFF10B981) : accent;

    final cardBg = isDark ? const Color(0xFF181A20) : Colors.white;
    final cardBorder = isReady
        ? const Color(0xFF10B981).withValues(alpha: 0.65)
        : (isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0));
    final tintBg = effectiveAccent.withValues(alpha: isDark ? 0.10 : 0.07);
    final tintBorder = effectiveAccent.withValues(alpha: isDark ? 0.28 : 0.24);
    final barBg = isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC);

    final progressText = 'stamp.stamps_progress'.tr(args: [current.toString(), total.toString()]);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cardBorder, width: isReady ? 1.5 : 1.0),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.035),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStoreAvatar(
                logoUrl: card['logoUrl'] as String,
                bgColor: effectiveAccent,
                iconColor: Colors.white,
                fallbackIcon: HugeIcons.strokeRoundedGift,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card['shopName'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      card['programTitle'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: tintBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: tintBorder),
                ),
                child: Text(
                  isReady ? 'stamp.ready_to_redeem'.tr() : progressText,
                  style: GoogleFonts.outfit(
                    color: effectiveAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tintBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: tintBorder),
            ),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: total,
              itemBuilder: (_, index) {
                final isStamped = index < current;
                final isRewardSlot = index == total - 1;

                if (isStamped) {
                  return Container(
                    decoration: BoxDecoration(
                      color: isRewardSlot ? const Color(0xFF10B981) : effectiveAccent,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: isRewardSlot
                            ? HugeIcons.strokeRoundedGift
                            : HugeIcons.strokeRoundedTick01,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  );
                }

                if (isRewardSlot) {
                  return Container(
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF181A20) : Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: effectiveAccent, width: 1.5),
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedGift,
                        color: effectiveAccent,
                        size: 18,
                      ),
                    ),
                  );
                }

                return Container(
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF181A20) : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: effectiveAccent.withValues(alpha: isDark ? 0.35 : 0.30),
                      width: 1.2,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '${index + 1}',
                      style: GoogleFonts.outfit(
                        color: effectiveAccent.withValues(alpha: 0.85),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isReady
                  ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.10)
                  : barBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isReady
                    ? const Color(0xFF10B981).withValues(alpha: 0.35)
                    : (isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE2E8F0)),
              ),
            ),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedGift,
                  color: effectiveAccent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    card['rewardTitle'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  isReady
                      ? 'stamp.ready_to_redeem'.tr()
                      : 'membership.more_stamps_left'.tr(args: [remaining.toString()]),
                  style: TextStyle(
                    color: isReady
                        ? const Color(0xFF10B981)
                        : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                    fontSize: 12,
                    fontWeight: isReady ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          _buildOpenStoreButton(
            isDark: isDark,
            onTap: () => _openStore(card),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 2. KAD MATA GANJARAN (points) — Tema Amber/Gold
  // ===========================================================================
  Widget _buildPointsCardItem(Map<String, dynamic> card, bool isDark) {
    final int points = card['pointsBalance'] as int;
    final int pointsPerRm = card['pointsPerRm'] as int;
    final int redeemRate = card['pointsRedeemRate'] as int;
    final int minRedeemPts = card['minRedeemPts'] as int;
    final double estRm = points / redeemRate;
    final double progress = (points / minRedeemPts).clamp(0.0, 1.0);
    final int pct = (progress * 100).round();
    final bool canRedeem = points >= minRedeemPts;

    final cardBg = isDark ? const Color(0xFF181A20) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0);
    final goldTintBg = isDark
        ? _pointsAmber.withValues(alpha: 0.10)
        : const Color(0xFFFFFBEB);
    final goldSoftBg = isDark
        ? _pointsAmber.withValues(alpha: 0.18)
        : const Color(0xFFFEF3C7);
    final goldBorder = isDark
        ? _pointsAmber.withValues(alpha: 0.30)
        : const Color(0xFFFDE68A);
    final goldInk = isDark ? const Color(0xFFFDE68A) : const Color(0xFF451A03);
    final goldMuted = isDark
        ? const Color(0xFFFCD34D).withValues(alpha: 0.8)
        : const Color(0xFF78350F);
    final barBg = isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC);

    final subtitleText = (card['businessType'] as String).isNotEmpty
        ? card['businessType'] as String
        : 'membership.store_points_program'.tr();
    final pointsText = 'membership.points_unit'.tr(args: [points.toString()]);
    final rmText = 'membership.points_est_rm'.tr(args: [estRm.toStringAsFixed(2)]);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cardBorder),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.035),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStoreAvatar(
                logoUrl: card['logoUrl'] as String,
                bgColor: _pointsGold,
                iconColor: Colors.white,
                fallbackIcon: HugeIcons.strokeRoundedCoins01,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card['shopName'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: goldSoftBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: goldBorder),
                ),
                child: Text(
                  'membership.points_badge'.tr(),
                  style: GoogleFonts.outfit(
                    color: goldInk,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: goldTintBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: goldBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      pointsText,
                      style: GoogleFonts.outfit(
                        color: goldInk,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      rmText,
                      style: GoogleFonts.outfit(
                        color: goldMuted,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 9,
                    backgroundColor: goldSoftBg,
                    valueColor: const AlwaysStoppedAnimation<Color>(_pointsAmber),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        canRedeem
                            ? 'membership.points_ready'.tr()
                            : 'membership.points_min_progress'.tr(
                                args: [points.toString(), minRedeemPts.toString()],
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: goldMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$pct%',
                      style: GoogleFonts.outfit(
                        color: goldInk,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: barBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFE2E8F0),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'membership.points_rate'.tr(
                      args: [pointsPerRm.toString(), redeemRate.toString()],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCoins01,
                  color: _pointsAmber,
                  size: 18,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          _buildOpenStoreButton(
            isDark: isDark,
            onTap: () => _openStore(card),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 3. PAS KELAB AHLI (member_only) — Tema Obsidian/Platinum VIP
  // ===========================================================================
  Widget _buildMemberClubCardItem(Map<String, dynamic> card) {
    final String tier = card['tier'] as String;
    final bool isVip = tier.toLowerCase().contains('vip');
    final String tierLabel = isVip ? tier : 'membership.verified_member'.tr();
    final int visits = card['totalVisits'] as int;
    final int voucherCount = card['activeVoucherCount'] as int;
    final DateTime? joinedAt = card['joinedAt'] as DateTime?;
    final String joinedLabel = joinedAt != null
        ? 'membership.member_since'.tr(args: [DateFormat('MMM yyyy').format(joinedAt)])
        : 'stamp.default_program'.tr();
    final String visitsText = 'membership.visits_count'.tr(args: [visits.toString()]);
    final String voucherCta = voucherCount > 0
        ? 'membership.view_member_vouchers_count'.tr(args: [voucherCount.toString()])
        : 'membership.view_member_vouchers'.tr();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _vipObsidian,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _vipObsidianBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildStoreAvatar(
                logoUrl: card['logoUrl'] as String,
                bgColor: _vipObsidianElevated,
                iconColor: _vipPlatinum,
                fallbackIcon: HugeIcons.strokeRoundedLoyaltyCard,
                borderColor: _vipObsidianBorder,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card['shopName'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: _vipPlatinum,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      joinedLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _vipPlatinumMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _vipPlatinumPill,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _vipObsidianBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedCheckmarkBadge01,
                      color: isVip ? const Color(0xFFF59E0B) : const Color(0xFF42A5F5),
                      size: 13,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tierLabel.toUpperCase(),
                      style: GoogleFonts.outfit(
                        color: _vipPlatinum,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: _vipObsidianElevated,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _vipObsidianBorder),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'membership.member_id_label'.tr(),
                          style: const TextStyle(
                            color: _vipPlatinumMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          card['memberCode'] as String,
                          style: GoogleFonts.jetBrainsMono(
                            color: _vipPlatinum,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'membership.visits_label'.tr(),
                          style: const TextStyle(
                            color: _vipPlatinumMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          visitsText,
                          style: GoogleFonts.outfit(
                            color: _vipPlatinum,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: _vipObsidianBorder),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedTicket01,
                      color: _vipPlatinum,
                      size: 17,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'membership.member_perk_default'.tr(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFF3F4F6),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Material(
            color: _vipObsidianElevated,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: _openVouchers,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _vipObsidianBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        voucherCta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          color: _vipPlatinum,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowRight01,
                      color: _vipPlatinum,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          _buildOpenStoreButton(
            isDark: true,
            forceVipSurface: true,
            onTap: () => _openStore(card),
          ),
        ],
      ),
    );
  }
}
