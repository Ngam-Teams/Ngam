import 'package:flutter_test/flutter_test.dart';
import 'package:ngam/services/voucher_service.dart';

void main() {
  final kopingam = <String, dynamic>{
    'code': 'KOPINGAM',
    'is_platform': true,
    'applicable_scope': 'category',
    'applicable_categories': ['cafe', 'coffee', 'f&b'],
    'category_label': 'Kafe & F&B',
    'discount_type': 'fixed',
    'discount_value': 3.0,
    'min_spend': 10.0,
  };

  final style10 = <String, dynamic>{
    'code': 'STYLE10',
    'is_platform': true,
    'applicable_scope': 'category',
    'applicable_categories': ['barber', 'salon', 'grooming'],
    'category_label': 'Barber & Dandanan',
    'discount_type': 'percentage',
    'discount_value': 10.0,
    'min_spend': 20.0,
  };

  final ngambaru = <String, dynamic>{
    'code': 'NGAMBARU',
    'is_platform': true,
    'applicable_scope': 'all',
    'applicable_categories': ['all'],
    'discount_type': 'fixed',
    'discount_value': 5.0,
    'min_spend': 20.0,
  };

  group('Voucher Category Compatibility Tests', () {
    test('curatedPromos is intentionally empty in production', () {
      expect(VoucherService.curatedPromos, isEmpty);
    });

    test('KOPINGAM is strictly forbidden for Barber', () {
      final barberRes = VoucherService.checkVoucherEligibility(
        kopingam,
        subtotal: 30.0,
        category: 'barber',
      );

      expect(barberRes['isEligible'], isFalse);
      expect(barberRes['discountAmount'], 0.0);
      expect(barberRes['reason'], contains('Hanya sah untuk Kafe & F&B'));
    });

    test('KOPINGAM is accepted for Cafe / F&B', () {
      final cafeRes = VoucherService.checkVoucherEligibility(
        kopingam,
        subtotal: 15.0,
        category: 'cafe',
      );

      expect(cafeRes['isEligible'], isTrue);
      expect(cafeRes['discountAmount'], 3.0);
    });

    test('STYLE10 is strictly forbidden for Cafe / Restaurant', () {
      final cafeRes = VoucherService.checkVoucherEligibility(
        style10,
        subtotal: 50.0,
        category: 'food',
      );

      expect(cafeRes['isEligible'], isFalse);
      expect(cafeRes['discountAmount'], 0.0);
      expect(cafeRes['reason'], contains('Barber & Dandanan'));
    });

    test('STYLE10 is accepted for Barber / Salon', () {
      final barberRes = VoucherService.checkVoucherEligibility(
        style10,
        subtotal: 30.0,
        category: 'barber',
      );

      expect(barberRes['isEligible'], isTrue);
      expect(barberRes['discountAmount'], 3.0); // 10% of 30.0
    });

    test('NGAMBARU is accepted for all categories', () {
      final barberRes = VoucherService.checkVoucherEligibility(
        ngambaru,
        subtotal: 25.0,
        category: 'barber',
      );
      expect(barberRes['isEligible'], isTrue);

      final cafeRes = VoucherService.checkVoucherEligibility(
        ngambaru,
        subtotal: 25.0,
        category: 'cafe',
      );
      expect(cafeRes['isEligible'], isTrue);

      final carwashRes = VoucherService.checkVoucherEligibility(
        ngambaru,
        subtotal: 25.0,
        category: 'carwash',
      );
      expect(carwashRes['isEligible'], isTrue);
    });
  });
}
