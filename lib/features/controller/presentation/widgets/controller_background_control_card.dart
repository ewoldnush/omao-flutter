import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../controller_assets.dart';
import '../models/background_control_card_view_model.dart';

/// ControllerProductPage 底部后台控制开关卡片，布局参考 view_sync.xml。
class ControllerBackgroundControlCard extends ConsumerWidget {
  const ControllerBackgroundControlCard({
    required this.model,
    required this.onHelpTap,
    required this.onSwitchTap,
    required this.onUnavailableTap,
    super.key,
  });

  final BackgroundControlCardViewModel model;
  final VoidCallback onHelpTap;
  final VoidCallback onSwitchTap;
  final VoidCallback onUnavailableTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);
    final titleColor = playerTokens.sheetPrimaryText;
    final descriptionColor = playerTokens.secondaryTextColor;

    final prefix = 'controller.background-control.${model.cardId}';
    return Semantics(
      identifier: prefix,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: controllerTokens.deviceConnectItemBackground,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '悬浮控制',
                        style: TextStyle(
                          color: titleColor,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Semantics(
                        container: true,
                        button: true,
                        label: '悬浮控制帮助',
                        identifier: '$prefix.help',
                        onTap: onHelpTap,
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            onTap: onHelpTap,
                            child: AppIcons.icon(
                              ControllerAssets.backgroundControlHelp,
                              size: 18,
                              color: descriptionColor,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (model.viewState ==
                      BackgroundControlCardViewState.unavailable)
                    Semantics(
                      container: true,
                      identifier: '$prefix.unavailable',
                      button: true,
                      label: model.statusText,
                      onTap: onUnavailableTap,
                      child: ExcludeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onUnavailableTap,
                          child: Text(
                            model.statusText,
                            style: TextStyle(
                              color: descriptionColor,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    Text(
                      model.statusText,
                      style: TextStyle(color: descriptionColor, fontSize: 14),
                    ),
                ],
              ),
            ),
            Semantics(
              container: true,
              toggled: model.isSwitchOn,
              enabled: model.canToggle,
              label: model.isBusy ? model.statusText : '悬浮控制',
              identifier: '$prefix.toggle',
              onTap: model.canToggle ? onSwitchTap : null,
              child: ExcludeSemantics(
                child:
                    model.isBusy
                        ? const SizedBox(
                          width: 72,
                          height: 34,
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        )
                        : GestureDetector(
                          onTap: model.canToggle ? onSwitchTap : null,
                          child: Opacity(
                            opacity: model.canToggle ? 1 : 0.5,
                            child: Image.asset(
                              model.isSwitchOn
                                  ? ControllerAssets.backgroundControlOpen
                                  : ControllerAssets.backgroundControlClose,
                              width: 72,
                              height: 34,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
