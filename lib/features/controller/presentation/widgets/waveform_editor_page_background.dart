import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';

/// 波形编辑相关页面统一渐变背景（EditWaveformsMain / NewWaveform）。
class WaveformEditorPageBackground extends ConsumerWidget {
  const WaveformEditorPageBackground({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = AppearanceTokenCatalog.controller(
      ref.watch(appAppearanceProvider),
    );

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tokens.waveformEditorGradientTop,
            tokens.waveformEditorGradientBottom,
          ],
          stops: const [0.0, 0.6],
        ),
      ),
      child: child,
    );
  }
}
