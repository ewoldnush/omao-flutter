import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../shared/widgets/vertical_dots_icon.dart';
import '../../application/providers/player_providers.dart';
import '../../domain/models/audio_entry.dart';
import 'audio_wave_animation.dart';

class AudioEntryTile extends ConsumerWidget {
  const AudioEntryTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onLongPress,
    this.onMoreTap,
    this.trailing,
    this.showMoreButton = true,
    this.selectionMode = false,
    this.selected = false,
    this.isCollection = false,//用于控制集合页面的item不展示暗色模式
  });

  final AudioEntry entry;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMoreTap;
  final Widget? trailing;
  final bool showMoreButton;
  final bool selectionMode;
  final bool selected;
  final bool isCollection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentEntryId = ref.watch(
      playerStateNotifierProvider.select((state) => state.currentEntry?.id),
    );
    final isCurrent = currentEntryId == entry.id;
    final effectiveSelected = selectionMode && selected;
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );
    final textColor =
        effectiveSelected || isCurrent || isCollection
            ? AppColors.primary
            : tokens.listItemTitleUnselectedColor;
    final subColor =
        effectiveSelected || isCurrent || isCollection
            ? AppColors.primary.withValues(alpha: 0.72)
            : tokens.listItemSubtitleUnselectedColor;
    final selectionDecoration =
        effectiveSelected
            ? BoxDecoration(
              color: Colors.white.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.16),
              ),
              boxShadow: AppShadows.soft(),
            )
            : null;

    final artistPart =
        (entry.artist == null || entry.artist!.isEmpty)
            ? ''
            : '，${entry.artist}';
    final statusParts = <String>[
      if (selectionMode) (effectiveSelected ? '已选中' : '未选中'),
      if (isCurrent) '正在播放',
    ];
    final statusSuffix =
        statusParts.isEmpty ? '' : '，${statusParts.join('，')}';
    final semanticLabel = '音频：${entry.title}$artistPart$statusSuffix';

    return Padding(
      padding: EdgeInsets.zero,
      child: Container(
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration:
            selectionDecoration ??
            (isCurrent
                ? BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                )
                : null),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                checked: selectionMode ? effectiveSelected : null,
                label: semanticLabel,
                identifier: 'resonance.audio.item.${entry.id}',
                onTap: onTap,
                onLongPress: onLongPress,
                child: ExcludeSemantics(
                  child: InkWell(
                    onTap: onTap,
                    onLongPress: onLongPress,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 56,
                          height: 56,
                          child: _buildCover(
                            isCurrent,
                            selectionMode: selectionMode,
                            selected: effectiveSelected,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: textColor,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                entry.artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: subColor),
                              ),
                            ],
                          ),
                        ),
                        if (selectionMode)
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color:
                                    effectiveSelected
                                        ? AppColors.primary.withValues(
                                          alpha: 0.92,
                                        )
                                        : Colors.white.withValues(alpha: 0.92),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color:
                                      effectiveSelected
                                          ? AppColors.primary
                                          : const Color(0xFFD2CBDD),
                                ),
                                boxShadow: AppShadows.subtle(),
                              ),
                              child: Center(
                                child: AppIcons.icon(
                                  effectiveSelected
                                      ? AppIcons.circleCheck
                                      : AppIcons.circleUnchecked,
                                  size: 14,
                                  color:
                                      effectiveSelected
                                          ? Colors.white
                                          : const Color(0xFFB8B2BE),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (trailing != null) trailing!,
            if (!selectionMode && trailing == null && showMoreButton)
              Semantics(
                button: true,
                label: '更多操作',
                identifier: 'resonance.audio.item.${entry.id}.more',
                onTap: onMoreTap,
                child: ExcludeSemantics(
                  child: IconButton(
                    icon: VerticalDotsIcon(
                      color:
                          context
                              .maybePlayerAppearanceTokens
                              .listItemMoreIconColor,
                      dotSize: 4,
                      spacing: 2,
                    ),
                    onPressed: onMoreTap,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 32,
                    ),
                    splashRadius: 16,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCover(
    bool isCurrent, {
    required bool selectionMode,
    required bool selected,
  }) {
    Widget cover;
    if (entry.coverPath != null) {
      cover = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(
          File(entry.coverPath!),
          width: 56,
          height: 56,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholderCover(),
        ),
      );
    } else {
      cover = _placeholderCover();
    }

    if (isCurrent) {
      return _CurrentOverlay(cover: cover, entry: entry);
    }

    if (!selectionMode) {
      return cover;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: selected ? 1 : 0.76,
          child: cover,
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  selected
                      ? AppColors.primary.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.0),
              width: 2,
            ),
          ),
        ),
      ],
    );
  }

  Widget _placeholderCover() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.asset(
        'assets/figma/player/default_cover.png',
        width: 56,
        height: 56,
        fit: BoxFit.cover,
      ),
    );
  }
}

/// 当前播放条目的封面叠加层，根据播放状态控制动画。
class _CurrentOverlay extends ConsumerWidget {
  const _CurrentOverlay({required this.cover, required this.entry});

  final Widget cover;
  final AudioEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(
      playerStateNotifierProvider.select((s) => s.isPlaying),
    );

    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          cover,
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child:
                  isPlaying
                      ? const AudioWaveAnimation(color: Colors.white, size: 24)
                      : AppIcons.icon(
                        AppIcons.pause,
                        size: 20,
                        color: Colors.white,
                      ),
            ),
          ),
        ],
      ),
    );
  }
}
