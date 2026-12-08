import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Perkhidmatan keahlian (membership) kedai pelanggan menggunakan jadual `customer_loyalty_cards`.
class StoreMembershipService {
  static final _supabase = Supabase.instance.client;
  static String? lastError;

  /// Semak sama ada pengguna semasa sudah menjadi ahli kedai [businessId].
  static Future<bool> isMember(String businessId) async {
    final user = _supabase.auth.currentUser;
    if (user == null || businessId.trim().isEmpty) return false;
    try {
      final rows = await _supabase
          .from('customer_loyalty_cards')
          .select('id')
          .eq('business_id', businessId.trim())
          .eq('user_id', user.id)
          .limit(1)
          .timeout(const Duration(seconds: 6));
      return (rows as List).isNotEmpty;
    } catch (e) {
      debugPrint('[StoreMembershipService] isMember error: $e');
      return false;
    }
  }

  /// Daftar pengguna semasa sebagai ahli kedai [businessId] secara 1-klik.
  /// Mengembalikan `true` jika berjaya (atau sudah pun menjadi ahli).
  static Future<bool> joinMembership({
    required String businessId,
    String? businessName,
  }) async {
    lastError = null;
    final user = _supabase.auth.currentUser;
    if (user == null || businessId.trim().isEmpty) {
      lastError = 'Sila log masuk terlebih dahulu.';
      return false;
    }

    final cleanBizId = businessId.trim();

    // 1. Cuba guna RPC SECURITY DEFINER (paling kalis ralat RLS & constraint)
    try {
      await _supabase.rpc(
        'join_store_membership',
        params: {'p_business_id': cleanBizId},
      ).timeout(const Duration(seconds: 8));
      return true;
    } catch (rpcErr) {
      debugPrint('[StoreMembershipService] RPC fallback ($rpcErr), trying direct insert...');
    }

    // 2. Fallback: direct insert jika RPC belum dipasang
    try {
      final already = await isMember(cleanBizId);
      if (already) return true;

      String customerName = (user.userMetadata?['full_name'] ??
              user.userMetadata?['name'] ??
              user.email?.split('@').first ??
              'Pelanggan Ngam')
          .toString()
          .trim();
      String customerPhone = (user.userMetadata?['phone'] ?? '').toString().trim();

      try {
        final profile = await _supabase
            .from('users')
            .select('user_name, user_phone')
            .eq('id', user.id)
            .maybeSingle()
            .timeout(const Duration(seconds: 4));
        if (profile != null) {
          final dbName = (profile['user_name'] ?? '').toString().trim();
          final dbPhone = (profile['user_phone'] ?? '').toString().trim();
          if (dbName.isNotEmpty) customerName = dbName;
          if (dbPhone.isNotEmpty) customerPhone = dbPhone;
        }
      } catch (_) {}

      String? programId;
      int totalStampsRequired = 5;
      try {
        final prog = await _supabase
            .from('loyalty_programs')
            .select('id, stamps_required')
            .eq('business_id', cleanBizId)
            .limit(1)
            .maybeSingle()
            .timeout(const Duration(seconds: 4));
        if (prog != null) {
          programId = prog['id']?.toString();
          totalStampsRequired = (prog['stamps_required'] as num?)?.toInt() ?? 5;
        }
      } catch (_) {}

      await _supabase.from('customer_loyalty_cards').insert({
        if (programId != null && programId.isNotEmpty) 'program_id': programId,
        'business_id': cleanBizId,
        'user_id': user.id,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'current_stamps': 0,
        'total_stamps_required': totalStampsRequired,
      }).timeout(const Duration(seconds: 8));

      return true;
    } catch (e) {
      debugPrint('[StoreMembershipService] joinMembership error: $e');
      lastError = e.toString();
      return false;
    }
  }
}
