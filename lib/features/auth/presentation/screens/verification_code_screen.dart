import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/network/interceptors/auth_interceptor.dart';
import '../../../../core/router/route_names.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/pin_code_input.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/auth_providers.dart';
import '../../domain/models/auth_exception.dart';
import '../widgets/auth_chrome.dart';

enum VerificationCodeFlow {
  login,
  register,
  forgotPassword;

  static VerificationCodeFlow fromRouteValue(String? value) {
    return switch (value) {
      'register' => VerificationCodeFlow.register,
      'forgot-password' => VerificationCodeFlow.forgotPassword,
      _ => VerificationCodeFlow.login,
    };
  }

  bool get isRegister => this == VerificationCodeFlow.register;
}

class VerificationCodeScreen extends ConsumerStatefulWidget {
  const VerificationCodeScreen({
    super.key,
    required this.phone,
    required this.title,
    required this.flow,
    this.newPassword,
  });

  final String phone;
  final String title;
  final VerificationCodeFlow flow;
  final String? newPassword;

  @override
  ConsumerState<VerificationCodeScreen> createState() =>
      _VerificationCodeScreenState();
}

class _VerificationCodeScreenState
    extends ConsumerState<VerificationCodeScreen> {
  Timer? _timer;
  int _remaining = 56;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _remaining = 56);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _remaining -= 1;
        if (_remaining <= 0) {
          _remaining = 0;
          timer.cancel();
        }
      });
    });
  }

  Future<void> _resend() async {
    try {
      switch (widget.flow) {
        case VerificationCodeFlow.login:
        case VerificationCodeFlow.register:
          await ref
              .read(authNotifierProvider.notifier)
              .sendVerificationCode(
                widget.phone,
                isRegister: widget.flow.isRegister,
              );
        case VerificationCodeFlow.forgotPassword:
          final json = await ref
              .read(apiClientProvider)
              .post(
                ApiEndpoints.forgotPwdSendCode,
                data: {'mobile': widget.phone},
                options: AuthInterceptor.withoutCredentials(),
              );
          if (!isApiSuccess(json)) {
            final msg = '${json['message'] ?? ''}'.trim();
            throw AuthException(
              code: AuthErrorCode.unknown,
              message: msg.isNotEmpty ? msg : '验证码发送失败',
            );
          }
      }
      _startCountdown();
      if (mounted) {
        TopBannerToast.show(context, message: '验证码已重新发送', isError: false);
      }
    } catch (error) {
      if (!mounted) return;
      TopBannerToast.show(
        context,
        message: error is AuthException ? error.displayMessage : '验证码发送失败',
      );
    }
  }

  Future<void> _submitCode(String code) async {
    if (_isSubmitting) return;

    setState(() => _isSubmitting = true);

    try {
      switch (widget.flow) {
        case VerificationCodeFlow.login:
          await ref
              .read(authNotifierProvider.notifier)
              .loginWithCode(phone: widget.phone, code: code);

          if (!mounted) return;
          final authState = ref.read(authNotifierProvider);
          if (authState.hasError) {
            TopBannerToast.show(
              context,
              message:
                  authState.error is AuthException
                      ? (authState.error as AuthException).displayMessage
                      : '登录失败，请重试',
            );
            setState(() => _isSubmitting = false);
            return;
          }

          context.goNamed(RouteNames.home);
          return;
        case VerificationCodeFlow.register:
          if (!mounted) return;
          Navigator.of(context).pop(code);
          return;
        case VerificationCodeFlow.forgotPassword:
          await _resetPassword(code);
          return;
      }
    } catch (error) {
      if (!mounted) return;
      TopBannerToast.show(
        context,
        message: error is AuthException ? error.displayMessage : '验证码校验失败',
      );
      setState(() => _isSubmitting = false);
    }
  }

  Future<void> _resetPassword(String code) async {
    final newPassword = widget.newPassword?.trim() ?? '';
    if (newPassword.isEmpty) {
      if (!mounted) return;
      TopBannerToast.show(context, message: '重置失败，请重试');
      setState(() => _isSubmitting = false);
      return;
    }

    try {
      final json = await ref
          .read(apiClientProvider)
          .post(
            ApiEndpoints.forgotPwd,
            data: {'mobile': widget.phone, 'code': code, 'newPwd': newPassword},
            options: AuthInterceptor.withoutCredentials(),
          );
      if (!isApiSuccess(json)) {
        final msg = '${json['message'] ?? json['msg'] ?? ''}'.trim();
        if (!mounted) return;
        TopBannerToast.show(
          context,
          message: msg.isNotEmpty ? msg : '重置失败，请重试',
        );
        setState(() => _isSubmitting = false);
        return;
      }
    } catch (_) {
      if (!mounted) return;
      TopBannerToast.show(context, message: '重置失败，请重试');
      setState(() => _isSubmitting = false);
      return;
    }

    if (!mounted) return;
    await _showResetSuccessDialog();
  }

  Future<void> _showResetSuccessDialog() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return OmaoDialogFrame(
          maxWidth: 304,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: const BoxDecoration(
                    color: Color(0xFF12BE6C),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  '密码重置成功',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AuthPalette.title,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: 116,
                  child: OmaoPrimaryButton(
                    label: '确定',
                    semanticsIdentifier: 'auth.verification.reset-success',
                    onTap: () {
                      Navigator.of(dialogContext).pop();
                      context.goNamed(RouteNames.passwordLogin);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String get _maskedPhone {
    final digits = widget.phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 11) {
      return '+86 ${digits.substring(0, 3)} ${digits.substring(3, 7)} ${digits.substring(7, 11)}';
    }
    return '+86 $digits';
  }

  String get _subtitleText {
    return switch (widget.title) {
      '验证码登录' => 'Sign In',
      '验证码注册' => 'Sign Up',
      '重置密码' => 'Password',
      _ => '',
    };
  }

  bool get _isRegisterFlow => widget.flow == VerificationCodeFlow.register;

  @override
  Widget build(BuildContext context) {
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;

    return AuthBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: const OmaoAppBar(backgroundColor: Colors.transparent),
        body: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: EdgeInsets.only(bottom: keyboardInset),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      20,
                      kToolbarHeight,
                      20,
                      24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 72),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: AuthTitleBlock(
                            title: widget.title,
                            subtitle: _subtitleText,
                          ),
                        ),
                        const SizedBox(height: 78),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '输入6位验证码',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: AuthPalette.body,
                                ),
                              ),
                              const SizedBox(height: 28),
                              IgnorePointer(
                                ignoring: _isSubmitting,
                                child: PinCodeInput(
                                  onCompleted: _submitCode,
                                  itemWidth: _isRegisterFlow ? 39 : 40,
                                  gap: _isRegisterFlow ? 10 : 8,
                                  minItemWidth: _isRegisterFlow ? 34 : 35,
                                  minGap: _isRegisterFlow ? 8 : 6,
                                  semanticLabel: '6 位验证码',
                                  semanticsIdentifier: 'auth.verification.code',
                                ),
                              ),
                              const SizedBox(height: 22),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      '已发送至 $_maskedPhone',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: _isRegisterFlow ? 12 : 13,
                                        color: AuthPalette.hint,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Semantics(
                                    button: true,
                                    label:
                                        _remaining > 0
                                            ? '$_remaining 秒后再次发送'
                                            : '再次发送',
                                    identifier: 'auth.verification.resend',
                                    enabled: _remaining <= 0,
                                    onTap: _remaining > 0 ? null : _resend,
                                    child: ExcludeSemantics(
                                      child: GestureDetector(
                                        onTap: _remaining > 0 ? null : _resend,
                                        child: Text(
                                          _remaining > 0
                                              ? '$_remaining 秒后再次发送'
                                              : '再次发送',
                                          maxLines: 1,
                                          overflow: TextOverflow.visible,
                                          style: TextStyle(
                                            fontSize: _isRegisterFlow ? 12 : 13,
                                            fontWeight: FontWeight.w600,
                                            color:
                                                _remaining > 0
                                                    ? AuthPalette.hint
                                                    : AuthPalette.link,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_isSubmitting) ...[
                                const SizedBox(height: 24),
                                const Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: AuthPalette.actionDark,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
