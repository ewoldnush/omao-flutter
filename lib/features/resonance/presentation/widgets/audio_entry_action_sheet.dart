import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../../shared/widgets/omao_toast.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/resonance_providers.dart';
import '../../application/services/export_service.dart';
import '../../application/services/playlist_service.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/repositories/resonance_repository.dart';
import 'collection_picker_dialog.dart';
import 'create_collection_dialog.dart';
import 'subtitle_cover_import_sheet.dart';

// 点击列表共鸣和合集列表item右边的三个点 弹出的框
class AudioEntryActionSheet extends ConsumerWidget {
  const AudioEntryActionSheet({
    super.key,
    required this.entry,
    this.collectionId,
  });

  final AudioEntry entry;
  final int? collectionId;

  static Future<void> show(
    BuildContext context, {
    required AudioEntry entry,
    int? collectionId,
  }) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet(
      context: context,
      backgroundColor: tokens.sheetBackground,// 当前弹框页面的背景
      builder:
          (_) =>
              AudioEntryActionSheet(entry: entry, collectionId: collectionId),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isInCollection = collectionId != null;
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Text(
                    isInCollection ? '歌单：' : '歌曲：',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Color(0xFF79747E),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Color(0xFF49454F),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 0),
              child: Divider(height: 1, thickness: 0.5, color: Color(0x44FFFFFF)),
            ),
            _ActionItem(
              svgPath: AppIcons.exportIcon,
              label: '导出',
              semanticsIdentifier: 'resonance.audio.action.export',
              tokens: tokens,
              onTap: () {
                final repo = ref.read(resonanceRepositoryProvider);
                final navigator = Navigator.of(context);
                final parentContext = navigator.context;
                navigator.pop();
                _showExportDialog(parentContext, repo);
              },
            ),
            _ActionItem(
              svgPath: AppIcons.importIcon,
              label: '导入字幕/封面/台本',
              semanticsIdentifier: 'resonance.audio.action.import-resource',
              tokens: tokens,
              onTap: () {
                Navigator.of(context).pop();
                SubtitleCoverImportSheet.show(
                  context,
                  entry: entry,
                  allowCoverImport: true,
                );
              },
            ),
            _ActionItem(
              svgPath: AppIcons.rename,
              label: '重命名',
              semanticsIdentifier: 'resonance.audio.action.rename',
              tokens: tokens,
              onTap: () {
                final repo = ref.read(resonanceRepositoryProvider);
                final navigator = Navigator.of(context);
                final parentContext = navigator.context;
                navigator.pop();
                _showRenameDialog(parentContext, repo);
              },
            ),
            _ActionItem(
              svgPath: AppIcons.box,
              label: '添加到合集',
              semanticsIdentifier: 'resonance.audio.action.add-to-collection',
              tokens: tokens,
              onTap: () {
                Navigator.of(context).pop();
                _showAddToCollection(context);
              },
            ),
            _ActionItem(
              svgPath: AppIcons.add3,
              label: '添加到当前播放列表',
              semanticsIdentifier: 'resonance.audio.action.add-to-playlist',
              tokens: tokens,
              onTap: () {
                Navigator.of(context).pop();
                _addToPlaylist(ref);
              },
            ),
            if (!isInCollection)
              _ActionItem(
                svgPath: AppIcons.delete,
                label: '删除音频',
                semanticsIdentifier: 'resonance.audio.action.delete',
                tokens: tokens,
                onTap: () {
                  final repo = ref.read(resonanceRepositoryProvider);
                  final playlistSvc = ref.read(playlistServiceProvider);
                  final playerNotifier = ref.read(
                    playerStateNotifierProvider.notifier,
                  );
                  Navigator.of(context).pop();
                  _showDeleteDialog(
                    context,
                    repo: repo,
                    playlistSvc: playlistSvc,
                    playerNotifier: playerNotifier,
                  );
                },
              ),
            if (isInCollection)
              _ActionItem(
                svgPath: AppIcons.delete,
                label: '移除音频',
                semanticsIdentifier: 'resonance.audio.action.remove-from-collection',
                tokens: tokens,
                onTap: () {
                  final repo = ref.read(resonanceRepositoryProvider);
                  // 当前 context 属于底部操作面板；pop 后它会卸载。和导出、
                  // 重命名入口一致，先保存父 Navigator 的 context，再显示确认框。
                  final navigator = Navigator.of(context);
                  final parentContext = navigator.context;
                  navigator.pop();
                  _showRemoveFromCollectionDialog(parentContext, repo: repo);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showExportDialog(
    BuildContext outerContext,
    ResonanceRepository repo,
  ) async {
    final confirmed = await showOmaoConfirmDialog(
      outerContext,
      title: entry.title,
      message: '是否导出 ZIP 到本地\n字幕、封面、台本会一并打包',
      messageAlign: TextAlign.center,
    );
    if (confirmed == true && outerContext.mounted) {
      _doExportWithRepo(outerContext, repo);
    }
  }

  Future<void> _doExportWithRepo(
    BuildContext context,
    ResonanceRepository repo,
  ) async {
    final progressNotifier = ValueNotifier<(int, int)>((0, 0));
    var dialogPopped = false;

    void popDialog() {
      if (dialogPopped || !context.mounted) return;
      dialogPopped = true;
      Navigator.of(context).pop();
    }

    const progressTitle = '正在打包导出...';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(progressTitle, TextDirection.ltr);
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => OmaoDialogFrame(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(38, 38, 38, 38),
                child: ValueListenableBuilder<(int, int)>(
                  valueListenable: progressNotifier,
                  builder: (_, progress, __) {
                    final current = progress.$1;
                    final total = progress.$2;
                    final ratio = total > 0 ? current / total : 0.0;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          header: true,
                          label: progressTitle,
                          child: const ExcludeSemantics(
                            child: Text(
                              progressTitle,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF262333),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ExcludeSemantics(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: total > 0 ? ratio : null,
                              minHeight: 4,
                              backgroundColor: const Color(0xFFE7E0F1),
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                Color(0xFF6A53A7),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          label:
                              total > 0
                                  ? '导出进度 $current / $total'
                                  : '准备中',
                          child: ExcludeSemantics(
                            child: Text(
                              total > 0 ? '$current / $total' : '准备中...',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF797979),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
    );

    try {
      final exportService = ExportService(repo);
      // Wait for the dialog to render before the synchronous ZIP encoder
      // blocks the main thread.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final exportPath = await exportService.exportEntry(
        entry,
        onProgress: (current, total) {
          progressNotifier.value = (current, total);
        },
      );
      popDialog();
      if (!context.mounted) return;
      if (exportPath != null) {
        showExportSuccessDialog(context, exportPath);
      }
    } catch (e) {
      popDialog();
      if (!context.mounted) return;
      OmaoToast.show(context, '导出失败: $e', isSuccess: false);
    } finally {
      Future.microtask(progressNotifier.dispose);
    }
  }

  static void showExportSuccessDialog(BuildContext context, String exportPath) {
    final dirPath = p.dirname(exportPath);
    final fileName = p.basename(exportPath);
    const title = '导出成功';

    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(title, TextDirection.ltr);
    });

    showDialog(
      context: context,
      builder:
          (ctx) => OmaoDialogFrame(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(38, 38, 38, 38),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ExcludeSemantics(
                    child: Icon(
                      Icons.check_circle_outline,
                      color: Color(0xFF6A53A7),
                      size: 48,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    header: true,
                    label: title,
                    child: const ExcludeSemantics(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    fileName,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dirPath,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF79747E),
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OmaoDialogActionButton(
                          label: '知道了',
                          semanticsIdentifier:
                              'resonance.export-success.dismiss',
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OmaoDialogActionButton(
                          label: '打开文件夹',
                          filled: true,
                          semanticsIdentifier:
                              'resonance.export-success.open-folder',
                          onTap: () {
                            Navigator.of(ctx).pop();
                            openFolder(dirPath);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
    );
  }

  static Future<void> openFolder(String dirPath) async {
    if (Platform.isAndroid) {
      // Android: use ACTION_VIEW with the directory via content provider
      final uri = Uri.parse(
        'content://com.android.externalstorage.documents/document/primary:${Uri.encodeComponent(dirPath.replaceFirst('/storage/emulated/0/', ''))}',
      );
      try {
        await launchUrl(uri);
      } catch (_) {
        // Fallback: open the system file manager root
        try {
          await launchUrl(
            Uri.parse(
              'content://com.android.externalstorage.documents/root/primary',
            ),
            mode: LaunchMode.externalApplication,
          );
        } catch (_) {}
      }
    } else if (Platform.isIOS) {
      // iOS: files app — no direct folder open, but try shareddocuments
      try {
        await launchUrl(
          Uri.parse('shareddocuments://'),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {}
    }
  }

  void _showRenameDialog(BuildContext context, ResonanceRepository repo) {
    _renameEntry(context, repo);
  }

  void _showAddToCollection(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder:
          (_) => DraggableScrollableSheet(
            initialChildSize: 0.6,
            minChildSize: 0.4,
            maxChildSize: 0.9,
            expand: false,
            builder:
                (context, scrollController) => CollectionPickerDialog(
                  entryIds: [entry.id],
                  scrollController: scrollController,
                ),
          ),
    );
  }

  void _addToPlaylist(WidgetRef ref) {
    ref.read(playerStateNotifierProvider.notifier).addToCurrentPlaylist(entry);
  }

  void _showDeleteDialog(
    BuildContext context, {
    required ResonanceRepository repo,
    required PlaylistService playlistSvc,
    required PlayerStateNotifier playerNotifier,
  }) async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '删除音频',
      message: '确定要删除该音频吗？此操作不可撤销。',
      confirmLabel: '删除',
    );
    if (confirmed != true) {
      return;
    }
    try {
      // 删除前先把当前播放列表里的条目摘掉，避免残留引用。
      final playlist = playlistSvc.currentPlaylist;
      final playlistItem =
          playlist.items.where((item) => item.entry.id == entry.id).firstOrNull;
      if (playlistItem != null) {
        await playerNotifier.removeFromPlaylist(playlistItem.uid);
      }
      await repo.deleteEntryCompletely(entry.id);
    } catch (e) {
      if (context.mounted) {
        OmaoToast.show(context, '删除失败: $e', isSuccess: false);
      }
    }
  }

  void _showRemoveFromCollectionDialog(
    BuildContext context, {
    required ResonanceRepository repo,
  }) async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '移除音频',
      message: '确定要从合集中移除该音频吗？',
      confirmLabel: '移除',
    );
    if (confirmed == true) {
      await repo.removeEntryFromCollection(entry.id, collectionId!);
    }
  }

  Future<void> _renameEntry(
    BuildContext context,
    ResonanceRepository repo,
  ) async {
    final newTitle = await CreateCollectionDialog.show(
      context,
      initialValue: entry.title,
      title: '重命名',
      hintText: '请输入新名称',
    );
    if (newTitle == null || newTitle.isEmpty || newTitle == entry.title) {
      return;
    }

    var resolvedTitle = newTitle;
    // 音频重命名沿用合集的去重策略，避免出现同名条目。
    final existingTitles = await repo.getAllEntryTitles();
    final otherTitles =
        existingTitles.where((title) => title != entry.title).toSet();
    if (otherTitles.contains(resolvedTitle)) {
      final base = resolvedTitle;
      var suffix = 1;
      while (otherTitles.contains('$base$suffix')) {
        suffix++;
      }
      resolvedTitle = '$base$suffix';
    }

    await repo.updateEntry(entry.copyWith(title: resolvedTitle));
  }
}

class _ActionItem extends StatelessWidget {
  const _ActionItem({
    this.svgPath,
    required this.label,
    required this.tokens,
    required this.onTap,
    this.semanticsIdentifier,
  });

  final String? svgPath;
  final String label;
  final PlayerAppearanceTokens tokens;
  final VoidCallback onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: ListTile(
          leading:
              svgPath != null
                  ? AppIcons.icon(
                    svgPath!,
                    size: 24,
                    color: tokens.sheetActionIconColor,
                  )
                  : null,
          title: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              color: tokens.sheetPrimaryText,
            ),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
