import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'omao_dialog.dart';

/// 可关闭的进度弹窗句柄。
class OmaoTaskProgressDialogHandle {
  const OmaoTaskProgressDialogHandle({required this.close});

  final VoidCallback close;
}

/// 通用任务进度弹窗：支持 determinate / indeterminate 进度，取消按钮可选。
OmaoTaskProgressDialogHandle showOmaoTaskProgressDialog(
  BuildContext context, {
  required String title,
  (int current, int total)? progress,
  String? statusLabel,
  bool canCancel = true,
  String cancelLabel = '取消',
  String cancelSemanticsIdentifier = 'common.task-progress.cancel',
  VoidCallback? onCancel,
  bool blockBackNavigation = false,
}) {
  assert(!canCancel || onCancel != null, '可取消任务必须提供 onCancel');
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
        (dialogContext) => PopScope(
          canPop: !blockBackNavigation,
          child: OmaoDialogFrame(
            maxWidth: 360,
            child: _OmaoTaskProgressDialogBody(
              title: title,
              progress: progress,
              statusLabel: statusLabel,
              canCancel: canCancel,
              cancelLabel: cancelLabel,
              cancelSemanticsIdentifier: cancelSemanticsIdentifier,
              onCancel: () {
                onCancel?.call();
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
                closed = true;
              },
            ),
          ),
        ),
  );

  return OmaoTaskProgressDialogHandle(close: close);
}

class _OmaoTaskProgressDialogBody extends StatefulWidget {
  const _OmaoTaskProgressDialogBody({
    required this.title,
    required this.progress,
    required this.statusLabel,
    required this.canCancel,
    required this.cancelLabel,
    required this.cancelSemanticsIdentifier,
    required this.onCancel,
  });

  final String title;
  final (int current, int total)? progress;
  final String? statusLabel;
  final bool canCancel;
  final String cancelLabel;
  final String cancelSemanticsIdentifier;
  final VoidCallback onCancel;

  @override
  State<_OmaoTaskProgressDialogBody> createState() =>
      _OmaoTaskProgressDialogBodyState();
}

class _OmaoTaskProgressDialogBodyState
    extends State<_OmaoTaskProgressDialogBody> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.sendAnnouncement(
        View.of(context),
        widget.title,
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            label: widget.title,
            child: ExcludeSemantics(
              child: Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF262333),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: _progressValue(widget.progress),
              minHeight: 4,
              backgroundColor: const Color(0xFFE7E0F1),
              valueColor: const AlwaysStoppedAnimation<Color>(
                Color(0xFF6A53A7),
              ),
            ),
          ),
          if (widget.statusLabel != null) ...[
            const SizedBox(height: 12),
            ExcludeSemantics(
              child: Text(
                widget.statusLabel!,
                style: const TextStyle(fontSize: 13, color: Color(0xFF797979)),
              ),
            ),
          ],
          if (widget.canCancel) ...[
            const SizedBox(height: 18),
            Semantics(
              button: true,
              label: widget.cancelLabel,
              identifier: widget.cancelSemanticsIdentifier,
              onTap: widget.onCancel,
              child: ExcludeSemantics(
                child: GestureDetector(
                  onTap: widget.onCancel,
                  child: Text(
                    widget.cancelLabel,
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xFF6A53A7),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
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
