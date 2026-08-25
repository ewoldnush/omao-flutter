import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/route_names.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/auth_providers.dart';
import '../../domain/models/auth_exception.dart';
import '../../../profile/application/providers/profile_providers.dart';
import '../widgets/auth_chrome.dart';
import '../widgets/auth_fields.dart';

class SetupPasswordScreen extends ConsumerStatefulWidget {
  const SetupPasswordScreen({
    super.key,
    required this.phone,
    required this.code,
  });

  final String phone;
  final String code;

  @override
  ConsumerState<SetupPasswordScreen> createState() =>
      _SetupPasswordScreenState();
}

class _SetupPasswordScreenState extends ConsumerState<SetupPasswordScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _avatarPath;
  static const _maxNameLength = 8;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (image != null && mounted) {
      setState(() => _avatarPath = image.path);
    }
  }

  Future<void> _submit() async {
    final username = _usernameController.text.trim();
    if (username.isEmpty) {
      TopBannerToast.show(context, message: '请输入用户名');
      return;
    }
    if (_passwordController.text.length < 8) {
      TopBannerToast.show(context, message: '密码长度至少为8个字符');
      return;
    }

    setState(() => _isLoading = true);
    try {
      // Step 1: 注册并认证，但不更新 auth state（避免 GoRouter 跳转导致页面卸载）
      AppLogger().info('[SetupPassword] calling registerOnly: phone=${widget.phone}, codeLen=${widget.code.length}');
      final user = await ref.read(authNotifierProvider.notifier).registerOnly(
            phone: widget.phone,
            code: widget.code,
            password: _passwordController.text,
          );
      AppLogger().info('[SetupPassword] registerOnly succeeded: id=${user.id}');

      // Step 2: 设置用户名（非致命错误不阻断流程）
      AppLogger().info('[SetupPassword] calling updateNickname: $username');
      try {
        await ref.read(profileNotifierProvider.notifier).updateNickname(username);
        AppLogger().info('[SetupPassword] updateNickname succeeded');
      } catch (e) {
        AppLogger().warning('[SetupPassword] updateNickname failed (non-fatal): $e');
      }

      // Step 3: 设置头像（非致命错误不阻断流程）
      if (_avatarPath != null) {
        AppLogger().info('[SetupPassword] calling updateAvatar: $_avatarPath');
        try {
          await ref.read(profileNotifierProvider.notifier).updateAvatar(_avatarPath!);
          AppLogger().info('[SetupPassword] updateAvatar succeeded');
        } catch (e) {
          AppLogger().warning('[SetupPassword] updateAvatar failed (non-fatal): $e');
        }
      }

      // Step 4: 全部完成后，设置 auth state 触发 GoRouter 跳转首页
      AppLogger().info('[SetupPassword] finalizing registration, navigating to home');
      final finalUser = user.copyWith(nickname: username);
      ref.read(authNotifierProvider.notifier).finalizeRegistration(finalUser);

      if (mounted) {
        context.goNamed(RouteNames.home);
      }
    } catch (e, stackTrace) {
      AppLogger().error('[SetupPassword] submit failed', error: e, stackTrace: stackTrace);
      if (mounted) {
        TopBannerToast.show(
          context,
          message:
              e is AuthException ? e.displayMessage : '注册失败：${e is Exception ? e.toString().replaceFirst('Exception: ', '') : '请重试'}',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AuthBackButton(onTap: () => Navigator.of(context).pop()),
                const SizedBox(height: 88),
                Center(
                  child: _SetupAvatar(
                    avatarPath: _avatarPath,
                    onTap: _pickAvatar,
                  ),
                ),
                const SizedBox(height: 86),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AuthFieldLabel(label: '用户名'),
                      const SizedBox(height: 14),
                      Semantics(
                        textField: true,
                        label: '用户名',
                        identifier: 'auth.setup-password.username',
                        child: TextField(
                          controller: _usernameController,
                          maxLength: _maxNameLength,
                          style: const TextStyle(
                            fontSize: 15,
                            color: AuthPalette.title,
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: authUnderlineInputDecoration(
                            hintText: '请输入不超过8个字符用户名',
                            suffixText:
                                '${_usernameController.text.length}/$_maxNameLength',
                            counterText: '',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(height: 28),
                      const AuthFieldLabel(label: '密码'),
                      const SizedBox(height: 14),
                      Semantics(
                        textField: true,
                        obscured: true,
                        label: '密码',
                        identifier: 'auth.setup-password.password',
                        child: TextField(
                          controller: _passwordController,
                          obscureText: true,
                          style: const TextStyle(
                            fontSize: 15,
                            color: AuthPalette.title,
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: authUnderlineInputDecoration(
                            hintText: '请输入密码',
                            suffixIcon:
                                _passwordController.text.isNotEmpty
                                    ? Padding(
                                      padding: const EdgeInsets.only(right: 2),
                                      child: AuthClearButton(
                                        onTap: () {
                                          _passwordController.clear();
                                          setState(() {});
                                        },
                                      ),
                                    )
                                    : null,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(height: 34),
                      AuthPrimaryButton(
                        label: '完成',
                        loading: _isLoading,
                        semanticsIdentifier: 'auth.setup-password.submit',
                        onTap: _submit,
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

class _SetupAvatar extends StatelessWidget {
  const _SetupAvatar({this.avatarPath, this.onTap});

  final String? avatarPath;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '选择头像',
      identifier: 'auth.setup-password.avatar',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: Stack(
            children: [
              Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient:
                      avatarPath == null
                          ? const RadialGradient(
                            colors: [
                              Color(0xFFF5B8CC),
                              Color(0xFFC5B6F6),
                              Color(0x44FFFFFF),
                            ],
                            stops: [0.0, 0.7, 1.0],
                          )
                          : null,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66FFFFFF),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ],
                  image:
                      avatarPath != null
                          ? DecorationImage(
                            image: FileImage(File(avatarPath!)),
                            fit: BoxFit.cover,
                          )
                          : null,
                ),
                child:
                    avatarPath == null
                        ? const Center(
                          child: Icon(
                            Icons.air_rounded,
                            size: 38,
                            color: Color(0xFFFFF2A0),
                          ),
                        )
                        : null,
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFF7B6BA8),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(
                    Icons.camera_alt_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
