import 'package:flutter_test/flutter_test.dart';
import 'package:ngam/services/ngam_coins_service.dart';

void main() {
  group('NgamCoinsService conversion & earn rate', () {
    test('converts 100 Coins to RM 1.00 accurately', () {
      expect(NgamCoinsService.coinsToRm(0), 0.0);
      expect(NgamCoinsService.coinsToRm(-10), 0.0);
      expect(NgamCoinsService.coinsToRm(1), 0.01);
      expect(NgamCoinsService.coinsToRm(100), 1.0);
      expect(NgamCoinsService.coinsToRm(250), 2.5);
      expect(NgamCoinsService.coinsToRm(500), 5.0);
    });

    test('earns 1 Coin per RM 1 spent with safe cap', () {
      expect(NgamCoinsService.computeEarnedCoins(0), 0);
      expect(NgamCoinsService.computeEarnedCoins(0.50), 1);
      expect(NgamCoinsService.computeEarnedCoins(25.90), 25);
      expect(NgamCoinsService.computeEarnedCoins(1000.0), 500);
      expect(NgamCoinsService.computeEarnedCoins(100.0, maxPerTx: 50), 50);
    });
  });

  group('NgamCoinsService checkout redemption safety policy', () {
    test('caps redemption at 10% of order subtotal', () {
      // RM 30 subtotal -> max 10% = RM 3.00 = 300 Coins
      final calc = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 1000,
        orderSubtotal: 30.0,
      );

      expect(calc.canRedeem, isTrue);
      expect(calc.redeemableCoins, 300);
      expect(calc.discountRm, 3.0);
      expect(calc.isCappedByPolicy, isTrue);
    });

    test('caps redemption at 500 Coins (RM 5.00) on large orders', () {
      // RM 200 subtotal -> 10% would be RM 20, but policy caps at RM 5.00 (500 Coins)
      final calc = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 2000,
        orderSubtotal: 200.0,
      );

      expect(calc.canRedeem, isTrue);
      expect(calc.redeemableCoins, 500);
      expect(calc.discountRm, 5.0);
      expect(calc.isCappedByPolicy, isTrue);
    });

    test('uses full balance when user has fewer coins than cap', () {
      final calc = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 75,
        orderSubtotal: 40.0,
      );

      expect(calc.canRedeem, isTrue);
      expect(calc.redeemableCoins, 75);
      expect(calc.discountRm, 0.75);
      expect(calc.isCappedByPolicy, isFalse);
    });

    test('never exceeds remaining payable after voucher discount', () {
      // RM 50 subtotal with RM 49 voucher -> only RM 1.00 left payable -> max 100 Coins
      final calc = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 500,
        orderSubtotal: 50.0,
        payableAfterVoucher: 1.0,
      );

      expect(calc.canRedeem, isTrue);
      expect(calc.redeemableCoins, 100);
      expect(calc.discountRm, 1.0);
    });

    test('handles zero coins or zero payable cleanly', () {
      final noCoins = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 0,
        orderSubtotal: 50.0,
      );
      expect(noCoins.canRedeem, isFalse);
      expect(noCoins.redeemableCoins, 0);
      expect(noCoins.discountRm, 0.0);

      final fullyCovered = NgamCoinsService.calculateCheckoutRedemption(
        availableCoins: 300,
        orderSubtotal: 20.0,
        payableAfterVoucher: 0.0,
      );
      expect(fullyCovered.canRedeem, isFalse);
      expect(fullyCovered.redeemableCoins, 0);
    });
  });
}
