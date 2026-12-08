import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';

/// Android 悬浮窗权限引导弹框（展示方式对齐 ImportInstructionSheet）。
class AndroidOverlayPermissionSheet extends ConsumerStatefulWidget {
  const AndroidOverlayPermissionSheet({super.key});

  static const _title = '开启悬浮框权限';

  static ModalBottomSheetRoute<bool> createRoute(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return ModalBottomSheetRoute<bool>(
      builder: (_) => const AndroidOverlayPermissionSheet(),
      isScrollControlled: true,
      backgroundColor: tokens.secondarySheetBackground,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    );
  }

  @override
  ConsumerState<AndroidOverlayPermissionSheet> createState() =>
      _AndroidOverlayPermissionSheetState();
}

class _AndroidOverlayPermissionSheetState
    extends ConsumerState<AndroidOverlayPermissionSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(
        AndroidOverlayPermissionSheet._title,
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);
    final titleColor = playerTokens.sheetPrimaryText;
    final descriptionColor = playerTokens.secondaryTextColor;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              label: AndroidOverlayPermissionSheet._title,
              child: ExcludeSemantics(
                child: Text(
                  AndroidOverlayPermissionSheet._title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: titleColor,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: controllerTokens.waveformEditDividerColor,
            ),
            const SizedBox(height: 20),
            Text(
              '可在使用其他APP时便捷的控制启动和暂停设备',
              style: TextStyle(
                fontSize: 14,
                height: 1.6,
                color: descriptionColor,
              ),
            ),
            const SizedBox(height: 20),
            _StepRow(
              index: 1,
              title: '前往系统设置',
              subtitle: '点击下方按钮打开悬浮窗权限页',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 16),
            _StepRow(
              index: 2,
              title: '允许显示在其他应用上层',
              subtitle: '开启 OMAO 的悬浮窗权限',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 16),
            _StepRow(
              index: 3,
              title: '返回 OMAO',
              subtitle: '授权成功后继续配置控制方式',
              titleColor: titleColor,
              subtitleColor: descriptionColor,
            ),
            const SizedBox(height: 32),
            Semantics(
              button: true,
              label: '去系统设置',
              identifier: 'controller.overlay-permission.open-settings',
              child: ExcludeSemantics(
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Color(0xFFA89AE9), Color(0xFF543A99)],
                        stops: [0.0608, 0.8518],
                        transform: GradientRotation(4.314),
                      ),
                    ),
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text(
                        '去系统设置',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: '暂不开启',
              identifier: 'controller.overlay-permission.cancel',
              child: ExcludeSemantics(
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          controllerTokens.waveformEditCancelButtonBackground,
                      foregroundColor: const Color(0xFF777777),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: const Text(
                      '暂不开启',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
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

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.titleColor,
    required this.subtitleColor,
  });

  final int index;
  final String title;
  final String subtitle;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFFF2F0FA),
            shape: BoxShape.circle,
          ),
          child: Text(
            '$index',
            style: const TextStyle(
              color: Color(0xFF6A53A7),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: subtitleColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
