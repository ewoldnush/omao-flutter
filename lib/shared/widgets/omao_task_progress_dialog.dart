import 'package:flutter/material.dart';

import 'omao_dialog.dart';

/// 可关闭的进度弹窗句柄。
class OmaoTaskProgressDialogHandle {
  const OmaoTaskProgressDialogHandle({required this.close});

  final VoidCallback close;
}

/// 通用任务进度弹窗：支持 determinate / indeterminate 进度与取消。
OmaoTaskProgressDialogHandle showOmaoTaskProgressDialog(
  BuildContext context, {
  required String title,
  (int current, int total)? progress,
  String? statusLabel,
  String cancelLabel = '取消',
  required VoidCallback onCancel,
}) {
  var closed = false;

  void close() {
    if (closed) return;
    closed = true;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder:
        (dialogContext) => OmaoDialogFrame(
          maxWidth: 360,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF262333),
                  ),
                ),
                const SizedBox(height: 20),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: _progressValue(progress),
                    minHeight: 4,
                    backgroundColor: const Color(0xFFE7E0F1),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF6A53A7),
                    ),
                  ),
                ),
                if (statusLabel != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    statusLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF797979),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                GestureDetector(
                  onTap: () {
                    onCancel();
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                    closed = true;
                  },
                  child: Text(
                    cancelLabel,
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xFF6A53A7),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
  );

  return OmaoTaskProgressDialogHandle(close: close);
}

double? _progressValue((int current, int total)? progress) {
  if (progress == null) {
    return null;
  }
  final total = progress.$2;
  if (total <= 0) {
    return null;
  }
  return progress.$1 / total;
}
