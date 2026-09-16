import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/audio_collection.dart';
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
                    Navigator.of(context).pop();
                    CollectionOperations.pickAndReplaceCover(
                      container: container,
                      overlay: overlay,
                      collection: collection,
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
}

class _CollectionActionAssets {
  const _CollectionActionAssets._();

  static const edit = 'assets/figma/合集页icon/编辑.png';
  static const delete = 'assets/figma/合集页icon/trash.png';
  static const changeCover = 'assets/figma/合集页icon/导入.png';
}
