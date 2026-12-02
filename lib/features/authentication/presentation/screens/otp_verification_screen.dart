import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/validators/egyptian_phone.dart';
import '../../../../core/widgets/glass_back_button.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../data/datasources/whatsapp_otp_remote_datasource.dart';

/// Outcome returned from [OtpVerificationScreen] or [showOtpVerificationSheet].
class OtpVerificationOutcome {
  final bool verified;
  final bool skipped;
  final String phoneNumber;

  const OtpVerificationOutcome({
    required this.verified,
    required this.phoneNumber,
    this.skipped = false,
  });
}

/// Converts Eastern Arabic digits (`٠-٩`) to ASCII (`0-9`) and strips non-digits.
String extractAsciiOtpDigits(String raw) {
  const eastern = '٠١٢٣٤٥٦٧٨٩';
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    final ch = String.fromCharCode(rune);
    final idx = eastern.indexOf(ch);
    if (idx != -1) {
      buffer.write(idx);
    } else if (rune >= 48 && rune <= 57) {
      buffer.write(ch);
    }
  }
  return buffer.toString();
}

/// Formats an Egyptian `01...` phone number as `+20 1XX XXX XXXX` for display.
String formatWhatsAppDisplayPhone(String phone) {
  final cleaned = extractAsciiOtpDigits(phone);
  if (cleaned.length == 11 && cleaned.startsWith('01')) {
    return '+20 ${cleaned.substring(1, 4)} ${cleaned.substring(4, 7)} ${cleaned.substring(7)}';
  }
  return phone;
}

/// Opens a sleek bottom sheet to verify a student's Egyptian mobile number via
/// WhatsApp Cloud API OTP (6-digit code).
Future<OtpVerificationOutcome?> showOtpVerificationSheet(
  BuildContext context, {
  required String initialPhoneNumber,
  bool allowPhoneEdit = false,
  bool allowSkip = false,
  bool autoSendOnOpen = true,
  Duration successCloseDelay = const Duration(milliseconds: 550),
}) {
  return showModalBottomSheet<OtpVerificationOutcome>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.canvas,
    barrierColor: const Color(0x52000000),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(context.rs(24)),
      ),
    ),
    builder: (sheetContext) {
      final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            context.rs(22),
            context.rsV(12),
            context.rs(22),
            context.rsV(24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: context.rs(40),
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.inputBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              SizedBox(height: context.rsV(8)),
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'إغلاق',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  icon: const Icon(Icons.close_rounded, color: AppColors.black),
                ),
              ),
              _OtpVerificationPanel(
                initialPhoneNumber: initialPhoneNumber,
                allowPhoneEdit: allowPhoneEdit,
                allowSkip: allowSkip,
                autoSendOnOpen: autoSendOnOpen,
                successCloseDelay: successCloseDelay,
                onCompleted: (outcome) {
                  if (Navigator.of(sheetContext).canPop()) {
                    Navigator.of(sheetContext).pop(outcome);
                  }
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Full-screen OTP verification route styled identically to the registration
/// flow (`canvasWarm`), backed by the same [_OtpVerificationPanel].
class OtpVerificationScreen extends ConsumerWidget {
  final String initialPhoneNumber;
  final bool allowPhoneEdit;
  final bool allowSkip;
  final bool autoSendOnOpen;
  final Duration successCloseDelay;

  const OtpVerificationScreen({
    required this.initialPhoneNumber,
    this.allowPhoneEdit = false,
    this.allowSkip = false,
    this.autoSendOnOpen = true,
    this.successCloseDelay = const Duration(milliseconds: 550),
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final semantic = AppSemanticColors.of(context);
    return Scaffold(
      backgroundColor: semantic.canvasWarm,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: context.rs(24),
              vertical: context.rsV(16),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - context.rsV(32),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GlassBackButton(
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  SizedBox(height: context.rsV(20)),
                  _OtpVerificationPanel(
                    initialPhoneNumber: initialPhoneNumber,
                    allowPhoneEdit: allowPhoneEdit,
                    allowSkip: allowSkip,
                    autoSendOnOpen: autoSendOnOpen,
                    successCloseDelay: successCloseDelay,
                    onCompleted: (outcome) {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop(outcome);
                      }
                    },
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

class _OtpVerificationPanel extends ConsumerStatefulWidget {
  final String initialPhoneNumber;
  final bool allowPhoneEdit;
  final bool allowSkip;
  final bool autoSendOnOpen;
  final Duration successCloseDelay;
  final ValueChanged<OtpVerificationOutcome> onCompleted;

  const _OtpVerificationPanel({
    required this.initialPhoneNumber,
    required this.allowPhoneEdit,
    required this.allowSkip,
    required this.autoSendOnOpen,
    required this.successCloseDelay,
    required this.onCompleted,
  });

  @override
  ConsumerState<_OtpVerificationPanel> createState() =>
      _OtpVerificationPanelState();
}

class _OtpVerificationPanelState extends ConsumerState<_OtpVerificationPanel> {
  static const int _otpLength = 6;
  static const int _defaultCooldown = 60;

  late final TextEditingController _phoneController;
  late final List<TextEditingController> _digitControllers;
  late final List<FocusNode> _digitFocusNodes;
  late final List<FocusNode> _keyListenerFocusNodes;

  Timer? _cooldownTimer;
  int _secondsRemaining = 0;
  bool _isSending = false;
  bool _isVerifying = false;
  bool _codeSent = false;
  bool _isSuccess = false;
  bool _programmaticDigitUpdate = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(
      text: normalizeEgyptianPhone(widget.initialPhoneNumber),
    );
    _digitControllers = List.generate(_otpLength, (_) => TextEditingController());
    _digitFocusNodes = List.generate(_otpLength, (_) => FocusNode());
    _keyListenerFocusNodes = List.generate(_otpLength, (_) => FocusNode());

    if (widget.autoSendOnOpen &&
        isValidEgyptianPhone(_phoneController.text.trim())) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_sendOtp());
        }
      });
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    for (final c in _digitControllers) {
      c.dispose();
    }
    for (final f in _digitFocusNodes) {
      f.dispose();
    }
    for (final kf in _keyListenerFocusNodes) {
      kf.dispose();
    }
    super.dispose();
  }

  String get _currentCode =>
      _digitControllers.map((c) => c.text.trim()).join();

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

  Future<void> _sendOtp() async {
    if (_isSending || _isVerifying || _isSuccess) return;
    final phone = _normalizedPhone;
    if (!isValidEgyptianPhone(phone)) {
      setState(() {
        _errorMessage = 'أدخل رقم موبايل مصري صحيح (مثل 010xxxxxxxx).';
      });
      return;
    }

    setState(() {
      _isSending = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final service = ref.read(whatsappOtpServiceProvider);
      final result = await service.sendOtp(phoneNumber: phone);
      if (!mounted) return;
      _clearOtpBoxes();
      setState(() {
        _isSending = false;
        _codeSent = true;
        _statusMessage = 'تم إرسال كود التحقق عبر واتساب (صالح لمدة 5 دقائق).';
      });
      _startCooldown(
        result.cooldownSeconds > 0 ? result.cooldownSeconds : _defaultCooldown,
      );
      _digitFocusNodes.first.requestFocus();
    } on WhatsAppOtpException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorMessage = 'تعذّر إرسال كود التحقق عبر واتساب حالياً.';
      });
    }
  }

  void _clearOtpBoxes() {
    _programmaticDigitUpdate = true;
    for (final c in _digitControllers) {
      c.clear();
    }
    _programmaticDigitUpdate = false;
  }

  void _onDigitChanged(int index, String value) {
    if (_programmaticDigitUpdate || _isSuccess) return;
    final digits = extractAsciiOtpDigits(value);

    // Handle paste or autofill with 2+ digits.
    if (digits.length > 1) {
      _applyPastedDigits(digits, startIndex: digits.length >= _otpLength ? 0 : index);
      return;
    }

    if (digits.isEmpty) {
      if (_digitControllers[index].text.isNotEmpty) {
        _programmaticDigitUpdate = true;
        _digitControllers[index].clear();
        _programmaticDigitUpdate = false;
      }
      if (index > 0) {
        _digitFocusNodes[index - 1].requestFocus();
      }
      setState(() => _errorMessage = null);
      return;
    }

    final singleDigit = digits[digits.length - 1];
    if (_digitControllers[index].text != singleDigit) {
      _programmaticDigitUpdate = true;
      _digitControllers[index].value = TextEditingValue(
        text: singleDigit,
        selection: const TextSelection.collapsed(offset: 1),
      );
      _programmaticDigitUpdate = false;
    }

    if (index < _otpLength - 1) {
      _digitFocusNodes[index + 1].requestFocus();
    } else {
      _digitFocusNodes[index].unfocus();
    }

    setState(() => _errorMessage = null);
    if (_currentCode.length == _otpLength) {
      unawaited(_verifyCode());
    }
  }

  void _applyPastedDigits(String digits, {required int startIndex}) {
    _programmaticDigitUpdate = true;
    final clampedStart = digits.length >= _otpLength ? 0 : startIndex;
    int lastFilled = clampedStart;
    for (var i = 0; i < digits.length && (clampedStart + i) < _otpLength; i++) {
      final boxIndex = clampedStart + i;
      _digitControllers[boxIndex].value = TextEditingValue(
        text: digits[i],
        selection: const TextSelection.collapsed(offset: 1),
      );
      lastFilled = boxIndex;
    }
    _programmaticDigitUpdate = false;

    if (lastFilled < _otpLength - 1) {
      _digitFocusNodes[lastFilled + 1].requestFocus();
    } else {
      _digitFocusNodes[lastFilled].unfocus();
    }
    setState(() => _errorMessage = null);
    if (_currentCode.length == _otpLength) {
      unawaited(_verifyCode());
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final digits = extractAsciiOtpDigits(data?.text ?? '');
    if (digits.isEmpty) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'لا يوجد كود رقمي صالح في الحافظة.';
      });
      return;
    }
    _applyPastedDigits(digits, startIndex: 0);
  }

  Future<void> _verifyCode() async {
    if (_isVerifying || _isSending || _isSuccess) return;
    final phone = _normalizedPhone;
    final code = _currentCode;

    if (!isValidEgyptianPhone(phone)) {
      setState(() {
        _errorMessage = 'أدخل رقم موبايل مصري صحيح أولاً.';
      });
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() {
        _errorMessage = 'يرجى إدخال الكود المكوّن من 6 أرقام كاملاً.';
      });
      return;
    }

    setState(() {
      _isVerifying = true;
      _errorMessage = null;
    });

    try {
      final service = ref.read(whatsappOtpServiceProvider);
      final result = await service.verifyOtp(phoneNumber: phone, code: code);
      if (!mounted) return;
      if (!result.verified) {
        setState(() {
          _isVerifying = false;
          _errorMessage = 'لم يتم تأكيد الكود، حاول مرة أخرى.';
        });
        return;
      }

      _cooldownTimer?.cancel();
      setState(() {
        _isVerifying = false;
        _isSuccess = true;
        _statusMessage = 'تم توثيق رقم الموبايل بنجاح ✓';
        _errorMessage = null;
      });

      if (widget.successCloseDelay > Duration.zero) {
        await Future<void>.delayed(widget.successCloseDelay);
      }
      if (!mounted) return;
      widget.onCompleted(
        OtpVerificationOutcome(
          verified: true,
          phoneNumber: result.phoneNumber.isNotEmpty ? result.phoneNumber : phone,
        ),
      );
    } on WhatsAppOtpException catch (e) {
      if (!mounted) return;
      setState(() {
        _isVerifying = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isVerifying = false;
        _errorMessage = 'حدث خطأ أثناء التحقق من الكود. أعد المحاولة.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    final canResend = _secondsRemaining == 0 && !_isSending && !_isSuccess;
    final phoneValid = isValidEgyptianPhone(_normalizedPhone);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: context.rs(56),
              height: context.rs(56),
              decoration: BoxDecoration(
                color: AppColors.grade3Canvas.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.verified_user_rounded,
                color: AppColors.grade3Canvas,
                size: 28,
              ),
            ),
          ),
          SizedBox(height: context.rsV(12)),
          Text(
            'توثيق رقم الموبايل عبر واتساب',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: semantic.textPrimary,
              fontSize: context.rsFont(20),
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: context.rsV(6)),
          Text(
            _codeSent
                ? 'أدخل الكود المكوّن من 6 أرقام المرسل إلى رقمك على واتساب'
                : 'سنرسل لك كود تحقق مجاني مكوّن من 6 أرقام على واتساب',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: semantic.textSecondary,
              fontSize: context.rsFont(13.5),
              height: 1.45,
            ),
          ),
          SizedBox(height: context.rsV(12)),

          // Phone display or editable phone field.
          if (widget.allowPhoneEdit) ...[
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                key: const Key('otpPhoneField'),
                controller: _phoneController,
                enabled: !_isSending && !_isVerifying && !_isSuccess,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(11),
                ],
                onChanged: (_) => setState(() {
                  _errorMessage = null;
                }),
                decoration: InputDecoration(
                  labelText: 'رقم الموبايل المصري',
                  hintText: '01012345678',
                  prefixIcon: const Icon(Icons.phone_android_rounded),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            SizedBox(height: context.rsV(10)),
          ] else
            Center(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: context.rs(14),
                  vertical: context.rsV(7),
                ),
                decoration: BoxDecoration(
                  color: AppColors.itemSurface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.inputBorder),
                ),
                child: Text(
                  formatWhatsAppDisplayPhone(_normalizedPhone),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    color: semantic.textPrimary,
                    fontSize: context.rsFont(14),
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),

          SizedBox(height: context.rsV(18)),

          // 6-box OTP entry row (always LTR left-to-right).
          Directionality(
            textDirection: TextDirection.ltr,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final gap = context.rs(8);
                final boxWidth = ((constraints.maxWidth - gap * (_otpLength - 1)) /
                        _otpLength)
                    .clamp(40.0, 52.0);
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _otpLength; i++) ...[
                      if (i > 0) SizedBox(width: gap),
                      SizedBox(
                        width: boxWidth,
                        height: boxWidth * 1.15,
                        child: KeyboardListener(
                          focusNode: _keyListenerFocusNodes[i],
                          onKeyEvent: (event) {
                            if (event is KeyDownEvent &&
                                event.logicalKey ==
                                    LogicalKeyboardKey.backspace &&
                                _digitControllers[i].text.isEmpty &&
                                i > 0) {
                              _programmaticDigitUpdate = true;
                              _digitControllers[i - 1].clear();
                              _programmaticDigitUpdate = false;
                              _digitFocusNodes[i - 1].requestFocus();
                            }
                          },
                          child: TextField(
                            key: Key('otpBox_$i'),
                            controller: _digitControllers[i],
                            focusNode: _digitFocusNodes[i],
                            enabled: !_isSuccess && !_isVerifying,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            autofillHints: i == 0
                                ? const [AutofillHints.oneTimeCode]
                                : null,
                            style: TextStyle(
                              fontSize: context.rsFont(20),
                              fontWeight: FontWeight.w800,
                              color: semantic.textPrimary,
                            ),
                            decoration: InputDecoration(
                              counterText: '',
                              filled: true,
                              fillColor: _isSuccess
                                  ? AppColors.grade3Canvas
                                      .withValues(alpha: 0.08)
                                  : AppColors.canvas,
                              contentPadding: EdgeInsets.zero,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: _errorMessage != null
                                      ? semantic.error
                                      : AppColors.inputBorder,
                                  width: 1.3,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: semantic.inputBorderFocused,
                                  width: 2,
                                ),
                              ),
                            ),
                            onChanged: (value) => _onDigitChanged(i, value),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),

          SizedBox(height: context.rsV(8)),

          // Paste helper.
          Align(
            alignment: Alignment.center,
            child: TextButton.icon(
              onPressed: (_isSuccess || _isVerifying) ? null : _pasteFromClipboard,
              icon: const Icon(Icons.content_paste_rounded, size: 17),
              label: const Text('لصق الكود'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.buttonSolid,
                textStyle: TextStyle(
                  fontSize: context.rsFont(13),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),

          if (_statusMessage != null) ...[
            SizedBox(height: context.rsV(6)),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: context.rs(12),
                vertical: context.rsV(9),
              ),
              decoration: BoxDecoration(
                color: AppColors.grade3Canvas.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.grade3Canvas.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    color: AppColors.grade3Canvas,
                    size: 18,
                  ),
                  SizedBox(width: context.rs(8)),
                  Expanded(
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        color: AppColors.grade3Canvas,
                        fontSize: context.rsFont(13),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_errorMessage != null) ...[
            SizedBox(height: context.rsV(6)),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: context.rs(12),
                vertical: context.rsV(9),
              ),
              decoration: BoxDecoration(
                color: semantic.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: semantic.error.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    color: semantic.error,
                    size: 18,
                  ),
                  SizedBox(width: context.rs(8)),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: semantic.error,
                        fontSize: context.rsFont(13),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          SizedBox(height: context.rsV(16)),

          PrimaryButton(
            label: _isVerifying ? 'جارٍ التحقق...' : 'تأكيد الكود',
            variant: ButtonVariant.solid,
            onPressed: (_isSuccess || _isVerifying) ? null : _verifyCode,
          ),

          SizedBox(height: context.rsV(10)),

          // 60s countdown resend CTA.
          OutlinedButton.icon(
            key: const Key('resendWhatsAppOtpBtn'),
            onPressed: (canResend && phoneValid) ? _sendOtp : null,
            icon: _isSending
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chat_bubble_outline_rounded, size: 18),
            label: Text(
              _isSending
                  ? 'جارٍ الإرسال عبر واتساب...'
                  : _secondsRemaining > 0
                      ? 'إعادة إرسال الكود عبر واتساب ($_secondsRemaining ث)'
                      : (_codeSent
                          ? 'إعادة إرسال الكود عبر واتساب'
                          : 'إرسال الكود عبر واتساب'),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.grade3Canvas,
              side: BorderSide(
                color: (canResend && phoneValid)
                    ? AppColors.grade3Canvas
                    : AppColors.inputBorder,
              ),
              padding: EdgeInsets.symmetric(vertical: context.rsV(12)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),

          if (widget.allowSkip && !_isSuccess) ...[
            SizedBox(height: context.rsV(6)),
            TextButton(
              key: const Key('skipOtpBtn'),
              onPressed: _isVerifying
                  ? null
                  : () => widget.onCompleted(
                        OtpVerificationOutcome(
                          verified: false,
                          skipped: true,
                          phoneNumber: _normalizedPhone,
                        ),
                      ),
              child: Text(
                'تخطي مؤقتاً (يمكنك التوثيق لاحقاً من الملف الشخصي)',
                style: TextStyle(
                  color: semantic.textSecondary,
                  fontSize: context.rsFont(12.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
