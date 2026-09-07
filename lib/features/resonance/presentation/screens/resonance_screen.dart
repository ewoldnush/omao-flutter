import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/error/omao_exception.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../application/providers/collection_providers.dart';
import '../../application/providers/import_providers.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/resonance_providers.dart';
import '../../application/providers/search_providers.dart';
import '../../application/providers/sort_providers.dart';
import '../../domain/models/audio_collection.dart';
import '../../domain/models/audio_entry.dart';
import '../widgets/audio_entry_action_sheet.dart';
import '../widgets/audio_entry_tile.dart';
import '../widgets/collection_action_sheet.dart';
import '../widgets/collection_card.dart';
import '../widgets/create_collection_dialog.dart';
import '../widgets/import_instruction_sheet.dart';
import '../widgets/mini_player_list_chrome.dart';
import '../widgets/sort_bottom_sheet.dart';
import 'playlist_screen.dart';

/// MiniPlayer 距屏幕底部的间距：安全区域 + 至少 12px，防止在部分机型上完全贴底。
double _miniPlayerBottomInset(BuildContext context) {
  final safeBottom = MediaQuery.of(context).padding.bottom;
  return safeBottom < 45 ? 45 : safeBottom;
}

/// 点击首页沉浸播放 进入该页面，共鸣页面，全部，合集及底部小播放器
class ResonanceScreen extends ConsumerWidget {
  const ResonanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);

    return AppearanceScope.player(
      mode: appearanceMode,
      tokens: playerTokens,
      child: DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: playerTokens.scaffoldBackground,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            _buildBackground(playerTokens),
            // Main content
            SafeArea(
              bottom: false,
              child: MiniPlayerListChrome(
                onPlayerTap:
                    () => context.pushNamed(RouteNames.resonancePlayer),
                onPlaylistTap: () => _showPlaylist(context),
                child: Column(
                  children: [
                    _buildAppBar(context, ref),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              playerTokens.resonanceContentGradientBottom.withValues(alpha: 0.2),
                              playerTokens.resonanceContentGradientTop.withValues(alpha: 0.2),

                              // const Color(0xFFA695B4).withValues(alpha: 0.3),
                              // const Color(0xFF181818).withValues(alpha: 0.3),
                            ],
                          ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(30),
                          ),
                        ),
                        child: Column(
                          children: [
                            _buildTabBar(),
                            Expanded(
                              child: Builder(
                                builder: (context) {
                                  final tabController =
                                      DefaultTabController.of(context);
                                  return AnimatedBuilder(
                                    animation: tabController,
                                    builder: (context, _) {
                                      final currentIndex = tabController.index;
                                      return MiniPlayerListViewport(
                                        child: AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          switchInCurve: Curves.easeOutCubic,
                                          switchOutCurve: Curves.easeInCubic,
                                          child:
                                              currentIndex == 0
                                                  ? const KeyedSubtree(
                                                    key: ValueKey('all'),
                                                    child: _AllEntriesTab(),
                                                  )
                                                  : const KeyedSubtree(
                                                    key: ValueKey(
                                                      'collections',
                                                    ),
                                                    child: _CollectionsTab(),
                                                  ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // TODO 这里需要处理合并后的冲突，暗色模式显示可能会有问题
              // child: Stack(
              //   children: [
              //     Column(
              //       children: [
              //         _buildAppBar(context, ref),
              //         const SizedBox(height: 4),
              //         Expanded(
              //           child: Container(
              //             decoration: BoxDecoration(
              //               gradient: LinearGradient(
              //                 begin: Alignment.bottomCenter,
              //                 end: Alignment.topCenter,
              //                 colors: [
              //                   playerTokens.resonanceContentGradientBottom.withValues(alpha: 0.2),//这里暗色模式背景为顶部 #A695B4、底部#181818
              //                   playerTokens.resonanceContentGradientTop.withValues(alpha: 0.2),
              //
              //                   // const Color(0xFFA695B4).withValues(alpha: 0.3),
              //                   // const Color(0xFF181818).withValues(alpha: 0.3),
              //                 ],
              //               ),
              //               borderRadius: const BorderRadius.vertical(
              //                 top: Radius.circular(30),
              //               ),
              //             ),
              //             child: Column(
              //               children: [
              //                 _buildTabBar(),
              //                 Expanded(
              //                   child: Builder(
              //                     builder: (context) {
              //                       final tabController =
              //                       DefaultTabController.of(context);
              //                       return AnimatedBuilder(
              //                         animation: tabController,
              //                         builder: (context, _) {
              //                           final currentIndex =
              //                               tabController.index;
              //                           return Padding(
              //                             padding: EdgeInsets.only(
              //                               // 列表底部要同时避开 MiniPlayer 与其上方渐隐遮罩，避免最后一项被压住。
              //                               bottom:
              //                               85 +
              //                                   _miniPlayerBottomInset(
              //                                     context,
              //                                   ) +
              //                                   44,
              //                             ),
              //                             child: AnimatedSwitcher(
              //                               duration: const Duration(
              //                                 milliseconds: 220,
              //                               ),
              //                               switchInCurve: Curves.easeOutCubic,
              //                               switchOutCurve: Curves.easeInCubic,
              //                               child:
              //                               currentIndex == 0
              //                                   ? const KeyedSubtree(
              //                                 key: ValueKey('all'),
              //                                 child: _AllEntriesTab(),
              //                               )
              //                                   : const KeyedSubtree(
              //                                 key: ValueKey(
              //                                   'collections',
              //                                 ),
              //                                 child: _CollectionsTab(),
              //                               ),
              //                             ),
              //                           );
              //                         },
              //                       );
              //                     },
              //                   ),
              //                 ),
              //               ],
              //             ),
              //           ),
              //         ),
              //       ],
              //     ),
              //     // Fade mask above mini player — Figma: 79px, #EAEAEA 0→1 at 54%
              //     Builder(// 这里需要适配暗色模式，底部小播放器上面的样色值 修改为44 同步上面EdgeInsets.only 44
              //       builder: (context) {
              //         final bottomInset = _miniPlayerBottomInset(context);
              //         final fadeMaskColor =
              //             context.playerAppearanceTokens.miniPlayerFadeMaskColor;
              //         return Positioned(
              //           left: 0,
              //           right: 0,
              //           bottom: 85 + bottomInset,
              //           height: 44,
              //           child: IgnorePointer(
              //             child: DecoratedBox(
              //               decoration: BoxDecoration(
              //                 color: fadeMaskColor.withValues(alpha: 0.1),
              //                 // gradient: LinearGradient(
              //                 //   begin: Alignment.topCenter,
              //                 //   end: Alignment.bottomCenter,
              //                 //   colors: [// 这里需要适配暗色模式，色值为181818
              //                 //     fadeMaskColor.withValues(alpha: 0),
              //                 //     fadeMaskColor,
              //                 //     fadeMaskColor,
              //                 //     // const Color(0xFF181818),
              //                 //   ],
              //                 //   stops: const [0.0, 0.54, 1.0],
              //                 // ),
              //               ),
              //             ),
              //           ),
              //         );
              //       },
              //     ),
              //     // Mini player bar
              //     Positioned(
              //       left: 0,
              //       right: 0,
              //       bottom: 0,
              //       child: Padding(
              //         padding: EdgeInsets.only(
              //           bottom: _miniPlayerBottomInset(context),
              //         ),
              //         child: MiniPlayerBar(
              //           onTap:
              //               () => context.pushNamed(RouteNames.resonancePlayer),
              //           onPlaylistTap: () => _showPlaylist(context),
              //         ),
              //       ),
              //     ),
              //   ],
              // ),



            ),
          ],
        ),
      ),
    ),
    );
  }


  Widget _buildBackground(PlayerAppearanceTokens tokens) {
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: tokens.pageBackgroundBase),
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: 600,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    tokens.pageBackgroundGradientTop,
                    tokens.pageBackgroundGradientBottom,
                  ],
                  stops: const [0.0, 0.79],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 400,
            child: IgnorePointer(
              child: Opacity(
                opacity: tokens.radialLightOpacity,
                child: Image.asset(
                  'assets/figma/player/radial_light.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(BuildContext context, WidgetRef ref) {
    return Builder(
      builder: (context) {
        final tabController = DefaultTabController.of(context);
        return AnimatedBuilder(
          animation: tabController,
          builder: (context, _) {
            final showImport = tabController.index == 0;
            return Padding(
              // 顶部导航间距直接向控制页靠拢，避免返回按钮和状态栏贴得过近。
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Row(
                children: [
                  const OmaoBackButton(),
                  const Expanded(
                    child: Text(
                      '共鸣',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w400,
                        color: Colors.white,
                        letterSpacing: 1.8,
                      ),
                    ),
                  ),
                  if (showImport)
                    _CircleButton(
                      onTap: () => _onImportTap(context, ref),
                      semanticLabel: '导入',
                      semanticsIdentifier: 'resonance.import.entry',
                      child: AppIcons.icon(
                        AppIcons.importIcon,
                        size: 20,
                        color: Colors.white,
                      ),
                    )
                  else
                    const SizedBox(width: 40),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTabBar() {
    // Semantics 不是 const 构造，整棵子树因此无法再保持 const。
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 8, top: 8),
      child: Row(
        children: [
          Expanded(
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: EdgeInsets.zero,
              labelPadding: const EdgeInsets.symmetric(horizontal: 14),
              // labelColor: Color(0xFF6A53A7),
              labelColor: const Color(0xFF8F76BF),
              unselectedLabelColor: Colors.white,
              labelStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w400,
              ),
              indicatorColor: const Color(0xFF6A53A7),
              indicatorSize: TabBarIndicatorSize.label,
              indicatorWeight: 2,
              dividerHeight: 0,
              // 用 child 而非 text，只为挂 E2E 锚点；样式仍由 TabBar 的
              // labelStyle 决定，渲染结果与 Tab(text:) 一致。
              tabs: [
                Tab(
                  child: Semantics(
                    identifier: 'resonance.tab.all',
                    child: const Text('全部'),
                  ),
                ),
                Tab(
                  child: Semantics(
                    identifier: 'resonance.tab.collection',
                    child: const Text('合集'),
                  ),
                ),
              ],
            ),
          ),
          const _SortButton(),
        ],
      ),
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

  void _onImportTap(BuildContext context, WidgetRef ref) async {
    final confirmed = await ImportInstructionSheet.show(context);
    if (confirmed == true && context.mounted) {
      context.pushNamed(RouteNames.importScreen);
    }
  }
}

class _SortButton extends ConsumerWidget {
  const _SortButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      button: true,
      label: '排序',
      identifier: 'resonance.sort',
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => SortBottomSheet.show(context),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: AppIcons.icon(
                AppIcons.sort,
                size: 30,
                color: const Color(0xFF5B5666),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// 共鸣页面下的全部tab
class _AllEntriesTab extends ConsumerStatefulWidget {
  const _AllEntriesTab();

  @override
  ConsumerState<_AllEntriesTab> createState() => _AllEntriesTabState();
}

class _AllEntriesTabState extends ConsumerState<_AllEntriesTab> {
  final Set<int> _selectedEntryIds = <int>{};

  bool get _selectionMode => _selectedEntryIds.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final entriesAsync = ref.watch(audioEntriesProvider);
    final sortMode = ref.watch(sortModeNotifierProvider);
    final recentlyImportedIds = ref.watch(recentlyImportedEntryIdsProvider);
    final searchQuery = ref.watch(searchQueryProvider);

    return entriesAsync.when(
      data: (entries) {
        var filtered = entries;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          filtered =
              filtered
                  .where(
                    (e) =>
                        e.title.toLowerCase().contains(query) ||
                        (e.artist?.toLowerCase().contains(query) ?? false),
                  )
                  .toList();
        }

        // Apply sorting
        filtered = _sortEntries(filtered, sortMode);
        filtered = _pinRecentlyImportedEntries(filtered, recentlyImportedIds);

        if (filtered.isEmpty) {
          if (!_selectionMode) {
            return _buildEmptyState();
          }

          return Column(
            children: [
              _buildSelectionToolbar(context, visibleEntries: filtered),
              Expanded(child: _buildEmptyState()),
            ],
          );
        }

        return Column(
          children: [
            if (_selectionMode)
              _buildSelectionToolbar(context, visibleEntries: filtered),
            Expanded(
              child: ListView.builder(
                padding: MiniPlayerListChrome.scrollPadding(
                  context,
                  top: _selectionMode ? 4 : 6,
                ),
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final entry = filtered[index];
                  final isSelected = _selectedEntryIds.contains(entry.id);

                  return AudioEntryTile(
                    entry: entry,
                    selectionMode: _selectionMode,
                    selected: isSelected,
                    onLongPress: () => _enterSelection(entry.id),
                    onTap:
                        _selectionMode
                            ? () => _toggleSelection(entry.id)
                            : () => _playEntry(
                              context,
                              ref,
                              entry,
                              playlistTitle: '全部音频',
                            ),
                    onMoreTap:
                        _selectionMode
                            ? null
                            : () {
                              AudioEntryActionSheet.show(context, entry: entry);
                            },
                  );
                },
              ),
            ),
          ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
    );
  }

  void _enterSelection(int entryId) {
    if (_selectedEntryIds.contains(entryId)) return;
    setState(() {
      _selectedEntryIds.add(entryId);
    });
  }

  void _toggleSelection(int entryId) {
    setState(() {
      if (_selectedEntryIds.contains(entryId)) {
        _selectedEntryIds.remove(entryId);
      } else {
        _selectedEntryIds.add(entryId);
      }
    });
  }

  void _clearSelection() {
    if (_selectedEntryIds.isEmpty) return;
    setState(() {
      _selectedEntryIds.clear();
    });
  }

  void _toggleSelectAll(List<AudioEntry> visibleEntries) {
    final visibleIds = visibleEntries.map((entry) => entry.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedEntryIds.contains);
    setState(() {
      if (allSelected) {
        _selectedEntryIds.removeAll(visibleIds);
      } else {
        _selectedEntryIds.addAll(visibleIds);
      }
    });
  }

  Future<void> _deleteSelected(BuildContext context) async {
    final ids = _selectedEntryIds.toList(growable: false);
    if (ids.isEmpty) return;

    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '删除音频',
      message: '确定要删除选中的 ${ids.length} 个音频吗？此操作不可撤销。',
      confirmLabel: '删除',
    );

    if (confirmed != true || !context.mounted) return;

    final repo = ref.read(resonanceRepositoryProvider);
    final playerNotifier = ref.read(playerStateNotifierProvider.notifier);

    try {
      await playerNotifier.removeEntriesByEntryIds(ids.toSet());
      await repo.deleteEntriesCompletely(ids);
      if (!mounted) return;
      setState(() {
        _selectedEntryIds.clear();
      });
      OmaoToast.show(this.context, '已删除 ${ids.length} 个音频');
    } catch (error) {
      if (!mounted) return;
      OmaoToast.show(this.context, '删除失败: $error', isSuccess: false);
    }
  }

  Widget _buildSelectionToolbar(
    BuildContext context, {
    required List<AudioEntry> visibleEntries,
  }) {
    final visibleIds = visibleEntries.map((entry) => entry.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedEntryIds.contains);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.08)),
        boxShadow: AppShadows.soft(),
      ),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: AppIcons.icon(
                AppIcons.circleCheck,
                size: 14,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '已选 ${_selectedEntryIds.length} 项',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1C1B1F),
            ),
          ),
          const Spacer(),
          _SelectionToolbarAction(
            label: allSelected ? '取消全选' : '全选',
            icon:
                allSelected
                    ? Icons.remove_done_outlined
                    : Icons.done_all_rounded,
            onTap:
                visibleEntries.isEmpty
                    ? null
                    : () => _toggleSelectAll(visibleEntries),
          ),
          const SizedBox(width: 4),
          _SelectionToolbarAction(
            label: '删除',
            icon: Icons.delete_outline_rounded,
            foregroundColor: const Color(0xFFD64545),
            onTap: () => _deleteSelected(context),
          ),
          const SizedBox(width: 4),
          Semantics(
            button: true,
            label: '取消选择',
            identifier: 'resonance.selection.clear',
            child: ExcludeSemantics(
              child: GestureDetector(
                onTap: _clearSelection,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Color(0xFF6A6472),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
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

  List<AudioEntry> _pinRecentlyImportedEntries(
    List<AudioEntry> entries,
    List<int> recentlyImportedIds,
  ) {
    if (recentlyImportedIds.isEmpty) {
      return entries;
    }

    final recentIndex = {
      for (var i = 0; i < recentlyImportedIds.length; i++)
        recentlyImportedIds[i]: i,
    };
    final pinned = <AudioEntry>[];
    final remaining = <AudioEntry>[];

    for (final entry in entries) {
      if (recentIndex.containsKey(entry.id)) {
        pinned.add(entry);
      } else {
        remaining.add(entry);
      }
    }

    if (pinned.isEmpty) {
      return entries;
    }

    pinned.sort((a, b) => recentIndex[a.id]!.compareTo(recentIndex[b.id]!));
    return [...pinned, ...remaining];
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcons.icon(
            AppIcons.send02,
            size: 64,
            color: const Color(0xFF79747E).withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          const Text(
            '还没有资源哦~',
            style: TextStyle(fontSize: 16, color: Color(0xFF79747E)),
          ),
          const SizedBox(height: 4),
          const Text(
            '点击右上角导入音频',
            style: TextStyle(fontSize: 14, color: Color(0xFF79747E)),
          ),
        ],
      ),
    );
  }
}

class _SelectionToolbarAction extends StatelessWidget {
  const _SelectionToolbarAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.foregroundColor = const Color(0xFF6A53A7),
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color =
        enabled ? foregroundColor : foregroundColor.withValues(alpha: 0.35);

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: foregroundColor.withValues(alpha: enabled ? 0.06 : 0.03),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _playEntry(
  BuildContext context,
  WidgetRef ref,
  AudioEntry entry, {
  required String playlistTitle,
}) async {
  try {
    await ref
        .read(playerStateNotifierProvider.notifier)
        .playAllEntry(entry, playlistTitle: playlistTitle);
  } catch (error) {
    if (!context.mounted) return;
    OmaoToast.show(context, error.errorDisplayMessage, isSuccess: false);
  }
}

// 共鸣页面的合集tab
class _CollectionsTab extends ConsumerWidget {
  const _CollectionsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collectionsAsync = ref.watch(collectionsProvider);
    final sortMode = ref.watch(sortModeNotifierProvider);

    return collectionsAsync.when(
      data: (collections) {
        final sortedCollections = _sortCollections(collections, sortMode);
        return ListView.builder(
          padding: MiniPlayerListChrome.scrollPadding(context),
          itemCount: sortedCollections.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return NewCollectionTile(
                onTap: () => _showNewCollectionDialog(context, ref),
              );
            }

            final collection = sortedCollections[index - 1];
            return CollectionCard(
              collection: collection,
              onTap:
                  () => context.pushNamed(
                    RouteNames.collectionDetail,
                    pathParameters: {'id': collection.id.toString()},
                  ),
              onMoreTap: () {
                CollectionActionSheet.show(context, collection: collection);
              },
            );
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
    );
  }

  List<AudioCollection> _sortCollections(
    List<AudioCollection> collections,
    SortMode mode,
  ) {
    final sorted = List<AudioCollection>.of(collections);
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
        sorted.sort((a, b) => a.id.compareTo(b.id));
      case SortMode.timeDesc:
        sorted.sort((a, b) => b.id.compareTo(a.id));
    }
    return sorted;
  }

  Future<void> _showNewCollectionDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final name = await CreateCollectionDialog.show(context);
    if (!context.mounted || name == null || name.isEmpty) {
      return;
    }
    final service = ref.read(collectionServiceProvider);
    final uniqueName = await service.uniqueCollectionTitle(name);
    await service.createCollection(AudioCollection(id: 0, title: uniqueName));
    ref.invalidate(collectionsProvider);
  }
}

/// 30% white circle button matching Figma top bar style.
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.onTap,
    required this.child,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final VoidCallback onTap;
  final Widget child;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    // 内容是纯图标，没有文本可播报，不显式给 label 的话读屏只能念出一个空按钮。
    return Semantics(
      button: true,
      label: semanticLabel,
      identifier: semanticsIdentifier,
      onTap: onTap,
      child: ExcludeSemantics(
        child: PressableScale(
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.3),
              shape: BoxShape.circle,
            ),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}
