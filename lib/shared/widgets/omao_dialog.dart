import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import 'pressable_scale.dart';

/// 统一弹窗底板，收敛删除/确认/提示/进度等弹窗的原稿风格。
class OmaoDialogFrame extends StatelessWidget {
  const OmaoDialogFrame({
    super.key,
    required this.child,
    this.maxWidth = 344,
    this.insetPadding = const EdgeInsets.symmetric(horizontal: 32),
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: insetPadding,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 10,
            right: 10,
            top: 10,
            height: 54,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.9),
                    Colors.white.withValues(alpha: 0.08),
                  ],
                ),
              ),
            ),
          ),
          Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.98),
                  const Color(0xFFF4ECFC).withValues(alpha: 0.96),
                  const Color(0xFFE0CDF7).withValues(alpha: 0.94),
                ],
                stops: const [0.0, 0.62, 1.0],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.74),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF4F4761).withValues(alpha: 0.24),
                  blurRadius: 28,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// 统一弹窗按钮，默认左侧白底、右侧紫色渐变，兼容禁用态。
class OmaoDialogActionButton extends StatelessWidget {
  const OmaoDialogActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.filled = false,
    this.enabled = true,
    this.textColor,
  });

  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final bool enabled;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final effectiveFilled = filled && enabled;
    final backgroundColor =
        effectiveFilled
            ? null
            : enabled
            ? Colors.white.withValues(alpha: 0.96)
            : const Color(0xFFA9A9A9);
    final effectiveTextColor =
        textColor ?? (effectiveFilled ? Colors.white : const Color(0xFFACA5B7));

    return PressableScale(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: backgroundColor,
          gradient: effectiveFilled ? AppColors.purpleButtonGradient : null,
          borderRadius: BorderRadius.circular(22),
          border:
              effectiveFilled
                  ? null
                  : Border.all(color: Colors.white.withValues(alpha: 0.42)),
          boxShadow: [
            BoxShadow(
              color: const Color(
                0xFF7D66C9,
              ).withValues(alpha: effectiveFilled ? 0.18 : 0.05),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: effectiveTextColor,
          ),
        ),
      ),
    );
  }
}

Future<bool?> showOmaoConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
  bool confirmFilled = true,
  bool barrierDismissible = true,
  TextAlign messageAlign = TextAlign.center,
}) {
  return showDialog<bool>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: barrierDismissible,
    builder:
        (dialogContext) => OmaoDialogFrame(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF262333),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  message,
                  textAlign: messageAlign,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF4F4A59),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OmaoDialogActionButton(
                        label: cancelLabel,
                        onTap: () => Navigator.of(dialogContext).pop(false),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OmaoDialogActionButton(
                        label: confirmLabel,
                        filled: confirmFilled,
                        onTap: () => Navigator.of(dialogContext).pop(true),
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
