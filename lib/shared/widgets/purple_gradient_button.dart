import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import 'pressable_scale.dart';

class PurpleGradientButton extends StatelessWidget {
  const PurpleGradientButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.width,
    this.height = 42,
    this.enabled = true,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String text;
  final VoidCallback? onPressed;
  final double? width;
  final double height;
  final bool enabled;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && onPressed != null;

    return Semantics(
      button: true,
      label: semanticLabel ?? text,
      identifier: semanticsIdentifier,
      enabled: canTap,
      onTap: canTap ? onPressed : null,
      child: ExcludeSemantics(
        child: PressableScale(
          onTap: canTap ? onPressed : null,
          enabled: canTap,
          child: Container(
            width: width ?? 253,
            height: height,
            decoration: BoxDecoration(
              gradient:
                  enabled
                      ? AppColors.purpleButtonGradient
                      : const LinearGradient(
                        colors: [Color(0xFFBBBBBB), Color(0xFFCCCCCC)],
                      ),
              borderRadius: BorderRadius.circular(25),
            ),
            alignment: Alignment.center,
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w400,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
