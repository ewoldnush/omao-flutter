import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/collection_providers.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/sort_providers.dart';
import '../../domain/models/audio_collection.dart';
import '../../domain/models/audio_entry.dart';
import '../widgets/audio_entry_action_sheet.dart';
import '../widgets/audio_entry_tile.dart';
import '../widgets/create_collection_dialog.dart';
import '../widgets/mini_player_bar.dart';
import '../widgets/sort_bottom_sheet.dart';
import 'playlist_screen.dart';

double _miniPlayerBottomInset(BuildContext context) {
  final safeBottom = MediaQuery.of(context).padding.bottom;
  return safeBottom < 45 ? 45 : safeBottom;
}

String _formatDate(DateTime date) {
  return '${date.year}.${date.month}.${date.day}';
}

/// 小屏（< 375 逻辑宽度，如 iPhone SE / 小屏安卓）字体降一号
bool _isSmallScreen(BuildContext context) {
  return MediaQuery.of(context).size.width < 375;
}

double _fs(BuildContext context, double base) {
  return _isSmallScreen(context) ? base - 2 : base;
}

// 合集页面，ResonanceScreen页面的合集列表入口点击进入
class CollectionDetailScreen extends ConsumerWidget {
  const CollectionDetailScreen({super.key, required this.collectionId});

  final int collectionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entriesAsync = ref.watch(collectionEntriesProvider(collectionId));
    final collectionsAsync = ref.watch(collectionsProvider);

    // Find the collection from the stream
    final collection = collectionsAsync.whenOrNull(
      data: (cols) => cols.where((c) => c.id == collectionId).firstOrNull,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          // Layered background (same as resonance_screen)
          Positioned.fill(
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFFEAEAEA)),
                // Purple gradient — rgba(99,78,131,0.7) → rgba(234,234,234,0.7)
                Container(
                  height: 600,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        const Color(0xFF634E83).withValues(alpha: 0.7),
                        const Color(0xFFEAEAEA).withValues(alpha: 0.7),
                      ],
                      stops: const [0.0, 0.79],
                    ),
                  ),
                ),
                // Radial light glow
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 393,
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
                // // Noise texture
                // Positioned.fill(
                //   child: IgnorePointer(
                //     child: Opacity(
                //       opacity: 0.12,
                //       child: Image.asset(
                //         'assets/figma/player/noise_texture.png',
                //         fit: BoxFit.cover,
                //         colorBlendMode: BlendMode.overlay,
                //         color: Colors.white,
                //       ),
                //     ),
                //   ),
                // ),
                // // Iridescent light
                // Positioned(
                //   top: 0,
                //   left: 0,
                //   right: 0,
                //   height: 393,
                //   child: IgnorePointer(
                //     child: Opacity(
                //       opacity: 0.30,
                //       child: Image.asset(
                //         'assets/figma/player/iridescent_light.png',
                //         fit: BoxFit.cover,
                //         alignment: Alignment.topLeft,
                //       ),
                //     ),
                //   ),
                // ),
              ],
            ),
          ),
          SafeArea(
            bottom: false,
            child: Stack(
              children: [
                Column(
                  children: [
                    _buildAppBar(context, ref, collection),
                    if (collection != null)
                      _buildCollectionHeader(context, ref, collection),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              const Color(0xFFEAEAEA).withValues(alpha: 0.3),
                              const Color(0xFFE5DCE8).withValues(alpha: 0.3),
                            ],
                          ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(30),
                          ),
                        ),
                        child: entriesAsync.when(
                          data:
                              (entries) => _buildEntryList(
                                context,
                                ref,
                                entries,
                                collection,
                              ),
                          loading:
                              () => const Center(
                                child: CircularProgressIndicator(),
                              ),
                          error: (e, _) => Center(child: Text('Error: $e')),
                        ),
                      ),
                    ),
                  ],
                ),
                Builder(
                  builder: (context) {
                    final bottomInset = _miniPlayerBottomInset(context);
                    return Positioned(
                      left: 0,
                      right: 0,
                      bottom: 85 + bottomInset,
                      height: 79,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                AppColors.background.withValues(alpha: 0.0),
                                AppColors.background,
                                AppColors.background,
                              ],
                              stops: const [0.0, 0.54, 1.0],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: _miniPlayerBottomInset(context),
                    ),
                    child: MiniPlayerBar(
                      onTap:
                          () => context.pushNamed(RouteNames.resonancePlayer),
                      onPlaylistTap: () => _showPlaylist(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(
    BuildContext context,
    WidgetRef ref,
    AudioCollection? collection,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          const OmaoBackButton(),
          Expanded(
            child: Text(
              '合集',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: _fs(context, 18),
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 48), // Balance for the back button
        ],
      ),
    );
  }

  Widget _buildCollectionHeader(
    BuildContext context,
    WidgetRef ref,
    AudioCollection collection,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Cover
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child:
                collection.coverPath != null
                    ? Image.file(
                      File(collection.coverPath!),
                      width: 92,
                      height: 92,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _placeholderCover(),
                    )
                    : _placeholderCover(),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              collection.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: _fs(context, 18),
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _HeaderIconButton(
                            assetPath: _CollectionDetailAssets.edit,
                            iconSize: 18,
                            onTap:
                                () =>
                                    _showRenameDialog(context, ref, collection),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _HeaderIconButton(
                      assetPath: _CollectionDetailAssets.delete,
                      iconSize: 20,
                      onTap: () => _confirmDelete(context, ref),
                    ),
                    const SizedBox(width: 8),
                    _HeaderIconButton(
                      assetPath: _CollectionDetailAssets.addAudio,
                      iconSize: 20,
                      onTap:
                          () =>
                              _navigateToAddAudio(context, collection.entryIds),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                // Wrap: 自动换行，防小屏/长日期越界
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    _InfoChip('${collection.entryCount} 个'),
                    _InfoChip(
                      '${(collection.totalDurationMs / 60000).round()} 分钟',
                    ),
                    if (collection.createdAt != null)
                      _InfoChip('${_formatDate(collection.createdAt!)} 创建'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholderCover() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.asset(
        'assets/figma/合集页icon/默认合集封面.png',
        width: 92,
        height: 92,
        fit: BoxFit.cover,
      ),
    );
  }

  Widget _buildEntryList(
    BuildContext context,
    WidgetRef ref,
    List<AudioEntry> entries,
    AudioCollection? collection,
  ) {
    final sortMode = ref.watch(sortModeNotifierProvider);
    final sorted = _sortEntries(entries, sortMode);

    return Column(
      children: [
        // Play all + sort
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Opacity(
                  opacity: sorted.isEmpty ? 0.38 : 1.0,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap:
                          sorted.isEmpty
                              ? null
                              : () => _playCollection(
                                context,
                                ref,
                                sorted.first,
                                sorted,
                                collection?.title ?? '合集播放',
                              ),
                      child: Row(
                        children: [
                          Image.asset(
                            _CollectionDetailAssets.playAll,
                            width: 46,
                            height: 32,
                            filterQuality: FilterQuality.high,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '播放全部',
                            style: TextStyle(
                              fontSize: _fs(context, 16),
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFF1C1B1F),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: AppIcons.icon(
                  AppIcons.sort,
                  size: 22,
                  color: const Color(0xFF49454F),
                ),
                onPressed: () => SortBottomSheet.show(context),
              ),
            ],
          ),
        ),
        Expanded(
          child:
              sorted.isEmpty
                  ? Center(
                    child: Text(
                      '暂无音频',
                      style: TextStyle(
                        fontSize: _fs(context, 14),
                        color: const Color(0xFF79747E),
                      ),
                    ),
                  )
                  : SingleChildScrollView(
                    padding: EdgeInsets.only(
                      bottom: 85 + _miniPlayerBottomInset(context) + 12,
                    ),
                    child: Column(
                      children: [
                        for (final entry in sorted)
                          AudioEntryTile(
                            entry: entry,
                            onTap:
                                () => _playAndOpenCollectionPlayer(
                                  context,
                                  ref,
                                  entry,
                                  sorted,
                                  collection?.title ?? '合集播放',
                                ),
                            onMoreTap: () {
                              AudioEntryActionSheet.show(
                                context,
                                entry: entry,
                                collectionId: collectionId,
                              );
                            },
                          ),
                      ],
                    ),
                  ),
        ),
      ],
    );
  }

  List<AudioEntry> _sortEntries(List<AudioEntry> entries, SortMode mode) {
    final sorted = List<AudioEntry>.of(entries);
    switch (mode) {
      case SortMode.alphabeticalAsc:
        sorted.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case SortMode.alphabeticalDesc:
        sorted.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
      case SortMode.timeAsc:
        sorted.sort(
          (a, b) => (a.createdAt ?? DateTime(0)).compareTo(
            b.createdAt ?? DateTime(0),
          ),
        );
      case SortMode.timeDesc:
        sorted.sort(
          (a, b) => (b.createdAt ?? DateTime(0)).compareTo(
            a.createdAt ?? DateTime(0),
          ),
        );
    }
    return sorted;
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final service = ref.read(collectionServiceProvider);
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '删除合集',
      message: '确定要删除该合集吗？音频文件不会被删除。',
      confirmLabel: '删除',
    );

    if (confirmed == true && context.mounted) {
      try {
        await service.deleteCollection(collectionId);
        ref.invalidate(collectionsProvider);
      } catch (e) {
        if (context.mounted) {
          OmaoToast.show(context, '删除失败: $e', isSuccess: false);
        }
        return;
      }
      if (context.mounted) context.pop();
    }
  }

  void _showRenameDialog(
    BuildContext context,
    WidgetRef ref,
    AudioCollection collection,
  ) async {
    final newTitle = await CreateCollectionDialog.show(
      context,
      initialValue: collection.title,
      title: '修改合集名称',
      hintText: '请输入合集名称',
    );
    if (newTitle == null || newTitle.isEmpty || newTitle == collection.title) {
      return;
    }

    final service = ref.read(collectionServiceProvider);
    final uniqueTitle = await service.uniqueCollectionTitle(
      newTitle,
      excludeTitle: collection.title,
    );
    await service.updateCollection(collection.copyWith(title: uniqueTitle));
    ref.invalidate(collectionsProvider);
  }

  void _navigateToAddAudio(BuildContext context, List<int> existingIds) {
    context.pushNamed(
      RouteNames.addToCollection,
      pathParameters: {'id': collectionId.toString()},
      extra: existingIds,
    );
  }

  void _showPlaylist(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PlaylistScreen(),
    );
  }
}

Future<void> _playAndOpenCollectionPlayer(
  BuildContext context,
  WidgetRef ref,
  AudioEntry entry,
  List<AudioEntry> entries,
  String playlistTitle,
) async {
  final errorMessage = await _playCollectionEntry(
    ref,
    entry,
    entries,
    playlistTitle,
  );

  if (!context.mounted) return;
  context.pushNamed(RouteNames.resonancePlayer);

  final message = errorMessage;
  if (message != null) {
    OmaoToast.show(
      context,
      message.isEmpty ? '当前音频无法播放' : message,
      isSuccess: false,
    );
  }
}

Future<void> _playCollection(
  BuildContext context,
  WidgetRef ref,
  AudioEntry entry,
  List<AudioEntry> entries,
  String playlistTitle,
) async {
  final errorMessage = await _playCollectionEntry(
    ref,
    entry,
    entries,
    playlistTitle,
  );

  if (!context.mounted) return;
  final message = errorMessage;
  if (message != null) {
    OmaoToast.show(
      context,
      message.isEmpty ? '当前音频无法播放' : message,
      isSuccess: false,
    );
  }
}

Future<String?> _playCollectionEntry(
  WidgetRef ref,
  AudioEntry entry,
  List<AudioEntry> entries,
  String playlistTitle,
) async {
  String? errorMessage;
  try {
    await ref
        .read(playerStateNotifierProvider.notifier)
        .playCollectionEntry(
          entry,
          context: entries,
          playlistTitle: playlistTitle,
        );
  } catch (error) {
    errorMessage = error.errorDisplayMessage;
  }

  return errorMessage;
}

class _InfoChip extends StatelessWidget {
  const _InfoChip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: _fs(context, 13),
        color: const Color(0xE6FFFFFF),
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _CollectionDetailAssets {
  const _CollectionDetailAssets._();

  static const edit = 'assets/figma/合集页icon/编辑.png';
  static const delete = 'assets/figma/合集页icon/trash.png';
  static const addAudio = 'assets/figma/合集页icon/导入.png';
  static const playAll = 'assets/figma/合集页icon/play2.png';
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.assetPath,
    required this.onTap,
    required this.iconSize,
  });

  final String assetPath;
  final VoidCallback onTap;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 24,
        height: 24,
        child: Image.asset(
          assetPath,
          width: iconSize,
          height: iconSize,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}
