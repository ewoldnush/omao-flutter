import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../providers/story_providers.dart';
import 'story_bridge_service.dart';

/// App-lifetime owner of Unity → Flutter story messages.
///
/// [UnityBridge.messages] is a broadcast stream and cannot replay ready events
/// to a late subscriber. Creating this coordinator from [OmaoApp] guarantees
/// the story handler is registered before a route or Unity Activity needs it.
class StoryUnitySyncCoordinator {
  StoryUnitySyncCoordinator({
    required UnityBridge unityBridge,
    required StoryBridgeService? storyBridgeService,
    required SessionLifecycle sessionLifecycle,
  }) : _storyBridgeService = storyBridgeService,
       _sessionLifecycle = sessionLifecycle,
       instanceId = ++_nextInstanceId {
    AppLogger().info('[StorySync] coordinator created instance=$instanceId');
    _unitySubscription = unityBridge.messages.listen(
      _handleUnityMessage,
      onError: (Object error, StackTrace stackTrace) {
        AppLogger().error(
          '[StorySync] unity message stream error instance=$instanceId',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
    _sessionSubscription = _sessionLifecycle.changes.listen(
      _handleSessionSnapshot,
    );
  }

  static var _nextInstanceId = 0;

  final int instanceId;
  final StoryBridgeService? _storyBridgeService;
  final SessionLifecycle _sessionLifecycle;
  late final StreamSubscription<UnityMessage> _unitySubscription;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  var _disposed = false;

  Future<void> _handleUnityMessage(UnityMessage message) async {
    if (_disposed) return;
    final snapshot = _sessionLifecycle.snapshot;
    AppLogger().info(
      '[StorySync] inbound type=${message.type} instance=$instanceId '
      'session=${snapshot.status.name} generation=${snapshot.generation}',
    );

    if (!snapshot.isActive) {
      AppLogger().warning(
        '[StorySync] ignore Unity message before account session '
        'type=${message.type} instance=$instanceId '
        'session=${snapshot.status.name}',
      );
      return;
    }

    final service = _storyBridgeService;
    if (service == null) {
      AppLogger().warning(
        '[StorySync] defer Unity message while user storage is unavailable '
        'type=${message.type} instance=$instanceId',
      );
      return;
    }
    await service.handleUnityMessage(message);
  }

  void _handleSessionSnapshot(SessionSnapshot snapshot) {
    if (_disposed || snapshot.status == SessionStatus.active) return;
    _storyBridgeService?.invalidateUserProgressPublishing(
      reason: 'session-${snapshot.status.name}-g${snapshot.generation}',
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    AppLogger().info('[StorySync] coordinator disposed instance=$instanceId');
    await _unitySubscription.cancel();
    await _sessionSubscription.cancel();
  }
}

/// The coordinator must be watched from [OmaoApp], rather than lazily from a
/// story screen, so it is ready before Unity emits its non-replayable signals.
final storyUnitySyncCoordinatorProvider = Provider<StoryUnitySyncCoordinator>((
  ref,
) {
  // StoryBridgeService reaches appDatabaseProvider, whose UserStorage is
  // intentionally AsyncLoading until the account storage switch completes.
  // Watch storage here so this provider rebuilds synchronously with a stable
  // service instance; never capture Ref for use in an asynchronous callback.
  final userStorage = ref.watch(userStorageNotifierProvider);
  final storyBridgeService =
      userStorage.valueOrNull == null
          ? null
          : ref.watch(storyBridgeServiceProvider);
  final coordinator = StoryUnitySyncCoordinator(
    unityBridge: ref.watch(unityBridgeProvider),
    storyBridgeService: storyBridgeService,
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
  );
  ref.onDispose(() {
    unawaited(coordinator.dispose());
  });
  return coordinator;
});
