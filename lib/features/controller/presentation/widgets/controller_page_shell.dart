import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import 'controller_page_background.dart';

/// Shared page chrome for Controller entry surfaces.
///
/// The shell owns the system chrome, controller appearance scope, background,
/// safe area and app bar. It deliberately does not own product paging,
/// connection state, or any Provider-backed business behavior.
class ControllerPageShell extends ConsumerWidget {
  const ControllerPageShell({
    required this.body,
    this.bodyOverlay,
    this.onBack,
    this.title = '控制',
    this.backSemanticsIdentifier = 'controller.page-shell.back',
    super.key,
  });

  /// Content displayed below the app bar and expanded to the remaining page.
  final Widget body;

  /// Optional visual layer above [body], for example a product page indicator.
  ///
  /// The body owns any required inset for this layer because the shell cannot
  /// infer an overlay's dimensions or interaction model.
  final Widget? bodyOverlay;

  final VoidCallback? onBack;
  final String title;
  final String backSemanticsIdentifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final tokens = AppearanceTokenCatalog.controller(appearanceMode);

    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: tokens,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
        ),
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
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: body),
                          if (bodyOverlay != null) bodyOverlay!,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
