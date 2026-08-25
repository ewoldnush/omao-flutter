import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../permission/application/providers/permission_providers.dart';

/// Figma 1370:21452 - 验证设备弹窗
class DeviceActivationDialog extends ConsumerStatefulWidget {
  const DeviceActivationDialog({super.key});

  static Future<bool?> show(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (_) => const DeviceActivationDialog(),
    );
  }

  @override
  ConsumerState<DeviceActivationDialog> createState() =>
      _DeviceActivationDialogState();
}

class _DeviceActivationDialogState
    extends ConsumerState<DeviceActivationDialog> {
  static const _title = '设备验证&激活';

  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _loading = false;

  bool get _canConfirm => _controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.announce(_title, TextDirection.ltr);
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTextChanged)
      ..dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(38, 38, 38, 38),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              label: _title,
              child: const ExcludeSemantics(
                child: Text(
                  _title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF020202),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: _buildTextField()),
                const SizedBox(width: 12),
                Semantics(
                  button: true,
                  label: '扫码',
                  enabled: !_loading,
                  identifier: 'profile.device-activation.qr-scan',
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      onTap: _loading ? null : _openScanner,
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: AppIcons.icon(
                          AppIcons.qrScan,
                          size: 32,
                          color:
                              _loading
                                  ? const Color(0xFFBDBDBD)
                                  : const Color(0xFF333333),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(
                  child: OmaoDialogActionButton(
                    label: '取消',
                    semanticsIdentifier: 'profile.device-activation.cancel',
                    onTap:
                        _loading ? null : () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OmaoDialogActionButton(
                    label: _loading ? '验证中...' : '确定',
                    filled: true,
                    enabled: _canConfirm && !_loading,
                    semanticsIdentifier: 'profile.device-activation.confirm',
                    onTap:
                        _canConfirm && !_loading ? _activate : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField() {
    const inputTextStyle = TextStyle(
      color: Color(0xFF2F2F33),
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 1.2,
    );
    final canClear = _controller.text.isNotEmpty && !_loading;

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x2A6F6F76), width: 1),
      ),
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Semantics(
              textField: true,
              label: '设备号',
              identifier: 'profile.device-activation.code',
              excludeSemantics: true,
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                enabled: !_loading,
                maxLines: 1,
                cursorColor: AppColors.primary,
                cursorHeight: 18,
                style: inputTextStyle,
                textAlignVertical: TextAlignVertical.center,
                textInputAction: TextInputAction.done,
                onSubmitted:
                    (_) => _canConfirm && !_loading ? _activate() : null,
                decoration: InputDecoration(
                  hintText: '请输入设备号',
                  hintStyle: inputTextStyle.copyWith(
                    color: const Color(0xFF8D8D92),
                  ),
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 34,
            height: 34,
            child: Opacity(
              opacity: canClear ? 1 : 0,
              child: IgnorePointer(
                ignoring: !canClear,
                child: Semantics(
                  button: true,
                  label: '清除',
                  enabled: canClear,
                  identifier: 'profile.device-activation.clear',
                  child: ExcludeSemantics(
                    child: IconButton(
                      onPressed: _controller.clear,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 34,
                        height: 34,
                      ),
                      splashRadius: 17,
                      icon: AppIcons.asset(
                        AppIcons.close2,
                        width: 18,
                        height: 18,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openScanner() async {
    final result = await context.pushNamed<String>(RouteNames.qrScanner);
    if (result != null && mounted) {
      _controller.text = result;
    }
  }

  Future<void> _activate() async {
    final code = _controller.text.trim();
    if (code.isEmpty || _loading) return;

    setState(() => _loading = true);

    // 提前拿到根导航器，避免异步完成后再跨越上下文去找 Overlay。
    final rootNavigator = Navigator.of(context, rootNavigator: true);

    try {
      final permRepo = ref.read(permissionRepositoryProvider);

      // 成功态必须以兑换码真正扣减成功为准，避免前端提示成功但后台没有兑换记录。
      await permRepo.activatePermission(code);

      if (!mounted || !rootNavigator.mounted) return;
      Navigator.of(context).pop();
      _showResultDialog(
        context: rootNavigator.context,
        title: '验证成功',
        success: true,
      );
    } catch (_) {
      if (!mounted || !rootNavigator.mounted) return;
      Navigator.of(context).pop();
      _showResultDialog(
        context: rootNavigator.context,
        title: '验证码异常，请联系客服',
        success: false,
      );
    }
  }

  static Future<void> _showResultDialog({
    required BuildContext context,
    required String title,
    required bool success,
  }) {
    final svgPath = success ? AppIcons.success : AppIcons.fail;
    final iconGradientColors =
        success
            ? const [Color(0xFFECF9FD), Color(0xFF533A99)]
            : const [Color(0xFFFDECEC), Color(0xFF993A3A)];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(title, TextDirection.ltr);
    });

    return showDialog<void>(
      context: context,
      builder:
          (dialogContext) => OmaoDialogFrame(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 38),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: iconGradientColors,
                        ),
                      ),
                      child: Center(
                        child: AppIcons.icon(
                          svgPath,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    label: title,
                    child: ExcludeSemantics(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          letterSpacing: 1.6,
                          color: Color(0xFF5B5561),
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  OmaoDialogActionButton(
                    label: '确定',
                    filled: true,
                    semanticsIdentifier: 'profile.device-activation.result.confirm',
                    onTap: () => Navigator.of(dialogContext).pop(),
                  ),
                ],
              ),
            ),
          ),
    );
  }
}
