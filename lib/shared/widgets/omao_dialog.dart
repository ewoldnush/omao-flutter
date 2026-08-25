import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';

import '../../core/theme/app_colors.dart';
import 'pressable_scale.dart';

/// 统一弹窗底图资源路径。
const omaoDialogBackgroundAsset =
    'assets/figma/components/general_dialog.png';

/// 底图设计尺寸 1058×782。
const omaoDialogBackgroundAspectRatio = 1058 / 782;

/// 按底图比例计算给定宽度下的弹窗高度。
double omaoDialogHeightForWidth(double width) =>
    width / omaoDialogBackgroundAspectRatio;

/// 统一弹窗底板：宽度固定，默认高度按底图比例；内容超出时仅拉高背景。
class OmaoDialogFrame extends StatefulWidget {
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
  State<OmaoDialogFrame> createState() => _OmaoDialogFrameState();
}

class _OmaoDialogFrameState extends State<OmaoDialogFrame> {
  double? _contentHeight;

  void _onContentSize(Size size) {
    final nextHeight = size.height;
    final current = _contentHeight;
    if (current != null && (current - nextHeight).abs() < 0.5) {
      return;
    }
    setState(() => _contentHeight = nextHeight);
  }

  Widget _frameContent() {
    return SizedBox(
      width: widget.maxWidth,
      child: widget.child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseHeight = omaoDialogHeightForWidth(widget.maxWidth);
    final measuredHeight = _contentHeight ?? baseHeight;
    final frameHeight = math.max(baseHeight, measuredHeight);

    return Dialog(
      backgroundColor: Colors.transparent,
      shadowColor: Colors.transparent,
      clipBehavior: Clip.none,
      insetPadding: widget.insetPadding,
      child: SizedBox(
        width: widget.maxWidth,
        height: frameHeight,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            ExcludeSemantics(
              child: Image.asset(
                omaoDialogBackgroundAsset,
                width: widget.maxWidth,
                height: frameHeight,
                fit: BoxFit.fill,
              ),
            ),
            if (_contentHeight == null)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Opacity(
                  opacity: 0,
                  child: IgnorePointer(
                    child: _MeasureSize(
                      onChange: _onContentSize,
                      child: _frameContent(),
                    ),
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Align(
                  alignment: Alignment.center,
                  child: _frameContent(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({
    required this.onChange,
    required super.child,
  });

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderMeasureSize(onChange);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasureSize renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _oldSize;

  @override
  void performLayout() {
    super.performLayout();
    final nextSize = child?.size ?? Size.zero;
    if (_oldSize == nextSize) {
      return;
    }
    _oldSize = nextSize;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      onChange(nextSize);
    });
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
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final bool enabled;
  final Color? textColor;
  final String? semanticLabel;
  final String? semanticsIdentifier;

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
        textColor ??
        (filled ? Colors.white : const Color(0xFFACA5B7));
    final effectiveSemanticLabel = semanticLabel ?? label;

    return Semantics(
      button: true,
      label: effectiveSemanticLabel,
      identifier: semanticsIdentifier,
      enabled: enabled,
      onTap: enabled ? onTap : null,
      child: ExcludeSemantics(
        child: PressableScale(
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
                  filled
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
        ),
      ),
    );
  }
}

void _announceDialogTitle(String title) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    SemanticsService.announce(title, TextDirection.ltr);
  });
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
  String? cancelSemanticsIdentifier,
  String? confirmSemanticsIdentifier,
}) {
  _announceDialogTitle(title);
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
                Semantics(
                  header: true,
                  label: title,
                  child: ExcludeSemantics(
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF262333),
                      ),
                    ),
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
                        semanticLabel: cancelLabel,
                        semanticsIdentifier:
                            cancelSemanticsIdentifier ?? 'common.dialog.cancel',
                        onTap: () => Navigator.of(dialogContext).pop(false),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OmaoDialogActionButton(
                        label: confirmLabel,
                        semanticLabel: confirmLabel,
                        semanticsIdentifier:
                            confirmSemanticsIdentifier ??
                            'common.dialog.confirm',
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

/// 统一成功提示弹窗：勾选图标 + 文案 + 单个确认按钮。
Future<void> showOmaoSuccessDialog(
  BuildContext context, {
  String message = '修改成功',
  String confirmLabel = '确定',
  VoidCallback? onConfirmed,
  bool barrierDismissible = false,
  String? confirmSemanticsIdentifier,
}) {
  _announceDialogTitle(message);
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black.withValues(alpha: 0.5),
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
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFFECF9FD), Color(0xFF533A99)],
                      ),
                    ),
                    child: const Icon(Icons.check, size: 18, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  label: message,
                  child: ExcludeSemantics(
                    child: Text(
                      message,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        letterSpacing: 1.6,
                        color: Color(0xFF5B5561),
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                OmaoDialogActionButton(
                  label: confirmLabel,
                  semanticLabel: confirmLabel,
                  semanticsIdentifier:
                      confirmSemanticsIdentifier ?? 'common.dialog.confirm',
                  filled: true,
                  onTap: () {
                    Navigator.of(dialogContext).pop();
                    onConfirmed?.call();
                  },
                ),
              ],
            ),
          ),
        ),
  );
}
