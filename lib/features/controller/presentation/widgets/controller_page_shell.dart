import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import 'controller_page_background.dart';

/// Shared Controller page layout, independent from a product's motor content.
///
/// Product pages provide [content], device state and user-intent callbacks.
/// This widget deliberately does not interpret products, waveforms or BLE state.
class ControllerPageShell extends ConsumerWidget {
  const ControllerPageShell({
    required this.content,
    this.onBack,
    this.title = '控制',
    this.backSemanticsIdentifier = 'controller.screen.back',
    super.key,
  });

  final VoidCallback? onBack;
  final String title;
  final String backSemanticsIdentifier;
  final Widget content;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);

    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: controllerTokens,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        body: Stack(
          children: [
            const ControllerPageBackground(),
            SafeArea(
              child: Column(
                children: [
                  OmaoAppBar(
                    primary: false,
                    title: title,
                    backStyle: OmaoBackStyle.white,
                    foregroundColor: Colors.white,
                    titleTextStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                    ),
                    onBack: onBack ?? () => Navigator.of(context).maybePop(),
                    semanticsIdentifier: backSemanticsIdentifier,
                  ),
                  Expanded(child: content),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
