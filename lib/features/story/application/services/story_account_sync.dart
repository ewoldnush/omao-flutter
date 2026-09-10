import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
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
  StreamSubscription<SessionSnapshot>? _lifecycleSubscription;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final user = authState.valueOrNull;
    final userId = user?.id.trim();
    final userStorageState = ref.watch(userStorageNotifierProvider);
    final lifecycle = ref.watch(sessionLifecycleProvider);

    _lifecycleSubscription ??= lifecycle.changes.listen((snapshot) {
      if (snapshot.status == SessionStatus.terminating) {
        // In-flight repository I/O cannot be forcibly cancelled, but any
        // continuation is invalidated immediately when termination begins.
        _lastSyncedUserId = null;
        unawaited(_cancelPendingCheckpointUploads());
      }
    });
    ref.onDispose(() {
      _lifecycleSubscription?.cancel();
      _lifecycleSubscription = null;
    });

    if (userId == null ||
        userId.isEmpty ||
        userStorageState.valueOrNull == null ||
        !lifecycle.isActive ||
        lifecycle.snapshot.userId != userId) {
      _lastSyncedUserId = null;
      return;
    }

    if (_lastSyncedUserId == userId) return;
    _lastSyncedUserId = userId;
    final lease = lifecycle.requireActiveLease();

    final repository = ref.read(storyRepositoryProvider);
    unawaited(
      Future<void>(() async {
        final registration = ref
            .read(sessionTaskRegistryProvider)
            .register(lease, label: 'story-account-sync');
        try {
          try {
            await repository.flushPendingCheckpointUploads();
            if (!_isCurrentSession(lease)) return;
          } catch (error, stackTrace) {
            AppLogger().warning('[StoryAccountSync] flush failed: $error');
            AppLogger().debug(
              '[StoryAccountSync] flush stackTrace: $stackTrace',
            );
          }
          // A failed flush may complete after logout. Do not begin the pull
          // phase for the old account merely because the error was isolated.
          if (!_isCurrentSession(lease)) return;
          try {
            await repository.pullAllStoryProgressFromServer();
            if (!_isCurrentSession(lease)) return;
            for (final entry in StoryCatalog.entries) {
              await repository.syncStoryProgressFromServer(entry.storyId);
              if (!_isCurrentSession(lease)) return;
            }
          } catch (error, stackTrace) {
            AppLogger().warning('[StoryAccountSync] pull failed: $error');
            AppLogger().debug(
              '[StoryAccountSync] pull stackTrace: $stackTrace',
            );
          }
        } finally {
          registration.complete();
        }
      }),
    );
  }

  bool _isCurrentSession(SessionLease lease) => lease.isCurrent;

  Future<void> _cancelPendingCheckpointUploads() async {
    try {
      await ref.read(storyRepositoryProvider).cancelPendingCheckpointUploads();
    } catch (error, stackTrace) {
      // Cancellation is best effort. The session generation gate still blocks
      // any continuation even when a platform/network cancellation fails.
      AppLogger().warning('[StoryAccountSync] flush cancel failed: $error');
      AppLogger().debug(
        '[StoryAccountSync] flush cancel stackTrace: $stackTrace',
      );
    }
  }
}
