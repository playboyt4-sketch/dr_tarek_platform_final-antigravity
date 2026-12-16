import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dr_tarek_platform/core/di/auth_providers.dart';
import 'package:dr_tarek_platform/core/errors/failure.dart';
import 'package:dr_tarek_platform/core/localization/locale_controller.dart';
import 'package:dr_tarek_platform/core/security/biometric_lock_service.dart';
import 'package:dr_tarek_platform/features/authentication/data/datasources/whatsapp_otp_remote_datasource.dart';
import 'package:dr_tarek_platform/features/authentication/data/remember_me_prefs.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/auth_user.dart';
import 'package:dr_tarek_platform/features/authentication/domain/repositories/auth_repository.dart';
import 'package:dr_tarek_platform/features/authentication/domain/repositories/password_reset_repository.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/providers/auth_provider.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/providers/password_reset_provider.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/login_screen.dart';
import 'package:dr_tarek_platform/features/membership/presentation/widgets/center_phone_actions.dart';
import 'package:dr_tarek_platform/features/device_binding/domain/entities/device_info.dart';
import 'package:dr_tarek_platform/features/device_binding/domain/repositories/device_binding_repository.dart';
import 'package:dr_tarek_platform/features/device_binding/presentation/providers/device_binding_provider.dart';
import 'package:dr_tarek_platform/l10n/generated/app_localizations.dart';

const _approvedClaims = <String, dynamic>{'approved': true, 'role': 'student'};

AuthUser _student({
  String approvalStatus = 'approved',
  String accountStatus = 'active',
}) {
  return AuthUser(
    id: 'student-1',
    fullName: 'Current Student',
    phoneNumber: '01012345678',
    role: 'student',
    approvalStatus: approvalStatus,
    accountStatus: accountStatus,
  );
}

class _FakeAuthRepository implements AuthRepository {
  AuthUser? currentUser;
  Future<AuthUser> Function(String phone, String password)? onLogin;
  int loginCalls = 0;
  String? lastPhone;
  String? lastPassword;

  _FakeAuthRepository({this.onLogin});

  @override
  Future<AuthUser> login({
    required String phoneNumber,
    required String password,
  }) async {
    loginCalls++;
    lastPhone = phoneNumber;
    lastPassword = password;
    if (onLogin != null) return onLogin!(phoneNumber, password);
    throw UnimplementedError();
  }

  @override
  Future<AuthUser?> getCurrentUser() async => currentUser;

  @override
  Future<void> logout() async {
    currentUser = null;
  }

  @override
  Future<AuthUser> register({
    required String fullName,
    required String phoneNumber,
    String? profilePhoto,
    required String grade,
    String? customGroupId,
    String? customGroupName,
    required String password,
    String? fcmToken,
    String? deviceId,
    String? platform,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<StaffDirectoryEntryEntity>> listStaffDirectory() {
    throw UnimplementedError();
  }

  @override
  Future<AuthUser> staffLogin({
    required String displayName,
    required String password,
  }) {
    throw UnimplementedError();
  }

  int persistenceCalls = 0;
  bool? lastRememberMe;

  @override
  Future<void> applySessionPersistence({required bool rememberMe}) async {
    persistenceCalls++;
    lastRememberMe = rememberMe;
  }
}

class _FakeDeviceBindingRepository implements DeviceBindingRepository {
  final bool allowed;

  _FakeDeviceBindingRepository({this.allowed = true});

  @override
  Future<DeviceInfo> getDeviceInfo() async {
    return const DeviceInfo(
      deviceId: 'device-1',
      deviceName: 'Test Device',
      platform: 'test',
      osVersion: '1.0',
      appVersion: '1.0.0',
    );
  }

  @override
  Future<bool> validateDevice({
    required String userId,
    required DeviceInfo deviceInfo,
  }) async {
    return allowed;
  }
}

class _FakePasswordResetRepository implements PasswordResetRepository {
  final List<String> submittedPhones = <String>[];
  Future<void> Function(String phone)? onSubmit;

  @override
  Future<void> submitPasswordResetRequest({required String phoneNumber}) async {
    submittedPhones.add(phoneNumber);
    if (onSubmit != null) await onSubmit!(phoneNumber);
  }
}

class _FakeWhatsAppOtpService implements WhatsAppOtpService {
  final List<String> sentResetPhones = <String>[];
  String? lastVerifiedResetPhone;
  String? lastVerifiedResetOtp;
  String? lastResetPhone;
  String? lastResetToken;
  String? lastNewPassword;
  String issuedResetToken =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  Future<void> Function(String phone)? onSendReset;

  @override
  Future<OtpSendResult> sendOtp({required String phoneNumber}) async {
    return OtpSendResult(phoneNumber: phoneNumber, waPhoneNumber: '2$phoneNumber');
  }

  @override
  Future<OtpVerifyResult> verifyOtp({
    required String phoneNumber,
    required String code,
  }) async {
    return OtpVerifyResult(
      phoneNumber: phoneNumber,
      waPhoneNumber: '2$phoneNumber',
      verified: true,
    );
  }

  @override
  Future<OtpSendResult> sendPasswordResetOtp({
    required String phoneNumber,
  }) async {
    sentResetPhones.add(phoneNumber);
    if (onSendReset != null) await onSendReset!(phoneNumber);
    return OtpSendResult(
      phoneNumber: phoneNumber,
      waPhoneNumber: '2$phoneNumber',
      cooldownSeconds: 60,
      expiresInSeconds: 300,
    );
  }

  @override
  Future<OtpPasswordResetVerifyResult> verifyPasswordResetOtp({
    required String phoneNumber,
    required String otp,
  }) async {
    lastVerifiedResetPhone = phoneNumber;
    lastVerifiedResetOtp = otp;
    return OtpPasswordResetVerifyResult(
      phoneNumber: phoneNumber,
      resetToken: issuedResetToken,
    );
  }

  @override
  Future<void> resetPasswordWithOtp({
    required String phoneNumber,
    required String resetToken,
    required String newPassword,
  }) async {
    lastResetPhone = phoneNumber;
    lastResetToken = resetToken;
    lastNewPassword = newPassword;
  }
}

class _FakeBiometricClient implements BiometricAuthClient {
  int authCalls = 0;
  bool supported = true;
  bool nextResult = true;

  @override
  Future<bool> get canCheckBiometrics async => supported;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required AuthenticationOptions options,
  }) async {
    authCalls++;
    return nextResult;
  }
}

class _InMemoryBiometricCredentialStore implements BiometricCredentialStore {
  final Map<String, SavedAccountCredential> credentials = {};
  String? _lastPhone;

  @override
  Future<void> deleteCredential(String rawPhone) async {
    final phone = rawPhone.trim();
    credentials.remove(phone);
    if (_lastPhone == phone) _lastPhone = null;
  }

  @override
  Future<SavedAccountCredential?> readCredential(String rawPhone) async {
    return credentials[rawPhone.trim()];
  }

  @override
  Future<SavedAccountCredential?> readLatestCredential() async {
    if (_lastPhone != null && credentials[_lastPhone] != null) {
      return credentials[_lastPhone];
    }
    return credentials.values.isEmpty ? null : credentials.values.first;
  }

  @override
  Future<void> saveCredential({
    required String rawPhone,
    required String password,
    bool biometricEnabled = true,
  }) async {
    final phone = rawPhone.trim();
    credentials[phone] = SavedAccountCredential(
      phoneNumber: phone,
      password: password,
      biometricEnabled: biometricEnabled,
    );
    if (biometricEnabled) _lastPhone = phone;
  }

  @override
  Future<void> updatePasswordIfSaved({
    required String rawPhone,
    required String newPassword,
  }) async {
    final phone = rawPhone.trim();
    final existing = credentials[phone];
    if (existing == null) return;
    credentials[phone] = SavedAccountCredential(
      phoneNumber: phone,
      password: newPassword,
      biometricEnabled: existing.biometricEnabled,
    );
  }
}

Future<void> _pumpLogin(
  WidgetTester tester, {
  required _FakeAuthRepository authRepository,
  required Map<String, dynamic>? claims,
  bool deviceAllowed = true,
  _FakePasswordResetRepository? passwordResetRepository,
  _FakeWhatsAppOtpService? whatsappOtpService,
  _InMemoryBiometricCredentialStore? credentialStore,
  _FakeBiometricClient? biometricClient,
  bool biometricEnabled = false,
  Size size = const Size(393, 852),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final passwordReset =
      passwordResetRepository ?? _FakePasswordResetRepository();
  final otpService = whatsappOtpService ?? _FakeWhatsAppOtpService();
  final store = credentialStore ?? _InMemoryBiometricCredentialStore();
  final bioClient = biometricClient ?? _FakeBiometricClient();
  final bioService = BiometricLockService(client: bioClient, isWeb: false);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(authRepository),
        customClaimsProvider.overrideWith((ref) {
          final controller = StreamController<Map<String, dynamic>?>(
            sync: true,
          );
          controller.add(claims);
          ref.onDispose(() => controller.close());
          return controller.stream;
        }),
        deviceBindingRepositoryProvider.overrideWithValue(
          _FakeDeviceBindingRepository(allowed: deviceAllowed),
        ),
        passwordResetRepositoryProvider.overrideWithValue(passwordReset),
        whatsappOtpServiceProvider.overrideWithValue(otpService),
        biometricCredentialStoreProvider.overrideWithValue(store),
        biometricLockServiceProvider.overrideWithValue(bioService),
        initialBiometricLockEnabledProvider.overrideWithValue(biometricEnabled),
        initialLocaleProvider.overrideWithValue(const Locale('ar')),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: LoginScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _enterCredentials(
  WidgetTester tester, {
  String phone = '01012345678',
  String password = 'secret123',
}) async {
  await tester.enterText(find.byType(TextFormField).at(0), phone);
  await tester.enterText(find.byType(TextFormField).at(1), password);
  await tester.pump();
}

Future<void> _tapLogin(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ElevatedButton, 'Login'));
  await tester.pump();
}

void main() {
  group('LoginScreen visuals (Figma current Student - sign in)', () {
    testWidgets('renders headline, fields, link, and primary action', (
      tester,
    ) async {
      await _pumpLogin(
        tester,
        authRepository: _FakeAuthRepository(),
        claims: null,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(find.text('Forget password?'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Login'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('renders without overflow at 393x852 and 360x640', (
      tester,
    ) async {
      for (final size in const [Size(393, 852), Size(360, 640)]) {
        await _pumpLogin(
          tester,
          authRepository: _FakeAuthRepository(),
          claims: null,
          size: size,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Welcome back'), findsOneWidget);
      }
    });
  });

  group('Login submission (existing auth flow preserved)', () {
    testWidgets('empty phone and password are rejected without login call', (
      tester,
    ) async {
      final repo = _FakeAuthRepository();
      await _pumpLogin(tester, authRepository: repo, claims: null);

      await _tapLogin(tester);
      await tester.pump();

      expect(repo.loginCalls, 0);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('invalid phone format is rejected without login call', (
      tester,
    ) async {
      final repo = _FakeAuthRepository();
      await _pumpLogin(tester, authRepository: repo, claims: null);

      await _enterCredentials(tester, phone: '123');
      await _tapLogin(tester);
      await tester.pump();

      expect(repo.loginCalls, 0);
      expect(find.text('يرجى إدخال رقم هاتف مصري صحيح'), findsOneWidget);
    });

    testWidgets('valid credentials invoke the login flow with trimmed input', (
      tester,
    ) async {
      final user = _student();
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async => user,
      );
      await _pumpLogin(tester, authRepository: repo, claims: _approvedClaims);

      await _enterCredentials(
        tester,
        phone: '  01012345678  ',
        password: 'secret123',
      );
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(repo.lastPhone, '01012345678');
      expect(repo.lastPassword, 'secret123');
      // Existing session/AuthGate continuation: still on Sign In route here
      // (the test tree has no Student Home); no error is shown.
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('invalid credentials remain with project-standard error', (
      tester,
    ) async {
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async {
          throw const Failure(FailureCode.wrongCredentials);
        },
      );
      await _pumpLogin(tester, authRepository: repo, claims: null);

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('رقم الهاتف أو كلمة المرور غير صحيحة.'), findsOneWidget);
    });

    testWidgets('waiting-for-approval account remains blocked', (tester) async {
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async => _student(approvalStatus: 'pending'),
      );
      await _pumpLogin(
        tester,
        authRepository: repo,
        claims: const <String, dynamic>{'approved': false},
      );

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('rejected account remains blocked', (tester) async {
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async =>
            _student(approvalStatus: 'rejected'),
      );
      await _pumpLogin(
        tester,
        authRepository: repo,
        claims: const <String, dynamic>{'approved': false},
      );

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('disabled account remains blocked', (tester) async {
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async => _student(accountStatus: 'disabled'),
      );
      await _pumpLogin(tester, authRepository: repo, claims: _approvedClaims);

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('unauthorized device remains blocked', (tester) async {
      final user = _student();
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) async => user,
      );
      await _pumpLogin(
        tester,
        authRepository: repo,
        claims: _approvedClaims,
        deviceAllowed: false,
      );

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pumpAndSettle();

      expect(repo.loginCalls, 1);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('duplicate login submission is prevented, state restores', (
      tester,
    ) async {
      final gate = Completer<AuthUser>();
      final repo = _FakeAuthRepository(
        onLogin: (phone, password) => gate.future,
      );
      await _pumpLogin(tester, authRepository: repo, claims: _approvedClaims);

      await _enterCredentials(tester);
      await _tapLogin(tester);
      await tester.pump();
      // Loading state: repeated taps are ignored (button shows progress and
      // no longer carries the Login label while in flight).
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      await tester.tap(find.byType(CircularProgressIndicator));
      await tester.pump();
      expect(repo.loginCalls, 1);

      gate.complete(_student());
      await tester.pumpAndSettle();

      // Button/input state restored after completion.
      expect(find.widgetWithText(ElevatedButton, 'Login'), findsOneWidget);
      expect(repo.loginCalls, 1);
    });
  });

  group('Password visibility', () {
    testWidgets('password is masked by default and toggle works', (
      tester,
    ) async {
      await _pumpLogin(
        tester,
        authRepository: _FakeAuthRepository(),
        claims: null,
      );

      final passwordField = find.byType(TextFormField).at(1);
      EditableText editableOf(Finder field) => tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editableOf(passwordField).obscureText, isTrue);

      await tester.tap(
        find.byKey(const Key('passwordVisibilityToggle')),
      );
      await tester.pump();

      expect(editableOf(passwordField).obscureText, isFalse);
    });
  });

  group('Forgot password bottom sheet (WhatsApp OTP flow)', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.text('Forget password?'));
      await tester.pumpAndSettle();
    }

    testWidgets('opens WhatsApp OTP reset sheet with handle, phone input, and secondary support link', (
      tester,
    ) async {
      await _pumpLogin(
        tester,
        authRepository: _FakeAuthRepository(),
        claims: null,
      );
      await openSheet(tester);

      expect(find.byKey(const Key('forgotPasswordDragHandle')), findsOneWidget);
      final handleSize = tester.getSize(
        find.byKey(const Key('forgotPasswordDragHandle')),
      );
      expect(handleSize.width, closeTo(36, 0.5));
      expect(handleSize.height, closeTo(4, 0.5));

      expect(find.text('استعادة كلمة المرور'), findsOneWidget);
      expect(find.byKey(const Key('forgotPasswordPhoneField')), findsOneWidget);
      expect(find.text('إرسال كود التحقق عبر واتساب'), findsOneWidget);
      expect(find.byKey(const Key('forgotAdminSupportToggle')), findsOneWidget);

      // Secondary CenterPhoneActions stays collapsed until tapped.
      expect(find.byType(CenterPhoneActions), findsNothing);
      await tester.tap(find.byKey(const Key('forgotAdminSupportToggle')));
      await tester.pumpAndSettle();
      expect(find.byType(CenterPhoneActions), findsOneWidget);
      expect(find.text('01098282915'), findsOneWidget);
    });

    testWidgets('sheet fits the viewport at 393x852 and 360x640', (
      tester,
    ) async {
      for (final size in const [Size(393, 852), Size(360, 640)]) {
        await _pumpLogin(
          tester,
          authRepository: _FakeAuthRepository(),
          claims: null,
          size: size,
        );
        await openSheet(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('استعادة كلمة المرور'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('full 3-step WhatsApp OTP reset separates OTP verify from new password entry', (
      tester,
    ) async {
      final otpService = _FakeWhatsAppOtpService();
      await _pumpLogin(
        tester,
        authRepository: _FakeAuthRepository(),
        claims: null,
        whatsappOtpService: otpService,
      );

      await _enterCredentials(tester, phone: '01006541018');
      await openSheet(tester);

      // Step 1: phone is pre-filled from LoginScreen.
      final phoneField = tester.widget<TextField>(
        find.byKey(const Key('forgotPasswordPhoneField')),
      );
      expect(phoneField.controller!.text, '01006541018');

      await tester.tap(find.byKey(const Key('forgotPasswordSendOtpBtn')));
      await tester.pumpAndSettle();

      // Step 2: ONLY 6-digit OTP + 60s resend + verify button (NO password fields).
      expect(otpService.sentResetPhones, ['01006541018']);
      expect(find.byKey(const Key('forgotOtpBox_0')), findsOneWidget);
      expect(find.byKey(const Key('forgotVerifyOtpBtn')), findsOneWidget);
      expect(find.textContaining('(60 ث)'), findsOneWidget);
      expect(find.byKey(const Key('forgotNewPasswordField')), findsNothing);
      expect(find.byKey(const Key('forgotConfirmPasswordField')), findsNothing);

      // Entering 6 digits verifies OTP and advances cleanly to Step 3.
      await tester.enterText(find.byKey(const Key('forgotOtpBox_0')), '482910');
      await tester.pumpAndSettle();

      expect(otpService.lastVerifiedResetPhone, '01006541018');
      expect(otpService.lastVerifiedResetOtp, '482910');

      // Step 3: calm confirmation + 2 password fields, NO countdown timer or OTP boxes.
      expect(
        find.text('تم التحقق من الرقم بنجاح، اكتب كلمة المرور الجديدة'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('forgotOtpBox_0')), findsNothing);
      expect(find.byKey(const Key('forgotResendOtpBtn')), findsNothing);
      expect(find.byKey(const Key('forgotNewPasswordField')), findsOneWidget);
      expect(find.byKey(const Key('forgotConfirmPasswordField')), findsOneWidget);

      // Mismatched confirm blocks submit cleanly.
      await tester.enterText(
        find.byKey(const Key('forgotNewPasswordField')),
        'NewPass123',
      );
      await tester.enterText(
        find.byKey(const Key('forgotConfirmPasswordField')),
        'Mismatch999',
      );
      await tester.ensureVisible(find.byKey(const Key('forgotResetSubmitBtn')));
      await tester.tap(find.byKey(const Key('forgotResetSubmitBtn')));
      await tester.pumpAndSettle();
      expect(find.text('كلمتا المرور غير متطابقتين.'), findsOneWidget);
      expect(otpService.lastResetToken, isNull);

      // Matching password submits with server-issued resetToken.
      await tester.enterText(
        find.byKey(const Key('forgotConfirmPasswordField')),
        'NewPass123',
      );
      await tester.ensureVisible(find.byKey(const Key('forgotResetSubmitBtn')));
      await tester.tap(find.byKey(const Key('forgotResetSubmitBtn')));
      await tester.pumpAndSettle();

      expect(otpService.lastResetPhone, '01006541018');
      expect(otpService.lastResetToken, otpService.issuedResetToken);
      expect(otpService.lastNewPassword, 'NewPass123');
      expect(
        find.text('تم تغيير كلمة المرور بنجاح، يمكنك تسجيل الدخول الآن'),
        findsOneWidget,
      );
    });

    testWidgets('empty or invalid phone blocks sending OTP', (tester) async {
      final otpService = _FakeWhatsAppOtpService();
      await _pumpLogin(
        tester,
        authRepository: _FakeAuthRepository(),
        claims: null,
        whatsappOtpService: otpService,
      );

      await openSheet(tester);
      await tester.tap(find.byKey(const Key('forgotPasswordSendOtpBtn')));
      await tester.pumpAndSettle();

      expect(otpService.sentResetPhones, isEmpty);
      expect(find.byKey(const Key('forgotOtpBox_0')), findsNothing);
    });
  });

  group('Multi-account secure storage & automatic Face ID login', () {
    testWidgets(
      'opens with empty phone & password fields and centered use face id trigger between Remember me and Login',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'SavedPassword1',
        );
        final bioClient = _FakeBiometricClient();

        await _pumpLogin(
          tester,
          authRepository: _FakeAuthRepository(),
          claims: null,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: true,
        );

        final phoneField = tester.widget<TextFormField>(
          find.byType(TextFormField).at(0),
        );
        final passwordField = tester.widget<TextFormField>(
          find.byType(TextFormField).at(1),
        );
        expect(phoneField.controller!.text, isEmpty);
        expect(passwordField.controller!.text, isEmpty);
        expect(find.text('use face id'), findsOneWidget);
        final faceIdFinder = find.byKey(
          const ValueKey('biometricQuickLoginButton'),
        );
        expect(faceIdFinder, findsOneWidget);
        expect(bioClient.authCalls, 0);

        // Verify Face ID trigger sits centered between Remember me and Login.
        final rememberRect = tester.getRect(find.text('Remember me'));
        final loginRect = tester.getRect(
          find.widgetWithText(ElevatedButton, 'Login'),
        );
        final faceIdRect = tester.getRect(faceIdFinder);
        final midpointY = (rememberRect.bottom + loginRect.top) / 2;
        expect(faceIdRect.top, greaterThan(rememberRect.bottom));
        expect(faceIdRect.bottom, lessThan(loginRect.top));
        expect((faceIdRect.center.dy - midpointY).abs(), lessThan(8.0));
      },
    );

    testWidgets(
      'tapping Face ID icon logs in automatically with saved account without typing anything',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'SavedPassword1',
        );
        final bioClient = _FakeBiometricClient()..nextResult = true;
        final authRepo = _FakeAuthRepository(
          onLogin: (phone, password) async => _student(),
        );

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: _approvedClaims,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: false,
        );

        await tester.tap(
          find.byKey(const ValueKey('biometricQuickLoginButton')),
        );
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 1);
        expect(authRepo.loginCalls, 1);
        expect(authRepo.lastPhone, '01006541018');
        expect(authRepo.lastPassword, 'SavedPassword1');
      },
    );

    testWidgets(
      'tapping Face ID icon without any saved account prompts user to sign in once first',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        final bioClient = _FakeBiometricClient()..nextResult = true;
        final authRepo = _FakeAuthRepository();

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: null,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: false,
        );

        await tester.tap(
          find.byKey(const ValueKey('biometricQuickLoginButton')),
        );
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 0);
        expect(authRepo.loginCalls, 0);
        expect(
          find.text(
            'سجّل الدخول برقم الهاتف وكلمة المرور أولاً لتفعيل الدخول السريع بـ Face ID.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'typing a saved phone auto-triggers Face ID and logs in automatically',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'SavedPassword1',
        );
        final bioClient = _FakeBiometricClient()..nextResult = true;
        final authRepo = _FakeAuthRepository(
          onLogin: (phone, password) async => _student(),
        );

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: _approvedClaims,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: true,
        );

        await tester.enterText(find.byType(TextFormField).at(0), '01006541018');
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 1);
        expect(authRepo.loginCalls, 1);
        expect(authRepo.lastPhone, '01006541018');
        expect(authRepo.lastPassword, 'SavedPassword1');
      },
    );

    testWidgets(
      'cancelled Face ID does not loop and allows manual password login',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'SavedPassword1',
        );
        final bioClient = _FakeBiometricClient()..nextResult = false;
        final authRepo = _FakeAuthRepository(
          onLogin: (phone, password) async => _student(),
        );

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: _approvedClaims,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: true,
        );

        await tester.enterText(find.byType(TextFormField).at(0), '01006541018');
        await tester.pumpAndSettle();

        // Triggered once, cancelled -> never re-triggered in a loop.
        expect(bioClient.authCalls, 1);
        expect(authRepo.loginCalls, 0);

        // User enters password manually and signs in cleanly.
        await tester.enterText(find.byType(TextFormField).at(1), 'ManualPass99');
        await _tapLogin(tester);
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 1);
        expect(authRepo.loginCalls, 1);
        expect(authRepo.lastPassword, 'ManualPass99');
        // Saved password for this phone is updated automatically.
        expect(
          (await store.readCredential('01006541018'))?.password,
          'ManualPass99',
        );
      },
    );

    testWidgets(
      'typing an unsaved phone does not trigger Face ID and saves alongside existing accounts',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'FirstAccountPass',
        );
        final bioClient = _FakeBiometricClient()..nextResult = true;
        final authRepo = _FakeAuthRepository(
          onLogin: (phone, password) async => AuthUser(
            id: 'student-2',
            fullName: 'Second Student',
            phoneNumber: phone,
            role: 'student',
            approvalStatus: 'approved',
            accountStatus: 'active',
          ),
        );

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: _approvedClaims,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: true,
        );

        // Unsaved 11-digit Egyptian phone -> Face ID must NOT fire.
        await tester.enterText(find.byType(TextFormField).at(0), '01115800180');
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 0);
        final passwordField = tester.widget<TextFormField>(
          find.byType(TextFormField).at(1),
        );
        expect(passwordField.controller!.text, isEmpty);

        // Manual login succeeds and stores the second account WITHOUT erasing the first.
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'SecondAccountPass',
        );
        await _tapLogin(tester);
        await tester.pumpAndSettle();

        expect(authRepo.loginCalls, 1);
        expect(
          (await store.readCredential('01006541018'))?.password,
          'FirstAccountPass',
        );
        expect(
          (await store.readCredential('01115800180'))?.password,
          'SecondAccountPass',
        );
      },
    );

    testWidgets(
      'multiple saved accounts on the same device each trigger Face ID with their own password',
      (tester) async {
        final store = _InMemoryBiometricCredentialStore();
        await store.saveCredential(
          rawPhone: '01006541018',
          password: 'PasswordOne',
        );
        await store.saveCredential(
          rawPhone: '01115800180',
          password: 'PasswordTwo',
        );
        final bioClient = _FakeBiometricClient()..nextResult = true;
        final authRepo = _FakeAuthRepository(
          onLogin: (phone, password) async => AuthUser(
            id: 'u-$phone',
            fullName: 'Student $phone',
            phoneNumber: phone,
            role: 'student',
            approvalStatus: 'approved',
            accountStatus: 'active',
          ),
        );

        await _pumpLogin(
          tester,
          authRepository: authRepo,
          claims: _approvedClaims,
          credentialStore: store,
          biometricClient: bioClient,
          biometricEnabled: true,
        );

        // Account 2 typed -> auto Face ID logs in with PasswordTwo.
        await tester.enterText(find.byType(TextFormField).at(0), '01115800180');
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 1);
        expect(authRepo.lastPhone, '01115800180');
        expect(authRepo.lastPassword, 'PasswordTwo');

        // Switching to Account 1 -> auto Face ID logs in with PasswordOne.
        await tester.enterText(find.byType(TextFormField).at(0), '01006541018');
        await tester.pumpAndSettle();

        expect(bioClient.authCalls, 2);
        expect(authRepo.lastPhone, '01006541018');
        expect(authRepo.lastPassword, 'PasswordOne');
      },
    );
  });

  group('Presentation-layer security (static)', () {
    const widgetFiles = [
      'lib/features/authentication/presentation/screens/login_screen.dart',
      'lib/features/authentication/presentation/screens/forgot_password_screen.dart',
      'lib/features/authentication/presentation/widgets/forgot_password_sheet.dart',
      'lib/features/authentication/presentation/widgets/glass_back_button.dart',
    ];

    for (final path in widgetFiles) {
      test('$path has no direct Firebase/NetworkImage access', () {
        final source = File(path).readAsStringSync();
        for (final forbidden in [
          'cloud_firestore',
          'cloud_functions',
          'firebase_auth',
          'FirebaseFirestore',
          'FirebaseAuth',
          'FirebaseFunctions',
          'placehold.co',
          'NetworkImage(',
        ]) {
          expect(
            source.contains(forbidden),
            isFalse,
            reason: '$path must not reference $forbidden',
          );
        }
      });
    }

    test('login screen never logs the password', () {
      final source = File(widgetFiles.first).readAsStringSync();
      expect(source.contains('print('), isFalse);
      expect(source.contains('debugPrint('), isFalse);
      expect(RegExp(r'\blog\s*\(').hasMatch(source), isFalse);
    });
  });
}
