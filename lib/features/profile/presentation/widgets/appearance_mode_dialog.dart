import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../../shared/widgets/omao_dialog.dart';

/// 暗色模式开关切换后的提示弹框（仅「确定」按钮）。
Future<void> showAppearanceModeChangedDialog(
  BuildContext context, {
  required bool isDarkEnabled,
}) {
  final title = isDarkEnabled ? '暗色模式已开启' : '暗色模式已关闭';
  final message =
      isDarkEnabled
          ? '沉浸播放与自由控制功能\n已调整为暗色模式'
          : '沉浸播放与自由控制功能\n已调整为亮色模式';

  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => _AppearanceModeChangedDialog(
      title: title,
      message: message,
    ),
  );
}

class _AppearanceModeChangedDialog extends StatefulWidget {
  const _AppearanceModeChangedDialog({
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  State<_AppearanceModeChangedDialog> createState() =>
      _AppearanceModeChangedDialogState();
}

class _AppearanceModeChangedDialogState
    extends State<_AppearanceModeChangedDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(widget.title, TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              label: widget.title,
              child: ExcludeSemantics(
                child: Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF6A53A7),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: Color(0xFF797979),
              ),
            ),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.center,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                child: OmaoDialogActionButton(
                  label: '确定',
                  filled: true,
                  semanticsIdentifier: 'profile.appearance.confirm',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
