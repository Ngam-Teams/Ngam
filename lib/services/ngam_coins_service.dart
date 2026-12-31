import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Immutable calculation result for checkout Ngam Coins redemption.
class NgamCoinsCalculation {
  final int availableCoins;
  final int maxAllowedCoins;
  final int redeemableCoins;
  final double discountRm;
  final bool isCappedByPolicy;

  const NgamCoinsCalculation({
    required this.availableCoins,
    required this.maxAllowedCoins,
    required this.redeemableCoins,
    required this.discountRm,
    required this.isCappedByPolicy,
  });

  bool get canRedeem => redeemableCoins > 0 && discountRm > 0;
}

/// Ngam Coins loyalty wallet service (Shopee Coins-style).
///
/// Conversion & safety policy:
/// - 100 Ngam Coins = RM 1.00 (1 Coin = RM 0.01)
/// - Earn rate: RM 1 spent = 1 Coin (1% cashback)
/// - Checkout redemption cap: max 10% of order subtotal AND capped at 500 Coins (RM 5.00)
/// - Server-authoritative via Supabase SECURITY DEFINER RPCs with graceful local fallback.
class NgamCoinsService {
  static const int coinsPerRm = 100;
  static const int earnCoinsPerRm = 1;
  static const double maxRedemptionPercent = 0.10;
  static const int maxRedemptionCoinsPerOrder = 500;
  static const int expiryDays = 180;

  // Shares the legacy balance key so existing earned points carry over seamlessly.
  static const String _balanceKey = 'ngam_points_balance_v1';
  static const String _earnedKey = 'ngam_coins_lifetime_earned_v1';
  static const String _spentKey = 'ngam_coins_lifetime_spent_v1';
  static const String _txCacheKey = 'ngam_coins_tx_history_v1';

  static final ValueNotifier<int> balanceNotifier = ValueNotifier<int>(0);
  static final ValueNotifier<int> lifetimeEarnedNotifier = ValueNotifier<int>(0);
  static final ValueNotifier<int> lifetimeSpentNotifier = ValueNotifier<int>(0);
  static final ValueNotifier<List<Map<String, dynamic>>> transactionsNotifier =
      ValueNotifier<List<Map<String, dynamic>>>([]);
  static final ValueNotifier<bool> isLoadingNotifier = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> serverSyncedNotifier = ValueNotifier<bool>(false);

  static bool _initialized = false;
  static String? _lastSyncedUserId;
  static void Function(int balance)? _onBalanceChangedHook;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Optional callback used by [EreceiptService] to mirror balance updates
  /// without introducing a circular import.
  static void registerBalanceMirror(void Function(int balance) listener) {
    _onBalanceChangedHook = listener;
  }

  static void _setBalance(int value) {
    final safe = math.max(0, value);
    balanceNotifier.value = safe;
    _onBalanceChangedHook?.call(safe);
  }

  /// Convert Ngam Coins integer to RM value (100 Coins = RM 1.00).
  static double coinsToRm(int coins) {
    if (coins <= 0) return 0.0;
    return double.parse((coins / coinsPerRm).toStringAsFixed(2));
  }

  /// Compute coins earned for a paid order/booking/receipt amount.
  static int computeEarnedCoins(double totalAmountRm, {int maxPerTx = 500}) {
    if (totalAmountRm <= 0) return 0;
    final raw = math.max(1, (totalAmountRm * earnCoinsPerRm).floor());
    return math.min(raw, maxPerTx);
  }

  /// Compute how many Ngam Coins can be redeemed on a checkout order/booking.
  ///
  /// Enforces:
  /// 1. Max 10% of [orderSubtotal]
  /// 2. Max 500 Coins (RM 5.00) per checkout
  /// 3. Never exceeds [payableAfterVoucher] (no negative totals)
  static NgamCoinsCalculation calculateCheckoutRedemption({
    required int availableCoins,
    required double orderSubtotal,
    double? payableAfterVoucher,
  }) {
    if (availableCoins <= 0 || orderSubtotal <= 0) {
      return NgamCoinsCalculation(
        availableCoins: math.max(0, availableCoins),
        maxAllowedCoins: 0,
        redeemableCoins: 0,
        discountRm: 0.0,
        isCappedByPolicy: false,
      );
    }

    final int maxByPct =
        ((orderSubtotal * coinsPerRm * maxRedemptionPercent) + 1e-9).floor();
    final int maxPolicy = math.min(maxByPct, maxRedemptionCoinsPerOrder);
    final double remainingRm = payableAfterVoucher ?? orderSubtotal;
    final int maxByPayable =
        math.max(0, ((remainingRm * coinsPerRm) + 1e-9).floor());
    final int maxAllowed = math.max(0, math.min(maxPolicy, maxByPayable));
    final int redeemable = math.min(availableCoins, maxAllowed);
    final double discountRm = coinsToRm(redeemable);

    return NgamCoinsCalculation(
      availableCoins: availableCoins,
      maxAllowedCoins: maxAllowed,
      redeemableCoins: redeemable,
      discountRm: discountRm,
      isCappedByPolicy: availableCoins > maxPolicy && maxPolicy > 0,
    );
  }

  static SupabaseClient? _tryClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  static String? _validUuid(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return _uuidPattern.hasMatch(trimmed) ? trimmed : null;
  }

  static bool _isMissingRpcError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('pgrst202') ||
        msg.contains('42883') ||
        msg.contains('could not find the function') ||
        msg.contains('does not exist');
  }

  static Future<void> init({bool forceRefresh = false}) async {
    if (!_initialized) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedBalance = prefs.getInt(_balanceKey) ?? 0;
        final cachedEarned = prefs.getInt(_earnedKey) ?? cachedBalance;
        final cachedSpent = prefs.getInt(_spentKey) ?? 0;
        _setBalance(cachedBalance);
        lifetimeEarnedNotifier.value = math.max(cachedEarned, cachedBalance);
        lifetimeSpentNotifier.value = math.max(0, cachedSpent);

        final rawTx = prefs.getString(_txCacheKey);
        if (rawTx != null && rawTx.isNotEmpty) {
          final decoded = jsonDecode(rawTx);
          if (decoded is List) {
            transactionsNotifier.value =
                decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          }
        }
        _initialized = true;
      } catch (e) {
        debugPrint('[NgamCoinsService] init cache error: $e');
      }
    }

    final client = _tryClient();
    final uid = client?.auth.currentUser?.id;
    if (uid != null && (forceRefresh || _lastSyncedUserId != uid)) {
      await refreshFromServer();
    } else if (uid == null && _lastSyncedUserId != null) {
      _lastSyncedUserId = null;
      serverSyncedNotifier.value = false;
    }
  }

  /// Sync live balance and coin transaction history from Supabase.
  static Future<void> refreshFromServer({int limit = 50}) async {
    final client = _tryClient();
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      serverSyncedNotifier.value = false;
      return;
    }

    isLoadingNotifier.value = true;
    try {
      final res = await client.rpc(
        'get_my_coin_wallet',
        params: {'p_limit': limit},
      );

      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final serverBalance = (map['balance'] as num?)?.toInt() ?? 0;
        final serverEarned = (map['lifetime_earned'] as num?)?.toInt() ?? 0;
        final serverSpent = (map['lifetime_spent'] as num?)?.toInt() ?? 0;
        final rawList = map['transactions'];
        final txList = rawList is List
            ? rawList.map((e) => Map<String, dynamic>.from(e as Map)).toList()
            : <Map<String, dynamic>>[];

        _setBalance(serverBalance);
        lifetimeEarnedNotifier.value = serverEarned;
        lifetimeSpentNotifier.value = serverSpent;
        transactionsNotifier.value = txList;
        _lastSyncedUserId = user.id;
        serverSyncedNotifier.value = true;
        await _persistLocal();
      }
    } catch (e) {
      if (!_isMissingRpcError(e)) {
        debugPrint('[NgamCoinsService] refreshFromServer warning: $e');
      }
      serverSyncedNotifier.value = false;
    } finally {
      isLoadingNotifier.value = false;
    }
  }

  /// Credit coins for a paid order, booking, or claimed e-receipt.
  /// Idempotent by [referenceKey].
  static Future<Map<String, dynamic>> earnFromReceipt({
    required String referenceKey,
    required double amountRm,
    String source = 'receipt',
    String? orderId,
    String? bookingId,
    String? businessId,
    String? title,
    String? description,
  }) async {
    await init();
    final client = _tryClient();
    final user = client?.auth.currentUser;

    if (client != null && user != null) {
      try {
        final res = await client.rpc(
          'earn_ngam_coins_from_receipt',
          params: {
            'p_reference_key': referenceKey,
            'p_amount_rm': double.parse(amountRm.toStringAsFixed(2)),
            'p_source': source,
            'p_order_id': _validUuid(orderId),
            'p_booking_id': _validUuid(bookingId),
            'p_business_id': _validUuid(businessId),
            'p_title': title,
            'p_description': description,
          },
        );
        if (res is Map) {
          final map = Map<String, dynamic>.from(res);
          final earned = (map['coins_earned'] as num?)?.toInt() ?? 0;
          final newBalance = (map['balance'] as num?)?.toInt() ?? balanceNotifier.value;
          final already = map['already_claimed'] == true;
          _setBalance(newBalance);
          if (!already && earned > 0) {
            lifetimeEarnedNotifier.value = lifetimeEarnedNotifier.value + earned;
            _prependLocalTx({
              'id': referenceKey,
              'type': source == 'booking'
                  ? 'earn_booking'
                  : (source == 'online' || source == 'order' ? 'earn_order' : 'earn_receipt'),
              'amount': earned,
              'balance_after': newBalance,
              'rm_value': coinsToRm(earned),
              'reference_key': referenceKey,
              'title': title ?? 'Ngam Coins',
              'description': description,
              'created_at': DateTime.now().toIso8601String(),
            });
          }
          serverSyncedNotifier.value = true;
          await _persistLocal();
          return {
            'alreadyClaimed': already,
            'coinsEarned': earned,
            'balance': newBalance,
          };
        }
      } catch (e) {
        if (!_isMissingRpcError(e)) {
          debugPrint('[NgamCoinsService] earnFromReceipt RPC warning: $e');
          return {
            'alreadyClaimed': false,
            'coinsEarned': 0,
            'balance': balanceNotifier.value,
            'error': e.toString(),
          };
        }
      }
    }

    // Graceful local fallback (offline / before migration applied)
    final existing = transactionsNotifier.value
        .where((tx) => tx['reference_key']?.toString() == referenceKey)
        .toList();
    if (existing.isNotEmpty) {
      return {
        'alreadyClaimed': true,
        'coinsEarned': (existing.first['amount'] as num?)?.toInt() ?? 0,
        'balance': balanceNotifier.value,
      };
    }

    final earned = computeEarnedCoins(
      amountRm,
      maxPerTx: (orderId != null || bookingId != null) ? 500 : 50,
    );
    if (earned <= 0) {
      return {
        'alreadyClaimed': false,
        'coinsEarned': 0,
        'balance': balanceNotifier.value,
      };
    }

    final nextBalance = balanceNotifier.value + earned;
    _setBalance(nextBalance);
    lifetimeEarnedNotifier.value = lifetimeEarnedNotifier.value + earned;
    _prependLocalTx({
      'id': referenceKey,
      'type': source == 'booking'
          ? 'earn_booking'
          : (source == 'online' || source == 'order' ? 'earn_order' : 'earn_receipt'),
      'amount': earned,
      'balance_after': nextBalance,
      'rm_value': coinsToRm(earned),
      'reference_key': referenceKey,
      'title': title ?? 'Ngam Coins',
      'description': description,
      'created_at': DateTime.now().toIso8601String(),
    });
    await _persistLocal();

    return {
      'alreadyClaimed': false,
      'coinsEarned': earned,
      'balance': nextBalance,
    };
  }

  /// Redeem Ngam Coins atomically during checkout.
  static Future<Map<String, dynamic>> redeemForCheckout({
    required String referenceKey,
    required int coinsToUse,
    required double subtotalRm,
    String? orderId,
    String? bookingId,
    String? businessId,
    String? title,
  }) async {
    await init();
    if (coinsToUse <= 0 || subtotalRm <= 0) {
      return {
        'redeemed': false,
        'coinsUsed': 0,
        'discountRm': 0.0,
        'balance': balanceNotifier.value,
      };
    }

    final client = _tryClient();
    final user = client?.auth.currentUser;
    if (client != null && user != null) {
      try {
        final res = await client.rpc(
          'redeem_ngam_coins_for_checkout',
          params: {
            'p_reference_key': referenceKey,
            'p_coins_to_use': coinsToUse,
            'p_subtotal_rm': double.parse(subtotalRm.toStringAsFixed(2)),
            'p_order_id': _validUuid(orderId),
            'p_booking_id': _validUuid(bookingId),
            'p_business_id': _validUuid(businessId),
            'p_title': title,
          },
        );
        if (res is Map) {
          final map = Map<String, dynamic>.from(res);
          final used = (map['coins_used'] as num?)?.toInt() ?? 0;
          final discount = (map['discount_rm'] as num?)?.toDouble() ?? coinsToRm(used);
          final nextBalance = (map['balance'] as num?)?.toInt() ?? balanceNotifier.value;
          final already = map['already_redeemed'] == true;
          _setBalance(nextBalance);
          if (!already && used > 0) {
            lifetimeSpentNotifier.value = lifetimeSpentNotifier.value + used;
            _prependLocalTx({
              'id': referenceKey,
              'type': 'redeem_checkout',
              'amount': -used,
              'balance_after': nextBalance,
              'rm_value': discount,
              'reference_key': referenceKey,
              'title': title ?? 'Checkout',
              'description': '-RM ${discount.toStringAsFixed(2)}',
              'created_at': DateTime.now().toIso8601String(),
            });
          }
          serverSyncedNotifier.value = true;
          await _persistLocal();
          return {
            'redeemed': used > 0,
            'alreadyRedeemed': already,
            'coinsUsed': used,
            'discountRm': discount,
            'balance': nextBalance,
          };
        }
      } catch (e) {
        if (!_isMissingRpcError(e)) {
          debugPrint('[NgamCoinsService] redeemForCheckout RPC error: $e');
          return {
            'redeemed': false,
            'coinsUsed': 0,
            'discountRm': 0.0,
            'balance': balanceNotifier.value,
            'error': e.toString(),
          };
        }
      }
    }

    // Graceful local fallback (before SQL migration is applied)
    final calc = calculateCheckoutRedemption(
      availableCoins: balanceNotifier.value,
      orderSubtotal: subtotalRm,
    );
    final actualCoins = math.min(coinsToUse, calc.redeemableCoins);
    if (actualCoins <= 0) {
      return {
        'redeemed': false,
        'coinsUsed': 0,
        'discountRm': 0.0,
        'balance': balanceNotifier.value,
      };
    }

    final discount = coinsToRm(actualCoins);
    final nextBalance = math.max(0, balanceNotifier.value - actualCoins);
    _setBalance(nextBalance);
    lifetimeSpentNotifier.value = lifetimeSpentNotifier.value + actualCoins;
    _prependLocalTx({
      'id': referenceKey,
      'type': 'redeem_checkout',
      'amount': -actualCoins,
      'balance_after': nextBalance,
      'rm_value': discount,
      'reference_key': referenceKey,
      'title': title ?? 'Checkout',
      'description': '-RM ${discount.toStringAsFixed(2)}',
      'created_at': DateTime.now().toIso8601String(),
    });
    await _persistLocal();

    return {
      'redeemed': true,
      'coinsUsed': actualCoins,
      'discountRm': discount,
      'balance': nextBalance,
    };
  }

  /// Refund coins if a checkout order/booking is cancelled before completion.
  static Future<void> refundForCheckout({
    required String referenceKey,
    String reason = 'Order cancelled',
  }) async {
    await init();
    final client = _tryClient();
    final user = client?.auth.currentUser;
    if (client != null && user != null) {
      try {
        final res = await client.rpc(
          'refund_ngam_coins_for_checkout',
          params: {
            'p_reference_key': referenceKey,
            'p_reason': reason,
          },
        );
        if (res is Map) {
          final nextBalance = (res['balance'] as num?)?.toInt();
          if (nextBalance != null) {
            _setBalance(nextBalance);
            await refreshFromServer();
          }
          return;
        }
      } catch (e) {
        if (!_isMissingRpcError(e)) {
          debugPrint('[NgamCoinsService] refundForCheckout RPC warning: $e');
          return;
        }
      }
    }

    // Local fallback refund
    final refundKey = 'refund:$referenceKey';
    final alreadyRefunded = transactionsNotifier.value
        .any((tx) => tx['reference_key']?.toString() == refundKey);
    if (alreadyRefunded) return;

    final match = transactionsNotifier.value
        .where((tx) => tx['reference_key']?.toString() == referenceKey)
        .toList();
    if (match.isEmpty) return;

    final spent = ((match.first['amount'] as num?)?.toInt() ?? 0).abs();
    if (spent <= 0) return;

    final nextBalance = balanceNotifier.value + spent;
    _setBalance(nextBalance);
    lifetimeSpentNotifier.value = math.max(0, lifetimeSpentNotifier.value - spent);
    _prependLocalTx({
      'id': refundKey,
      'type': 'refund_checkout',
      'amount': spent,
      'balance_after': nextBalance,
      'rm_value': coinsToRm(spent),
      'reference_key': refundKey,
      'title': 'Ngam Coins Refund',
      'description': reason,
      'created_at': DateTime.now().toIso8601String(),
    });
    await _persistLocal();
  }

  static void _prependLocalTx(Map<String, dynamic> tx) {
    final refKey = tx['reference_key']?.toString();
    final current = List<Map<String, dynamic>>.from(transactionsNotifier.value);
    if (refKey != null && refKey.isNotEmpty) {
      current.removeWhere((item) => item['reference_key']?.toString() == refKey);
    }
    current.insert(0, tx);
    if (current.length > 60) {
      current.removeRange(60, current.length);
    }
    transactionsNotifier.value = current;
  }

  static Future<void> _persistLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_balanceKey, balanceNotifier.value);
      await prefs.setInt(_earnedKey, lifetimeEarnedNotifier.value);
      await prefs.setInt(_spentKey, lifetimeSpentNotifier.value);
      await prefs.setString(_txCacheKey, jsonEncode(transactionsNotifier.value));
    } catch (e) {
      debugPrint('[NgamCoinsService] persistLocal warning: $e');
    }
  }
}
