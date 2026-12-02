import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dr_tarek_platform/features/authentication/data/datasources/whatsapp_otp_remote_datasource.dart';
import 'package:dr_tarek_platform/features/authentication/domain/entities/auth_user.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/new_student_number_screen.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/new_student_photo_screen.dart';
import 'package:dr_tarek_platform/features/authentication/presentation/screens/otp_verification_screen.dart';
import 'package:dr_tarek_platform/features/profile/presentation/screens/student_profile_screen.dart';
import 'package:dr_tarek_platform/features/student_dashboard/domain/entities/dashboard_subject.dart';
import 'package:dr_tarek_platform/features/student_dashboard/domain/repositories/dashboard_repository.dart';
import 'package:dr_tarek_platform/features/student_dashboard/presentation/providers/dashboard_providers.dart';
import 'package:dr_tarek_platform/l10n/generated/app_localizations.dart';

class _FakeWhatsAppOtpService implements WhatsAppOtpService {
  int sendCount = 0;
  int verifyCount = 0;
  String? lastSentPhone;
  String? lastVerifiedPhone;
  String? lastVerifiedCode;
  String expectedCode = '572960';
  WhatsAppOtpException? nextSendError;
  WhatsAppOtpException? nextVerifyError;

  @override
  Future<OtpSendResult> sendOtp({required String phoneNumber}) async {
    sendCount++;
    lastSentPhone = phoneNumber;
    if (nextSendError != null) throw nextSendError!;
    return OtpSendResult(
      phoneNumber: phoneNumber,
      waPhoneNumber: '2$phoneNumber',
      cooldownSeconds: 60,
      expiresInSeconds: 300,
    );
  }

  @override
  Future<OtpVerifyResult> verifyOtp({
    required String phoneNumber,
    required String code,
  }) async {
    verifyCount++;
    lastVerifiedPhone = phoneNumber;
    lastVerifiedCode = code;
    if (nextVerifyError != null) throw nextVerifyError!;
    if (code != expectedCode) {
      throw const WhatsAppOtpException(
        'كود التحقق غير صحيح. تبقّى 4 محاولات.',
        code: 'invalid-argument',
      );
    }
    return OtpVerifyResult(
      phoneNumber: phoneNumber,
      waPhoneNumber: '2$phoneNumber',
      verified: true,
    );
  }

  @override
  Future<OtpSendResult> sendPasswordResetOtp({required String phoneNumber}) async {
    return sendOtp(phoneNumber: phoneNumber);
  }

  @override
  Future<OtpPasswordResetVerifyResult> verifyPasswordResetOtp({
    required String phoneNumber,
    required String otp,
  }) async {
    await verifyOtp(phoneNumber: phoneNumber, code: otp);
    return OtpPasswordResetVerifyResult(
      phoneNumber: phoneNumber,
      resetToken: 'a' * 64,
    );
  }

  @override
  Future<void> resetPasswordWithOtp({
    required String phoneNumber,
    required String resetToken,
    required String newPassword,
  }) async {}
}

class _FakeDashboardRepository implements DashboardRepository {
  @override
  Future<List<DashboardSubject>> getAccessibleSubjects({
    required String studentId,
  }) async => const [];

  @override
  Stream<List<DashboardSubject>> watchAccessibleSubjects({
    required String studentId,
  }) => Stream.value(const []);
}

const AuthUser _unverifiedStudent = AuthUser(
  id: 'student-1',
  fullName: 'Tarek Student',
  phoneNumber: '01115800180',
  role: 'student',
  studentType: 'center_student',
  grade: 'grade_two',
  approvalStatus: 'approved',
  accountStatus: 'active',
  phoneVerified: false,
);

const AuthUser _verifiedStudent = AuthUser(
  id: 'student-2',
  fullName: 'Tarek Verified',
  phoneNumber: '01115800180',
  role: 'student',
  studentType: 'center_student',
  grade: 'grade_three',
  approvalStatus: 'approved',
  accountStatus: 'active',
  phoneVerified: true,
);

void main() {
  test('extractAsciiOtpDigits converts Eastern Arabic digits and strips text', () {
    expect(extractAsciiOtpDigits('كود التفعيل: ٥٧٢٩٦٠'), '572960');
    expect(extractAsciiOtpDigits('Code 12-34-56!'), '123456');
  });

  testWidgets('OtpVerificationScreen auto-sends, supports 6-box typing, and verifies', (
    tester,
  ) async {
    final fakeService = _FakeWhatsAppOtpService();
    OtpVerificationOutcome? completedOutcome;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          whatsappOtpServiceProvider.overrideWithValue(fakeService),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    completedOutcome = await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const OtpVerificationScreen(
                          initialPhoneNumber: '01115800180',
                          successCloseDelay: Duration.zero,
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(fakeService.sendCount, 1);
    expect(fakeService.lastSentPhone, '01115800180');
    expect(find.text('+20 111 580 0180'), findsOneWidget);
    expect(find.textContaining('(60 ث)'), findsOneWidget);

    const digits = ['5', '7', '2', '9', '6', '0'];
    for (var i = 0; i < 6; i++) {
      await tester.enterText(find.byKey(Key('otpBox_$i')), digits[i]);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(fakeService.verifyCount, 1);
    expect(fakeService.lastVerifiedCode, '572960');
    expect(completedOutcome?.verified, true);
    expect(completedOutcome?.phoneNumber, '01115800180');
  });

  testWidgets('OtpVerificationScreen supports paste, wrong code error, and 60s resend', (
    tester,
  ) async {
    final fakeService = _FakeWhatsAppOtpService()..expectedCode = '654321';

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          whatsappOtpServiceProvider.overrideWithValue(fakeService),
        ],
        child: const MaterialApp(
          home: OtpVerificationScreen(
            initialPhoneNumber: '01115800180',
            successCloseDelay: Duration.zero,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Multi-digit paste into first box populates all 6 boxes and triggers verify.
    await tester.enterText(find.byKey(const Key('otpBox_0')), '111111');
    await tester.pump();
    await tester.pump();

    expect(fakeService.verifyCount, 1);
    expect(find.textContaining('كود التحقق غير صحيح'), findsOneWidget);

    // Resend button is disabled while 60s timer counts down.
    final disabledResend = tester.widget<OutlinedButton>(
      find.byKey(const Key('resendWhatsAppOtpBtn')).evaluate().isNotEmpty
          ? find.byKey(const Key('resendWhatsAppOtpBtn'))
          : find.byType(OutlinedButton),
    );
    expect(disabledResend.onPressed, isNull);

    // Advance timer 60 seconds cleanly -> resend becomes enabled.
    await tester.pump(const Duration(seconds: 60));
    expect(find.text('إعادة إرسال الكود عبر واتساب'), findsOneWidget);

    await tester.ensureVisible(find.text('إعادة إرسال الكود عبر واتساب'));
    await tester.tap(find.text('إعادة إرسال الكود عبر واتساب'));
    await tester.pump();
    expect(fakeService.sendCount, 2);

    // Clipboard paste button fills all boxes cleanly too.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': '654321'};
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.tap(find.text('لصق الكود'));
    await tester.pump();
    await tester.pump();
    expect(fakeService.verifyCount, 2);
    expect(fakeService.lastVerifiedCode, '654321');
  });

  testWidgets('StudentProfileScreen shows verified badge or verify button and updates on OTP success', (
    tester,
  ) async {
    final fakeService = _FakeWhatsAppOtpService();

    // 1. Verified student sees green verified badge.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
          whatsappOtpServiceProvider.overrideWithValue(fakeService),
        ],
        child: const MaterialApp(
          locale: Locale('ar'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StudentProfileScreen(user: _verifiedStudent),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profilePhoneVerifiedBadge')), findsOneWidget);
    expect(find.text('رقم موثّق ✓'), findsOneWidget);
    expect(find.byKey(const Key('profileVerifyPhoneBtn')), findsNothing);

    // 2. Unverified student sees 'توثيق الرقم الآن' and can verify via WhatsApp OTP sheet.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
          whatsappOtpServiceProvider.overrideWithValue(fakeService),
        ],
        child: const MaterialApp(
          locale: Locale('ar'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StudentProfileScreen(user: _unverifiedStudent),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('profileVerifyPhoneBtn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('profileVerifyPhoneBtn')));
    await tester.pumpAndSettle();

    expect(fakeService.sendCount, 1);
    await tester.enterText(find.byKey(const Key('otpBox_0')), '572960');
    await tester.pumpAndSettle(const Duration(seconds: 1));

    expect(fakeService.verifyCount, 1);
    expect(find.byKey(const Key('profilePhoneVerifiedBadge')), findsOneWidget);
    expect(find.text('رقم موثّق ✓'), findsOneWidget);
  });

  testWidgets('NewStudentNumberScreen prompts OTP when enabled and advances once verified', (
    tester,
  ) async {
    final fakeService = _FakeWhatsAppOtpService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          whatsappOtpServiceProvider.overrideWithValue(fakeService),
          requirePhoneOtpDuringRegistrationProvider.overrideWithValue(true),
        ],
        child: const MaterialApp(
          home: NewStudentNumberScreen(initialFullName: 'Tarek Registration'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('numberField')), '01115800180');
    await tester.ensureVisible(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    expect(fakeService.sendCount, 1);
    await tester.enterText(find.byKey(const Key('otpBox_0')), '572960');
    await tester.pumpAndSettle(const Duration(seconds: 1));

    expect(fakeService.verifyCount, 1);
    expect(find.byType(NewStudentPhotoScreen), findsOneWidget);
  });
}
