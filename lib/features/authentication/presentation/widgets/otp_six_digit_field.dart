import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_semantic_colors.dart';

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

/// Reusable 6-box OTP entry row with automatic forward/backward focus,
/// multi-digit paste handling, and Eastern Arabic digit normalization.
class OtpSixDigitField extends StatefulWidget {
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onCompleted;
  final bool enabled;
  final bool hasError;
  final bool isSuccess;
  final String keyPrefix;

  const OtpSixDigitField({
    required this.onChanged,
    this.onCompleted,
    this.enabled = true,
    this.hasError = false,
    this.isSuccess = false,
    this.keyPrefix = 'otpBox_',
    super.key,
  });

  @override
  State<OtpSixDigitField> createState() => OtpSixDigitFieldState();
}

class OtpSixDigitFieldState extends State<OtpSixDigitField> {
  static const int _otpLength = 6;

  late final List<TextEditingController> _digitControllers;
  late final List<FocusNode> _digitFocusNodes;
  late final List<FocusNode> _keyListenerFocusNodes;
  bool _programmaticUpdate = false;

  @override
  void initState() {
    super.initState();
    _digitControllers = List.generate(
      _otpLength,
      (_) => TextEditingController(),
    );
    _digitFocusNodes = List.generate(_otpLength, (_) => FocusNode());
    _keyListenerFocusNodes = List.generate(_otpLength, (_) => FocusNode());
  }

  @override
  void dispose() {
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

  String get currentCode =>
      _digitControllers.map((c) => c.text.trim()).join();

  void clear() {
    _programmaticUpdate = true;
    for (final c in _digitControllers) {
      c.clear();
    }
    _programmaticUpdate = false;
    widget.onChanged('');
  }

  void focusFirst() {
    if (mounted) {
      _digitFocusNodes.first.requestFocus();
    }
  }

  /// Applies a pasted string starting at [startIndex] (or box 0 if >= 6 digits).
  void applyDigits(String raw, {int startIndex = 0}) {
    final digits = extractAsciiOtpDigits(raw);
    if (digits.isEmpty) return;

    _programmaticUpdate = true;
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
    _programmaticUpdate = false;

    if (lastFilled < _otpLength - 1) {
      _digitFocusNodes[lastFilled + 1].requestFocus();
    } else {
      _digitFocusNodes[lastFilled].unfocus();
    }

    final code = currentCode;
    widget.onChanged(code);
    if (code.length == _otpLength) {
      widget.onCompleted?.call(code);
    }
  }

  void _onDigitChanged(int index, String value) {
    if (_programmaticUpdate || !widget.enabled) return;
    final digits = extractAsciiOtpDigits(value);

    if (digits.length > 1) {
      applyDigits(digits, startIndex: digits.length >= _otpLength ? 0 : index);
      return;
    }

    if (digits.isEmpty) {
      if (_digitControllers[index].text.isNotEmpty) {
        _programmaticUpdate = true;
        _digitControllers[index].clear();
        _programmaticUpdate = false;
      }
      if (index > 0) {
        _digitFocusNodes[index - 1].requestFocus();
      }
      widget.onChanged(currentCode);
      return;
    }

    final singleDigit = digits[digits.length - 1];
    if (_digitControllers[index].text != singleDigit) {
      _programmaticUpdate = true;
      _digitControllers[index].value = TextEditingValue(
        text: singleDigit,
        selection: const TextSelection.collapsed(offset: 1),
      );
      _programmaticUpdate = false;
    }

    if (index < _otpLength - 1) {
      _digitFocusNodes[index + 1].requestFocus();
    } else {
      _digitFocusNodes[index].unfocus();
    }

    final code = currentCode;
    widget.onChanged(code);
    if (code.length == _otpLength) {
      widget.onCompleted?.call(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gap = context.rs(8);
          final boxWidth =
              ((constraints.maxWidth - gap * (_otpLength - 1)) / _otpLength)
                  .clamp(38.0, 52.0);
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
                          event.logicalKey == LogicalKeyboardKey.backspace &&
                          _digitControllers[i].text.isEmpty &&
                          i > 0) {
                        _programmaticUpdate = true;
                        _digitControllers[i - 1].clear();
                        _programmaticUpdate = false;
                        _digitFocusNodes[i - 1].requestFocus();
                        widget.onChanged(currentCode);
                      }
                    },
                    child: TextField(
                      key: Key('${widget.keyPrefix}$i'),
                      controller: _digitControllers[i],
                      focusNode: _digitFocusNodes[i],
                      enabled: widget.enabled,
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
                        fillColor: widget.isSuccess
                            ? AppColors.grade3Canvas.withValues(alpha: 0.08)
                            : AppColors.canvas,
                        contentPadding: EdgeInsets.zero,
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: widget.hasError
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
    );
  }
}
