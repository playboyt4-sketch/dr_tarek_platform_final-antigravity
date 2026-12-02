import 'package:flutter/material.dart';

import '../../../../core/theme/app_semantic_colors.dart';
import '../widgets/forgot_password_sheet.dart';

/// Full-screen Password Recovery page powered by WhatsApp Cloud API OTP,
/// reusing [ForgotPasswordResetContent].
class ForgotPasswordScreen extends StatelessWidget {
  final String initialPhoneNumber;

  const ForgotPasswordScreen({
    this.initialPhoneNumber = '',
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    return Scaffold(
      backgroundColor: semantic.canvasWarm,
      appBar: AppBar(title: const Text('استعادة كلمة المرور')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ForgotPasswordResetContent(
            initialPhoneNumber: initialPhoneNumber,
            onSuccessDone: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    );
  }
}
