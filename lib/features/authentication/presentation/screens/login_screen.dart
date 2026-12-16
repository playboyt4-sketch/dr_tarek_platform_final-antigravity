import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/failure_messages.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/routing/app_routes.dart';
import '../../../../core/security/biometric_lock_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/validators/egyptian_phone.dart';
import '../../../../core/widgets/glass_back_button.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../profile/data/repositories/profile_repository_impl.dart';
import '../../../profile/data/services/pending_profile_photo_store.dart';
import '../../../student_dashboard/presentation/providers/dashboard_providers.dart';
import '../../domain/entities/auth_user.dart';
import '../../data/remember_me_prefs.dart';
import '../../domain/entities/session_state.dart';
import '../providers/auth_provider.dart';
import '../providers/session_provider.dart';
import '../widgets/forced_password_change_screen.dart';
import '../widgets/forgot_password_sheet.dart';
import 'auth_gate.dart';

// ---------------------------------------------------------------------------
// Design constants for "current Student - sign in" (Figma node 52-143).
// Raw design-pixel values from Figma dev mode, consumed exclusively via
// context.rs() / context.rsV() / context.rsFont() (through AppTypography) —
// identical to Figma at the 393x852 reference, proportionally preserved
// elsewhere. Pattern mirrors NewStudentNameScreen / NewStudentWelcomeScreen:
// Scaffold + SafeArea + SingleChildScrollView +
// ConstrainedBox(minHeight: viewportHeight) + SizedBox(393x852) + Stack of
// exact Positioned coordinates.
//
// Frame map (dev mode paste):
//   hero      12,50   369x320 r35 (IMAGE fill)
//   back      24,64   44x44 glass (white 25% + white 35% stroke)
//   title     0,401   393x43  "Welcome back" 28/36 centered black
//   phone     23,486  347x69  border #D0D0D0 r12, hint Inter 20 #9A9A9A
//             phone icon 42,510 20x20 / hint 102,507 157x29
//   password  23,569  347x69  same border, lock 42,589 20x20,
//             eye 324,589 24x24, hint 102,589
//   forget    206,655 186x24  14 w100 black centered (right-aligned)
//   button    24,754  w345 Style3 solid #1D4ED8 r9999 pad 24x14
//             label "Login" 20/26 white centered
// The stray 168x46 "Login" text layer at y732 in the export is superseded
// by the Style3 "Next" button — not reproduced.
// The simulated OS status bar ("9:41" / battery, 0-50 chrome) is NOT
// reproduced — the OS draws the real status bar and SafeArea insets for it.
// ---------------------------------------------------------------------------
abstract final class _LoginDesign {
  static const canvasWidth = 393.0;

  static const heroX = 12.0;
  static const heroWidth = 369.0;
  static const heroRadius = 35.0;
  // Figma export for this frame (puzzle art + waving boy), renamed to
  // snake_case — the shipped file had spaces + trailing space which breaks
  // web asset URLs.
  static const heroAsset = 'assets/images/current_student_sign_in.png';

  static const backX = 24.0;
  static const backSize = 44.0;

  static const fieldX = 23.0;
  static const fieldWidth = 347.0;

  static const optionsRowHeight = 32.0;
}

/// Current Student - Sign In (Figma node 52-143, 393x852, `#FFFCF7`).
///
/// Pixel composition follows [_LoginDesign] exactly; authentication behavior
/// is unchanged: the existing Custom Token login flow, session/AuthGate
/// continuation, device-binding enforcement, throttling, account-state
/// handling, and error mapping are all reused from the existing providers —
/// this widget performs no Firebase, Firestore, Functions, device, or
/// session work itself.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _obscurePassword = true;

  /// "Remember me" choice. Defaults to true (current behavior: the session
  /// survives app restarts); restored from persistence on init.
  bool _rememberMe = true;

  /// Loop-prevention guard: remembers the last 11-digit phone number for which
  /// automatic Face ID was already attempted, so cancelling/failing never
  /// re-triggers Face ID until the user edits the phone field.
  String? _lastBiometricAttemptedPhone;
  bool _checkingBiometricForPhone = false;

  @override
  void initState() {
    super.initState();
    _phoneController.addListener(_onPhoneChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        final container = ProviderScope.containerOf(context, listen: false);
        unawaited(preloadSubjectsAndCovers(container, context));
      } catch (_) {}
    });

    loadRememberMeChoice().then((rememberMe) {
      if (!mounted || rememberMe == _rememberMe) return;
      setState(() => _rememberMe = rememberMe);
    });
  }

  bool _isSubmitting = false;

  /// Terminal non-error session message (pending/rejected/disabled/…).
  /// Shown inline in the error slot; such sessions stay on this screen
  /// instead of navigating anywhere.
  String? _terminalMessage;

  @override
  void dispose() {
    _phoneController.removeListener(_onPhoneChanged);
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _setRememberMe(bool value) {
    if (value == _rememberMe) return;
    setState(() => _rememberMe = value);
    saveRememberMeChoice(value);
  }

  void _onPhoneChanged() {
    final normalized = normalizeEgyptianPhone(_phoneController.text);
    if (!isValidEgyptianPhone(normalized)) {
      _lastBiometricAttemptedPhone = null;
      return;
    }
    if (_isSubmitting ||
        _checkingBiometricForPhone ||
        normalized == _lastBiometricAttemptedPhone) {
      return;
    }
    _lastBiometricAttemptedPhone = normalized;
    unawaited(_maybeAutoBiometricLogin(normalized));
  }

  Future<void> _maybeAutoBiometricLogin(String normalizedPhone) async {
    _checkingBiometricForPhone = true;
    try {
      final biometricEnabled = ref.read(biometricLockEnabledProvider);
      if (!biometricEnabled) return;

      final bioService = ref.read(biometricLockServiceProvider);
      final supported = await bioService.isBiometricSupported();
      if (!mounted || !supported) return;

      final saved = await ref
          .read(biometricCredentialStoreProvider)
          .readCredential(normalizedPhone);
      if (!mounted ||
          saved == null ||
          !saved.biometricEnabled ||
          saved.password.isEmpty) {
        return;
      }

      if (normalizeEgyptianPhone(_phoneController.text) != normalizedPhone ||
          _isSubmitting) {
        return;
      }

      final verified = await bioService.authenticate(
        localizedReason: 'تسجيل الدخول السريع باستخدام Face ID / البصمة',
      );
      if (!mounted || !verified) return;

      if (normalizeEgyptianPhone(_phoneController.text) != normalizedPhone ||
          _isSubmitting) {
        return;
      }

      _passwordController.text = saved.password;
      await _login(fromBiometric: true);
    } finally {
      _checkingBiometricForPhone = false;
    }
  }

  /// Flow 3: Tapping the Face ID icon between Remember me and Login.
  /// Signs the student in using their saved biometric credential without
  /// requiring them to type a phone number or password (or uses the typed
  /// phone number's credential if already filled).
  Future<void> _loginWithFaceIdButton() async {
    if (_isSubmitting || _checkingBiometricForPhone) return;
    _checkingBiometricForPhone = true;
    if (mounted) {
      setState(() => _terminalMessage = null);
    }
    try {
      final bioService = ref.read(biometricLockServiceProvider);
      final supported = await bioService.isBiometricSupported();
      if (!mounted) return;
      if (!supported) {
        setState(() {
          _terminalMessage =
              'ميزة Face ID / البصمة غير متاحة على هذا الجهاز.';
        });
        return;
      }

      final credStore = ref.read(biometricCredentialStoreProvider);
      final typedPhone = normalizeEgyptianPhone(_phoneController.text);
      final SavedAccountCredential? saved = isValidEgyptianPhone(typedPhone)
          ? await credStore.readCredential(typedPhone)
          : await credStore.readLatestCredential();
      if (!mounted) return;

      if (saved == null ||
          !saved.biometricEnabled ||
          saved.password.isEmpty) {
        setState(() {
          _terminalMessage =
              'سجّل الدخول برقم الهاتف وكلمة المرور أولاً لتفعيل الدخول السريع بـ Face ID.';
        });
        return;
      }

      final verified = await bioService.authenticate(
        localizedReason: 'تسجيل الدخول السريع باستخدام Face ID',
      );
      if (!mounted || !verified) return;

      // Mark the phone before updating the controller so `_onPhoneChanged`
      // does not re-trigger a duplicate Face ID prompt.
      _lastBiometricAttemptedPhone = saved.phoneNumber;
      _phoneController.text = saved.phoneNumber;
      _passwordController.text = saved.password;
      await _login(fromBiometric: true);
    } finally {
      _checkingBiometricForPhone = false;
    }
  }

  String _homeRouteForRole(String role) {
    return authGateDestinationForRole(role) == AuthGateDestination.admin
        ? AppRoutes.adminHome
        : AppRoutes.studentHome;
  }

  /// Uploads a photo stashed at registration time (the client is signed out
  /// then, so the upload can only happen on the first authenticated login).
  /// Best-effort: failures keep the stash for the next login and never
  /// block navigation. On success the auth/session state is refreshed so
  /// every avatar picks up the new URL immediately.
  Future<void> _flushPendingPhoto(AuthUser user) async {
    final pending = await PendingProfilePhotoStore.load(user.phoneNumber);
    if (pending == null || !mounted) return;
    try {
      final bytes = await pending.readAsBytes();
      // Storage cap is 5MB; oversized picks stay stashed (the profile
      // screen lets the student retry with a smaller photo).
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) return;
      final repo = ProfileRepositoryImpl();
      final url = await repo.uploadProfilePhoto(
        userId: user.id,
        bytes: bytes,
        fileName: 'profile.jpg',
      );
      await repo.updateProfilePhotoUrl(userId: user.id, url: url);
      await PendingProfilePhotoStore.clear(user.phoneNumber);
      // Refresh the cached profile (and the session derived from it) so
      // avatars everywhere — home header, dashboard — show the photo now.
      ref.invalidate(authProvider);
    } catch (_) {
      // Keep the stash for the next login.
    }
  }

  String _messageFor(SessionState session) {
    final l10n = AppLocalizations.of(context);
    return switch (session) {
      SessionPendingApproval() => l10n.pendingApprovalMessage,
      SessionRejected() => l10n.rejectedMessage,
      SessionDisabled() => l10n.disabledMessage,
      SessionUnauthorizedDevice() =>
        l10n.unauthorizedDeviceMessage,
      SessionRoleBlocked(:final role) =>
        l10n.roleUnavailableMessage(role),
      _ => l10n.sessionErrorTitle,
    };
  }

  Future<SessionState> _resolveSessionAfterAuth() async {
    var session = await ref.read(sessionProvider.future);
    if (session is SessionUnauthenticated || session is SessionError) {
      ref.invalidate(sessionProvider);
      session = await ref.read(sessionProvider.future);
    }
    return session;
  }

  Future<void> _enterSavedSession(SessionAuthenticated session) async {
    if (!mounted) return;
    unawaited(_flushPendingPhoto(session.user));
    try {
      context.goNamed(_homeRouteForRole(session.user.role));
    } catch (_) {}
  }

  Future<void> _login({bool fromBiometric = false}) async {
    if (_isSubmitting) return;
    final activeSession = ref.read(sessionProvider).asData?.value;
    final typedPhone = normalizeEgyptianPhone(_phoneController.text);

    // Fast path: when unlocked via automatic Face ID and an authenticated
    // session for this exact phone is already active, enter Home immediately
    // without a redundant Cloud Function sign-in roundtrip.
    if (fromBiometric &&
        activeSession is SessionAuthenticated &&
        typedPhone.isNotEmpty &&
        typedPhone == normalizeEgyptianPhone(activeSession.user.phoneNumber)) {
      await _enterSavedSession(activeSession);
      return;
    }

    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _terminalMessage = null;
      _isSubmitting = true;
    });

    try {
      // Persist the choice first so a cold start during this very session
      // already honors it, then apply it to the Firebase session (web-native
      // persistence; mobile is enforced at cold start). Both best-effort:
      // login must never fail because of them.
      unawaited(saveRememberMeChoice(_rememberMe));
      unawaited(ref
          .read(authProvider.notifier)
          .applyRememberMePersistence(_rememberMe));

      await ref.read(authProvider.notifier).login(
            phoneNumber: _phoneController.text.trim(),
            password: _passwordController.text,
          );

      if (!mounted) return;
      final authState = ref.read(authProvider);
      if (authState.hasError || authState.value == null) return;

      final session = await _resolveSessionAfterAuth();
      if (!mounted) return;

      // Authenticated → role home. Save/update this account's encrypted
      // credential alongside any other accounts already stored on-device.
      if (session is SessionAuthenticated) {
        final shouldSaveCredential =
            _rememberMe || ref.read(biometricLockEnabledProvider);
        if (shouldSaveCredential) {
          unawaited(
            ref.read(biometricCredentialStoreProvider).saveCredential(
                  rawPhone: _phoneController.text.trim(),
                  password: _passwordController.text,
                  biometricEnabled: true,
                ),
          );
        }
        if (!mounted) return;
        TextInput.finishAutofillContext(shouldSave: true);
        unawaited(_flushPendingPhoto(session.user));
        if (!mounted) return;
        try { context.goNamed(_homeRouteForRole(session.user.role)); } catch (_) {}
        return;
      }
      // Error sessions surface inline via the watched providers below.
      if (session is SessionError) return;
      // Forced password change → mandatory dialog (same flow as AuthGate);
      // on success the session re-resolves and an authenticated session
      // routes home.
      if (session is SessionForcePasswordChange) {
        final changed = await showForcedPasswordChangeDialog(
          context,
          studentName: session.user.fullName,
        );
        if (!mounted) return;
        if (changed == true) {
          ref.invalidate(sessionProvider);
          final retry = await ref.read(sessionProvider.future);
          if (!mounted) return;
          if (retry is SessionAuthenticated) {
            if (!mounted) return;
            TextInput.finishAutofillContext(shouldSave: true);
            try { context.goNamed(_homeRouteForRole(retry.user.role)); } catch (_) {}
            return;
          }
          if (retry is! SessionError) {
            setState(() => _terminalMessage = _messageFor(retry));
          }
        }
        return;
      }
      // Any other terminal session (pending/rejected/disabled/unauthorized
      // device/role-blocked) stays here with an inline message — never pops
      // back to user-type selection on a successful sign-in.
      setState(() => _terminalMessage = _messageFor(session));
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  InputDecoration _fieldDecoration(
    BuildContext context, {
    required String hint,
    required Widget prefixIcon,
    Widget? suffixIcon,
  }) {
    final semantic = AppSemanticColors.of(context);
    OutlineInputBorder border(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    return InputDecoration(
      hintText: hint,
      // Figma: Inter 20 #9A9A9A. Rendered via the design-system 20px
      // regular token (titleMedium) so size/weight match Figma exactly
      // while staying on the shared typography scale.
      hintStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w400,
        color: semantic.inputHint,
      ),
      // Vertical padding resolves the bordered box to Figma's ~69px
      // field height; horizontal padding leaves room for the 20px
      // leading icon + 24px eye toggle.
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 23,
      ),
      prefixIcon: Padding(
        padding: const EdgeInsets.only(left: 19, right: 12),
        child: prefixIcon,
      ),
      prefixIconConstraints: const BoxConstraints(
        minWidth: 51,
        minHeight: 20,
      ),
      suffixIcon: suffixIcon,
      suffixIconConstraints: const BoxConstraints(
        minWidth: 48,
        minHeight: 24,
      ),
      enabledBorder: border(semantic.inputBorder),
      focusedBorder: border(semantic.inputBorderFocused, 1.5),
      errorBorder: border(semantic.error),
      focusedErrorBorder: border(semantic.error, 1.5),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final authState = ref.watch(authProvider);
    final sessionState = ref.watch(sessionProvider);

    final isLoading =
        _isSubmitting || authState.isLoading || sessionState.isLoading;
    final authError = authState.hasError
        ? friendlyErrorMessage(context, authState.error)
        : sessionState.hasError
            ? friendlyErrorMessage(context, sessionState.error)
            : _terminalMessage;

    final semantic = AppSemanticColors.of(context);

    return Scaffold(
      backgroundColor: semantic.canvasWarm,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableHeight = constraints.maxHeight;
            final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
            final heroY = context.rsV(10);
            final heroHeight = isKeyboardOpen
                ? context.rsV(140)
                : (availableHeight * 0.28).clamp(140.0, context.rsV(220));
            final backY = heroY + context.rsV(12);
            final titleY = heroY + heroHeight + context.rsV(12);
            final phoneY = titleY + context.rsV(32);
            final bodyMinHeight = 356.0 + (authError != null ? 44.0 : 0.0);
            final totalHeight = math.max(
              availableHeight,
              phoneY + bodyMinHeight + context.rsV(20),
            );
            final canScroll = isKeyboardOpen || totalHeight > availableHeight;

            return SingleChildScrollView(
              physics: canScroll
                  ? const ClampingScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: availableHeight),
                child: Directionality(
                  // Force LTR — English-only screen, mirrors sibling steps.
                  textDirection: TextDirection.ltr,
                  child: SizedBox(
                    width: context.rs(_LoginDesign.canvasWidth),
                    height: totalHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                    // --- 1. Illustration panel
                    Positioned(
                      left: context.rs(_LoginDesign.heroX),
                      top: heroY,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          context.rs(_LoginDesign.heroRadius),
                        ),
                        child: SizedBox(
                          width: context.rs(_LoginDesign.heroWidth),
                          height: heroHeight,
                          child: Image.asset(
                            _LoginDesign.heroAsset,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                Container(
                              color: semantic.surface,
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.image_not_supported_outlined,
                                size: 64,
                                color: semantic.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // --- 2. Back button (over illustration).
                    Positioned(
                      left: context.rs(_LoginDesign.backX),
                      top: backY,
                      child: SizedBox(
                        width: context.rs(_LoginDesign.backSize),
                        height: context.rs(_LoginDesign.backSize),
                        child: GlassBackButton(
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ),

                    // --- 3. Headline (centered).
                    Positioned(
                      top: titleY,
                      left: 0,
                      right: 0,
                      child: Text(
                        'Welcome back',
                        textAlign: TextAlign.center,
                        style: AppTypography.titleLarge(
                          context,
                          color: semantic.textPrimary,
                        ),
                      ),
                    ),

                    // --- 4+5+6. Form + centered Face ID trigger + Login CTA
                    Positioned(
                      left: context.rs(_LoginDesign.fieldX),
                      top: phoneY,
                      bottom: context.rsV(20),
                      width: context.rs(_LoginDesign.fieldWidth),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Form(
                            key: _formKey,
                            child: AutofillGroup(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  TextFormField(
                                    controller: _phoneController,
                                    keyboardType: TextInputType.phone,
                                    textDirection: TextDirection.ltr,
                                    textInputAction: TextInputAction.next,
                                    autofillHints: const [
                                      AutofillHints.username,
                                      AutofillHints.telephoneNumber,
                                    ],
                                    validator: (value) {
                                      final normalized =
                                          normalizeEgyptianPhone(value ?? '');
                                      if (normalized.isEmpty) {
                                        return l10n.errorValidation;
                                      }
                                      if (!isValidEgyptianPhone(normalized)) {
                                        return 'يرجى إدخال رقم هاتف مصري صحيح';
                                      }
                                      return null;
                                    },
                                    style: AppTypography.titleMedium(
                                      context,
                                      color: semantic.textPrimary,
                                    ),
                                    decoration: _fieldDecoration(
                                      context,
                                      hint: 'phone number',
                                      prefixIcon: SvgPicture.asset(
                                        'assets/images/Smartphone.svg',
                                        width: 20,
                                        height: 20,
                                        colorFilter: ColorFilter.mode(
                                          semantic.inputHint,
                                          BlendMode.srcIn,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  TextFormField(
                                    controller: _passwordController,
                                    obscureText: _obscurePassword,
                                    autofillHints: const [
                                      AutofillHints.password,
                                    ],
                                    textInputAction: TextInputAction.done,
                                    onFieldSubmitted: (_) =>
                                        isLoading ? null : _login(),
                                    validator: (value) =>
                                        (value == null || value.isEmpty)
                                            ? l10n.errorValidation
                                            : null,
                                    style: AppTypography.titleMedium(
                                      context,
                                      color: semantic.textPrimary,
                                    ),
                                    decoration: _fieldDecoration(
                                      context,
                                      hint: 'Password',
                                      prefixIcon: Icon(
                                        Icons.lock_outline,
                                        size: 20,
                                        color: semantic.inputHint,
                                      ),
                                      suffixIcon: IconButton(
                                        key: const Key(
                                          'passwordVisibilityToggle',
                                        ),
                                        onPressed: () => setState(
                                          () => _obscurePassword =
                                              !_obscurePassword,
                                        ),
                                        icon: SvgPicture.asset(
                                          _obscurePassword
                                              ? 'assets/images/Eye.svg'
                                              : 'assets/images/Eye off.svg',
                                          width: 24,
                                          height: 24,
                                          colorFilter: ColorFilter.mode(
                                            semantic.inputHint,
                                            BlendMode.srcIn,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  SizedBox(
                                    height: context.rsV(
                                      _LoginDesign.optionsRowHeight,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Expanded(
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: GestureDetector(
                                              onTap: () => _setRememberMe(
                                                !_rememberMe,
                                              ),
                                              behavior: HitTestBehavior.opaque,
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  SizedBox(
                                                    width: 24,
                                                    height: 24,
                                                    child: Checkbox(
                                                      value: _rememberMe,
                                                      onChanged: (value) =>
                                                          _setRememberMe(
                                                        value ?? false,
                                                      ),
                                                      activeColor:
                                                          semantic.primary,
                                                      materialTapTargetSize:
                                                          MaterialTapTargetSize
                                                              .shrinkWrap,
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Flexible(
                                                    child: Text(
                                                      'Remember me',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: AppTypography
                                                          .bodyThin(
                                                        context,
                                                        color: semantic.isDark
                                                            ? semantic
                                                                .textPrimary
                                                            : Colors.black,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Align(
                                            alignment: Alignment.centerRight,
                                            child: GestureDetector(
                                              onTap: () =>
                                                  showForgotPasswordSheet(
                                                context: context,
                                                phoneNumber:
                                                    _phoneController.text,
                                              ),
                                              behavior: HitTestBehavior.opaque,
                                              child: Padding(
                                                padding: EdgeInsets.symmetric(
                                                  vertical: context.rsV(4),
                                                ),
                                                child: Text(
                                                  'Forget password?',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  textAlign: TextAlign.right,
                                                  style:
                                                      AppTypography.bodyThin(
                                                    context,
                                                    color: semantic.isDark
                                                        ? semantic.textPrimary
                                                        : Colors.black,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (authError != null) ...[
                                    const SizedBox(height: 10),
                                    Text(
                                      authError,
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.bodyRegular(
                                        context,
                                        color: semantic.error,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Center(
                              child: _FaceIdQuickLoginButton(
                                disabled: isLoading,
                                iconColor: semantic.isDark
                                    ? semantic.primary
                                    : const Color(0xFF0A66FF),
                                labelColor: semantic.isDark
                                    ? semantic.textPrimary
                                    : const Color(0xFF1F2937),
                                onTap: _loginWithFaceIdButton,
                              ),
                            ),
                          ),
                          isLoading
                              ? SizedBox(
                                  height: 56,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: semantic.primary.withValues(
                                        alpha: 0.7,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        AppShapes.radiusFull,
                                      ),
                                    ),
                                    child: Center(
                                      child: SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: semantic.onPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : PrimaryButton(
                                  label: 'Login',
                                  variant: ButtonVariant.solid,
                                  onPressed: _login,
                                ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  ),
);
  }
}

class _FaceIdQuickLoginButton extends StatelessWidget {
  final bool disabled;
  final Color iconColor;
  final Color labelColor;
  final VoidCallback onTap;

  const _FaceIdQuickLoginButton({
    required this.disabled,
    required this.iconColor,
    required this.labelColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconSize = context.rs(42).clamp(34.0, 46.0);
    return Semantics(
      button: true,
      enabled: !disabled,
      label: 'use face id',
      child: InkWell(
        key: const ValueKey('biometricQuickLoginButton'),
        borderRadius: BorderRadius.circular(16),
        onTap: disabled ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Opacity(
            opacity: disabled ? 0.55 : 1.0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomPaint(
                  size: Size(iconSize, iconSize),
                  painter: _FaceIdGlyphPainter(color: iconColor),
                ),
                const SizedBox(height: 6),
                Text(
                  'use face id',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyThin(
                    context,
                    color: labelColor,
                  ).copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws the blue rounded Apple Face ID icon (4 corner brackets, eyes, L-nose,
/// and smile) sharply at any display density.
class _FaceIdGlyphPainter extends CustomPainter {
  final Color color;

  const _FaceIdGlyphPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.085
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Top-left corner bracket
    canvas.drawPath(
      Path()
        ..moveTo(0.10 * w, 0.34 * h)
        ..lineTo(0.10 * w, 0.22 * h)
        ..quadraticBezierTo(0.10 * w, 0.10 * h, 0.22 * w, 0.10 * h)
        ..lineTo(0.34 * w, 0.10 * h),
      paint,
    );
    // Top-right corner bracket
    canvas.drawPath(
      Path()
        ..moveTo(0.66 * w, 0.10 * h)
        ..lineTo(0.78 * w, 0.10 * h)
        ..quadraticBezierTo(0.90 * w, 0.10 * h, 0.90 * w, 0.22 * h)
        ..lineTo(0.90 * w, 0.34 * h),
      paint,
    );
    // Bottom-left corner bracket
    canvas.drawPath(
      Path()
        ..moveTo(0.10 * w, 0.66 * h)
        ..lineTo(0.10 * w, 0.78 * h)
        ..quadraticBezierTo(0.10 * w, 0.90 * h, 0.22 * w, 0.90 * h)
        ..lineTo(0.34 * w, 0.90 * h),
      paint,
    );
    // Bottom-right corner bracket
    canvas.drawPath(
      Path()
        ..moveTo(0.90 * w, 0.66 * h)
        ..lineTo(0.90 * w, 0.78 * h)
        ..quadraticBezierTo(0.90 * w, 0.90 * h, 0.78 * w, 0.90 * h)
        ..lineTo(0.66 * w, 0.90 * h),
      paint,
    );

    // Eyes
    canvas.drawLine(
      Offset(0.34 * w, 0.34 * h),
      Offset(0.34 * w, 0.42 * h),
      paint,
    );
    canvas.drawLine(
      Offset(0.66 * w, 0.34 * h),
      Offset(0.66 * w, 0.42 * h),
      paint,
    );

    // Nose
    canvas.drawPath(
      Path()
        ..moveTo(0.50 * w, 0.34 * h)
        ..lineTo(0.50 * w, 0.53 * h)
        ..quadraticBezierTo(0.50 * w, 0.57 * h, 0.45 * w, 0.57 * h),
      paint,
    );

    // Smile
    canvas.drawPath(
      Path()
        ..moveTo(0.35 * w, 0.66 * h)
        ..quadraticBezierTo(0.50 * w, 0.77 * h, 0.65 * w, 0.66 * h),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _FaceIdGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}
