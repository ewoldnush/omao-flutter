import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/network/interceptors/auth_interceptor.dart';
import '../../../../core/router/route_names.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../domain/models/auth_exception.dart';
import '../widgets/auth_chrome.dart';
import '../widgets/auth_fields.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _isLoading = false;

  String get _phoneDigits =>
      _phoneController.text.replaceAll(RegExp(r'\D'), '');

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _sendCodeAndNavigate() async {
    if (_phoneDigits.length < 11) {
      TopBannerToast.show(context, message: '请输入正确的手机号码');
      return;
    }
    if (_passwordController.text.length < 8) {
      TopBannerToast.show(context, message: '密码长度至少为8个字符');
      return;
    }
    if (_passwordController.text != _confirmController.text) {
      TopBannerToast.show(context, message: '密码输入不一致，请重新输入');
      return;
    }

    setState(() => _isLoading = true);
    try {
      final json = await ref
          .read(apiClientProvider)
          .post(
            ApiEndpoints.forgotPwdSendCode,
            data: {'mobile': _phoneDigits},
            options: AuthInterceptor.withoutCredentials(),
          );
      if (!isApiSuccess(json)) {
        final respCode = json['code'] as int?;
        final msg = json['message'] as String? ?? '';
        // 未注册手机号或系统异常，统一提示手机号错误
        if (msg.contains('系统异常') || msg.contains('未注册') || respCode == 500) {
          throw const AuthException(
            code: AuthErrorCode.invalidPhone,
            message: '手机号码错误，请重新输入',
          );
        }
        throw AuthException(
          code: AuthErrorCode.unknown,
          message: msg.isNotEmpty ? msg : '验证码发送失败',
        );
      }
    } catch (e) {
      if (mounted) {
        TopBannerToast.show(
          context,
          message: e is AuthException ? e.displayMessage : '验证码发送失败',
        );
      }
      rethrow;
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }

    if (!mounted) return;
    await context.pushNamed(
      RouteNames.verificationCode,
      queryParameters: {
        'phone': _phoneDigits,
        'title': '重置密码',
        'flow': 'forgot-password',
      },
      extra: {'newPassword': _passwordController.text},
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuthBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: const OmaoAppBar(backgroundColor: Colors.transparent),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, kToolbarHeight, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 72),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: AuthPageTitle(title: '重置密码', subtitle: 'Password'),
                ),
                const SizedBox(height: 76),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AuthUnderlineField(
                        label: '输入手机号码',
                        controller: _phoneController,
                        hintText: '请输入手机号',
                        leadingText: '+86 |',
                        semanticsIdentifier: 'auth.forgot-password.phone-field',
                        keyboardType: TextInputType.phone,
                        textStyle: AuthFonts.chineseTextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: AuthPalette.title,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          ChinesePhoneNumberFormatter(),
                        ],
                        trailing:
                            _phoneController.text.isEmpty
                                ? null
                                : AuthClearButton(
                                  onTap: () {
                                    _phoneController.clear();
                                    setState(() {});
                                  },
                                ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 28),
                      AuthUnderlineField(
                        label: '输入新密码',
                        controller: _passwordController,
                        hintText: '请输入新密码',
                        obscureText: true,
                        semanticLabel: '新密码',
                        semanticsIdentifier:
                            'auth.forgot-password.password-field',
                        trailing:
                            _passwordController.text.isEmpty
                                ? null
                                : AuthClearButton(
                                  onTap: () {
                                    _passwordController.clear();
                                    setState(() {});
                                  },
                                ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 28),
                      AuthUnderlineField(
                        label: '再次输入新密码',
                        controller: _confirmController,
                        hintText: '再次输入新密码',
                        obscureText: true,
                        semanticLabel: '确认新密码',
                        semanticsIdentifier:
                            'auth.forgot-password.confirm-password-field',
                        trailing:
                            _confirmController.text.isEmpty
                                ? null
                                : AuthClearButton(
                                  onTap: () {
                                    _confirmController.clear();
                                    setState(() {});
                                  },
                                ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 42),
                      OmaoPrimaryButton(
                        label: '发送验证码',
                        loading: _isLoading,
                        semanticsIdentifier: 'auth.forgot-password.send-code',
                        onTap: () async {
                          try {
                            await _sendCodeAndNavigate();
                          } catch (_) {}
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
