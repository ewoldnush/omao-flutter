import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../application/providers/sort_providers.dart';

class SortBottomSheet extends ConsumerStatefulWidget {
  const SortBottomSheet({super.key});

  static Future<void> show(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet(
      context: context,
      backgroundColor: tokens.sheetBackground, // 当前弹框页面的背景是
      builder: (_) => const SortBottomSheet(),
    );
  }

  @override
  ConsumerState<SortBottomSheet> createState() => _SortBottomSheetState();
}

class _SortBottomSheetState extends ConsumerState<SortBottomSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce('排序', TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentMode = ref.watch(sortModeNotifierProvider);
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    header: true,
                    label: '排序',
                    child: const ExcludeSemantics(
                      child: Text(
                        '排序',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF79747E),
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: '完成',
                    identifier: 'resonance.sort.done',
                    child: ExcludeSemantics(
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Text(
                          '完成',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF79747E),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 0),
              child: Divider(
                height: 1,
                thickness: 0.5,
                color: Color(0x44FFFFFF),
              ),
            ),
            _SortOption(
              svgPath: AppIcons.sortAlphaAZ,
              label: '按字母A-Z排序',
              identifier: 'resonance.sort.option.alphabetical-asc',
              isSelected: currentMode == SortMode.alphabeticalAsc,
              tokens: tokens,
              onTap: () {
                ref
                    .read(sortModeNotifierProvider.notifier)
                    .setSortMode(SortMode.alphabeticalAsc);
              },
            ),
            _SortOption(
              svgPath: AppIcons.sortAlphaZA,
              label: '按字母Z-A排序',
              identifier: 'resonance.sort.option.alphabetical-desc',
              isSelected: currentMode == SortMode.alphabeticalDesc,
              tokens: tokens,
              onTap: () {
                ref
                    .read(sortModeNotifierProvider.notifier)
                    .setSortMode(SortMode.alphabeticalDesc);
              },
            ),
            _SortOption(
              svgPath: AppIcons.sortUp,
              label: '按时间正序',
              identifier: 'resonance.sort.option.time-asc',
              isSelected: currentMode == SortMode.timeAsc,
              tokens: tokens,
              onTap: () {
                ref
                    .read(sortModeNotifierProvider.notifier)
                    .setSortMode(SortMode.timeAsc);
              },
            ),
            _SortOption(
              svgPath: AppIcons.sortDown,
              label: '按时间倒序',
              identifier: 'resonance.sort.option.time-desc',
              isSelected: currentMode == SortMode.timeDesc,
              tokens: tokens,
              onTap: () {
                ref
                    .read(sortModeNotifierProvider.notifier)
                    .setSortMode(SortMode.timeDesc);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SortOption extends StatelessWidget {
  const _SortOption({
    required this.svgPath,
    required this.label,
    required this.identifier,
    required this.isSelected,
    required this.tokens,
    required this.onTap,
  });

  final String svgPath;
  final String label;
  final String identifier;
  final bool isSelected;
  final PlayerAppearanceTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      identifier: identifier,
      child: ExcludeSemantics(
        child: ListTile(
          leading: AppIcons.icon(
            svgPath,
            size: 24,
            color:
                isSelected ? AppColors.primary : tokens.sheetActionIconColor,
          ),
          title: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              color:
                  isSelected ? AppColors.primary : tokens.sheetPrimaryText,
            ),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
