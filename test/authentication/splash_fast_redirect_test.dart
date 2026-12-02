import 'dart:io';

import 'package:dr_tarek_platform/core/routing/app_routes.dart';
import 'package:dr_tarek_platform/core/security/app_lock_gate.dart';
import 'package:dr_tarek_platform/core/security/biometric_lock_service.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/auth_user.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/session_state.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/providers/session_provider.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/splash_screen.dart';
import 'package:dr_tarek_platform/features/student_dashboard/domain/entities/dashboard_subject.dart';
import 'package:dr_tarek_platform/features/student_dashboard/presentation/providers/dashboard_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';

class _SpyBiometricClient implements BiometricAuthClient {
  int authCalls = 0;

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
    return true;
  }
}

class _ReadySessionController extends SessionController {
  final SessionState value;

  _ReadySessionController(this.value);

  @override
  Future<SessionState> build() async => value;
}

void main() {
  testWidgets(
    'SplashScreen never skips directly to Home and routes to UserTypeSelection after ~1.6s',
    (WidgetTester tester) async {
      final user = AuthUser(
        id: 'student-1',
        fullName: 'Student',
        phoneNumber: '01000000000',
        role: 'student',
        approvalStatus: 'approved',
        accountStatus: 'active',
      );
      final router = GoRouter(
        initialLocation: AppRoutes.splashPath,
        routes: [
          GoRoute(
            path: AppRoutes.splashPath,
            name: AppRoutes.splash,
            builder: (_, _) => const SplashScreen(),
          ),
          GoRoute(
            path: AppRoutes.userTypeSelectionPath,
            name: AppRoutes.userTypeSelection,
            builder: (_, _) =>
                const Scaffold(body: Text('User Type Selection')),
          ),
          GoRoute(
            path: AppRoutes.studentHomePath,
            name: AppRoutes.studentHome,
            builder: (_, _) => const Scaffold(body: Text('Student Home Ready')),
          ),
        ],
      );
      addTearDown(router.dispose);

      final spyBiometrics = _SpyBiometricClient();
      final bioService = BiometricLockService(
        client: spyBiometrics,
        isWeb: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricLockServiceProvider.overrideWithValue(bioService),
            initialBiometricLockEnabledProvider.overrideWithValue(true),
            dashboardSubjectsProvider.overrideWith(
              (ref) => Stream.value(const <DashboardSubject>[]),
            ),
            sessionProvider.overrideWith(
              () => _ReadySessionController(
                SessionAuthenticated(
                  user: user,
                  claims: const {'approved': true, 'role': 'student'},
                ),
              ),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      // Briefly after mount: must remain on Splash (never jump directly to Home
      // and never trigger Face ID / biometrics).
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Student Home Ready'), findsNothing);
      expect(find.text('User Type Selection'), findsNothing);
      expect(find.byType(AppLockGate), findsNothing);
      expect(spyBiometrics.authCalls, 0);

      // After 1.6s: transitions smoothly to User Type Selection without Face ID.
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pumpAndSettle();

      expect(find.text('User Type Selection'), findsOneWidget);
      expect(find.text('Student Home Ready'), findsNothing);
      expect(spyBiometrics.authCalls, 0);
    },
  );

  test(
    'app shell, splash, and role selection never invoke AppLockGate or local_auth',
    () {
      const guardedFiles = [
        'lib/app/app.dart',
        'lib/features/authentication/presentation/screens/splash_screen.dart',
        'lib/features/authentication/presentation/screens/user_type_selection_screen.dart',
      ];
      for (final path in guardedFiles) {
        final content = File(path).readAsStringSync();
        expect(
          content.contains('AppLockGate'),
          isFalse,
          reason: '$path must not mount AppLockGate',
        );
        expect(
          content.contains('local_auth'),
          isFalse,
          reason: '$path must not import local_auth',
        );
        expect(
          content.contains('.authenticate('),
          isFalse,
          reason: '$path must not invoke biometric authenticate',
        );
      }
    },
  );
}
