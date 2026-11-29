# Antigravity Agent Guidelines for Ngam & Ngam Business

## 1. Localization (l10n / i18n) Mandate — CRITICAL RULE
- **ZERO HARDCODED TEXT**: Whenever you add, modify, or refactor any UI screen, widget, dialog, toast, placeholder, label, button, error message, or notification, **NEVER** hardcode user-facing strings in Dart.
- **ALWAYS UPDATE L10N FILES**:
  1. Add/update the key in both `assets/translations/en.json` (English) and `assets/translations/ms.json` (Bahasa Melayu).
  2. Use standard dot-notation namespace hierarchy: e.g., `explore.search_hint`, `booking.confirm_title`, `account.full_name`, `feed.comment_placeholder`.
  3. Keep both `en.json` and `ms.json` strictly 1:1 symmetrical (every key in `en.json` must exist in `ms.json` and vice versa).
  4. Call `.tr()` on the string key in Dart widgets (via `package:easy_localization/easy_localization.dart`):
     ```dart
     Text('account.full_name'.tr())
     showGlassToast(context, 'account.update_success'.tr())
     ```
  5. For dynamic variables, use named args:
     ```dart
     'cart.total_items'.tr(args: [count.toString()])
     // In JSON: "total_items": "Total: {} items"
     ```

## 2. Cloudflare R2 for Storage
- Use `R2StorageService` for media/avatar/attachment uploads (zero egress fees, fast CDN via Cloudflare R2).
- Do not use `dart:io File` directly for cross-platform/web uploads; use `XFile` / `Uint8List bytes`.

## 3. Web & PWA Compatibility
- Ensure all screens and services run properly on Flutter Web/PWA as well as Android/iOS.

## 4. Auto Version Bump on Every Commit
- All repositories (`Ngam`, `Ngam_Business`, `Ngam_Admin`, `Ngam_Teams`) include shared Git hooks under `.githooks/` (`pre-commit` & `prepare-commit-msg`).
- On a fresh clone, enable them once with:
  ```bash
  git config core.hooksPath .githooks
  ```
- On every commit, the hook automatically:
  1. Bumps `pubspec.yaml` patch & build number (`X.Y.Z+B` -> `X.Y.(Z+1)+(B+1)`), unless `pubspec.yaml` was already manually bumped in the commit.
  2. Syncs `web/version.json` (`version`, `build_number`, `released_at`).
  3. Syncs `AppUpdateService.fallbackVersion` in `app_update_service.dart`.
  4. Appends `(vX.Y.Z+B)` to the commit subject if not already present.
- After completing and verifying changes, update `web/version.json`'s `changelog`, commit (letting `.githooks` bump the version), and push automatically.
- To bypass for a single commit, run `SKIP_VERSION_BUMP=1 git commit ...`.

## 5. Supabase SQL Migration Naming & Header Standard (ALL-CAPS)
- Whenever creating or sharing any Supabase SQL migration or script, **ALWAYS** include an **ALL-CAPS** header title at the very top of the SQL file using the format:
  ```sql
  -- ==============================================================================
  -- CATEGORY: SHORT CLEAR UPPERCASE TITLE
  -- Tarikh : YYYY-MM-DD
  -- Fail   : YYYYMMDD_migration_filename.sql
  -- ==============================================================================
  ```
- Also state the same ALL-CAPS `CATEGORY: TITLE` label in chat so the user can directly name and organize saved queries in Supabase SQL Editor.
- Use one of these standardized **ALL-CAPS** categories:
  - `SECURITY PATCH:` — RLS policies, permissions, security hardening, signature/auth protection
  - `INVENTORY:` — Product stock, atomic deduction/restoration, variants, stock thresholds
  - `PAYMENT:` — CHIP, DuitNow QR/OBW, vouchers, commissions, refunds, payouts
  - `ORDER:` — Customer orders, `order_items`, order statuses, POS counter orders
  - `BOOKING:` — Time-slot bookings, overnight stays, cat hotel, overlap validation
  - `BUSINESS:` — Business profiles, 3-layer taxonomy/categories, operating hours
  - `USER & AUTH:` — User profiles, roles, MFA, staff/team members
  - `WALLET & POINTS:` — NgamPay, Ngam Points, loyalty stamps, cashback
  - `CHAT & DISPUTE:` — Customer-merchant chat, support tickets, order disputes
  - `AUDIT & LOG:` — Audit trails (`Before -> After` diffs), system logs
  - `HOTFIX:` — Urgent production bug fixes
  - `PERFORMANCE:` — Indexes, materialized views, query optimizations

## 6. WebGL-Safe & Resilient Network Images Mandate (CRITICAL — Web/PWA & Mobile)
- **NEVER** use raw `DecorationImage(image: NetworkImage(...))` without `errorBuilder` or `Image.network` without `cacheWidth` on Flutter Web/PWA — Android Chrome evicts full-res WebGL textures on background/resume, leaving blank circles/cards.
- **ALWAYS** use **`NgamNetworkImage`** (`lib/widgets/ngam_network_image.dart` in both `Ngam` and `Ngam_Business`) — or `NaturalAspectNetworkImage` for masonry grids — for all new and refactored network images.
- Every network image MUST include:
  1. `cacheWidth` (e.g. `160–240` for avatars/thumbs, `500–600` for cards, `900–1080` for hero/covers) to prevent WebGL OOM/eviction.
  2. `gaplessPlayback: true` and a graceful `errorBuilder` fallback (never a blank container).
  3. Transparent PNG/WebP support: never put a solid black background behind product cutouts, never pass `imageQuality` to `ImagePicker` when picking product photos (preserves alpha transparency), and use `BoxFit.contain` for `.png`/`.webp` cutouts.
- Global Web/PWA resume recovery (`NaturalImageAspectCache.notifyAppResumed()` in `Ngam` and `WebImageRecovery.notifyAppResumed()` in `Ngam_Business`) is wired in `main.dart` to purge `imageCache.clear()` + `clearLiveImages()` and re-resolve every mounted `Image`/`DecoratedBox` across the entire app on resume.
