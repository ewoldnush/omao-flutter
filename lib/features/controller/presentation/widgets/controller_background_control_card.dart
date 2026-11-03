import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../controller_assets.dart';

/// ControllerProductPage 底部后台控制开关卡片，布局参考 view_sync.xml。
class ControllerBackgroundControlCard extends ConsumerWidget {
  const ControllerBackgroundControlCard({
    required this.isSwitchOn,
    required this.onHelpTap,
    required this.onSwitchTap,
    super.key,
  });

  final bool isSwitchOn;
  final VoidCallback onHelpTap;
  final VoidCallback onSwitchTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);
    final titleColor = playerTokens.sheetPrimaryText;
    final descriptionColor = playerTokens.secondaryTextColor;

    return Container(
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
                      '悬浮框权限',
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Semantics(
                      button: true,
                      label: '悬浮框权限帮助',
                      identifier: 'controller.background-control.help',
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
                Text(
                  '允许 OMAO 显示在其他应用上层',
                  style: TextStyle(color: descriptionColor, fontSize: 14),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: isSwitchOn ? '关闭悬浮框权限' : '开启悬浮框权限',
            identifier: 'controller.background-control.toggle',
            onTap: onSwitchTap,
            child: ExcludeSemantics(
              child: GestureDetector(
                onTap: onSwitchTap,
                child: Image.asset(
                  isSwitchOn
                      ? ControllerAssets.backgroundControlOpen
                      : ControllerAssets.backgroundControlClose,
                  width: 72,
                  height: 34,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
