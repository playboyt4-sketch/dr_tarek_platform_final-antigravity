import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/errors/failure.dart';
import '../../../../../core/errors/failure_messages.dart';
import '../../../../../core/security/screen_guard.dart';
import '../../../../../l10n/generated/app_localizations.dart';
import '../../../admin/presentation/screens/admin_home_screen.dart';
import '../../../admin/presentation/screens/owner_grade_selector_screen.dart';
import '../../../student_home/presentation/screens/student_home_screen.dart';
import '../../domain/entities/auth_user.dart';
import '../../domain/entities/session_state.dart';
import '../providers/session_provider.dart';
import '../widgets/forced_password_change_screen.dart';

import 'user_type_selection_screen.dart';

enum AuthGateDestination { student, admin, blocked }

/// Maps any session error object into a localized, user-friendly message.
/// Raw exception details are never shown to users.
String friendlySessionError(AppLocalizations l10n, Object? error) {
  if (error == null) return failureMessage(l10n, FailureCode.unknown);
  return failureMessage(l10n, Failure.from(error).code);
}

AuthGateDestination authGateDestinationForRole(String role) {
  return switch (role.trim().toLowerCase()) {
    'student' => AuthGateDestination.student,
    'admin' => AuthGateDestination.admin,
    'doctor' => AuthGateDestination.admin,
    _ => AuthGateDestination.blocked,
  };
}

class AuthGate extends ConsumerWidget {
  final AsyncValue<SessionState> sessionState;

  const AuthGate({super.key, required this.sessionState});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final isOwnerAuthenticated = sessionState.asData?.value is SessionAuthenticated &&
        (sessionState.asData!.value as SessionAuthenticated)
                .user
                .role
                .trim()
                .toLowerCase() ==
            'doctor';
    if (ScreenGuard.isBypassed != isOwnerAuthenticated) {
      unawaited(ScreenGuard.setBypass(isOwnerAuthenticated));
    }

    return sessionState.when(
      loading: () => const Scaffold(backgroundColor: Color(0xFFFFFCF7)),
      error: (error, stackTrace) => _SessionMessage(
        title: l10n.sessionErrorTitle,
        message: friendlySessionError(l10n, error),
        actionLabel: l10n.actionRetry,
        onAction: () => ref.read(sessionProvider.notifier).retry(),
      ),
      data: (session) => switch (session) {
        SessionInitializing() => const Scaffold(
          backgroundColor: Color(0xFFFFFCF7),
        ),
        SessionUnauthenticated() => const UserTypeSelectionScreen(),
        SessionAuthenticated(:final user) => switch (authGateDestinationForRole(
          user.role,
        )) {
          AuthGateDestination.student => StudentHomeScreen(user: user),
          AuthGateDestination.admin =>
            user.role.trim().toLowerCase() == 'doctor'
                ? OwnerGradeSelectorScreen(user: user)
                : AdminHomeScreen(user: user),
          AuthGateDestination.blocked => _SessionMessage(
            title: l10n.roleUnavailableTitle,
            message: l10n.roleUnavailableMessage(user.role),
            actionLabel: l10n.actionSignOut,
            onAction: () => ref.read(sessionProvider.notifier).logout(),
            userName: user.fullName,
          ),
        },
        SessionRoleBlocked(:final user, :final role) => _SessionMessage(
          title: l10n.roleUnavailableTitle,
          message: l10n.roleUnavailableMessage(role),
          actionLabel: l10n.actionSignOut,
          onAction: () => ref.read(sessionProvider.notifier).logout(),
          userName: user.fullName,
        ),
        SessionPendingApproval(:final user) => _SessionMessage(
          title: l10n.pendingApprovalTitle,
          message: l10n.pendingApprovalMessage,
          actionLabel: l10n.actionSignOut,
          onAction: () => ref.read(sessionProvider.notifier).logout(),
          userName: user.fullName,
        ),
        SessionRejected(:final user) => _SessionMessage(
          title: l10n.rejectedTitle,
          message: l10n.rejectedMessage,
          actionLabel: l10n.actionSignOut,
          onAction: () => ref.read(sessionProvider.notifier).logout(),
          userName: user.fullName,
        ),
        SessionDisabled(:final user) => _SessionMessage(
          title: l10n.disabledTitle,
          message: l10n.disabledMessage,
          actionLabel: l10n.actionSignOut,
          onAction: () => ref.read(sessionProvider.notifier).logout(),
          userName: user.fullName,
        ),
        SessionUnauthorizedDevice(:final user) => _SessionMessage(
          title: l10n.unauthorizedDeviceTitle,
          message: l10n.unauthorizedDeviceMessage,
          actionLabel: l10n.actionSignOut,
          onAction: () => ref.read(sessionProvider.notifier).logout(),
          userName: user.fullName,
        ),
        SessionForcePasswordChange(:final user) => _ForcePasswordChangeGate(
          user: user,
        ),
        SessionError(:final error) => _SessionMessage(
          title: l10n.sessionErrorTitle,
          message: friendlySessionError(l10n, error),
          actionLabel: l10n.actionRetry,
          onAction: () => ref.read(sessionProvider.notifier).retry(),
        ),
      },
    );
  }
}

class _SessionMessage extends StatelessWidget {
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final String? userName;

  const _SessionMessage({
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.userName,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (userName != null) ...[
                  const SizedBox(height: 8),
                  Text(userName!, textAlign: TextAlign.center),
                ],
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                FilledButton(onPressed: onAction, child: Text(actionLabel)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Terminal gate for student forced-password-change.
///
/// Rendered directly by [AuthGate] (no route): while the session resolves to
/// [SessionForcePasswordChange], normal app content (student/admin home) is
/// unreachable. Back navigation is blocked via [PopScope]; the only exits
/// are completing the mandatory password change (which re-resolves the
/// session) or signing out.
class _ForcePasswordChangeGate extends ConsumerWidget {
  final AuthUser user;

  const _ForcePasswordChangeGate({required this.user});

  Future<void> _openMandatoryChange(BuildContext context, WidgetRef ref) async {
    // Uses the forced-change form: on success it force-refreshes claims
    // (getIdTokenResult(true)) and invalidates the session itself, so the
    // gate re-resolves to Authenticated. The retry() below is a safety
    // re-resolve on the already-refreshed claims.
    final changed = await showForcedPasswordChangeDialog(
      context,
      studentName: user.fullName,
    );
    if (changed == true && context.mounted) {
      ref.read(sessionProvider.notifier).retry();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'تغيير كلمة المرور مطلوب',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(user.fullName, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  const Text(
                    'تمت إعادة تعيين كلمة المرور الخاصة بك من قبل الإدارة. '
                    'يجب تعيين كلمة مرور جديدة للمتابعة.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => _openMandatoryChange(context, ref),
                    child: const Text('تغيير كلمة المرور'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () =>
                        ref.read(sessionProvider.notifier).logout(),
                    child: const Text('تسجيل الخروج'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
