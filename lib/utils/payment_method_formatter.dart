import 'package:easy_localization/easy_localization.dart';

/// Formats raw database / CHIP-in-Asia / gateway payment method codes (including
/// sandbox & future connectors like `mpgs_apple_pay`, `mpgs_google_pay`,
/// `razer_tng`, `fpx_b2b1`, `spaylater`, `crypto`, etc.) into clean,
/// user-friendly labels with NO internal gateway prefixes and NO underscores.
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

    // Digital Wallets (Apple Pay, Google Pay, Samsung Pay)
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
        lower == 'gpay' ||
        lower.contains('google_pay') ||
        lower.contains('google pay')) {
      return 'Google Pay';
    }
    if (lower.contains('samsung_pay') || lower.contains('samsung pay')) {
      return 'Samsung Pay';
    }

    // BNPL / Pay Later (check before Shopee/Grab so SPayLater / Grab PayLater match accurately)
    if (lower == 'spaylater' ||
        lower == 'razer_spaylater' ||
        lower == 'shopee_paylater' ||
        lower.contains('spaylater')) {
      return 'SPayLater';
    }
    if (lower == 'grab_paylater' ||
        lower == 'grabpaylater' ||
        lower == 'paylater_grab' ||
        (lower.contains('grab') && lower.contains('later'))) {
      return 'Grab PayLater';
    }
    if (lower == 'razer_atome' || lower == 'atome' || lower.contains('atome')) {
      return 'Atome';
    }
    if (lower == 'pay_later' ||
        lower == 'paylater' ||
        lower == 'bnpl' ||
        lower.contains('pay_later') ||
        lower.contains('pay later')) {
      return 'Pay Later';
    }

    // Specific e-Wallets (including CHIP Razer connector codes)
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
    if (lower == 'razer_shopeepay' || lower == 'shopeepay' || lower.contains('shopee')) {
      return 'ShopeePay';
    }
    if (lower == 'razer_boost' || lower == 'boost' || lower.contains('boost')) {
      return 'Boost';
    }
    if (lower == 'razer_mcash' || lower == 'mcash' || lower.contains('mcash')) {
      return 'MCash';
    }
    if (lower == 'razer_setel' || lower == 'setel' || lower.contains('setel')) {
      return 'Setel';
    }
    if (lower == 'wechat_pay' || lower == 'wechatpay' || lower.contains('wechat')) {
      return 'WeChat Pay';
    }
    if (lower == 'alipay' || lower == 'alipay_plus' || lower.contains('alipay')) {
      return 'Alipay';
    }

    // Maybank QRPay (MAE) — separate from generic DuitNow QR
    if (lower == 'razer_maybankqr' ||
        lower == 'maybankqr' ||
        lower == 'maybank_qr' ||
        lower == 'maybank_qrpay' ||
        lower == 'mae' ||
        lower.contains('maybankqr') ||
        lower.contains('maybank_qr')) {
      return 'Maybank QRPay (MAE)';
    }

    // DuitNow QR (pure QR — never slashed with FPX or CHIP)
    if (lower == 'duitnow' ||
        lower == 'duitnow_qr' ||
        lower == 'duitnowqr' ||
        lower == 'dnqr' ||
        lower == 'dn_qr' ||
        lower == 'qr' ||
        lower.contains('dnqr') ||
        (lower.contains('duitnow') &&
            !lower.contains('obw') &&
            !lower.contains('online') &&
            !lower.contains('transfer') &&
            !lower.contains('fpx'))) {
      return 'order_status.method_duitnow'.tr();
    }

    // FPX B2B (Corporate)
    if (lower == 'fpx_b2b1' || lower == 'fpx_b2b' || lower.contains('b2b')) {
      return 'FPX B2B';
    }

    // FPX B2C (Online Banking) — separate PayNet rail from DuitNow OBW
    if (lower == 'fpx' ||
        lower == 'fpx_b2c' ||
        lower == 'fpx_card' ||
        lower.contains('fpx')) {
      return 'FPX Online Banking';
    }

    // DuitNow Online Banking (OBW)
    if (lower == 'duitnow_obw' ||
        lower == 'dnobw' ||
        lower == 'obw' ||
        lower == 'duitnow_transfer' ||
        lower == 'online_banking' ||
        lower.contains('duitnow online') ||
        lower.contains('duitnow transfer')) {
      return 'order_status.method_fpx'.tr();
    }

    // Cards
    if (lower == 'visa') return 'Visa';
    if (lower == 'mastercard') return 'Mastercard';
    if (lower == 'maestro') return 'Maestro';
    if (lower == 'amex' || lower == 'american_express') return 'American Express';
    if (lower == 'unionpay' || lower == 'union_pay') return 'UnionPay';
    if (lower == 'jcb') return 'JCB';
    if (lower == 'card' ||
        lower == 'mpgs_card' ||
        lower == 'credit_card' ||
        lower == 'debit_card' ||
        lower.contains('credit') ||
        lower.contains('debit') ||
        lower.contains('visa') ||
        lower.contains('mastercard') ||
        lower.contains('kad')) {
      return 'order_status.method_card'.tr();
    }

    // Crypto
    if (lower == 'crypto' ||
        lower == 'cryptocurrency' ||
        lower.contains('crypto')) {
      return 'Crypto';
    }

    // NgamPay / Wallet
    if (lower == 'ngampay' || lower == 'wallet' || lower.contains('ngampay')) {
      return 'order_status.method_ngampay'.tr();
    }

    // Generic e-Wallet
    if (lower == 'ewallet' || lower == 'e-wallet' || lower == 'e_wallets' || lower.contains('ewallet')) {
      return 'order_status.method_ewallet'.tr();
    }

    // Cash / Counter / COD
    if (lower == 'cash' ||
        lower == 'tunai' ||
        lower == 'counter' ||
        lower == 'cod' ||
        lower.contains('cash') ||
        lower.contains('tunai')) {
      return 'order_status.method_cash'.tr();
    }

    // Future-proof fallback: strip gateway prefixes & convert any snake_case to clean Title Case
    final stripped = trimmed
        .replaceAll(RegExp(r'\s*\(?chip(\s+asia)?\)?', caseSensitive: false), '')
        .replaceAll(RegExp(r'^(mpgs|razer|chip|rms|molpay)_+', caseSensitive: false), '')
        .trim();
    if (stripped.isEmpty) {
      return 'order_status.method_online_fallback'.tr();
    }
    if (stripped.contains('_')) {
      final words = stripped
          .split(RegExp(r'[_\s]+'))
          .where((w) => w.isNotEmpty)
          .map((w) => w.length == 1 ? w.toUpperCase() : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
          .join(' ');
      return words.isNotEmpty ? words : 'order_status.method_online_fallback'.tr();
    }
    return stripped;
  }
}
