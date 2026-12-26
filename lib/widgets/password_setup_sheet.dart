import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/ngam_surface_tokens.dart';
import 'glass_toast.dart';

/// Returns true if the currently signed-in Supabase user already has an
/// email/password identity linked (as opposed to Google/Apple-only OAuth).
bool hasEmailPasswordIdentity() {
  final user = Supabase.instance.client.auth.currentUser;
  if (user == null) return false;
  final identities = user.identities ?? const <UserIdentity>[];
  if (identities.any((i) => i.provider == 'email')) return true;
  final providers = user.appMetadata['providers'];
  if (providers is List && providers.contains('email')) return true;
  return false;
}

/// Opens a clean Graphite Neutral bottom sheet allowing:
/// - Google/OAuth-only users to set a password directly (no current password needed)
/// - Email+password users to change their password (verifies current password first)
Future<bool> showPasswordSetupSheet(BuildContext context) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _PasswordSetupSheet(),
  );
  return result == true;
}

class _PasswordSetupSheet extends StatefulWidget {
  const _PasswordSetupSheet();

  @override
  State<_PasswordSetupSheet> createState() => _PasswordSetupSheetState();
}

class _PasswordSetupSheetState extends State<_PasswordSetupSheet> {
  static const Color _brandBlue = Color(0xFF2196F3);
  static const Color _errorRed = Color(0xFFEF4444);

  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isSaving = false;

  String? _currentError;
  String? _newError;
  String? _confirmError;

  late final bool _hasPassword;
  late final String _userEmail;

  @override
  void initState() {
    super.initState();
    _hasPassword = hasEmailPasswordIdentity();
    _userEmail = Supabase.instance.client.auth.currentUser?.email ?? '';
  }

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  OutlineInputBorder _border(bool hasError, {bool focused = false}) {
    if (hasError) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _errorRed, width: 1.2),
      );
    }
    if (focused) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _brandBlue, width: 1.2),
      );
    }
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    );
  }

  Widget _buildError(String? err) {
    if (err == null || err.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Text(
        err,
        style: const TextStyle(
          color: _errorRed,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    FocusScope.of(context).unfocus();

    final currentPass = _currentCtrl.text.trim();
    final newPass = _newCtrl.text.trim();
    final confirmPass = _confirmCtrl.text.trim();

    String? curErr;
    String? newErr;
    String? confErr;

    if (_hasPassword && currentPass.isEmpty) {
      curErr = 'password_setup.error_current_required'.tr();
    }
    if (newPass.length < 6) {
      newErr = 'password_setup.error_min_length'.tr();
    }
    if (confirmPass != newPass || confirmPass.isEmpty) {
      confErr = 'password_setup.error_mismatch'.tr();
    }

    if (curErr != null || newErr != null || confErr != null) {
      setState(() {
        _currentError = curErr;
        _newError = newErr;
        _confirmError = confErr;
      });
      return;
    }

    setState(() {
      _currentError = null;
      _newError = null;
      _confirmError = null;
      _isSaving = true;
    });

    try {
      final client = Supabase.instance.client;
      if (_hasPassword && _userEmail.isNotEmpty) {
        try {
          await client.auth.signInWithPassword(
            email: _userEmail,
            password: currentPass,
          );
        } catch (_) {
          if (mounted) {
            setState(() {
              _isSaving = false;
              _currentError = 'password_setup.error_current_wrong'.tr();
            });
          }
          return;
        }
      }

      await client.auth.updateUser(UserAttributes(password: newPass));
      try {
        await client.auth.refreshSession();
      } catch (_) {}

      if (mounted) {
        showGlassToast(
          context,
          _hasPassword
              ? 'password_setup.success_changed'.tr()
              : 'password_setup.success_set'.tr(),
          type: GlassToastType.success,
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceAll('AuthException: ', '').replaceAll('Exception: ', '');
        setState(() => _newError = msg);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1E1E1E);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF4B5563);
    final textHint = isDark ? Colors.white30 : const Color(0xFF9CA3AF);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: NgamSurfaceTokens.cardBg(isDark),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 22 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.black.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedLockPassword,
                    color: _brandBlue,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _hasPassword
                          ? 'password_setup.change_password_title'.tr()
                          : 'password_setup.set_password_title'.tr(),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!_hasPassword && _userEmail.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: NgamSurfaceTokens.subCardDecoration(
                    isDark: isDark,
                    radius: 14,
                  ),
                  child: Text(
                    'password_setup.google_linked_note'.tr(args: [_userEmail]),
                    style: TextStyle(
                      color: textSecondary,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ] else ...[
                Text(
                  'password_setup.change_password_subtitle'.tr(),
                  style: TextStyle(color: textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
              ],

              if (_hasPassword) ...[
                Text(
                  'password_setup.current_password'.tr(),
                  style: TextStyle(
                    color: textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _currentCtrl,
                  obscureText: _obscureCurrent,
                  onChanged: (_) {
                    if (_currentError != null) {
                      setState(() => _currentError = null);
                    }
                  },
                  style: TextStyle(color: textPrimary, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'password_setup.current_password_hint'.tr(),
                    hintStyle: TextStyle(color: textHint),
                    filled: true,
                    fillColor: NgamSurfaceTokens.subCardBg(isDark),
                    border: _border(_currentError != null),
                    enabledBorder: _border(_currentError != null),
                    focusedBorder: _border(_currentError != null, focused: true),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => _obscureCurrent = !_obscureCurrent),
                      icon: HugeIcon(
                        icon: _obscureCurrent
                            ? HugeIcons.strokeRoundedView
                            : HugeIcons.strokeRoundedViewOff,
                        color: textSecondary,
                        size: 18,
                      ),
                    ),
                  ),
                ),
                _buildError(_currentError),
                const SizedBox(height: 14),
              ],

              Text(
                'password_setup.new_password'.tr(),
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _newCtrl,
                obscureText: _obscureNew,
                onChanged: (_) {
                  if (_newError != null) setState(() => _newError = null);
                },
                style: TextStyle(color: textPrimary, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'password_setup.new_password_hint'.tr(),
                  hintStyle: TextStyle(color: textHint),
                  filled: true,
                  fillColor: NgamSurfaceTokens.subCardBg(isDark),
                  border: _border(_newError != null),
                  enabledBorder: _border(_newError != null),
                  focusedBorder: _border(_newError != null, focused: true),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscureNew = !_obscureNew),
                    icon: HugeIcon(
                      icon: _obscureNew
                          ? HugeIcons.strokeRoundedView
                          : HugeIcons.strokeRoundedViewOff,
                      color: textSecondary,
                      size: 18,
                    ),
                  ),
                ),
              ),
              _buildError(_newError),
              const SizedBox(height: 14),

              Text(
                'password_setup.confirm_password'.tr(),
                style: TextStyle(
                  color: textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _confirmCtrl,
                obscureText: _obscureConfirm,
                onChanged: (_) {
                  if (_confirmError != null) {
                    setState(() => _confirmError = null);
                  }
                },
                onSubmitted: (_) => _submit(),
                style: TextStyle(color: textPrimary, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'password_setup.confirm_password_hint'.tr(),
                  hintStyle: TextStyle(color: textHint),
                  filled: true,
                  fillColor: NgamSurfaceTokens.subCardBg(isDark),
                  border: _border(_confirmError != null),
                  enabledBorder: _border(_confirmError != null),
                  focusedBorder: _border(_confirmError != null, focused: true),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                    icon: HugeIcon(
                      icon: _obscureConfirm
                          ? HugeIcons.strokeRoundedView
                          : HugeIcons.strokeRoundedViewOff,
                      color: textSecondary,
                      size: 18,
                    ),
                  ),
                ),
              ),
              _buildError(_confirmError),
              const SizedBox(height: 22),

              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _brandBlue,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _hasPassword
                              ? 'password_setup.save_change_btn'.tr()
                              : 'password_setup.save_set_btn'.tr(),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
