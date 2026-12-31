import 'dart:async';
import 'dart:convert';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:hugeicons/hugeicons.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/pwa_reloader.dart';
import '../widgets/glass_box.dart';
import '../widgets/glass_toast.dart';

class AppReleaseInfo {
  final String version;
  final String title;
  final String changelog;
  final String downloadUrl;
  final String releaseUrl;
  final DateTime? publishedAt;
  final bool isWebReloadReady;

  AppReleaseInfo({
    required this.version,
    required this.title,
    required this.changelog,
    required this.downloadUrl,
    required this.releaseUrl,
    this.publishedAt,
    this.isWebReloadReady = false,
  });
}

class AppUpdateService {
  static const String fallbackVersion = '1.0.439';
  static const String _compiledVersion = String.fromEnvironment('APP_VERSION');
  static String get _bundledVersion =>
      _compiledVersion.isNotEmpty ? _compiledVersion : fallbackVersion;

  static String? _cachedVersion;
  static bool _startupDialogShown = false;
  static String? _lastNotifiedVersion;
  static Timer? _periodicTimer;

  static final ValueNotifier<String> versionNotifier = ValueNotifier<String>(_bundledVersion);
  static final ValueNotifier<AppReleaseInfo?> availableUpdateNotifier = ValueNotifier<AppReleaseInfo?>(null);

  static String get currentVersion => _cachedVersion ?? _bundledVersion;

  static const String appName = 'Ngam';
  static const String repoName = 'Ngam';
  static const String orgName = 'Ngam-Teams';

  /// Get active installed app version dynamically from platform.
  /// On Web/PWA, PackageInfo.fromPlatform() fetches /version.json from the server,
  /// which would return the NEW server version instead of the running JS/WASM bundle!
  /// Always use the compiled-in version on Web (--dart-define=APP_VERSION or fallbackVersion).
  static Future<String> getAppVersion() async {
    if (_cachedVersion != null && _cachedVersion!.isNotEmpty) {
      return _cachedVersion!;
    }
    if (kIsWeb) {
      _cachedVersion = _bundledVersion;
      versionNotifier.value = _bundledVersion;
      return _bundledVersion;
    }
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) {
        _cachedVersion = info.version;
        versionNotifier.value = _cachedVersion!;
        return _cachedVersion!;
      }
    } catch (e) {
      debugPrint('[AppUpdateService] Error fetching package version: $e');
    }
    versionNotifier.value = _bundledVersion;
    return _bundledVersion;
  }

  /// Compare semantic versions (e.g. "1.0.28" vs "1.0.27")
  static bool isNewerVersion(String remote, String current) {
    try {
      final cleanRemote = remote.replaceAll(RegExp(r'[^0-9.]'), '');
      final cleanCurrent = current.replaceAll(RegExp(r'[^0-9.]'), '');

      final rParts = cleanRemote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final cParts = cleanCurrent.split('.').map((e) => int.tryParse(e) ?? 0).toList();

      final maxLen = rParts.length > cParts.length ? rParts.length : cParts.length;
      while (rParts.length < maxLen) {
        rParts.add(0);
      }
      while (cParts.length < maxLen) {
        cParts.add(0);
      }

      for (int i = 0; i < maxLen; i++) {
        if (rParts[i] > cParts[i]) return true;
        if (rParts[i] < cParts[i]) return false;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Fetch live deployed Web / PWA version and changelog from root /version.json
  static Future<({String version, String changelog})?> _fetchWebLiveVersion() async {
    if (!kIsWeb) return null;
    try {
      final uri = Uri.base.resolve('/version.json?t=${DateTime.now().millisecondsSinceEpoch}');
      final response = await http
          .get(
            uri,
            headers: const {
              'Cache-Control': 'no-cache, no-store, must-revalidate',
              'Pragma': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map && decoded['version'] != null) {
          final ver = decoded['version'].toString().trim();
          final changelog = (decoded['changelog'] ?? '').toString().trim();
          if (ver.isNotEmpty) return (version: ver, changelog: changelog);
        }
      }
    } catch (e) {
      debugPrint('[AppUpdateService] Error fetching web /version.json: $e');
    }
    return null;
  }

  /// Check live Web /version.json (on Web) or GitHub Releases API (on native) for latest update
  static Future<AppReleaseInfo?> checkForUpdate({
    String? current,
    String repo = repoName,
  }) async {
    try {
      final activeVersion = current ?? await getAppVersion();

      AppReleaseInfo? result;
      if (kIsWeb && repo == repoName) {
        final webInfo = await _fetchWebLiveVersion();
        if (webInfo != null && isNewerVersion(webInfo.version, activeVersion)) {
          result = AppReleaseInfo(
            version: webInfo.version,
            title: '$appName v${webInfo.version}',
            changelog: webInfo.changelog,
            downloadUrl: 'https://github.com/$orgName/$repo/releases',
            releaseUrl: 'https://github.com/$orgName/$repo/releases',
            isWebReloadReady: true,
          );
        }
      } else {
        final ghRelease = await _fetchGitHubRelease(repo);
        if (ghRelease != null && isNewerVersion(ghRelease.version, activeVersion)) {
          result = AppReleaseInfo(
            version: ghRelease.version,
            title: ghRelease.title,
            changelog: ghRelease.changelog,
            downloadUrl: ghRelease.downloadUrl,
            releaseUrl: ghRelease.releaseUrl,
            publishedAt: ghRelease.publishedAt,
            isWebReloadReady: false,
          );
        }
      }

      if (repo == repoName) {
        availableUpdateNotifier.value = result;
      }
      return result;
    } catch (e) {
      debugPrint('[AppUpdateService] Error checking for update: $e');
      return null;
    }
  }

  static Future<AppReleaseInfo?> _fetchGitHubRelease(String repo) async {
    try {
      final uri = Uri.parse('https://api.github.com/repos/$orgName/$repo/releases/latest');
      final response = await http
          .get(
            uri,
            headers: kIsWeb
                ? const {'Accept': 'application/vnd.github.v3+json'}
                : const {
                    'User-Agent': 'NgamApp',
                    'Accept': 'application/vnd.github.v3+json',
                  },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        return null;
      }

      final data = json.decode(response.body) as Map<String, dynamic>;
      final tagName = data['tag_name'] as String? ?? '';
      final releaseName = data['name'] as String? ?? tagName;
      final changelog = data['body'] as String? ?? '';
      final htmlUrl = data['html_url'] as String? ?? 'https://github.com/$orgName/$repo/releases';

      final publishedStr = data['published_at'] as String?;
      DateTime? publishedAt;
      if (publishedStr != null) {
        publishedAt = DateTime.tryParse(publishedStr);
      }

      String downloadUrl = htmlUrl;
      final assets = data['assets'] as List<dynamic>? ?? [];
      for (final asset in assets) {
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('.apk')) {
          downloadUrl = asset['browser_download_url'] as String? ?? downloadUrl;
          break;
        }
      }

      final remoteVersion = tagName.replaceFirst('v', '').trim();
      if (remoteVersion.isEmpty) return null;

      return AppReleaseInfo(
        version: remoteVersion,
        title: releaseName,
        changelog: changelog,
        downloadUrl: downloadUrl,
        releaseUrl: htmlUrl,
        publishedAt: publishedAt,
      );
    } catch (e) {
      debugPrint('[AppUpdateService] GitHub release lookup error: $e');
      return null;
    }
  }

  /// Launch download URL
  static Future<void> launchDownload(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// Show gorgeous modern glassmorphic dialog when an update is found
  static Future<void> showUpdateDialog(
    BuildContext context,
    AppReleaseInfo update, {
    String? current,
  }) async {
    final activeCurrent = current ?? await getAppVersion();
    if (!context.mounted) return;

    final String changelogText = update.changelog.trim().isNotEmpty
        ? update.changelog.trim()
        : 'app_update.fallback_changelog'.tr();

    final frostedGlow = [
      Shadow(color: Colors.white.withValues(alpha: 0.45), blurRadius: 8),
      Shadow(
        color: Colors.black.withValues(alpha: 0.25),
        offset: const Offset(0.5, 0.5),
        blurRadius: 0,
      ),
    ];

    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        bool isReloading = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return PopScope(
              canPop: !isReloading,
              child: Dialog(
                backgroundColor: Colors.transparent,
                elevation: 0,
                insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 400,
                      maxHeight: MediaQuery.of(ctx).size.height * 0.85,
                    ),
                    child: GlassContainer(
                      useOwnLayer: true,
                      quality: GlassQuality.standard,
                      shape: const LiquidRoundedSuperellipse(borderRadius: 24.0),
                      settings: const LiquidGlassSettings(
                        thickness: 0.1,
                        blur: 16.0,
                        glassColor: Colors.transparent,
                        lightAngle: 45.0,
                        lightIntensity: 0.1,
                        ambientStrength: 1.0,
                        saturation: 1.0,
                        chromaticAberration: 0.0,
                      ),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Top header with glowing rocket icon & title
                              Row(
                                children: [
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedRocket,
                                    color: Color(0xFF38BDF8),
                                    size: 22,
                                    strokeWidth: 2.2,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'app_update.update_available'.tr(),
                                          style: TextStyle(
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                            shadows: frostedGlow,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          kIsWeb && update.isWebReloadReady
                                              ? 'app_update.web_update_ready_subtitle'.tr()
                                              : 'app_update.update_ready_subtitle'.tr(),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.white.withValues(alpha: 0.65),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),

                              // Version Pill Badge + optional release link on Web
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.06),
                                      borderRadius: BorderRadius.circular(100),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.14),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            'app_update.current_version_label'.tr(args: [activeCurrent]),
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: Colors.white.withValues(alpha: 0.7),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        const HugeIcon(
                                          icon: HugeIcons.strokeRoundedArrowRight01,
                                          size: 14,
                                          color: Color(0xFF0284C7),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0284C7).withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(100),
                                          ),
                                          child: Text(
                                            'v${update.version}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF38BDF8),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (kIsWeb && update.releaseUrl.isNotEmpty)
                                    InkWell(
                                      borderRadius: BorderRadius.circular(100),
                                      onTap: isReloading ? null : () => launchDownload(update.releaseUrl),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.06),
                                          borderRadius: BorderRadius.circular(100),
                                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const HugeIcon(icon: HugeIcons.strokeRoundedLinkSquare02, size: 13, color: Color(0xFF38BDF8)),
                                            const SizedBox(width: 5),
                                            Text(
                                              'app_update.view_release'.tr(),
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF38BDF8),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // Description
                              Text(
                                kIsWeb
                                    ? 'app_update.web_update_desc'.tr(args: [appName, update.version])
                                    : 'app_update.update_desc'.tr(args: [appName]),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: Colors.white.withValues(alpha: 0.78),
                                  height: 1.45,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),

                              // Changelog Box ("What's New")
                              if (changelogText.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                Container(
                                  constraints: const BoxConstraints(maxHeight: 190),
                                  width: double.infinity,
                                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.10),
                                    ),
                                  ),
                                  child: SingleChildScrollView(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            const HugeIcon(
                                              icon: HugeIcons.strokeRoundedSparkles,
                                              color: Color(0xFF42A5F5),
                                              size: 14,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'app_update.whats_new_title'.tr(),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          changelogText,
                                          style: TextStyle(
                                            fontSize: 12.2,
                                            color: Colors.white.withValues(alpha: 0.82),
                                            height: 1.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 20),

                              // Action buttons (Frosted Glass Pill + Vibrant Pill)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (!isReloading) ...[
                                    Flexible(
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          onTap: () => Navigator.of(ctx).pop(),
                                          borderRadius: BorderRadius.circular(100),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(100),
                                              color: Colors.white.withValues(alpha: 0.08),
                                              border: Border.all(
                                                color: Colors.white.withValues(alpha: 0.15),
                                                width: 1.0,
                                              ),
                                            ),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                'app_update.remind_later'.tr(),
                                                maxLines: 1,
                                                style: const TextStyle(
                                                  color: Colors.white70,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  Flexible(
                                    child: Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: isReloading
                                            ? null
                                            : () {
                                                if (kIsWeb) {
                                                  setDialogState(() => isReloading = true);
                                                  if (context.mounted) {
                                                    showGlassToast(
                                                      context,
                                                      'app_update.reloading_web'.tr(),
                                                      type: GlassToastType.info,
                                                      color: const Color(0xFF0284C7),
                                                    );
                                                  }
                                                  reloadWebPwa(update.version);
                                                } else {
                                                  Navigator.of(ctx).pop();
                                                  launchDownload(update.downloadUrl);
                                                }
                                              },
                                        borderRadius: BorderRadius.circular(100),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(100),
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                const Color(0xFF0284C7).withValues(alpha: 0.90),
                                                const Color(0xFF0369A1).withValues(alpha: 0.78),
                                              ],
                                            ),
                                            border: Border.all(
                                              color: const Color(0xFF38BDF8).withValues(alpha: 0.60),
                                              width: 1.0,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: const Color(0xFF0284C7).withValues(alpha: 0.30),
                                                blurRadius: 12,
                                                offset: const Offset(0, 3),
                                              ),
                                            ],
                                          ),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (isReloading)
                                                  const SizedBox(
                                                    width: 15,
                                                    height: 15,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                else if (kIsWeb)
                                                  const HugeIcon(icon: HugeIcons.strokeRoundedRefresh, color: Colors.white, size: 16)
                                                else
                                                  const HugeIcon(icon: HugeIcons.strokeRoundedDownload01, color: Colors.white, size: 16),
                                                const SizedBox(width: 6),
                                                Text(
                                                  isReloading
                                                      ? 'app_update.reloading_web'.tr()
                                                      : (kIsWeb ? 'app_update.reload_now'.tr() : 'app_update.update_now'.tr()),
                                                  maxLines: 1,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: 0.1,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Automatically check on app startup (and periodically) and notify via toast + dialog
  static Future<void> checkOnStartup(
    BuildContext context, {
    String? current,
    String repo = repoName,
  }) async {
    Future<void> runCheck() async {
      if (!context.mounted) return;
      final activeCurrent = current ?? await getAppVersion();
      final update = await checkForUpdate(current: activeCurrent, repo: repo);
      if (update != null && context.mounted) {
        if (_lastNotifiedVersion != update.version) {
          _lastNotifiedVersion = update.version;
          showGlassToast(
            context,
            'app_update.update_available_tap'.tr(args: [update.version]),
            type: GlassToastType.info,
            color: const Color(0xFF0284C7),
            duration: const Duration(seconds: 5),
          );
        }
        if (!_startupDialogShown) {
          _startupDialogShown = true;
          await showUpdateDialog(context, update, current: activeCurrent);
        }
      }
    }

    _periodicTimer ??= Timer.periodic(const Duration(minutes: 5), (_) {
      runCheck();
    });

    await Future.delayed(const Duration(seconds: 2));
    await runCheck();
  }

  /// Explicit check triggered from Settings / Sidebar / Login page with user feedback
  static Future<void> checkManually(
    BuildContext context, {
    String? current,
    String repo = repoName,
  }) async {
    showGlassToast(
      context,
      'app_update.checking'.tr(),
      type: GlassToastType.info,
      color: Colors.blueAccent,
      duration: const Duration(seconds: 2),
    );

    final activeCurrent = current ?? await getAppVersion();
    final update = await checkForUpdate(current: activeCurrent, repo: repo);
    if (!context.mounted) return;

    if (update != null) {
      await showUpdateDialog(context, update, current: activeCurrent);
    } else {
      showGlassToast(
        context,
        'app_update.latest_version'.tr(args: [appName, activeCurrent]),
        type: GlassToastType.success,
        duration: const Duration(seconds: 3),
      );
    }
  }
}
