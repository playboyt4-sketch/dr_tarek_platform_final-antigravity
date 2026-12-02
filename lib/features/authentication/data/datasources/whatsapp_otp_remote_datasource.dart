import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Result returned when a WhatsApp OTP verification code is dispatched.
class OtpSendResult {
  final String phoneNumber;
  final String waPhoneNumber;
  final int cooldownSeconds;
  final int expiresInSeconds;

  const OtpSendResult({
    required this.phoneNumber,
    required this.waPhoneNumber,
    this.cooldownSeconds = 60,
    this.expiresInSeconds = 300,
  });
}

/// Result returned when a WhatsApp OTP verification code is confirmed.
class OtpVerifyResult {
  final String phoneNumber;
  final String waPhoneNumber;
  final bool verified;

  const OtpVerifyResult({
    required this.phoneNumber,
    required this.waPhoneNumber,
    required this.verified,
  });
}

/// Result returned when Step 2 (`verifyPasswordResetWhatsAppOtp`) succeeds
/// and issues a single-use 15-minute `resetToken`.
class OtpPasswordResetVerifyResult {
  final String phoneNumber;
  final String resetToken;
  final int expiresInSeconds;

  const OtpPasswordResetVerifyResult({
    required this.phoneNumber,
    required this.resetToken,
    this.expiresInSeconds = 900,
  });
}

/// User-facing exception thrown by [WhatsAppOtpService] with clean Arabic copy.
class WhatsAppOtpException implements Exception {
  final String message;
  final String? code;

  const WhatsAppOtpException(this.message, {this.code});

  @override
  String toString() => message;
}

/// Abstraction for dispatching and verifying WhatsApp OTP codes (OTP only).
abstract interface class WhatsAppOtpService {
  Future<OtpSendResult> sendOtp({required String phoneNumber});

  Future<OtpVerifyResult> verifyOtp({
    required String phoneNumber,
    required String code,
  });

  Future<OtpSendResult> sendPasswordResetOtp({required String phoneNumber});

  Future<OtpPasswordResetVerifyResult> verifyPasswordResetOtp({
    required String phoneNumber,
    required String otp,
  });

  Future<void> resetPasswordWithOtp({
    required String phoneNumber,
    required String resetToken,
    required String newPassword,
  });
}

/// Production implementation calling Firebase Cloud Functions
/// `sendWhatsAppOtp` and `verifyWhatsAppOtp`.
class WhatsAppOtpRemoteDataSource implements WhatsAppOtpService {
  final FirebaseFunctions functions;

  const WhatsAppOtpRemoteDataSource({required this.functions});

  @override
  Future<OtpSendResult> sendOtp({required String phoneNumber}) async {
    return _callSendOtp(
      functionName: 'sendWhatsAppOtp',
      phoneNumber: phoneNumber,
    );
  }

  @override
  Future<OtpSendResult> sendPasswordResetOtp({
    required String phoneNumber,
  }) async {
    return _callSendOtp(
      functionName: 'sendPasswordResetWhatsAppOtp',
      phoneNumber: phoneNumber,
    );
  }

  Future<OtpSendResult> _callSendOtp({
    required String functionName,
    required String phoneNumber,
  }) async {
    try {
      final callable = functions.httpsCallable(functionName);
      final response = await callable.call<Map<String, dynamic>>({
        'phoneNumber': phoneNumber.trim(),
      });
      final data = response.data;
      return OtpSendResult(
        phoneNumber: (data['phoneNumber'] as String?) ?? phoneNumber.trim(),
        waPhoneNumber: (data['waPhoneNumber'] as String?) ?? '',
        cooldownSeconds: (data['cooldownSeconds'] as num?)?.toInt() ?? 60,
        expiresInSeconds: (data['expiresInSeconds'] as num?)?.toInt() ?? 300,
      );
    } on FirebaseFunctionsException catch (e) {
      throw WhatsAppOtpException(
        _mapFunctionsError(
          e,
          fallback: 'تعذّر إرسال كود التحقق عبر واتساب. حاول مرة أخرى.',
        ),
        code: e.code,
      );
    } catch (_) {
      throw const WhatsAppOtpException(
        'حدث خطأ في الاتصال بالشبكة أثناء إرسال الكود عبر واتساب.',
      );
    }
  }

  @override
  Future<OtpPasswordResetVerifyResult> verifyPasswordResetOtp({
    required String phoneNumber,
    required String otp,
  }) async {
    try {
      final callable = functions.httpsCallable('verifyPasswordResetWhatsAppOtp');
      final response = await callable.call<Map<String, dynamic>>({
        'phoneNumber': phoneNumber.trim(),
        'otp': otp.trim(),
      });
      final data = response.data;
      final token = (data['resetToken'] as String?)?.trim() ?? '';
      if (token.isEmpty) {
        throw const WhatsAppOtpException(
          'تعذّر إنشاء رمز استعادة كلمة المرور. يرجى المحاولة مرة أخرى.',
        );
      }
      return OtpPasswordResetVerifyResult(
        phoneNumber: (data['phoneNumber'] as String?) ?? phoneNumber.trim(),
        resetToken: token,
        expiresInSeconds: (data['expiresInSeconds'] as num?)?.toInt() ?? 900,
      );
    } on WhatsAppOtpException {
      rethrow;
    } on FirebaseFunctionsException catch (e) {
      throw WhatsAppOtpException(
        _mapFunctionsError(
          e,
          fallback: 'تعذّر التحقق من الكود. تأكد من الأرقام وأعد المحاولة.',
        ),
        code: e.code,
      );
    } catch (_) {
      throw const WhatsAppOtpException(
        'حدث خطأ في الاتصال بالشبكة أثناء التحقق من الكود.',
      );
    }
  }

  @override
  Future<void> resetPasswordWithOtp({
    required String phoneNumber,
    required String resetToken,
    required String newPassword,
  }) async {
    try {
      final callable = functions.httpsCallable('resetPasswordWithWhatsAppOtp');
      await callable.call<Map<String, dynamic>>({
        'phoneNumber': phoneNumber.trim(),
        'resetToken': resetToken.trim(),
        'newPassword': newPassword,
      });
    } on FirebaseFunctionsException catch (e) {
      throw WhatsAppOtpException(
        _mapFunctionsError(
          e,
          fallback: 'تعذّر تغيير كلمة المرور حالياً. يرجى المحاولة مرة أخرى.',
        ),
        code: e.code,
      );
    } catch (_) {
      throw const WhatsAppOtpException(
        'حدث خطأ في الاتصال بالشبكة أثناء تغيير كلمة المرور.',
      );
    }
  }

  @override
  Future<OtpVerifyResult> verifyOtp({
    required String phoneNumber,
    required String code,
  }) async {
    try {
      final callable = functions.httpsCallable('verifyWhatsAppOtp');
      final response = await callable.call<Map<String, dynamic>>({
        'phoneNumber': phoneNumber.trim(),
        'code': code.trim(),
      });
      final data = response.data;
      return OtpVerifyResult(
        phoneNumber: (data['phoneNumber'] as String?) ?? phoneNumber.trim(),
        waPhoneNumber: (data['waPhoneNumber'] as String?) ?? '',
        verified: data['verified'] == true,
      );
    } on FirebaseFunctionsException catch (e) {
      throw WhatsAppOtpException(
        _mapFunctionsError(
          e,
          fallback: 'تعذّر التحقق من الكود. تأكد من الأرقام وأعد المحاولة.',
        ),
        code: e.code,
      );
    } catch (_) {
      throw const WhatsAppOtpException(
        'حدث خطأ في الاتصال بالشبكة أثناء التحقق من الكود.',
      );
    }
  }

  static String _mapFunctionsError(
    FirebaseFunctionsException error, {
    required String fallback,
  }) {
    final serverMsg = error.message?.trim();
    if (serverMsg != null &&
        serverMsg.isNotEmpty &&
        RegExp(r'[\u0600-\u06FF]').hasMatch(serverMsg)) {
      return serverMsg;
    }
    switch (error.code) {
      case 'invalid-argument':
        return 'تأكد من صحة رقم الموبايل والكود المكوّن من 6 أرقام.';
      case 'resource-exhausted':
        return 'تم إرسال طلبات كثيرة أو استنفاد المحاولات. انتظر قليلاً وأعد المحاولة.';
      case 'deadline-exceeded':
        return 'انتهت صلاحية كود التحقق. يرجى طلب كود جديد.';
      case 'not-found':
        return 'لا يوجد كود تحقق نشط لهذا الرقم. اضغط لإرسال كود جديد.';
      case 'already-exists':
        return 'رقم الموبايل هذا مسجّل بالفعل في حساب آخر.';
      case 'failed-precondition':
      case 'unavailable':
        return fallback;
      default:
        return fallback;
    }
  }
}

final whatsappOtpServiceProvider = Provider<WhatsAppOtpService>((ref) {
  return WhatsAppOtpRemoteDataSource(functions: FirebaseFunctions.instance);
});

/// True in production runtime (when Firebase is initialized); defaults to false
/// in isolated widget tests unless explicitly overridden.
final requirePhoneOtpDuringRegistrationProvider = Provider<bool>((ref) {
  return Firebase.apps.isNotEmpty;
});
