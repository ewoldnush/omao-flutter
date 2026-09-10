import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/storage/file_manager.dart';
import '../../application/providers/collection_providers.dart';
import '../../application/services/collection_service.dart';
import '../../domain/models/audio_collection.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import 'collection_operations.dart';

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
                  onTap: () async {
                    // bottom sheet 关闭后本 ConsumerWidget 会立即 dispose；异步
                    // 操作完成时使用关闭前捕获的容器刷新 provider。
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    Navigator.of(context).pop();
                    await CollectionOperations.rename(
                      context,
                      container,
                      collection,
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
                  onTap: () async {
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    Navigator.of(context).pop();
                    await CollectionOperations.confirmAndDelete(
                      context,
                      container,
                      collection,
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
                    final collectionService = ref.read(
                      collectionServiceProvider,
                    );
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
      await collectionService.replaceCollectionCover(
        collection,
        sourcePath: pickedPath,
        importDirectory: fileManager.getImportDirectory(),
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
