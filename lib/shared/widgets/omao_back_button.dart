import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_icons.dart';

class OmaoBackButton extends StatelessWidget {
  const OmaoBackButton({
    super.key,
    this.onTap,
    this.size = 40,
    this.showBackground = true,
    this.iconColor = const Color(0xFF000000),
    this.semanticLabel = '返回',
  });

  static const _backgroundAsset = 'assets/figma/icons/arrow-left-button.png';

  final VoidCallback? onTap;
  final double size;
  final bool showBackground;
  final Color iconColor;
  final String semanticLabel;

  void _handleTap(BuildContext context) {
    if (onTap != null) {
      onTap!();
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else if (context.canPop()) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleTap(context),
        child: SizedBox(
          width: size,
          height: size,
          child:
              showBackground
                  ? Image.asset(
                    _backgroundAsset,
                    width: size,
                    height: size,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  )
                  : Center(
                    child: AppIcons.icon(
                      AppIcons.arrowLeft,
                      size: size * 0.5,
                      color: iconColor,
                    ),
                  ),
        ),
      ),
    );
  }
}
