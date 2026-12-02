import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/validators/egyptian_phone.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../membership/presentation/widgets/center_phone_actions.dart';
import '../../data/datasources/whatsapp_otp_remote_datasource.dart';
import '../screens/otp_verification_screen.dart' show formatWhatsAppDisplayPhone;
import 'otp_six_digit_field.dart';

/// Platform support contact displayed only inside the secondary help section.
const String _kAdminContactPhone = '01098282915';

/// Opens the Forgot Password bottom sheet powered primarily by WhatsApp OTP,
/// with a secondary support contact option (`CenterPhoneActions`) at the bottom.
Future<void> showForgotPasswordSheet({
  required BuildContext context,
  required String phoneNumber,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: true,
    enableDrag: true,
    barrierColor: Colors.black.withValues(alpha: 0.4),
    backgroundColor: Colors.transparent,
    builder: (_) => _ForgotPasswordSheet(phoneNumber: phoneNumber),
  );
}

class _ForgotPasswordSheet extends StatelessWidget {
  final String phoneNumber;

  const _ForgotPasswordSheet({required this.phoneNumber});

  @override
  Widget build(BuildContext context) {
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420, maxHeight: maxSheetHeight),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xF5FFFCF7),
                  border: Border.all(
                    color: const Color(0x80FFFFFF),
                    width: 1,
                  ),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        top: context.rsV(10),
                        left: context.rs(8),
                        right: context.rs(8),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            key: const Key('forgotPasswordDragHandle'),
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: AppColors.inputBorder,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              tooltip: 'إغلاق',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: AppColors.mediumGray,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          context.rs(22),
                          context.rsV(4),
                          context.rs(22),
                          context.rsV(20),
                        ),
                        child: ForgotPasswordResetContent(
                          initialPhoneNumber: phoneNumber,
                          onSuccessDone: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _ResetStep { enterPhone, enterOtpAndPassword, success }

/// Shared two-step WhatsApp OTP password reset widget used by both
/// [showForgotPasswordSheet] and `ForgotPasswordScreen`.
class ForgotPasswordResetContent extends ConsumerStatefulWidget {
  final String initialPhoneNumber;
  final VoidCallback onSuccessDone;

  const ForgotPasswordResetContent({
    required this.initialPhoneNumber,
    required this.onSuccessDone,
    super.key,
  });

  @override
  ConsumerState<ForgotPasswordResetContent> createState() =>
      _ForgotPasswordResetContentState();
}

class _ForgotPasswordResetContentState
    extends ConsumerState<ForgotPasswordResetContent> {
  final GlobalKey<OtpSixDigitFieldState> _otpFieldKey = GlobalKey();
  late final TextEditingController _phoneController;
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  _ResetStep _step = _ResetStep.enterPhone;
  String _otpCode = '';
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _isLoading = false;
  bool _showAdminSupport = false;
  String? _statusMessage;
  String? _errorMessage;

  Timer? _cooldownTimer;
  int _secondsRemaining = 0;

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(
      text: normalizeEgyptianPhone(widget.initialPhoneNumber),
    );
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  String get _normalizedPhone => normalizeEgyptianPhone(_phoneController.text);

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _secondsRemaining = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        setState(() => _secondsRemaining = 0);
      } else {
        setState(() => _secondsRemaining -= 1);
      }
    });
  }

  Future<void> _sendResetOtp() async {
    if (_isLoading) return;
    final phone = _normalizedPhone;
    if (!isValidEgyptianPhone(phone)) {
      setState(() {
        _errorMessage = 'يرجى إدخال رقم موبايل مصري صحيح (مثل 010xxxxxxxx).';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final service = ref.read(whatsappOtpServiceProvider);
      final result = await service.sendPasswordResetOtp(phoneNumber: phone);
      if (!mounted) return;
      _otpCode = '';
      _otpFieldKey.currentState?.clear();
      setState(() {
        _isLoading = false;
        _step = _ResetStep.enterOtpAndPassword;
        _statusMessage =
            'تم إرسال كود التحقق عبر واتساب (صالح لمدة 5 دقائق).';
      });
      _startCooldown(result.cooldownSeconds > 0 ? result.cooldownSeconds : 60);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _otpFieldKey.currentState?.focusFirst();
      });
    } on WhatsAppOtpException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'تعذّر إرسال كود الاستعادة عبر واتساب حالياً.';
      });
    }
  }

  Future<void> _pasteOtpFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final digits = extractAsciiOtpDigits(data?.text ?? '');
    if (digits.isEmpty) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'لا يوجد كود رقمي صالح في الحافظة.';
      });
      return;
    }
    _otpFieldKey.currentState?.applyDigits(digits);
  }

  Future<void> _submitNewPassword() async {
    if (_isLoading) return;
    final phone = _normalizedPhone;
    final otp = _otpCode.trim();
    final newPassword = _newPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;

    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() {
        _errorMessage = 'يرجى إدخال كود التحقق المكوّن من 6 أرقام.';
      });
      return;
    }
    if (newPassword.length < 6) {
      setState(() {
        _errorMessage = 'كلمة المرور الجديدة يجب أن تكون 6 أحرف على الأقل.';
      });
      return;
    }
    if (newPassword != confirmPassword) {
      setState(() {
        _errorMessage = 'كلمتا المرور غير متطابقتين.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref.read(whatsappOtpServiceProvider).resetPasswordWithOtp(
            phoneNumber: phone,
            otp: otp,
            newPassword: newPassword,
          );
      if (!mounted) return;
      _cooldownTimer?.cancel();
      setState(() {
        _isLoading = false;
        _step = _ResetStep.success;
        _errorMessage = null;
        _statusMessage = null;
      });
    } on WhatsAppOtpException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'تعذّر تغيير كلمة المرور حالياً. حاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: switch (_step) {
        _ResetStep.enterPhone => _buildPhoneStep(context, semantic),
        _ResetStep.enterOtpAndPassword =>
          _buildOtpAndPasswordStep(context, semantic),
        _ResetStep.success => _buildSuccessStep(context, semantic),
      },
    );
  }

  Widget _buildPhoneStep(
    BuildContext context,
    AppSemanticColors semantic,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: context.rs(52),
            height: context.rs(52),
            decoration: BoxDecoration(
              color: AppColors.grade3Canvas.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.lock_reset_rounded,
              color: AppColors.grade3Canvas,
              size: 26,
            ),
          ),
        ),
        SizedBox(height: context.rsV(10)),
        Text(
          'استعادة كلمة المرور',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: semantic.textPrimary,
            fontSize: context.rsFont(20),
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: context.rsV(6)),
        Text(
          'أدخل رقم الموبايل المسجّل في حسابك لإرسال كود تحقق عبر واتساب وتعيين كلمة مرور جديدة.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: semantic.textSecondary,
            fontSize: context.rsFont(13.5),
            height: 1.45,
          ),
        ),
        SizedBox(height: context.rsV(16)),
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
            key: const Key('forgotPasswordPhoneField'),
            controller: _phoneController,
            enabled: !_isLoading,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(11),
            ],
            onChanged: (_) => setState(() => _errorMessage = null),
            onSubmitted: (_) => _sendResetOtp(),
            decoration: InputDecoration(
              labelText: 'رقم الموبايل (01xxxxxxxxx)',
              hintText: '01012345678',
              prefixIcon: const Icon(Icons.phone_android_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        if (_errorMessage != null) ...[
          SizedBox(height: context.rsV(10)),
          _FeedbackBanner(message: _errorMessage!, isError: true),
        ],
        SizedBox(height: context.rsV(16)),
        PrimaryButton(
          key: const Key('forgotPasswordSendOtpBtn'),
          label: _isLoading
              ? 'جارٍ الإرسال عبر واتساب...'
              : 'إرسال كود التحقق عبر واتساب',
          variant: ButtonVariant.solid,
          onPressed: _isLoading ? null : _sendResetOtp,
        ),
        _buildSecondarySupportSection(context, semantic),
      ],
    );
  }

  Widget _buildOtpAndPasswordStep(
    BuildContext context,
    AppSemanticColors semantic,
  ) {
    final canResend = _secondsRemaining == 0 && !_isLoading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'استعادة كلمة المرور',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: semantic.textPrimary,
            fontSize: context.rsFont(19),
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: context.rsV(4)),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                formatWhatsAppDisplayPhone(_normalizedPhone),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: semantic.textSecondary,
                  fontSize: context.rsFont(13.5),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: _isLoading
                  ? null
                  : () {
                      setState(() {
                        _step = _ResetStep.enterPhone;
                        _errorMessage = null;
                        _statusMessage = null;
                      });
                    },
              child: const Text('تغيير الرقم'),
            ),
          ],
        ),
        if (_statusMessage != null) ...[
          _FeedbackBanner(message: _statusMessage!, isError: false),
          SizedBox(height: context.rsV(10)),
        ],
        OtpSixDigitField(
          key: _otpFieldKey,
          keyPrefix: 'forgotOtpBox_',
          enabled: !_isLoading,
          hasError: _errorMessage != null,
          onChanged: (code) {
            setState(() {
              _otpCode = code;
              _errorMessage = null;
            });
          },
        ),
        SizedBox(height: context.rsV(4)),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: _isLoading ? null : _pasteOtpFromClipboard,
              icon: const Icon(Icons.content_paste_rounded, size: 16),
              label: const Text('لصق الكود'),
            ),
            TextButton.icon(
              key: const Key('forgotResendOtpBtn'),
              onPressed: canResend ? _sendResetOtp : null,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(
                _secondsRemaining > 0
                    ? 'إعادة الإرسال ($_secondsRemaining ث)'
                    : 'إعادة إرسال الكود',
              ),
            ),
          ],
        ),
        SizedBox(height: context.rsV(8)),
        TextField(
          key: const Key('forgotNewPasswordField'),
          controller: _newPasswordController,
          enabled: !_isLoading,
          obscureText: _obscureNew,
          onChanged: (_) => setState(() => _errorMessage = null),
          decoration: InputDecoration(
            labelText: 'كلمة المرور الجديدة',
            hintText: '6 أحرف على الأقل',
            filled: true,
            fillColor: Colors.white,
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscureNew = !_obscureNew),
              icon: Icon(
                _obscureNew ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              ),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        SizedBox(height: context.rsV(10)),
        TextField(
          key: const Key('forgotConfirmPasswordField'),
          controller: _confirmPasswordController,
          enabled: !_isLoading,
          obscureText: _obscureConfirm,
          onChanged: (_) => setState(() => _errorMessage = null),
          onSubmitted: (_) => _submitNewPassword(),
          decoration: InputDecoration(
            labelText: 'تأكيد كلمة المرور الجديدة',
            filled: true,
            fillColor: Colors.white,
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              onPressed: () =>
                  setState(() => _obscureConfirm = !_obscureConfirm),
              icon: Icon(
                _obscureConfirm
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        if (_errorMessage != null) ...[
          SizedBox(height: context.rsV(10)),
          _FeedbackBanner(message: _errorMessage!, isError: true),
        ],
        SizedBox(height: context.rsV(14)),
        PrimaryButton(
          key: const Key('forgotResetSubmitBtn'),
          label: _isLoading ? 'جارٍ تغيير كلمة المرور...' : 'تغيير كلمة المرور',
          variant: ButtonVariant.solid,
          onPressed: _isLoading ? null : _submitNewPassword,
        ),
        _buildSecondarySupportSection(context, semantic),
      ],
    );
  }

  Widget _buildSuccessStep(
    BuildContext context,
    AppSemanticColors semantic,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: context.rsV(8)),
        Center(
          child: Container(
            width: context.rs(64),
            height: context.rs(64),
            decoration: BoxDecoration(
              color: AppColors.grade3Canvas.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_circle_rounded,
              color: AppColors.grade3Canvas,
              size: 36,
            ),
          ),
        ),
        SizedBox(height: context.rsV(14)),
        Text(
          'تم تغيير كلمة المرور بنجاح، يمكنك تسجيل الدخول الآن',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: semantic.textPrimary,
            fontSize: context.rsFont(17),
            fontWeight: FontWeight.w800,
            height: 1.5,
          ),
        ),
        SizedBox(height: context.rsV(20)),
        PrimaryButton(
          key: const Key('forgotSuccessBackBtn'),
          label: 'العودة لتسجيل الدخول',
          variant: ButtonVariant.solid,
          onPressed: widget.onSuccessDone,
        ),
      ],
    );
  }

  Widget _buildSecondarySupportSection(
    BuildContext context,
    AppSemanticColors semantic,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: context.rsV(8)),
        TextButton(
          key: const Key('forgotAdminSupportToggle'),
          onPressed: () =>
              setState(() => _showAdminSupport = !_showAdminSupport),
          child: Text(
            'تواجه مشكلة في استلام الكود؟ تواصل مع الإدارة',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: semantic.textSecondary,
              fontSize: context.rsFont(12.5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (_showAdminSupport) ...[
          SizedBox(height: context.rsV(6)),
          Container(
            padding: EdgeInsets.all(context.rs(12)),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.inputBorder),
            ),
            child: Column(
              children: [
                Text(
                  'رقم الدعم الفني والإدارة: $_kAdminContactPhone',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    color: semantic.textPrimary,
                    fontSize: context.rsFont(13),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: context.rsV(8)),
                const CenterPhoneActions(phoneNumber: _kAdminContactPhone),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  final String message;
  final bool isError;

  const _FeedbackBanner({required this.message, required this.isError});

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    final accent = isError ? semantic.error : AppColors.grade3Canvas;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.rs(12),
        vertical: context.rsV(9),
      ),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
            color: accent,
            size: 18,
          ),
          SizedBox(width: context.rs(8)),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: accent,
                fontSize: context.rsFont(12.5),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
