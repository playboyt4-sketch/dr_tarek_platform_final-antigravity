import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dr_tarek_platform/core/routing/app_routes.dart';
import 'package:dr_tarek_platform/core/security/biometric_lock_service.dart';
import 'package:dr_tarek_platform/core/theme/app_theme.dart';
import 'package:dr_tarek_platform/features/authentication/data/remember_me_prefs.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/auth_user.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/session_state.dart';
import 'package:dr_tarek_platform/features/authentication/domain/repositories/auth_repository.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/providers/auth_provider.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/providers/session_provider.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/login_screen.dart';
import 'package:dr_tarek_platform/features/student_dashboard/domain/entities/dashboard_subject.dart';
import 'package:dr_tarek_platform/features/student_dashboard/presentation/providers/dashboard_providers.dart';
import 'package:dr_tarek_platform/l10n/generated/app_localizations.dart';

class _FakeBiometricClient implements BiometricAuthClient {
  int authCalls = 0;
  bool nextResult = true;

  @override
  Future<bool> get canCheckBiometrics async => true;

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required AuthenticationOptions options,
  }) async {
    authCalls++;
    return nextResult;
  }
}

class _InMemoryCredentialStore implements BiometricCredentialStore {
  final Map<String, SavedAccountCredential> entries = {};
  String? _lastPhone;

  @override
  Future<void> deleteCredential(String rawPhone) async {
    final phone = rawPhone.trim();
    entries.remove(phone);
    if (_lastPhone == phone) _lastPhone = null;
  }

  @override
  Future<SavedAccountCredential?> readCredential(String rawPhone) async {
    return entries[rawPhone.trim()];
  }

  @override
  Future<SavedAccountCredential?> readLatestCredential() async {
    if (_lastPhone != null && entries[_lastPhone] != null) {
      return entries[_lastPhone];
    }
    return entries.values.isEmpty ? null : entries.values.first;
  }

  @override
  Future<void> saveCredential({
    required String rawPhone,
    required String password,
    bool biometricEnabled = true,
  }) async {
    final phone = rawPhone.trim();
    entries[phone] = SavedAccountCredential(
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
    final existing = entries[phone];
    if (existing == null) return;
    entries[phone] = SavedAccountCredential(
      phoneNumber: phone,
      password: newPassword,
      biometricEnabled: existing.biometricEnabled,
    );
  }
}

class _CountingAuthRepo implements AuthRepository {
  int loginCalls = 0;

  @override
  Future<void> applySessionPersistence({required bool rememberMe}) async {}

  @override
  Future<AuthUser?> getCurrentUser() async => _student;

  @override
  Future<List<StaffDirectoryEntryEntity>> listStaffDirectory() async => const [];

  @override
  Future<AuthUser> login({
    required String phoneNumber,
    required String password,
  }) async {
    loginCalls++;
    return _student;
  }

  @override
  Future<void> logout() async {}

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
  }) async =>
      throw UnimplementedError();

  @override
  Future<AuthUser> staffLogin({
    required String displayName,
    required String password,
  }) async =>
      throw UnimplementedError();
}

class _FixedSessionController extends SessionController {
  @override
  Future<SessionState> build() async => const SessionAuthenticated(
        user: _student,
        claims: <String, dynamic>{'role': 'student', 'approved': true},
      );
}

const AuthUser _student = AuthUser(
  id: 'student-1',
  fullName: 'Tarek Student',
  phoneNumber: '01098173500',
  role: 'student',
  approvalStatus: 'approved',
  accountStatus: 'active',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'LoginScreen starts empty with centered Face ID button, and auto-triggers Face ID when typing a saved phone',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bioClient = _FakeBiometricClient();
      final bioService = BiometricLockService(client: bioClient, isWeb: false);
      final authRepo = _CountingAuthRepo();
      final credStore = _InMemoryCredentialStore();
      await credStore.saveCredential(
        rawPhone: '01098173500',
        password: 'SavedPassword123',
      );

      final router = GoRouter(
        initialLocation: AppRoutes.loginPath,
        routes: [
          GoRoute(
            path: AppRoutes.loginPath,
            name: AppRoutes.login,
            builder: (_, _) => const LoginScreen(),
          ),
          GoRoute(
            path: AppRoutes.studentHomePath,
            name: AppRoutes.studentHome,
            builder: (_, _) => const Scaffold(body: Text('HOME_REACHED')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            sessionProvider.overrideWith(_FixedSessionController.new),
            initialBiometricLockEnabledProvider.overrideWithValue(true),
            biometricLockServiceProvider.overrideWithValue(bioService),
            biometricCredentialStoreProvider.overrideWithValue(credStore),
            dashboardSubjectsProvider.overrideWith(
              (ref) => Stream.value(const <DashboardSubject>[]),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Fields start completely empty while the centered Face ID quick button is shown.
      expect(find.text('use face id'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('biometricQuickLoginButton')),
        findsOneWidget,
      );
      final phoneField = tester.widget<TextFormField>(
        find.byType(TextFormField).at(0),
      );
      final passField = tester.widget<TextFormField>(
        find.byType(TextFormField).at(1),
      );
      expect(phoneField.controller!.text, isEmpty);
      expect(passField.controller!.text, isEmpty);
      expect(bioClient.authCalls, 0);

      // Typing the saved 11-digit Egyptian phone automatically runs Face ID
      // and enters Home without redundant backend login.
      await tester.enterText(find.byType(TextFormField).at(0), '01098173500');
      await tester.pumpAndSettle();

      expect(bioClient.authCalls, 1);
      expect(authRepo.loginCalls, 0);
      expect(find.text('HOME_REACHED'), findsOneWidget);
    },
  );

  testWidgets(
    'tapping Face ID icon enters Home directly without typing phone or password',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bioClient = _FakeBiometricClient();
      final bioService = BiometricLockService(client: bioClient, isWeb: false);
      final authRepo = _CountingAuthRepo();
      final credStore = _InMemoryCredentialStore();
      await credStore.saveCredential(
        rawPhone: '01098173500',
        password: 'SavedPassword123',
      );

      final router = GoRouter(
        initialLocation: AppRoutes.loginPath,
        routes: [
          GoRoute(
            path: AppRoutes.loginPath,
            name: AppRoutes.login,
            builder: (_, _) => const LoginScreen(),
          ),
          GoRoute(
            path: AppRoutes.studentHomePath,
            name: AppRoutes.studentHome,
            builder: (_, _) => const Scaffold(body: Text('HOME_REACHED')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            sessionProvider.overrideWith(_FixedSessionController.new),
            initialBiometricLockEnabledProvider.overrideWithValue(false),
            biometricLockServiceProvider.overrideWithValue(bioService),
            biometricCredentialStoreProvider.overrideWithValue(credStore),
            dashboardSubjectsProvider.overrideWith(
              (ref) => Stream.value(const <DashboardSubject>[]),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('biometricQuickLoginButton')),
      );
      await tester.pumpAndSettle();

      expect(bioClient.authCalls, 1);
      expect(authRepo.loginCalls, 0);
      expect(find.text('HOME_REACHED'), findsOneWidget);
    },
  );
}
