import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../auth/application/providers/auth_providers.dart';
import '../../domain/models/story_catalog.dart';
import '../providers/story_providers.dart';

part 'story_account_sync.g.dart';

/// 登录态切换时触发剧情跨设备同步：
///   1. 把 outbox 里失败的检查点上报刷出去
///   2. 拉取目录中所有剧情的服务端状态，覆盖本地检查点 + 派生 isCompleted
///
/// 订阅在 [OmaoApp] 顶层完成（`ref.watch`），与 sessionHeartbeat 同样常驻。
@Riverpod(keepAlive: true)
class StoryAccountSync extends _$StoryAccountSync {
  String? _lastSyncedUserId;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final user = authState.valueOrNull;
    final userId = user?.id.trim();
    final userStorageState = ref.watch(userStorageNotifierProvider);

    if (userId == null ||
        userId.isEmpty ||
        userStorageState.valueOrNull == null) {
      _lastSyncedUserId = null;
      return;
    }

    if (_lastSyncedUserId == userId) return;
    _lastSyncedUserId = userId;

    final repository = ref.read(storyRepositoryProvider);
    unawaited(
      Future<void>(() async {
        try {
          await repository.flushPendingCheckpointUploads();
        } catch (error, stackTrace) {
          AppLogger().warning('[StoryAccountSync] flush failed: $error');
          AppLogger().debug('[StoryAccountSync] flush stackTrace: $stackTrace');
        }
        try {
          await repository.pullAllStoryProgressFromServer();
          for (final entry in StoryCatalog.entries) {
            await repository.syncStoryProgressFromServer(entry.storyId);
          }
        } catch (error, stackTrace) {
          AppLogger().warning('[StoryAccountSync] pull failed: $error');
          AppLogger().debug('[StoryAccountSync] pull stackTrace: $stackTrace');
        }
      }),
    );
  }
}
