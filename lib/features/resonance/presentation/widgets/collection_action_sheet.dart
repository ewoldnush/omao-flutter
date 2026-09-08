import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/storage/file_manager.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../application/providers/collection_providers.dart';
import '../../application/services/collection_service.dart';
import '../../domain/models/audio_collection.dart';
import 'create_collection_dialog.dart';
import '../../../../shared/widgets/top_banner_toast.dart';

class CollectionActionSheet extends ConsumerWidget {
  const CollectionActionSheet({super.key, required this.collection});

  final AudioCollection collection;

  static Future<void> show(
    BuildContext context, {
    required AudioCollection collection,
  }) {
    return showModalBottomSheet(
      context: context,
      builder: (_) => CollectionActionSheet(collection: collection),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Semantics(
              button: true,
              label: '重命名',
              identifier: 'resonance.collection-action.rename',
              child: ExcludeSemantics(
                child: ListTile(
                  leading: Image.asset(
                    _CollectionActionAssets.edit,
                    width: 24,
                    height: 24,
                    filterQuality: FilterQuality.high,
                  ),
                  title: const Text('重命名'),
                  onTap: () {
                    // bottom sheet 关闭后本 ConsumerWidget 会立即 dispose；异步
                    // 重命名完成时不能再使用它的 WidgetRef，提前保留容器即可。
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    final service = ref.read(collectionServiceProvider);
                    Navigator.of(context).pop();
                    _showRenameDialog(
                      context,
                      container: container,
                      service: service,
                    );
                  },
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '删除合集',
              identifier: 'resonance.collection-action.delete',
              child: ExcludeSemantics(
                child: ListTile(
                  leading: Image.asset(
                    _CollectionActionAssets.delete,
                    width: 24,
                    height: 24,
                    filterQuality: FilterQuality.high,
                  ),
                  title: const Text('删除合集'),
                  onTap: () {
                    // 同重命名：确认弹窗结束时 action sheet 已释放，刷新 provider
                    // 必须使用关闭前捕获的 ProviderContainer。
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    final service = ref.read(collectionServiceProvider);
                    Navigator.of(context).pop();
                    _showDeleteDialog(
                      context,
                      container: container,
                      service: service,
                    );
                  },
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '修改合集封面',
              identifier: 'resonance.collection-action.change-cover',
              child: ExcludeSemantics(
                child: ListTile(
                  leading: Image.asset(
                    _CollectionActionAssets.changeCover,
                    width: 24,
                    height: 24,
                    filterQuality: FilterQuality.high,
                  ),
                  title: const Text('修改合集封面'),
                  onTap: () {
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    final overlay = Overlay.of(context);
                    final fileManager = ref.read(fileManagerProvider);
                    final collectionService = ref.read(collectionServiceProvider);
                    Navigator.of(context).pop();
                    _pickCover(
                      container: container,
                      overlay: overlay,
                      fileManager: fileManager,
                      collectionService: collectionService,
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showRenameDialog(
    BuildContext context, {
    required ProviderContainer container,
    required CollectionService service,
  }) async {
    final newTitle = await CreateCollectionDialog.show(
      context,
      initialValue: collection.title,
      title: '修改合集名称',
      hintText: '请输入合集名称',
    );
    if (newTitle == null || newTitle.isEmpty || newTitle == collection.title) {
      return;
    }

    final uniqueTitle = await service.uniqueCollectionTitle(
      newTitle,
      excludeTitle: collection.title,
    );
    await service.updateCollection(collection.copyWith(title: uniqueTitle));
    container.invalidate(collectionsProvider);
  }

  void _showDeleteDialog(
    BuildContext context, {
    required ProviderContainer container,
    required CollectionService service,
  }) async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '删除合集',
      message: '确定要删除该合集吗？音频文件不会被删除。',
      confirmLabel: '删除',
    );
    if (confirmed != true) {
      return;
    }
    await service.deleteCollection(collection.id);
    container.invalidate(collectionsProvider);
  }

  Future<void> _pickCover({
    required ProviderContainer container,
    required OverlayState overlay,
    required FileManager fileManager,
    required CollectionService collectionService,
  }) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    if (result == null || result.files.isEmpty) return;
    final pickedPath = result.files.first.path;
    if (pickedPath == null) return;

    try {
      final importDir = fileManager.getImportDirectory();

      // Handle filename collisions
      final fileName = p.basename(pickedPath);
      var destPath = p.join(importDir, fileName);
      var counter = 1;
      while (await File(destPath).exists()) {
        final baseName = p.basenameWithoutExtension(fileName);
        final ext = p.extension(fileName);
        destPath = p.join(importDir, '$baseName($counter)$ext');
        counter++;
      }
      await File(pickedPath).copy(destPath);

      // Delete old cover file if exists
      if (collection.coverPath != null) {
        final oldFile = File(collection.coverPath!);
        if (await oldFile.exists()) {
          await oldFile.delete();
        }
      }

      await collectionService.updateCollection(
        collection.copyWith(coverPath: destPath),
      );
      container.invalidate(collectionsProvider);

      _showMessage(overlay, '封面已更新');
    } catch (e) {
      _showMessage(overlay, '更新失败: $e', isError: true);
    }
  }

  void _showMessage(OverlayState overlay, String text, {bool isError = false}) {
    TopBannerToast.showOnOverlay(overlay, message: text, isError: isError);
  }
}

class _CollectionActionAssets {
  const _CollectionActionAssets._();

  static const edit = 'assets/figma/合集页icon/编辑.png';
  static const delete = 'assets/figma/合集页icon/trash.png';
  static const changeCover = 'assets/figma/合集页icon/导入.png';
}
