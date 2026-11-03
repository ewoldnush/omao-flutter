import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';

/// Controller 模块页面统一背景（ColoredBox + 顶部渐变 + radial 光晕）。
/// 色值随 [appAppearanceProvider] 切换，供 ControllerProductPage / FirstConnectionScreen 等复用。
class ControllerPageBackground extends ConsumerWidget {
  const ControllerPageBackground({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = AppearanceTokenCatalog.controller(
      ref.watch(appAppearanceProvider),
    );

    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: tokens.pageBackgroundBase),
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: 600,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    tokens.pageBackgroundGradientTop,
                    tokens.pageBackgroundGradientBottom,
                  ],
                  stops: const [0.0, 0.79328],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 400,
            child: IgnorePointer(
              child: Opacity(
                opacity: 0.75,
                child: Image.asset(
                  'assets/figma/player/radial_light.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
