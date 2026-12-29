import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Security-hardened, environment-aware URL resolver for the Ngam ecosystem.
///
/// Detection priority (Zero-Trust — never trusts URL query params or storage):
/// 1. Compile-time `--dart-define=APP_ENV=production|staging`
///    (locks Production CI builds so even a reverse-proxy cannot flip modes).
/// 2. Runtime `.env` `APP_ENV=staging|production` (works on Web & Native APK).
/// 3. Strict official Staging Web host allowlist (`staging*.ngam.dev` or
///    Cloudflare Pages preview `*.ngam*.pages.dev`).
/// 4. Safe default: Production (`https://ngam.dev`).
class AppEnvUrls {
  AppEnvUrls._();

  static const String _compileTimeEnv = String.fromEnvironment('APP_ENV');

  static const String prodCustomerHost = 'ngam.dev';
  static const String prodBusinessHost = 'business.ngam.dev';
  static const String prodTeamsHost = 'teams.ngam.dev';
  static const String prodAdminHost = 'admin.ngam.dev';

  static const String stagingCustomerHost = 'staging.ngam.dev';
  static const String stagingBusinessHost = 'staging-business.ngam.dev';
  static const String stagingTeamsHost = 'staging-teams.ngam.dev';
  static const String stagingAdminHost = 'staging-admin.ngam.dev';

  static const Set<String> _officialProdHosts = {
    prodCustomerHost,
    'www.$prodCustomerHost',
    prodBusinessHost,
    prodTeamsHost,
    prodAdminHost,
  };

  static const Set<String> _officialStagingHosts = {
    stagingCustomerHost,
    stagingBusinessHost,
    stagingTeamsHost,
    stagingAdminHost,
  };

  static final RegExp _officialPagesPreviewHostRegex = RegExp(
    r'^[a-z0-9-]+\.(ngam|ngam-business|ngam-teams|ngam-admin)\.pages\.dev$',
    caseSensitive: false,
  );

  /// Pure, deterministic resolver exposed for unit testing.
  static bool resolveIsStaging({
    required String compileTimeEnv,
    String? dotenvEnv,
    required bool isWeb,
    String? webHost,
  }) {
    final compiled = compileTimeEnv.trim().toLowerCase();
    if (compiled == 'production' || compiled == 'prod') return false;
    if (compiled == 'staging' || compiled == 'dev') return true;

    final runtime = (dotenvEnv ?? '').trim().toLowerCase();
    if (runtime == 'production' || runtime == 'prod') return false;
    if (runtime == 'staging' || runtime == 'dev') return true;

    if (isWeb && webHost != null && webHost.trim().isNotEmpty) {
      return isOfficialStagingHost(webHost);
    }

    return false;
  }

  /// Strict exact-host check for official Ngam Staging domains & Cloudflare Pages previews.
  static bool isOfficialStagingHost(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return _officialStagingHosts.contains(normalized) ||
        _officialPagesPreviewHostRegex.hasMatch(normalized);
  }

  /// Strict exact-host check for official Ngam Production domains.
  static bool isOfficialProdHost(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return _officialProdHosts.contains(normalized);
  }

  /// Strict same-environment origin validator (blocks cross-env & spoofed origins).
  static bool isAllowedOriginForEnv(Uri uri, {required bool staging}) {
    if (uri.scheme != 'https') return false;
    return staging
        ? isOfficialStagingHost(uri.host)
        : isOfficialProdHost(uri.host);
  }

  static bool _isLocalhost(String host) {
    final h = host.trim().toLowerCase();
    return h == 'localhost' || h == '127.0.0.1';
  }

  /// Whether the running app is in Staging mode.
  static bool get isStaging {
    String? envValue;
    try {
      if (dotenv.isInitialized) {
        envValue = dotenv.env['APP_ENV'];
      }
    } catch (_) {}

    return resolveIsStaging(
      compileTimeEnv: _compileTimeEnv,
      dotenvEnv: envValue,
      isWeb: kIsWeb,
      webHost: kIsWeb ? Uri.base.host : null,
    );
  }

  // ── Resolved Hosts & Origins ──────────────────────────────────────────────

  static String customerHostFor({required bool staging}) =>
      staging ? stagingCustomerHost : prodCustomerHost;
  static String businessHostFor({required bool staging}) =>
      staging ? stagingBusinessHost : prodBusinessHost;
  static String teamsHostFor({required bool staging}) =>
      staging ? stagingTeamsHost : prodTeamsHost;
  static String adminHostFor({required bool staging}) =>
      staging ? stagingAdminHost : prodAdminHost;

  static String get customerHost => customerHostFor(staging: isStaging);
  static String get customerOrigin => 'https://$customerHost';

  static String get businessHost => businessHostFor(staging: isStaging);
  static String get businessOrigin => 'https://$businessHost';

  static String get teamsHost => teamsHostFor(staging: isStaging);
  static String get teamsOrigin => 'https://$teamsHost';

  static String get adminHost => adminHostFor(staging: isStaging);
  static String get adminOrigin => 'https://$adminHost';

  // ── Semantic URL Builders ─────────────────────────────────────────────────

  static String _cleanHandle(String? raw) =>
      (raw ?? '').trim().replaceFirst(RegExp(r'^@+'), '');

  /// Public store URL (`https://<customerHost>/@handle` or `/store/<id>`).
  static String storeUrl({
    String? handle,
    String? businessId,
    bool? stagingOverride,
  }) {
    final host = customerHostFor(staging: stagingOverride ?? isStaging);
    final h = _cleanHandle(handle);
    if (h.isNotEmpty) return 'https://$host/@$h';
    final id = (businessId ?? '').trim();
    if (id.isNotEmpty) return 'https://$host/store/${Uri.encodeComponent(id)}';
    return 'https://$host';
  }

  /// Product share deep-link URL (`https://<customerHost>/@handle?p=<id>` or `/c/<shopId>?p=<id>`).
  static String productUrl({
    String? handle,
    required String shopId,
    required String productId,
    bool? stagingOverride,
  }) {
    final host = customerHostFor(staging: stagingOverride ?? isStaging);
    final h = _cleanHandle(handle);
    final encodedProduct = Uri.encodeComponent(productId.trim());
    if (h.isNotEmpty) {
      return 'https://$host/@$h?p=$encodedProduct';
    }
    return 'https://$host/c/${Uri.encodeComponent(shopId.trim())}?p=$encodedProduct';
  }

  /// Feed post / video short link (`https://<customerHost>/v/<shortCode>` or `/p/<postId>`).
  static String postUrl({
    String? shortCode,
    required String postId,
    bool? stagingOverride,
  }) {
    final host = customerHostFor(staging: stagingOverride ?? isStaging);
    final code = (shortCode ?? '').trim();
    if (code.isNotEmpty) {
      return 'https://$host/v/${Uri.encodeComponent(code)}';
    }
    return 'https://$host/p/${Uri.encodeComponent(postId.trim())}';
  }

  /// Payment gateway redirect URL (`https://<customerHost>/receipt/<status>?order_id=...`).
  static String receiptStatusUrl(
    String status, {
    String? orderId,
    bool? stagingOverride,
    Uri? webBaseUri,
    bool? isWebOverride,
  }) {
    final staging = stagingOverride ?? isStaging;
    final web = isWebOverride ?? kIsWeb;
    final base = webBaseUri ?? (web ? Uri.base : null);
    final origin = (web &&
            base != null &&
            isAllowedOriginForEnv(base, staging: staging))
        ? base.origin
        : 'https://${customerHostFor(staging: staging)}';
    final cleanOrder = (orderId ?? '').trim();
    if (cleanOrder.isNotEmpty) {
      return '$origin/receipt/$status?order_id=${Uri.encodeComponent(cleanOrder)}';
    }
    return '$origin/receipt/$status';
  }

  /// Safe Web OAuth redirect origin (blocks cross-env & spoofed origins).
  static String customerOAuthRedirectOrigin({
    bool? stagingOverride,
    Uri? webBaseUri,
    bool? isWebOverride,
    bool? isDebugOverride,
  }) {
    final staging = stagingOverride ?? isStaging;
    final web = isWebOverride ?? kIsWeb;
    final debug = isDebugOverride ?? kDebugMode;
    final base = webBaseUri ?? (web ? Uri.base : null);
    if (web && base != null) {
      if (isAllowedOriginForEnv(base, staging: staging)) {
        return base.origin;
      }
      if (debug && _isLocalhost(base.host)) {
        return base.origin;
      }
    }
    return 'https://${customerHostFor(staging: staging)}';
  }

  /// Safe password-reset redirect URL for Ngam Customer app (Web & Native APK).
  static String customerResetPasswordUrl({
    bool? stagingOverride,
    Uri? webBaseUri,
    bool? isWebOverride,
    bool? isDebugOverride,
  }) {
    final origin = customerOAuthRedirectOrigin(
      stagingOverride: stagingOverride,
      webBaseUri: webBaseUri,
      isWebOverride: isWebOverride,
      isDebugOverride: isDebugOverride,
    );
    return '$origin/reset-password';
  }
}
