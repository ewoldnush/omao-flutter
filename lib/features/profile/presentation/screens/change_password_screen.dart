import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/account_providers.dart';

class ChangePasswordScreen extends ConsumerWidget {
  const ChangePasswordScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text(
            '修改方式',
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
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            children: [
              _OptionCard(
                title: '验证码修改',
                onTap: () => context.pushNamed(RouteNames.changePasswordCode),
              ),
              const SizedBox(height: 16),
              _OptionCard(
                title: '原密码修改',
                onTap:
                    () => context.pushNamed(RouteNames.originalPasswordChange),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: title,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            decoration: BoxDecoration(
              color: AppColors.cardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    color: AppColors.textPrimary,
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  color: AppColors.textHint,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OriginalPasswordScreen extends ConsumerStatefulWidget {
  const OriginalPasswordScreen({super.key});

  @override
  ConsumerState<OriginalPasswordScreen> createState() =>
      _OriginalPasswordScreenState();
}

class _OriginalPasswordScreenState
    extends ConsumerState<OriginalPasswordScreen> {
  final _oldPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  @override
  void dispose() {
    _oldPasswordController.dispose();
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
            '原密码修改',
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
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '输入原密码',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w300,
                  color: Color(0xFF000000),
                ),
              ),
              const SizedBox(height: 8),
              _buildPasswordField(_oldPasswordController),
              const SizedBox(height: 24),
              const Text(
                '输入新密码',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w300,
                  color: Color(0xFF000000),
                ),
              ),
              const SizedBox(height: 8),
              _buildPasswordField(_newPasswordController),
              const SizedBox(height: 24),
              const Text(
                '再次输入新密码',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w300,
                  color: Color(0xFF000000),
                ),
              ),
              const SizedBox(height: 8),
              _buildPasswordField(_confirmPasswordController),
              const SizedBox(height: 32),
              Center(
                child: Semantics(
                  button: true,
                  label: '确认',
                  identifier: 'profile.original-password.confirm',
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      onTap: _submit,
                      child: Container(
                        width: 253,
                        height: 42,
                        decoration: BoxDecoration(
                          gradient: AppColors.purpleButtonGradient,
                          borderRadius: BorderRadius.circular(25),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          '确认',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordField(TextEditingController controller) {
    return TextField(
      controller: controller,
      obscureText: true,
      decoration: InputDecoration(
        suffixIcon:
            controller.text.isNotEmpty
                ? Semantics(
                  button: true,
                  label: '清除',
                  child: ExcludeSemantics(
                    child: IconButton(
                      icon: const Icon(Icons.cancel, size: 20),
                      onPressed: () {
                        controller.clear();
                        setState(() {});
                      },
                    ),
                  ),
                )
                : null,
        border: const UnderlineInputBorder(),
        enabledBorder: const UnderlineInputBorder(
          borderSide: BorderSide(color: Color(0x668988AB)),
        ),
        focusedBorder: const UnderlineInputBorder(
          borderSide: BorderSide(color: Color(0x668988AB)),
        ),
      ),
    );
  }

  void _submit() async {
    if (_newPasswordController.text != _confirmPasswordController.text) {
      _showFailureMessage('两次输入的密码不一致');
      return;
    }
    if (_newPasswordController.text.length < 8) {
      _showFailureMessage('密码长度至少8个字符');
      return;
    }
    try {
      final succeeded = await ref
          .read(changePasswordNotifierProvider.notifier)
          .changePassword(
            oldPassword: _oldPasswordController.text,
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
      debugPrint('[ChangePassword UI] catch: ${e.runtimeType}: $e');
      debugPrint('[ChangePassword UI] stack: $st');
      _showFailureMessage(e.errorDisplayMessage);
    }
  }

  void _showFailureMessage(String message) {
    if (!mounted) {
      return;
    }
    // 与验证码修改密码保持一致，失败提示统一从页面顶部弹出。
    TopBannerToast.show(context, message: message);
  }
}
