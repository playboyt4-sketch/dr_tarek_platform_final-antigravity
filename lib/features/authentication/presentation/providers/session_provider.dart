import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/di/auth_providers.dart';
import '../../../../core/security/biometric_lock_service.dart';
import '../../../../core/security/screen_guard.dart';
import '../../../device_binding/data/repositories/device_binding_repository_impl.dart';
import '../../../device_binding/presentation/providers/device_binding_provider.dart';
import '../../../membership/presentation/providers/membership_providers.dart';
import '../../../subject_access/presentation/providers/subject_access_providers.dart';
import '../../domain/entities/auth_user.dart';
import '../../domain/entities/session_state.dart';
import 'auth_provider.dart';

final sessionProvider = AsyncNotifierProvider<SessionController, SessionState>(
  SessionController.new,
);

class SessionController extends AsyncNotifier<SessionState> {
  @override
  Future<SessionState> build() async {
    // Session is an app-lifecycle singleton; never auto-dispose it.
    ref.keepAlive();

    try {
      return await _bootstrap();
    } catch (error, stackTrace) {
      return SessionError(error: error, stackTrace: stackTrace);
    }
  }

  Future<SessionState> _bootstrap() async {
    // Run claims resolution and user profile loading in parallel instead of
    // paying two sequential round-trips on login / cold start.
    final (claims, user) = await (
      ref.watch(customClaimsProvider.future),
      ref.watch(authProvider.future),
    ).wait;

    if (claims == null || user == null) {
      unawaited(ScreenGuard.setBypass(false));
      return const SessionUnauthenticated();
    }

    final accountState = resolveAccountSessionState(user: user, claims: claims);
    if (accountState != null) {
      return accountState;
    }

    final role = user.role.trim().toLowerCase();
    if (role != 'student' && role != 'admin' && role != 'doctor') {
      return SessionRoleBlocked(user: user, role: role);
    }

    // Device binding is a student-only backend flow: onLoginAttempt rejects
    // any non-student role (permission-denied), so only students validate
    // a device here. Staff (admin/doctor) skip straight to authenticated.
    if (role == 'student') {
      final deviceBindingController = ref.read(deviceBindingProvider.notifier);
      await deviceBindingController.validateDevice(userId: user.id);

      final deviceState = ref.read(deviceBindingProvider);
      if (deviceState.hasError) {
        throw deviceState.error ?? Exception('Device authorization failed.');
      }
      if (deviceState.value != true) {
        return SessionUnauthorizedDevice(user: user);
      }
    }

    unawaited(ScreenGuard.setBypass(role == 'doctor'));
    return SessionAuthenticated(user: user, claims: claims);
  }

  Future<void> logout() async {
    ref.read(appLockStateProvider.notifier).onLogoutStarted();
    await ScreenGuard.setBypass(false);
    try {
      final currentUserId = ref.read(authProvider).asData?.value?.id;
      final deviceRepo = ref.read(deviceBindingRepositoryProvider);
      if (currentUserId != null &&
          currentUserId.isNotEmpty &&
          deviceRepo is DeviceBindingRepositoryImpl) {
        await deviceRepo.clearOfflineCache(userId: currentUserId);
      }
      await ref.read(authProvider.notifier).logout();
      ref.invalidate(customClaimsProvider);
      ref.invalidate(deviceBindingProvider);
      ref.invalidate(subjectAccessRepositoryProvider);
      ref.invalidate(membershipRepositoryProvider);
      ref.invalidateSelf();
    } finally {
      ref.read(appLockStateProvider.notifier).onLogoutCompleted();
    }
  }

  void retry() {
    ref.invalidateSelf();
  }
}

SessionState? resolveAccountSessionState({
  required AuthUser user,
  required Map<String, dynamic> claims,
}) {
  final accountStatus = user.accountStatus.trim().toLowerCase();
  if (accountStatus == 'disabled') {
    return SessionDisabled(user: user);
  }

  final approvalStatus = user.approvalStatus.trim().toLowerCase();
  if (approvalStatus == 'rejected') {
    return SessionRejected(user: user);
  }

  final approvedClaim = claims['approved'];
  final isApproved = approvedClaim is bool
      ? approvedClaim
      : approvalStatus == 'approved';
  if (!isApproved) {
    return SessionPendingApproval(user: user);
  }

  final role = user.role.trim().toLowerCase();
  if (role == 'student' && claims['force_password_change'] == true) {
    return SessionForcePasswordChange(user: user);
  }

  return null;
}
