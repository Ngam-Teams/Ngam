import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:ngam/config/app_env_urls.dart';

/// Non-intrusive top pill rendered ONLY in Staging builds (0% visible in Production).
class StagingEnvironmentBadge extends StatelessWidget {
  const StagingEnvironmentBadge({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppEnvUrls.isStaging) return const SizedBox.shrink();

    return IgnorePointer(
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFD97706).withValues(alpha: 0.90),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: const Color(0xFFFEF3C7).withValues(alpha: 0.65),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                'common.staging_badge'.tr(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
