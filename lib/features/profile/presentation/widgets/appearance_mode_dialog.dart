import 'package:flutter/material.dart';

import '../../../../shared/widgets/omao_dialog.dart';

/// 暗色模式开关切换后的提示弹框（仅「确定」按钮）。
Future<void> showAppearanceModeChangedDialog(
  BuildContext context, {
  required bool isDarkEnabled,
}) {
  final title = isDarkEnabled ? '暗色模式已开启' : '暗色模式已关闭';
  final message =
      isDarkEnabled
          ? '沉浸播放与自由控制功能已调整为暗色模式'
          : '沉浸播放与自由控制功能已调整为亮色模式';

  return showDialog<void>(
    context: context,
    barrierDismissible: true,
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
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF4F4A59),
                  ),
                ),
                const SizedBox(height: 24),
                OmaoDialogActionButton(
                  label: '确定',
                  filled: true,
                  onTap: () => Navigator.of(dialogContext).pop(),
                ),
              ],
            ),
          ),
        ),
  );
}
