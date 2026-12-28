import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../providers/auth_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/app_update_service.dart';
import '../../utils/constants.dart';
import '../../widgets/ngam_aurora_auth_shell.dart';
import '../../widgets/password_strength_checklist.dart';

// =============================================================================
// Ngam App — Unified Aurora Auth Portal (2-Column Desktop + Centered Mobile)
// =============================================================================

enum AuthScreenMode { login, register, forgotPassword }

class LoginScreen extends StatefulWidget {
  final AuthScreenMode initialMode;
  const LoginScreen({super.key, this.initialMode = AuthScreenMode.login});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  late AuthScreenMode _currentMode;

  // Login controllers
  final _loginFormKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;

  // Register controllers
  final _regFormKey = GlobalKey<FormState>();
  final _regNameController = TextEditingController();
  final _regEmailController = TextEditingController();
  final _regPasswordController = TextEditingController();
  bool _regObscurePassword = true;

  // Forgot Password controllers
  final _forgotFormKey = GlobalKey<FormState>();
  final _forgotEmailController = TextEditingController();
  bool _forgotEmailSent = false;

  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _currentMode = widget.initialMode;
    AppUpdateService.getAppVersion();
    AppUpdateService.checkForUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FlutterNativeSplash.remove();
    });
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOutCubic,
    );
    _fadeController.forward();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _regNameController.dispose();
    _regEmailController.dispose();
    _regPasswordController.dispose();
    _forgotEmailController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    if (!_loginFormKey.currentState!.validate()) return;

    final authProvider = context.read<AuthProvider>();
    final success = await authProvider.signIn(
      email: _emailController.text.trim(),
      password: _passwordController.text,
    );

    if (success && mounted) {
      Navigator.pushReplacementNamed(context, '/customer-home');
    }
  }

  Future<void> _handleRegister() async {
    if (!_regFormKey.currentState!.validate()) return;

    final authProvider = context.read<AuthProvider>();
    final success = await authProvider.signUp(
      email: _regEmailController.text.trim(),
      password: _regPasswordController.text,
      name: _regNameController.text.trim(),
      phone: 'N/A',
      role: UserRole.customer,
    );

    if (success && mounted) {
      Navigator.pushReplacementNamed(context, '/customer-home');
    }
  }

  Future<void> _handleForgotPassword() async {
    if (!_forgotFormKey.currentState!.validate()) return;

    final authProvider = context.read<AuthProvider>();
    final success =
        await authProvider.resetPassword(_forgotEmailController.text.trim());

    if (success && mounted) {
      setState(() {
        _forgotEmailSent = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final isDark = themeProvider.isDarkMode;
    final palette = NgamAuthPalette(isDark);

    return Scaffold(
      backgroundColor: palette.scaffoldBg,
      body: FadeTransition(
        opacity: _fadeAnimation,
        child: NgamAuroraAuthShell(
          isDark: isDark,
          productPill: 'auth.product_pill'.tr(),
          pillAccent: NgamAuthPalette.accentBlue,
          heroTitle: 'auth.hero_title'.tr(),
          heroSubtitle: 'auth.portal_tagline'.tr(),
          features: [
            NgamAuthFeatureItem(
              icon: HugeIcons.strokeRoundedStore01,
              text: 'auth.hero_bullet_1'.tr(),
            ),
            NgamAuthFeatureItem(
              icon: HugeIcons.strokeRoundedShieldEnergy,
              text: 'auth.hero_bullet_2'.tr(),
            ),
            NgamAuthFeatureItem(
              icon: HugeIcons.strokeRoundedSparkles,
              text: 'auth.hero_bullet_3'.tr(),
            ),
          ],
          copyrightText: 'auth.portal_copyright'.tr(),
          topLeftAction: Tooltip(
            message: 'auth.tooltip_home'.tr(),
            child: IconButton(
              onPressed: () {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                } else {
                  Navigator.of(context).pushReplacementNamed('/customer-home');
                }
              },
              splashRadius: 20,
              visualDensity: VisualDensity.compact,
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedHome01,
                color: palette.textPrimary,
                size: 20,
              ),
            ),
          ),
          onToggleLanguage: () {
            if (context.locale.languageCode == 'en') {
              context.setLocale(const Locale('ms'));
            } else {
              context.setLocale(const Locale('en'));
            }
          },
          languageTooltip: 'auth.tooltip_language'.tr(),
          onToggleTheme: () => themeProvider.toggleTheme(),
          themeTooltip: 'auth.tooltip_theme'.tr(),
          card: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, anim) =>
                FadeTransition(opacity: anim, child: child),
            child: _buildActiveCard(context, palette),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveCard(BuildContext context, NgamAuthPalette palette) {
    switch (_currentMode) {
      case AuthScreenMode.register:
        return _buildRegisterCard(context, palette);
      case AuthScreenMode.forgotPassword:
        return _buildForgotPasswordCard(context, palette);
      case AuthScreenMode.login:
        return _buildLoginCard(context, palette);
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 1. LOGIN CARD
  // ───────────────────────────────────────────────────────────────────────────
  Widget _buildLoginCard(BuildContext context, NgamAuthPalette palette) {
    return KeyedSubtree(
      key: const ValueKey('login_card'),
      child: Form(
        key: _loginFormKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'auth.login_title'.tr(),
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'auth.login_subtitle'.tr(),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: palette.textSecondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),

            // Email
            _fieldLabel('auth.email_label'.tr(), palette),
            const SizedBox(height: 5),
            TextFormField(
              controller: _emailController,
              style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: palette.inputDecoration(
                hintText: 'auth.email_hint'.tr(),
                prefixIcon: HugeIcons.strokeRoundedMail01,
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'auth.val_enter_email'.tr();
                }
                if (!value.contains('@')) return 'auth.val_invalid_email'.tr();
                return null;
              },
            ),
            const SizedBox(height: 12),

            // Password
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _fieldLabel('auth.password_label'.tr(), palette),
                GestureDetector(
                  onTap: () {
                    final frontEmail = _emailController.text.trim();
                    if (frontEmail.isNotEmpty) {
                      _forgotEmailController.text = frontEmail;
                    }
                    setState(() {
                      _forgotEmailSent = false;
                      _currentMode = AuthScreenMode.forgotPassword;
                    });
                  },
                  child: Text(
                    'auth.forgot_password'.tr(),
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: NgamAuthPalette.accentBlue,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            TextFormField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _handleLogin(),
              decoration: palette.inputDecoration(
                hintText: '••••••••',
                prefixIcon: HugeIcons.strokeRoundedLockPassword,
                suffixIcon: IconButton(
                  icon: HugeIcon(
                    icon: _obscurePassword
                        ? HugeIcons.strokeRoundedViewOff
                        : HugeIcons.strokeRoundedView,
                    color: palette.textSecondary,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: (value) => (value == null || value.isEmpty)
                  ? 'auth.val_enter_password'.tr()
                  : null,
            ),
            const SizedBox(height: 18),

            _buildErrorConsumer(),

            // Primary Sign In Button
            Consumer<AuthProvider>(
              builder: (context, auth, _) => _primaryButton(
                label: 'auth.sign_in_btn'.tr(),
                isLoading: auth.isLoading,
                onPressed: _handleLogin,
              ),
            ),
            const SizedBox(height: 12),

            _buildDivider(palette),
            const SizedBox(height: 11),

            _buildGoogleButton(palette),
            const SizedBox(height: 14),

            // Switch to Register
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'auth.no_account'.tr(),
                  style: GoogleFonts.inter(
                      fontSize: 12.5, color: palette.textSecondary),
                ),
                GestureDetector(
                  onTap: () {
                    final frontEmail = _emailController.text.trim();
                    if (_regEmailController.text.trim().isEmpty &&
                        frontEmail.isNotEmpty) {
                      _regEmailController.text = frontEmail;
                    }
                    setState(() => _currentMode = AuthScreenMode.register);
                  },
                  child: Text(
                    'auth.sign_up'.tr(),
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: NgamAuthPalette.accentBlue,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Guest Mode Button
            SizedBox(
              height: 44,
              child: OutlinedButton(
                onPressed: () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  } else {
                    Navigator.of(context)
                        .pushReplacementNamed('/customer-home');
                  }
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: BorderSide(color: palette.secondaryBtnBorder),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  backgroundColor: palette.secondaryBtnBg,
                ),
                child: Text(
                  'auth.explore_as_guest'.tr(),
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary.withValues(alpha: 0.90),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 2. REGISTER CARD
  // ───────────────────────────────────────────────────────────────────────────
  Widget _buildRegisterCard(BuildContext context, NgamAuthPalette palette) {
    return KeyedSubtree(
      key: const ValueKey('register_card'),
      child: Form(
        key: _regFormKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'auth.register_title'.tr(),
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'auth.register_subtitle'.tr(),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: palette.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),

            // Full Name
            _fieldLabel('auth.full_name_label'.tr(), palette),
            const SizedBox(height: 6),
            TextFormField(
              controller: _regNameController,
              style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: palette.inputDecoration(
                hintText: 'auth.name_hint'.tr(),
                prefixIcon: HugeIcons.strokeRoundedUser,
              ),
              validator: (val) => (val == null || val.trim().isEmpty)
                  ? 'auth.val_enter_name'.tr()
                  : null,
            ),
            const SizedBox(height: 14),

            // Email
            _fieldLabel('auth.email_label'.tr(), palette),
            const SizedBox(height: 6),
            TextFormField(
              controller: _regEmailController,
              style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: palette.inputDecoration(
                hintText: 'auth.email_hint'.tr(),
                prefixIcon: HugeIcons.strokeRoundedMail01,
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'auth.val_enter_email'.tr();
                }
                if (!val.contains('@')) return 'auth.val_invalid_email'.tr();
                return null;
              },
            ),
            const SizedBox(height: 14),

            // Password
            _fieldLabel('auth.password_label'.tr(), palette),
            const SizedBox(height: 6),
            TextFormField(
              controller: _regPasswordController,
              obscureText: _regObscurePassword,
              style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _handleRegister(),
              decoration: palette.inputDecoration(
                hintText: '••••••••',
                prefixIcon: HugeIcons.strokeRoundedLockKey,
                suffixIcon: IconButton(
                  icon: HugeIcon(
                    icon: _regObscurePassword
                        ? HugeIcons.strokeRoundedViewOffSlash
                        : HugeIcons.strokeRoundedView,
                    color: palette.textSecondary,
                    size: 18,
                  ),
                  onPressed: () => setState(
                      () => _regObscurePassword = !_regObscurePassword),
                ),
              ),
              validator: (val) {
                if (val == null || val.isEmpty) {
                  return 'auth.val_enter_password'.tr();
                }
                if (!PasswordRequirements.isValid(val)) {
                  return 'auth.pw_requirements_error'.tr();
                }
                return null;
              },
            ),
            PasswordStrengthChecklist(controller: _regPasswordController),
            const SizedBox(height: 22),

            _buildErrorConsumer(),

            Consumer<AuthProvider>(
              builder: (context, auth, _) => _primaryButton(
                label: 'auth.register_title'.tr(),
                isLoading: auth.isLoading,
                onPressed: _handleRegister,
              ),
            ),
            const SizedBox(height: 16),

            _buildDivider(palette),
            const SizedBox(height: 14),
            _buildGoogleButton(palette),
            const SizedBox(height: 18),

            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'auth.have_account'.tr(),
                  style: GoogleFonts.inter(
                      fontSize: 12.5, color: palette.textSecondary),
                ),
                GestureDetector(
                  onTap: () =>
                      setState(() => _currentMode = AuthScreenMode.login),
                  child: Text(
                    'auth.sign_in'.tr(),
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: NgamAuthPalette.accentBlue,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // 3. FORGOT PASSWORD CARD
  // ───────────────────────────────────────────────────────────────────────────
  Widget _buildForgotPasswordCard(
      BuildContext context, NgamAuthPalette palette) {
    return KeyedSubtree(
      key: const ValueKey('forgot_card'),
      child: _forgotEmailSent
          ? _buildForgotSuccessView(palette)
          : _buildForgotFormView(palette),
    );
  }

  Widget _buildForgotFormView(NgamAuthPalette palette) {
    return Form(
      key: _forgotFormKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: NgamAuthPalette.accentBlue.withValues(alpha: 0.14),
                border: Border.all(
                  color: NgamAuthPalette.accentBlue.withValues(alpha: 0.35),
                ),
              ),
              child: const Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedLockPassword,
                  color: NgamAuthPalette.accentBlue,
                  size: 24,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'auth.forgot_title'.tr(),
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'auth.forgot_subtitle'.tr(),
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: palette.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),

          _fieldLabel('auth.email_label'.tr(), palette),
          const SizedBox(height: 6),
          TextFormField(
            controller: _forgotEmailController,
            style: GoogleFonts.inter(color: palette.textPrimary, fontSize: 14),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handleForgotPassword(),
            decoration: palette.inputDecoration(
              hintText: 'auth.email_hint'.tr(),
              prefixIcon: HugeIcons.strokeRoundedMail01,
            ),
            validator: (val) {
              if (val == null || val.trim().isEmpty) {
                return 'auth.val_enter_email'.tr();
              }
              if (!val.contains('@')) return 'auth.val_invalid_email'.tr();
              return null;
            },
          ),
          const SizedBox(height: 22),

          Consumer<AuthProvider>(
            builder: (context, auth, _) => _primaryButton(
              label: 'auth.send_reset_link'.tr(),
              isLoading: auth.isLoading,
              onPressed: _handleForgotPassword,
            ),
          ),
          const SizedBox(height: 18),

          Center(
            child: GestureDetector(
              onTap: () => setState(() => _currentMode = AuthScreenMode.login),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowLeft01,
                    size: 15,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'auth.back_to_login'.tr(),
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForgotSuccessView(NgamAuthPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: NgamAuthPalette.successGreen.withValues(alpha: 0.14),
              border: Border.all(
                color: NgamAuthPalette.successGreen.withValues(alpha: 0.4),
              ),
            ),
            child: const Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                color: NgamAuthPalette.successGreen,
                size: 30,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'auth.forgot_success_title'.tr(),
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'auth.forgot_success_subtitle'
              .tr(args: [_forgotEmailController.text.trim()]),
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: palette.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 24),
        _primaryButton(
          label: 'auth.back_to_login_btn'.tr(),
          isLoading: false,
          onPressed: () {
            setState(() {
              _currentMode = AuthScreenMode.login;
              _forgotEmailSent = false;
            });
          },
        ),
      ],
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // SHARED MICRO-COMPONENTS
  // ───────────────────────────────────────────────────────────────────────────
  Widget _fieldLabel(String text, NgamAuthPalette palette) {
    return Text(
      text,
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: palette.textSecondary,
      ),
    );
  }

  Widget _primaryButton({
    required String label,
    required bool isLoading,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      height: 46,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: NgamAuthPalette.accentBlue,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              )
            : Text(
                label,
                style: GoogleFonts.outfit(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  color: Colors.white,
                ),
              ),
      ),
    );
  }

  Widget _buildErrorConsumer() {
    return Consumer<AuthProvider>(
      builder: (context, auth, _) {
        if (auth.error == null || auth.error!.isEmpty) {
          return const SizedBox.shrink();
        }
        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: NgamAuthPalette.errorRed.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: NgamAuthPalette.errorRed.withValues(alpha: 0.35),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedAlertCircle,
                color: NgamAuthPalette.errorRed,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  auth.error!,
                  style: GoogleFonts.inter(
                    color: NgamAuthPalette.errorRed,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDivider(NgamAuthPalette palette) {
    return Row(
      children: [
        Expanded(child: Container(height: 1, color: palette.dividerColor)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'auth.or'.tr(),
            style: GoogleFonts.inter(
              color: palette.textMuted,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(child: Container(height: 1, color: palette.dividerColor)),
      ],
    );
  }

  Widget _buildGoogleButton(NgamAuthPalette palette) {
    return SizedBox(
      height: 44,
      child: OutlinedButton(
        onPressed: () async {
          final authProvider = context.read<AuthProvider>();
          final nav = Navigator.of(context);
          final success = await authProvider.signInWithGoogle();
          if (success && authProvider.user != null && mounted) {
            nav.pushReplacementNamed('/customer-home');
          }
        },
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: palette.secondaryBtnBg,
          side: BorderSide(color: palette.secondaryBtnBorder, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset('assets/google_logo.png', width: 18, height: 18),
            const SizedBox(width: 10),
            Text(
              'auth.continue_with_google'.tr(),
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
