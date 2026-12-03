import 'package:easy_localization/easy_localization.dart';

/// Formats raw database / official CHIP-in-Asia payment method codes into clean,
/// user-friendly labels with NO internal gateway prefixes and NO underscores.
///
/// Aligned strictly to official CHIP Collect Online Payment methods:
/// - FPX: `fpx`, `fpx_b2b1`
/// - Cards & Fast Checkout: `visa`, `mastercard`, `maestro`, `card`, `mpgs_google_pay`, `mpgs_apple_pay`
/// - DuitNow QR: `dnqr`, `duitnow_qr`
/// - E-Wallets: `razer_tng`, `razer_grabpay`, `shopee_pay` / `razer_shopeepay`, `razer_maybankqr`, `razer_boost`
/// - BNPL: `razer_atome`, `spaylater`
/// - Stablecoin: `crypto`
/// - Native Ngam: `cash`, `wallet`
class PaymentMethodFormatter {
  PaymentMethodFormatter._();

  static String format(String? raw) {
    final trimmed = (raw ?? '').trim();
    final lower = trimmed.toLowerCase();

    if (lower.isEmpty ||
        lower == 'online' ||
        lower == 'chip' ||
        lower == 'chip_online' ||
        lower == 'chip_asia' ||
        lower == 'razer' ||
        lower == 'razerpay' ||
        lower == 'rms' ||
        lower == 'molpay') {
      return 'order_status.method_online_fallback'.tr();
    }

    // Fast Checkout Wallets (CHIP MPGS)
    if (lower == 'mpgs_apple_pay' ||
        lower == 'apple_pay' ||
        lower == 'applepay' ||
        lower.contains('apple_pay') ||
        lower.contains('apple pay')) {
      return 'Apple Pay';
    }
    if (lower == 'mpgs_google_pay' ||
        lower == 'google_pay' ||
        lower == 'googlepay' ||
        lower.contains('google_pay') ||
        lower.contains('google pay')) {
      return 'Google Pay';
    }

    // BNPL supported by CHIP (check SPayLater before ShopeePay)
    if (lower == 'spaylater' ||
        lower == 'razer_spaylater' ||
        lower.contains('spaylater')) {
      return 'SPayLater';
    }
    if (lower == 'razer_atome' || lower == 'atome' || lower.contains('atome')) {
      return 'Atome';
    }

    // E-Wallets supported by CHIP
    if (lower == 'razer_tng' ||
        lower == 'tng' ||
        lower == 'tng_ewallet' ||
        lower.contains('touch') ||
        lower.contains('tng')) {
      return "Touch 'n Go eWallet";
    }
    if (lower == 'razer_grabpay' || lower == 'grabpay' || lower.contains('grab')) {
      return 'GrabPay';
    }
    if (lower == 'shopee_pay' ||
        lower == 'razer_shopeepay' ||
        lower == 'shopeepay' ||
        lower.contains('shopee')) {
      return 'ShopeePay';
    }
    if (lower == 'razer_boost' || lower == 'boost' || lower.contains('boost')) {
      return 'Boost';
    }

    // Maybank QRPay (MAE)
    if (lower == 'razer_maybankqr' ||
        lower == 'maybankqr' ||
        lower == 'maybank_qr' ||
        lower.contains('maybankqr') ||
        lower.contains('maybank_qr')) {
      return 'Maybank QRPay (MAE)';
    }

    // DuitNow QR (CHIP: `dnqr`, `duitnow_qr`)
    if (lower == 'duitnow' ||
        lower == 'duitnow_qr' ||
        lower == 'duitnowqr' ||
        lower == 'dnqr' ||
        lower == 'dn_qr' ||
        lower == 'qr' ||
        lower.contains('dnqr') ||
        (lower.contains('duitnow') &&
            !lower.contains('obw') &&
            !lower.contains('online banking'))) {
      return 'DuitNow QR';
    }

    // FPX B2B1 (Corporate)
    if (lower == 'fpx_b2b1' ||
        lower == 'fpx_b2b' ||
        (lower.contains('fpx') && lower.contains('b2b'))) {
      return 'FPX B2B';
    }

    // FPX Online Banking (B2C)
    if (lower == 'fpx' ||
        lower == 'fpx_b2c' ||
        lower == 'fpx_card' ||
        lower.contains('fpx')) {
      return 'FPX Online Banking';
    }

    // Legacy DuitNow OBW rows already stored in DB
    if (lower == 'duitnow_obw' ||
        lower == 'dnobw' ||
        lower == 'obw' ||
        lower == 'online_banking' ||
        lower.contains('duitnow_obw') ||
        lower.contains('online banking')) {
      return 'DuitNow Online Banking';
    }

    // Credit & Debit Cards supported by CHIP (Visa, Mastercard, Maestro)
    if (lower == 'visa' || lower.contains('visa')) return 'Visa';
    if (lower == 'mastercard' || lower.contains('master')) return 'Mastercard';
    if (lower == 'maestro' || lower.contains('maestro')) return 'Maestro';
    if (lower == 'card' ||
        lower == 'credit_card' ||
        lower == 'debit_card' ||
        lower.contains('card') ||
        lower.contains('kad')) {
      return 'order_status.method_card'.tr();
    }

    // Stablecoin / Crypto supported by CHIP
    if (lower == 'crypto' ||
        lower.contains('crypto') ||
        lower.contains('usdt') ||
        lower.contains('usdc') ||
        lower.contains('btc')) {
      return 'Crypto';
    }

    // Native Ngam methods
    if (lower == 'cash' || lower.contains('tunai') || lower.contains('kaunter')) {
      return 'order_status.method_cash'.tr();
    }
    if (lower == 'wallet' || lower.contains('ngampay')) {
      return 'NgamPay';
    }

    // Safe human-readable fallback: strip internal gateway prefixes & underscores
    var cleaned = trimmed.replaceAll(
      RegExp(r'^(mpgs_|razer_|rms_|chip_|molpay_)', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    if (cleaned.isEmpty) {
      return 'order_status.method_online_fallback'.tr();
    }
    return cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty
            ? ''
            : '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}')
        .join(' ');
  }
}
