import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:easy_localization/easy_localization.dart';
import 'services/resilient_asset_loader.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/auth_provider.dart';
import 'providers/theme_provider.dart';
import 'services/supabase_service.dart';
import 'services/app_update_service.dart';
import 'services/error_reporter_service.dart';
import 'utils/app_theme.dart';
import 'utils/ngam_surface_tokens.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'services/push_service.dart';
import 'l10n/generated/app_localizations.dart';

// ─── Screens ─────────────────────────────────────────────────
import 'screens/auth/login_screen.dart';
import 'screens/auth/reset_password_screen.dart';
import 'screens/customer/customer_home_screen.dart';
import 'screens/customer/review_screen.dart';
import 'screens/shared/profile_screen.dart';
import 'screens/shared/privacy_security_screen.dart';
import 'screens/shared/support_screens.dart';
import 'screens/shared/report_issue_screen.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/explore/store_route_loader.dart';
import 'screens/explore/public_booking_ticket_screen.dart';
import 'screens/shared/my_queue_ticket_screen.dart';
import 'screens/shared/promo_claim_screen.dart';
import 'screens/customer/post_route_loader.dart';
import 'screens/receipt/payment_result_screen.dart';
import 'screens/receipt/ereceipt_screen.dart';
import 'screens/receipt/my_receipts_screen.dart';
import 'services/ereceipt_service.dart';
import 'core/router/url_strategy.dart';
import 'core/router/route_back_observer.dart';

import 'config/app_env_urls.dart';
import 'widgets/app_lock_wrapper.dart';
import 'widgets/natural_aspect_image.dart';
import 'widgets/responsive_landscape_scale.dart';
import 'widgets/staging_environment_badge.dart';

/// Enables click-and-drag scrolling on desktop/web carousels & lists
/// alongside touch, trackpad, and stylus gestures.
class _NgamScrollBehavior extends MaterialScrollBehavior {
  const _NgamScrollBehavior();

  @override
  Set<ui.PointerDeviceKind> get dragDevices => const {
        ui.PointerDeviceKind.touch,
        ui.PointerDeviceKind.mouse,
        ui.PointerDeviceKind.trackpad,
        ui.PointerDeviceKind.stylus,
        ui.PointerDeviceKind.unknown,
      };
}

// ============================================================
// Ngam — Local Errands, Powered by Community
// Projek Individu CSC264
// ============================================================

// ─── Global Navigator Key ─────────────────────────────────────
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
AppLifecycleListener? _appLifecycleListener;

DateTime? _ngamLastPausedAt;

void _handleNgamAppPaused() {
  _ngamLastPausedAt = DateTime.now();
  NaturalImageAspectCache.notifyAppPaused();
}

void _handleNgamAppResumed() {
  NaturalImageAspectCache.notifyAppResumed();

  final pausedAt = _ngamLastPausedAt;
  _ngamLastPausedAt = null;
  if (pausedAt == null) return;
  final awaySeconds = DateTime.now().difference(pausedAt).inSeconds;
  if (awaySeconds < 10) return;

  // Recover from Chrome/Android tab suspension (stale JWT or dead WebSocket)
  try {
    final client = SupabaseService.client;
    final session = client.auth.currentSession;
    if (session != null) {
      final expiresAt = session.expiresAt ?? 0;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (expiresAt - nowSec < 120) {
        client.auth
            .refreshSession()
            .timeout(const Duration(seconds: 6))
            .catchError((_) => client.auth.currentSession != null
                ? AuthResponse(session: client.auth.currentSession)
                : AuthResponse());
      }
    }
    if (awaySeconds >= 20) {
      client.realtime.disconnect();
      client.realtime.connect();
    }
  } catch (e) {
    debugPrint('[Ngam] Resume socket recovery skipped: $e');
  }
}

void main() async {
  setCleanUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 400;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 120 * 1024 * 1024;
  _appLifecycleListener ??= AppLifecycleListener(
    onPause: _handleNgamAppPaused,
    onHide: _handleNgamAppPaused,
    onResume: _handleNgamAppResumed,
  );
  AppUpdateService.getAppVersion();

  // Edge-to-edge transparent status bar & dark navigation bar matching website (#0C0C0C)
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF0C0C0C),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  // Jalankan inisialisasi bebas secara serentak untuk percepatkan permulaan PWA
  SharedPreferences? prefs;
  await Future.wait([
    EasyLocalization.ensureInitialized(),
    SharedPreferences.getInstance().then((p) => prefs = p).catchError((_) => null),
    dotenv.load(fileName: ".env").catchError((_) {}),
  ]);

  // --- ZERO-PROMPT AUTO DETECT DEFAULT LANGUAGE (PWA & MOBILE) ---
  Locale initialLocale = const Locale('ms');
  try {
    if (prefs != null) {
      final savedLocaleStr = prefs!.getString('locale');
      if (savedLocaleStr != null && savedLocaleStr.trim().isNotEmpty) {
        final code = savedLocaleStr.split('_').first.toLowerCase();
        initialLocale = code == 'en' ? const Locale('en') : const Locale('ms');
      } else {
        final locales = ui.PlatformDispatcher.instance.locales;
        final primaryLang = (locales.isNotEmpty
                ? locales.first.languageCode
                : ui.PlatformDispatcher.instance.locale.languageCode)
            .toLowerCase();
        initialLocale = (primaryLang == 'ms' || primaryLang == 'my' || primaryLang == 'id')
            ? const Locale('ms')
            : const Locale('en');
        prefs!.setString('locale', initialLocale.toString());
      }
    }
  } catch (e) {
    debugPrint('[Localization] Auto-detect error: $e');
  }

  // Setup Supabase
  await SupabaseService.initialize();
  NgamErrorReporter.install();
  EreceiptService.init();

  // Graceful Graphite error boundary so users never see an ugly red/grey crash box
  ErrorWidget.builder = (FlutterErrorDetails details) {
    final isDark =
        ui.PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    return Material(
      color: NgamSurfaceTokens.scaffoldBg(isDark),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          decoration: NgamSurfaceTokens.cardDecoration(isDark: isDark, radius: 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedAlert02,
                color: Colors.amberAccent,
                size: 38,
              ),
              const SizedBox(height: 12),
              Text(
                'error_boundary.title'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: NgamSurfaceTokens.textPrimary(isDark),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'error_boundary.subtitle'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: NgamSurfaceTokens.textSecondary(isDark),
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  };

  // Listen for Supabase password recovery event (bila user tekan link reset emel)
  SupabaseService.client.auth.onAuthStateChange.listen((data) {
    if (data.event == AuthChangeEvent.passwordRecovery) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        navigatorKey.currentState?.pushNamed('/reset-password');
      });
    }
  });

  // Setup Push Notifications asynchronously without delaying initial UI mount
  PushService.initialize().catchError((e) {
    debugPrint("PushService initialization error: $e");
  });

  // Remove native splash immediately so UI paints frame 1 without delay
  FlutterNativeSplash.remove();

  // Apply Screen Security kalau on
  try {
    if (SecurityData.hideContentEnabled.value) {
      const securityChannel = MethodChannel('com.example.ngam/security');
      await securityChannel.invokeMethod('enableSecureMode');
    }
  } catch (e) {
    // Plugin mungkin tak jumpa kalau baru hot reload
  }

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ms')],
      path: 'assets/translations',
      assetLoader: const ResilientAssetLoader(),
      fallbackLocale: const Locale('ms'),
      startLocale: initialLocale,
      useOnlyLangCode: true,
      child: const NgamApp(),
    ),
  );
}

class NgamApp extends StatelessWidget {
  const NgamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()..initialize()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, _) {
          return MaterialApp(
            navigatorKey: navigatorKey,
            navigatorObservers: [NgamRouteBackObserver.instance],
            scrollBehavior: const _NgamScrollBehavior(),
            title: AppEnvUrls.isStaging
                ? '[STAGING] Ngam'
                : 'Ngam',
            builder: (context, child) {
              final content = child != null
                  ? ResponsiveLandscapeScale(child: child)
                  : const SizedBox.shrink();
              return Stack(
                fit: StackFit.expand,
                children: [
                  AppLockWrapper(child: content),
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: StagingEnvironmentBadge(),
                  ),
                ],
              );
            },
            localizationsDelegates: [
              ...context.localizationDelegates,
              AppLocalizations.delegate,
            ],
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: themeProvider.themeMode,
            themeAnimationDuration: Duration.zero,

            // ─── Dynamic Route Resolution (PWA & Deep Links) ───
            onGenerateInitialRoutes: (String initialRoute) {
              // Shortcut deep links (/tab/...) open ONLY the target tab (no stacked intermediate routes).
              if (initialRoute.startsWith('/tab/')) {
                return [_generateRoute(RouteSettings(name: initialRoute))!];
              }
              final target = _generateRoute(RouteSettings(name: initialRoute))!;
              if (initialRoute == '/') return [target];
              return [_generateRoute(const RouteSettings(name: '/'))!, target];
            },
            onGenerateRoute: _generateRoute,
          );
        },
      ),
    );
  }
}


/// Resolves all named routes (PWA deep links, shortcuts, store links).
Route<dynamic>? _generateRoute(RouteSettings settings) {
              final uri = Uri.tryParse(settings.name ?? '') ?? Uri();
              final segments = uri.pathSegments;

              // 0. Named Static Routes (Seamless Dark Fade for Auth routes)
              switch (uri.path) {
                case '/login':
                  return PageRouteBuilder(
                    settings: settings,
                    transitionDuration: const Duration(milliseconds: 200),
                    reverseTransitionDuration: const Duration(milliseconds: 180),
                    pageBuilder: (_, __, ___) => const LoginScreen(initialMode: AuthScreenMode.login),
                    transitionsBuilder: (_, animation, __, child) =>
                        FadeTransition(opacity: animation, child: child),
                  );
                case '/register':
                  return PageRouteBuilder(
                    settings: settings,
                    transitionDuration: const Duration(milliseconds: 200),
                    reverseTransitionDuration: const Duration(milliseconds: 180),
                    pageBuilder: (_, __, ___) => const LoginScreen(initialMode: AuthScreenMode.register),
                    transitionsBuilder: (_, animation, __, child) =>
                        FadeTransition(opacity: animation, child: child),
                  );
                case '/forgot-password':
                  return PageRouteBuilder(
                    settings: settings,
                    transitionDuration: const Duration(milliseconds: 200),
                    reverseTransitionDuration: const Duration(milliseconds: 180),
                    pageBuilder: (_, __, ___) => const LoginScreen(initialMode: AuthScreenMode.forgotPassword),
                    transitionsBuilder: (_, animation, __, child) =>
                        FadeTransition(opacity: animation, child: child),
                  );
                case '/reset-password':
                  return PageRouteBuilder(
                    settings: settings,
                    transitionDuration: const Duration(milliseconds: 200),
                    reverseTransitionDuration: const Duration(milliseconds: 180),
                    pageBuilder: (_, __, ___) => const ResetPasswordScreen(),
                    transitionsBuilder: (_, animation, __, child) =>
                        FadeTransition(opacity: animation, child: child),
                  );
                case '/tab/discover':
                  return MaterialPageRoute(settings: settings, builder: (_) => const CustomerHomeScreen(initialIndex: 1));
                case '/tab/feed':
                  return MaterialPageRoute(settings: settings, builder: (_) => const CustomerHomeScreen(initialIndex: 2));
                case '/tab/activity':
                case '/tab/inbox':
                  return MaterialPageRoute(settings: settings, builder: (_) => const CustomerHomeScreen(initialIndex: 3));
                case '/tab/profile':
                  return MaterialPageRoute(settings: settings, builder: (_) => const CustomerHomeScreen(initialIndex: 4));
                case '/customer-home':
                  return MaterialPageRoute(settings: settings, builder: (_) => const CustomerHomeScreen());
                case '/review':
                  return MaterialPageRoute(settings: settings, builder: (_) => const ReviewScreen());
                case '/profile':
                  return MaterialPageRoute(settings: settings, builder: (_) => const ProfileScreen());
                case '/support':
                case '/help':
                  return MaterialPageRoute(settings: settings, builder: (_) => const HelpCenterScreen());
                case '/contact':
                  return MaterialPageRoute(settings: settings, builder: (_) => const ContactUsScreen());
                case '/report-issue':
                case '/feedback':
                  return MaterialPageRoute(settings: settings, builder: (_) => const ReportIssueScreen());
                case '/my-receipts':
                case '/receipts':
                  return MaterialPageRoute(settings: settings, builder: (_) => const MyReceiptsScreen());
              }

              // 0.1 Digital e-Receipt Viewer & Points Claim OR Payment Gateway Redirect
              if (segments.isNotEmpty &&
                  (segments.first == 'e-resit' || segments.first == 'ereceipt')) {
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => EreceiptScreen(uri: uri),
                );
              }

              if (segments.isNotEmpty && segments.first == 'receipt') {
                final second = segments.length > 1 ? segments[1].toLowerCase() : '';
                final isGatewayResult =
                    second == 'success' || second == 'failed' || second == 'cancel';
                if (!isGatewayResult &&
                    (second == 'view' ||
                        second == 'e-resit' ||
                        uri.queryParameters.containsKey('ref') ||
                        uri.queryParameters.containsKey('total') ||
                        uri.queryParameters.containsKey('order_id'))) {
                  return MaterialPageRoute(
                    settings: settings,
                    builder: (_) => EreceiptScreen(uri: uri),
                  );
                }
                final status = segments.length > 1 ? segments[1] : 'success';
                final orderId = uri.queryParameters['order_id'] ??
                    uri.queryParameters['reference'] ??
                    uri.queryParameters['id'] ??
                    '';
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => PaymentResultScreen(
                    status: status,
                    orderId: orderId,
                  ),
                );
              }

              // Deep Link Custom Scheme: ngam://reset-password
              if (uri.scheme == 'ngam' && uri.host == 'reset-password') {
                return PageRouteBuilder(
                  settings: settings,
                  transitionDuration: const Duration(milliseconds: 200),
                  reverseTransitionDuration: const Duration(milliseconds: 180),
                  pageBuilder: (_, __, ___) => const ResetPasswordScreen(),
                  transitionsBuilder: (_, animation, __, child) =>
                      FadeTransition(opacity: animation, child: child),
                );
              }

              final tableNumber = uri.queryParameters['table'];
              final promoCode = uri.queryParameters['promo'] ?? uri.queryParameters['voucher'];

              // 1. /@:handle or /@:handle?table=X&promo=Y
              if (segments.isNotEmpty && Uri.decodeComponent(segments.first).startsWith('@')) {
                final rawHandle = Uri.decodeComponent(segments.first).substring(1);
                if (promoCode != null &&
                    promoCode.trim().isNotEmpty &&
                    (tableNumber == null || tableNumber.trim().isEmpty)) {
                  return MaterialPageRoute(
                    settings: settings,
                    builder: (_) => PromoClaimScreen(
                      promoCode: promoCode.trim(),
                      businessIdentifier: rawHandle,
                    ),
                  );
                }
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => StoreRouteLoader(
                    businessId: rawHandle,
                    tableNumber: tableNumber,
                    promoCode: promoCode,
                    autoShowPromoPopup: promoCode != null && promoCode.trim().isNotEmpty,
                  ),
                );
              }

              // 2. /c/:handle or /store/:id or /shop/:id
              if (segments.isNotEmpty && (segments.first == 'c' || segments.first == 'store' || segments.first == 'shop')) {
                final businessId = segments.length > 1 ? segments[1] : '';
                if (promoCode != null &&
                    promoCode.trim().isNotEmpty &&
                    (tableNumber == null || tableNumber.trim().isEmpty)) {
                  return MaterialPageRoute(
                    settings: settings,
                    builder: (_) => PromoClaimScreen(
                      promoCode: promoCode.trim(),
                      businessIdentifier: businessId,
                    ),
                  );
                }
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => StoreRouteLoader(
                    businessId: businessId,
                    tableNumber: tableNumber,
                    promoCode: promoCode,
                    autoShowPromoPopup: promoCode != null && promoCode.trim().isNotEmpty,
                  ),
                );
              }

              // 3. /queue/:businessId or /q/:businessId (e.g. /q/@pisangkrispy or /q/pisangkrispy or /queue/pisangkrispy)
              if (segments.isNotEmpty && (segments.first == 'queue' || segments.first == 'q')) {
                final businessId = segments.length > 1 ? segments[1] : '';
                if (businessId.isNotEmpty) {
                  return MaterialPageRoute(
                    settings: settings,
                    builder: (_) => MyQueueTicketScreen(
                      initialBusinessId: businessId.replaceFirst('@', ''),
                      allowDirectJoin: true,
                    ),
                  );
                }
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const MyQueueTicketScreen(),
                );
              }

              // 3b. /book/:businessId or /b/:businessId (Direct Booking Link for bio/Threads/WhatsApp/QR)
              if (segments.isNotEmpty && (segments.first == 'book' || segments.first == 'b')) {
                final businessId = segments.length > 1 ? segments[1] : '';
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => StoreRouteLoader(
                    businessId: businessId,
                    openBookingDirectly: true,
                    promoCode: promoCode,
                    autoShowPromoPopup: false,
                  ),
                );
              }

              // 4. /p/:id or /post/:id (e.g. /p/1 or /post/uuid)
              if (segments.isNotEmpty && (segments.first == 'v' || segments.first == 'p' || segments.first == 'post')) {
                final postId = segments.length > 1 ? segments[1] : '';
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => PostRouteLoader(postId: postId),
                );
              }

              // 5. /voucher/:code or /promo/:code -> Dedicated Promo Claim Page
              if (segments.isNotEmpty && (segments.first == 'voucher' || segments.first == 'promo')) {
                final code = segments.length > 1
                    ? Uri.decodeComponent(segments[1])
                    : (uri.queryParameters['code'] ?? '');
                final store = uri.queryParameters['store'] ?? uri.queryParameters['shop'] ?? '';
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => PromoClaimScreen(
                    promoCode: code,
                    businessIdentifier: store,
                    tableNumber: tableNumber,
                  ),
                );
              }

              // 5b. /t/:token or /ticket/:token -> Public Shareable Booking Ticket (no login required)
              if (segments.isNotEmpty && (segments.first == 't' || segments.first == 'ticket')) {
                final token = segments.length > 1
                    ? Uri.decodeComponent(segments[1])
                    : (uri.queryParameters['token'] ?? '');
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => PublicBookingTicketScreen(token: token),
                );
              }

              // 6. Clean handle fallback (e.g. /pisangkrispy?table=1) where first segment is NOT reserved
              const reservedRoutes = {
                'tab', 'q', 'queue', 'v', 't', 'ticket', 'login', 'register', 'forgot-password', 'reset-password',
                'customer-home', 'review', 'profile', 'explore', 'bookings',
                'cart', 'chat', 'wallet', 'orders', 'notifications', 'search',
                'privacy', 'terms', 'support', 'about', 'feed', 'api', 'assets',
                'p', 'post', 'receipt', 'e-resit', 'ereceipt', 'my-receipts', 'receipts', 'payment'
              };
              if (segments.isNotEmpty && !reservedRoutes.contains(segments.first.toLowerCase())) {
                final rawHandle = Uri.decodeComponent(segments.first);
                if (promoCode != null &&
                    promoCode.trim().isNotEmpty &&
                    (tableNumber == null || tableNumber.trim().isEmpty)) {
                  return MaterialPageRoute(
                    settings: settings,
                    builder: (_) => PromoClaimScreen(
                      promoCode: promoCode.trim(),
                      businessIdentifier: rawHandle,
                    ),
                  );
                }
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => StoreRouteLoader(
                    businessId: rawHandle,
                    tableNumber: tableNumber,
                    promoCode: promoCode,
                    autoShowPromoPopup: promoCode != null && promoCode.trim().isNotEmpty,
                  ),
                );
              }

              // 4. Default / Home Fallback (Allows public & guest access to satisfy Google OAuth Branding Verification)
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => const CustomerHomeScreen(),
              );
}
