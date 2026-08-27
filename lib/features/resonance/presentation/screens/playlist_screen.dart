import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../application/providers/player_providers.dart';
import '../../domain/models/playlist.dart';
import '../widgets/audio_wave_animation.dart';

/// 播放列表弹框
class PlaylistScreen extends ConsumerWidget {
  const PlaylistScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appAppearanceProvider);
    final tokens = AppearanceTokenCatalog.player(appearance);
    final playlist =
        ref.watch(playlistStateProvider).valueOrNull ??
        ref.read(playlistServiceProvider).currentPlaylist;
    final notifier = ref.read(playerStateNotifierProvider.notifier);

    Future<void> playItem(String uid) async {
      try {
        await notifier.playPlaylistItem(uid);
      } catch (error) {
        if (!context.mounted) return;
        OmaoToast.show(context, error.errorDisplayMessage, isSuccess: false);
      }
    }

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.32,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: tokens.secondarySheetBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              _buildHandle(appearance.isDark),
              const SizedBox(height: 12),
              _buildHeader(context, ref, playlist, tokens, appearance),
              Expanded(
                child:
                    playlist.isEmpty
                        ? Center(
                          child: Text(
                            '播放列表为空',
                            style: TextStyle(
                              color: tokens.sheetPrimaryText,
                              fontSize: 14,
                            ),
                          ),
                        )
                        : Scrollbar(
                          controller: scrollController,
                          thumbVisibility: true,
                          radius: const Radius.circular(20),
                          child: ListView.builder(
                            controller: scrollController,
                            padding: const EdgeInsets.only(top: 8, bottom: 24),
                            itemCount: playlist.items.length,
                            itemBuilder: (context, index) {
                              final item = playlist.items[index];
                              final isCurrent = index == playlist.currentIndex;

                              return _PlaylistItem(
                                title: item.entry.title,
                                artist: item.entry.artist ?? '',
                                isCurrent: isCurrent,
                                itemUid: item.uid,
                                tokens: tokens,
                                appearance: appearance,
                                onTap: () => playItem(item.uid),
                                onRemove:
                                    () => notifier.removeFromPlaylist(item.uid),
                              );
                            },
                          ),
                        ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHandle(bool isDark) {
    return Container(
      width: 40,
      height: 6,
      decoration: BoxDecoration(
        color:
            isDark ? const Color(0xFF48375A) : const Color(0xFFDBD4EE),
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
    PlayerAppearanceTokens tokens,
    AppAppearanceMode appearance,
  ) {
    final iconColor =
        appearance.isDark ? Colors.white : AppColors.primary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: _repeatModeLabel(playlist.repeatMode),
            identifier: 'resonance.playlist.repeat-mode',
            child: ExcludeSemantics(
              child: IconButton(
                icon: _repeatModeIcon(playlist.repeatMode, iconColor),
                color: tokens.secondaryTextColor,
                onPressed: () {
                  ref
                      .read(playerStateNotifierProvider.notifier)
                      .cycleRepeatMode();
                },
              ),
            ),
          ),
          Expanded(
            child: Text(
              '当前播放 (${playlist.length})',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: tokens.sheetPrimaryText,
                letterSpacing: 1.6,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: '清空播放列表',
            identifier: 'resonance.playlist.clear',
            child: ExcludeSemantics(
              child: IconButton(
                icon: AppIcons.icon(AppIcons.delete, size: 24, color: iconColor),
                //TODO 需要做合并处理与上面一行代码
                // icon: AppIcons.asset(AppIcons.delete, width: 24, height: 24),
                color: tokens.secondaryTextColor,
                onPressed: () => _showClearDialog(context, ref),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _repeatModeIcon(RepeatMode mode, Color iconColor) {
    return switch (mode) {
      RepeatMode.sequential => AppIcons.icon(
        AppIcons.refresh2,
        size: 24,
        color: iconColor,
      ),
      RepeatMode.single => AppIcons.icon(
        AppIcons.refresh1,
        size: 24,
        color: iconColor,
      ),
      RepeatMode.shuffle => AppIcons.icon(
        AppIcons.shuffle,
        size: 24,
        color: iconColor,
      ),
      RepeatMode.listOne => AppIcons.icon(
        AppIcons.listOne,
        size: 24,
        color: iconColor,
      ),
    };
  }

  String _repeatModeLabel(RepeatMode mode) {
    return switch (mode) {
      RepeatMode.sequential => '播放模式：顺序播放',
      RepeatMode.single => '播放模式：单曲循环',
      RepeatMode.shuffle => '播放模式：随机播放',
      RepeatMode.listOne => '播放模式：列表循环',
    };
  }


  // TODO 需要与_repeatModeIcon合并处理，合并成下面格式
  // Widget _repeatModeIcon(RepeatMode mode) {
  //   final svgPath = switch (mode) {
  //     RepeatMode.listOne => AppIcons.listOne,
  //     RepeatMode.sequential => AppIcons.sequential,
  //     RepeatMode.single => AppIcons.single,
  //     RepeatMode.shuffle => AppIcons.shuffle,
  //   };
  //   return AppIcons.asset(svgPath, width: 24, height: 24);
  // }
  Future<void> _showClearDialog(BuildContext context, WidgetRef ref) async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '清空播放列表',
      message: '确定要删除当前播放队列吗？',
      confirmLabel: '清空',
    );
    if (confirmed != true) return;
    await ref.read(playerStateNotifierProvider.notifier).clearPlaylist();
    if (context.mounted) {
      Navigator.of(context).maybePop();
    }
  }
}

class _PlaylistItem extends StatelessWidget {
  const _PlaylistItem({
    required this.title,
    required this.artist,
    required this.isCurrent,
    required this.itemUid,
    required this.tokens,
    required this.appearance,
    required this.onTap,
    required this.onRemove,
  });

  final String title;
  final String artist;
  final bool isCurrent;
  final String itemUid;
  final PlayerAppearanceTokens tokens;
  final AppAppearanceMode appearance;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final primaryColor =
        isCurrent
            ? AppColors.primary
            : tokens.listItemTitleUnselectedColor;
    final secondaryColor =
        isCurrent
            ? AppColors.primary.withValues(alpha: 0.72)
            : tokens.listItemSubtitleUnselectedColor;
    final waveColor = appearance.isDark ? Colors.white : AppColors.primary;
    final closeIconColor =
        appearance.isDark
            ? Colors.white
            : const Color(0xFFC0C0C0);
    final currentBackground =
        appearance.isDark
            ? tokens.sheetOptionCardBackground
            : Colors.black.withValues(alpha: 0.06);
    final itemLabel =
        artist.isNotEmpty
            ? (isCurrent ? '正在播放，$title，$artist' : '$title，$artist')
            : (isCurrent ? '正在播放，$title' : title);

    return Material(
      color: Colors.transparent,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration:
            isCurrent ? BoxDecoration(color: currentBackground) : null,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                selected: isCurrent,
                label: itemLabel,
                identifier: 'resonance.playlist.item.$itemUid',
                child: ExcludeSemantics(
                  child: InkWell(
                    onTap: onTap,
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          if (isCurrent) ...[
                            AudioWaveAnimation(color: waveColor, size: 12),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: title,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w400,
                                      color: primaryColor,
                                    ),
                                  ),
                                  if (artist.isNotEmpty) ...[
                                    TextSpan(
                                      text: ' • ',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: secondaryColor,
                                      ),
                                    ),
                                    TextSpan(
                                      text: artist,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: secondaryColor,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '从播放列表移除',
              identifier: 'resonance.playlist.remove.$itemUid',
              child: ExcludeSemantics(
                child: IconButton(
                  icon: AppIcons.icon(
                    AppIcons.close2,
                    size: 18,
                    color: closeIconColor,
                  ),
                  onPressed: onRemove,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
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
