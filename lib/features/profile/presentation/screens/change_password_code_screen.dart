import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../core/error/omao_exception.dart';
import '../../../../shared/widgets/purple_gradient_button.dart';
import '../../../../shared/widgets/verification_code_input.dart';
import '../../application/providers/account_providers.dart';
import '../../application/providers/profile_providers.dart';

class ChangePasswordCodeScreen extends ConsumerStatefulWidget {
  const ChangePasswordCodeScreen({super.key});

  @override
  ConsumerState<ChangePasswordCodeScreen> createState() =>
      _ChangePasswordCodeScreenState();
}

class _ChangePasswordCodeScreenState
    extends ConsumerState<ChangePasswordCodeScreen> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  static const _labelColor = Color(0xFF000000);
  static const _dividerColor = Color(0x668988AB); // #8988AB @ 0.4

  @override
  void dispose() {
    _phoneController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text(
            '验证码修改',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w400,
              letterSpacing: 1.8,
              color: Color(0xFF000000),
            ),
          ),
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VerificationCodeInput(
                phoneController: _phoneController,
                codeController: _codeController,
                phoneSemanticsIdentifier: 'profile.change-password.phone',
                codeSemanticsIdentifier: 'profile.change-password.code',
                sendSemanticsIdentifier: 'profile.change-password.send-code',
                onSendCode:
                    () => ref
                        .read(profileRepositoryProvider)
                        .sendPasswordResetCode(_phoneController.text),
              ),
              const SizedBox(height: 24),
              const ExcludeSemantics(
                child: Text(
                  '输入新密码',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w300,
                    color: _labelColor,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Semantics(
                textField: true,
                obscured: true,
                label: '新密码',
                identifier: 'profile.change-password.new',
                excludeSemantics: true,
                child: TextField(
                  controller: _newPasswordController,
                  obscureText: true,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w300,
                    color: _labelColor,
                  ),
                  decoration: const InputDecoration(
                    hintText: '请输入新密码',
                    hintStyle: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w300,
                      color: Color(0xFF787878),
                    ),
                    border: UnderlineInputBorder(),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: _dividerColor),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: _dividerColor),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              const ExcludeSemantics(
                child: Text(
                  '再次输入新密码',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w300,
                    color: _labelColor,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Semantics(
                textField: true,
                obscured: true,
                label: '确认新密码',
                identifier: 'profile.change-password.confirm-password',
                excludeSemantics: true,
                child: TextField(
                  controller: _confirmPasswordController,
                  obscureText: true,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w300,
                    color: _labelColor,
                  ),
                  decoration: const InputDecoration(
                    hintText: '再次输入新密码',
                    hintStyle: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w300,
                      color: Color(0xFF787878),
                    ),
                    border: UnderlineInputBorder(),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: _dividerColor),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: _dividerColor),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 40),
              Center(
                child: PurpleGradientButton(
                  text: '确认',
                  semanticsIdentifier: 'profile.change-password.confirm',
                  onPressed: _submit,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _submit() async {
    if (_newPasswordController.text != _confirmPasswordController.text) {
      if (context.mounted) {
        OmaoToast.show(context, '两次输入的密码不一致', isSuccess: false);
      }
      return;
    }
    if (_newPasswordController.text.trim().length < 8) {
      if (context.mounted) {
        OmaoToast.show(context, '密码长度至少8个字符', isSuccess: false);
      }
      return;
    }
    try {
      final succeeded = await ref
          .read(changePasswordNotifierProvider.notifier)
          .changePasswordByCode(
            phone: _phoneController.text,
            code: _codeController.text,
            newPassword: _newPasswordController.text,
          );
      if (!succeeded) return;
      if (!mounted) return;
      await showOmaoSuccessDialog(
        context,
        onConfirmed: () {
          if (mounted) {
            Navigator.of(context).pop();
          }
        },
      );
    } catch (e, st) {
      AppLogger().error(
        '[ChangePasswordCode] submit failed',
        error: e,
        stackTrace: st,
      );
      final message = e.errorDisplayMessage;
      if (context.mounted) {
        OmaoToast.show(context, message, isSuccess: false);
      }
    }
  }
}
