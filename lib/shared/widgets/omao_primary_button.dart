import 'package:flutter/material.dart';

import 'pressable_scale.dart';

/// 通用主操作按钮，使用 Flutter 绘制渐变背景，不依赖图片资源。
class OmaoPrimaryButton extends StatelessWidget {
  const OmaoPrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.loading = false,
    this.height = 52,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String label;
  final VoidCallback? onTap;
  final bool enabled;
  final bool loading;
  final double height;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !loading && onTap != null;
    final effectiveLabel =
        loading ? '${semanticLabel ?? label}，加载中' : (semanticLabel ?? label);

    return Semantics(
      button: true,
      label: effectiveLabel,
      identifier: semanticsIdentifier,
      enabled: canTap,
      onTap: canTap ? onTap : null,
      child: ExcludeSemantics(
        child: PressableScale(
          onTap: canTap ? onTap : null,
          enabled: canTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: const Alignment(-0.05, -1.0),
                end: const Alignment(0.05, 1.0),
                colors:
                    canTap
                        ? const [Color(0xFF6953A7), Color(0xFF8C7BBD)]
                        : const [Color(0xFFE2E2F3), Color(0xFFDBDBE9)],
              ),
              borderRadius: BorderRadius.circular(35),
              boxShadow:
                  canTap
                      ? [
                        BoxShadow(
                          color: const Color(0xFF7B5EDB).withValues(alpha: 0.3),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ]
                      : null,
            ),
            alignment: Alignment.center,
            child:
                loading
                    ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                    : Text(
                      label,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
          ),
        ),
      ),
    );
  }
}
