import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../permission/application/providers/permission_providers.dart';

/// Figma 1370:21452 - 验证设备弹窗
class DeviceActivationDialog extends ConsumerStatefulWidget {
  const DeviceActivationDialog({super.key});

  static Future<bool?> show(BuildContext context) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => const DeviceActivationDialog(),
    );
  }

  @override
  ConsumerState<DeviceActivationDialog> createState() =>
      _DeviceActivationDialogState();
}

class _DeviceActivationDialogState
    extends ConsumerState<DeviceActivationDialog> {
  final _controller = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 25),
        padding: const EdgeInsets.fromLTRB(38, 38, 38, 38),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(34),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment(0, 1.2),
            colors: [Color(0xE6EAEAEA), Color(0xCCEAEAEA), Color(0xCC634E83)],
            stops: [0.025, 0.32, 1.0],
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '设备验证&激活',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFF020202),
                  letterSpacing: 1.8,
                ),
              ),
              const SizedBox(height: 38),
              // Input row
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFF797979).withValues(alpha: 0.3),
                        ),
                      ),
                      child: TextField(
                        controller: _controller,
                        enabled: !_loading,
                        style: const TextStyle(fontSize: 16),
                        decoration: InputDecoration(
                          hintText: '请输入设备号',
                          hintStyle: const TextStyle(
                            fontSize: 16,
                            color: Color(0xFF797979),
                            letterSpacing: 1.6,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          border: InputBorder.none,
                          suffixIcon:
                              _controller.text.isNotEmpty
                                  ? IconButton(
                                    icon: const Icon(
                                      Icons.cancel,
                                      size: 20,
                                      color: Color(0xFF797979),
                                    ),
                                    onPressed: () {
                                      _controller.clear();
                                      setState(() {});
                                    },
                                  )
                                  : null,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // QR scan button
                  GestureDetector(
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
                ],
              ),
              const SizedBox(height: 38),
              // Buttons
              Row(
                children: [
                  Expanded(
                    child: _DialogButton(
                      label: '取消',
                      color: const Color(0xFFD9D9DA),
                      textColor: const Color(0xFF797979),
                      onTap:
                          _loading ? null : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _DialogButton(
                      label: _loading ? '验证中...' : '确定',
                      color: const Color(0xFF797979),
                      textColor: Colors.white,
                      onTap: _loading ? null : _activate,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openScanner() async {
    final result = await context.pushNamed<String>(RouteNames.qrScanner);
    if (result != null && mounted) {
      _controller.text = result;
      setState(() {});
    }
  }

  Future<void> _activate() async {
    final code = _controller.text.trim();
    if (code.isEmpty) {
      OmaoToast.show(context, '请输入验证码', isSuccess: false);
      return;
    }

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
        icon: Icons.check_circle_outline,
        iconColor: const Color(0xFF4CAF50),
      );
    } catch (_) {
      if (!mounted || !rootNavigator.mounted) return;
      Navigator.of(context).pop();
      _showResultDialog(
        context: rootNavigator.context,
        title: '验证码异常，请联系客服',
        icon: Icons.error_outline,
        iconColor: const Color(0xFFE53935),
      );
    }
  }

  static Future<void> _showResultDialog({
    required BuildContext context,
    required String title,
    required IconData icon,
    required Color iconColor,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder:
          (_) => Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 40),
              padding: const EdgeInsets.fromLTRB(32, 38, 32, 28),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(34),
                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment(0, 1.2),
                  colors: [
                    Color(0xE6EAEAEA),
                    Color(0xCCEAEAEA),
                    Color(0xCC634E83),
                  ],
                  stops: [0.025, 0.32, 1.0],
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 48, color: iconColor),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        color: Color(0xFF020202),
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      child: _DialogButton(
                        label: '确定',
                        color: const Color(0xFF797979),
                        textColor: Colors.white,
                        onTap: () => Navigator.of(context).pop(),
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

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.color,
    required this.textColor,
    required this.onTap,
  });

  final String label;
  final Color color;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(32),
        ),
        child: Text(label, style: TextStyle(fontSize: 14, color: textColor)),
      ),
    );
  }
}
