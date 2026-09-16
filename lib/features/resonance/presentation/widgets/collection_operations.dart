import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';

import '../../../../core/storage/file_manager.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/collection_providers.dart';
import '../../domain/models/audio_collection.dart';
import 'create_collection_dialog.dart';

/// Shared UI coordination for collection operations that have more than one
/// entry point. Persistence remains in [CollectionService].
class CollectionOperations {
  const CollectionOperations._();

  static Future<bool> rename(
    BuildContext context,
    ProviderContainer container,
    AudioCollection collection,
  ) async {
    final newTitle = await CreateCollectionDialog.show(
      context,
      initialValue: collection.title,
      title: '修改合集名称',
      hintText: '请输入合集名称',
    );
    if (newTitle == null || newTitle.isEmpty || newTitle == collection.title) {
      return false;
    }

    try {
      await container
          .read(collectionServiceProvider)
          .renameCollection(collection, newTitle);
      container.invalidate(collectionsProvider);
      return true;
    } catch (error) {
      if (context.mounted) {
        OmaoToast.show(context, '重命名失败: $error', isSuccess: false);
      }
      return false;
    }
  }

  static Future<bool> confirmAndDelete(
    BuildContext context,
    ProviderContainer container,
    AudioCollection collection,
  ) async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '删除合集',
      message: '确定要删除该合集吗？音频文件不会被删除。',
      confirmLabel: '删除',
    );
    if (confirmed != true) return false;

    try {
      await container
          .read(collectionServiceProvider)
          .deleteCollection(collection.id);
      container.invalidate(collectionsProvider);
      return true;
    } catch (error) {
      if (context.mounted) {
        OmaoToast.show(context, '删除失败: $error', isSuccess: false);
      }
      return false;
    }
  }

  /// Opens the platform image picker and replaces [collection]'s persisted
  /// cover. Both the collection-list action sheet and the detail header use
  /// this method so their storage, refresh, and error behavior cannot drift.
  static Future<void> pickAndReplaceCover({
    required ProviderContainer container,
    required OverlayState overlay,
    required AudioCollection collection,
  }) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    if (result == null || result.files.isEmpty) return;

    final pickedPath = result.files.first.path;
    if (pickedPath == null) return;

    try {
      await container
          .read(collectionServiceProvider)
          .replaceCollectionCover(
            collection,
            sourcePath: pickedPath,
            importDirectory:
                container.read(fileManagerProvider).getImportDirectory(),
          );
      container.invalidate(collectionsProvider);
      TopBannerToast.showOnOverlay(overlay, message: '封面已更新');
    } catch (error) {
      TopBannerToast.showOnOverlay(
        overlay,
        message: '更新失败: $error',
        isError: true,
      );
    }
  }
}
