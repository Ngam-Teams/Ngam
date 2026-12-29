import 'package:flutter_test/flutter_test.dart';
import 'package:ngam/config/app_env_urls.dart';

void main() {
  group('AppEnvUrls.resolveIsStaging', () {
    test('compile-time production locks Production against staging host spoofing', () {
      expect(
        AppEnvUrls.resolveIsStaging(
          compileTimeEnv: 'production',
          dotenvEnv: 'staging',
          isWeb: true,
          webHost: 'staging.ngam.dev',
        ),
        isFalse,
      );
    });

    test('official staging hosts and Cloudflare preview hosts resolve Staging', () {
      for (final host in [
        'staging.ngam.dev',
        'staging-business.ngam.dev',
        'staging.ngam.pages.dev',
        'dev.ngam.pages.dev',
      ]) {
        expect(
          AppEnvUrls.resolveIsStaging(
            compileTimeEnv: '',
            dotenvEnv: null,
            isWeb: true,
            webHost: host,
          ),
          isTrue,
        );
      }
    });

    test('spoofed staging domains stay Production', () {
      for (final host in [
        'staging.evil.com',
        'staging.ngam.dev.evil.com',
        'ngam.dev',
        'localhost',
      ]) {
        expect(
          AppEnvUrls.resolveIsStaging(
            compileTimeEnv: '',
            dotenvEnv: null,
            isWeb: true,
            webHost: host,
          ),
          isFalse,
        );
      }
    });
  });

  group('AppEnvUrls customer URL builders', () {
    test('productUrl and postUrl respect environment', () {
      expect(
        AppEnvUrls.productUrl(
          handle: 'homestaysaya',
          shopId: 'shop-1',
          productId: 'prod-1',
          stagingOverride: true,
        ),
        'https://staging.ngam.dev/@homestaysaya?p=prod-1',
      );
      expect(
        AppEnvUrls.productUrl(
          handle: '',
          shopId: 'shop-1',
          productId: 'prod-1',
          stagingOverride: false,
        ),
        'https://ngam.dev/c/shop-1?p=prod-1',
      );
      expect(
        AppEnvUrls.postUrl(
          shortCode: 'xyz99',
          postId: 'p-1',
          stagingOverride: true,
        ),
        'https://staging.ngam.dev/v/xyz99',
      );
    });

    test('receiptStatusUrl and customerResetPasswordUrl isolate Staging vs Production', () {
      expect(
        AppEnvUrls.receiptStatusUrl(
          'success',
          orderId: 'ORD-1',
          stagingOverride: true,
          isWebOverride: false,
        ),
        'https://staging.ngam.dev/receipt/success?order_id=ORD-1',
      );
      expect(
        AppEnvUrls.receiptStatusUrl(
          'failed',
          orderId: 'ORD-1',
          stagingOverride: false,
          isWebOverride: true,
          webBaseUri: Uri.parse('https://staging.ngam.dev/checkout'),
        ),
        'https://ngam.dev/receipt/failed?order_id=ORD-1',
      );
      expect(
        AppEnvUrls.customerResetPasswordUrl(
          stagingOverride: true,
          isWebOverride: false,
          isDebugOverride: false,
        ),
        'https://staging.ngam.dev/reset-password',
      );
      expect(
        AppEnvUrls.customerResetPasswordUrl(
          stagingOverride: false,
          isWebOverride: true,
          isDebugOverride: false,
          webBaseUri: Uri.parse('https://evil.com/login'),
        ),
        'https://ngam.dev/reset-password',
      );
    });
  });
}
