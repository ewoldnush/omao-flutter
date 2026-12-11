import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../providers/story_providers.dart';
import 'story_bridge_service.dart';
import 'story_control_lease_coordinator.dart';

/// App-lifetime owner of Unity → Flutter story messages.
///
/// [UnityBridge.messages] is a broadcast stream and cannot replay ready events
/// to a late subscriber. Creating this coordinator from [OmaoApp] guarantees
/// the story handler is registered before a route or Unity Activity needs it.
class StoryUnitySyncCoordinator {
  StoryUnitySyncCoordinator({
    required UnityBridge unityBridge,
    required StoryBridgeService? storyBridgeService,
    required StoryControlLeaseCoordinator storyControlLeaseCoordinator,
    StoryUnityDeviceBridge? unityDeviceBridge,
    required SessionLifecycle sessionLifecycle,
    required StoryUnityPendingMessageBuffer pendingBuffer,
    this.onRequestExit,
  }) : _storyBridgeService = storyBridgeService,
       _storyControlLeaseCoordinator = storyControlLeaseCoordinator,
       _unityDeviceBridge = unityDeviceBridge,
       _sessionLifecycle = sessionLifecycle,
       _pendingBuffer = pendingBuffer,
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
    unawaited(_flushPendingMessages());
  }

  static var _nextInstanceId = 0;

  final int instanceId;
  final StoryBridgeService? _storyBridgeService;
  final StoryControlLeaseCoordinator _storyControlLeaseCoordinator;
  final StoryUnityDeviceBridge? _unityDeviceBridge;
  final SessionLifecycle _sessionLifecycle;
  final StoryUnityPendingMessageBuffer _pendingBuffer;
  final VoidCallback? onRequestExit;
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

    if (message.type == UnityToFlutterMessages.unityReady) {
      final service = _storyBridgeService;
      if (service == null) {
        _pendingBuffer.enqueueUnityReady();
        return;
      }
      await service.handleUnityMessage(message);
      return;
    }

    if (message.type == UnityToFlutterMessages.requestExit) {
      final service = _storyBridgeService;
      final lease = _storyControlLeaseCoordinator.currentLease;
      if (lease != null) {
        _unityDeviceBridge?.endVisit(
          UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration,
            token: lease.token,
          ),
        );
      }
      AppLogger().info(
        '[StorySync] requestExit dispatch instance=$instanceId '
        'hasService=${service != null} '
        'session=${snapshot.status.name} generation=${snapshot.generation}',
      );
      // The coordinator clears the durable lease before invoking the
      // underlying BLE hand-off. That hand-off can still fail, but a native
      // requestExit means Flutter is already becoming visible; do not leave
      // the old service/session or route stranded because of that failure.
      try {
        if (lease != null) {
          await _storyControlLeaseCoordinator.release(
            lease.token,
            reason: 'unity-request-exit',
          );
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          '[StorySync] requestExit control release failed '
          'instance=$instanceId',
          error: error,
          stackTrace: stackTrace,
        );
      }
      try {
        if (service != null) {
          await service.exitScene(
            notifyUnity: false,
            releaseStoryControl: false,
            canFinishExit: () => _storyControlLeaseCoordinator.currentLease == null,
          );
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          '[StorySync] requestExit service cleanup failed '
          'instance=$instanceId',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        if (!_disposed && _storyControlLeaseCoordinator.currentLease == null) {
          onRequestExit?.call();
        }
      }
      return;
    }

    if (_isAccountProgressMessage(message)) {
      if (!snapshot.isActive) {
        if (snapshot.status == SessionStatus.anonymous &&
            snapshot.generation == 0) {
          _pendingBuffer.enqueueProgress(message);
        } else {
          AppLogger().warning(
            '[StorySync] ignore stale account progress request '
            'type=${message.type} instance=$instanceId '
            'session=${snapshot.status.name}',
          );
        }
        return;
      }
      _pendingBuffer.enqueueProgress(message);
      await _flushPendingMessages();
      return;
    }

    if (!snapshot.isActive) {
      AppLogger().warning(
        '[StorySync] ignore account-scoped Unity message before session '
        'type=${message.type} instance=$instanceId '
        'session=${snapshot.status.name}',
      );
      return;
    }

    final service = _storyBridgeService;
    if (service == null) {
      AppLogger().warning(
        '[StorySync] ignore Unity message while user storage is unavailable '
        'type=${message.type} instance=$instanceId',
      );
      return;
    }
    await service.handleUnityMessage(message);
  }

  void _handleSessionSnapshot(SessionSnapshot snapshot) {
    if (_disposed) return;
    if (snapshot.status == SessionStatus.active) {
      unawaited(_flushPendingMessages());
      return;
    }
    if (snapshot.status == SessionStatus.terminating) {
      _pendingBuffer.clearAccountProgress();
    }
    _storyBridgeService?.invalidateUserProgressPublishing(
      reason: 'session-${snapshot.status.name}-g${snapshot.generation}',
    );
  }

  bool _isAccountProgressMessage(UnityMessage message) {
    return message.type == UnityToFlutterMessages.configReady ||
        message.type == UnityToFlutterMessages.requestUserProgress;
  }

  Future<void> _flushPendingMessages() async {
    if (_disposed || !_pendingBuffer.tryStartDraining()) return;
    try {
      while (!_disposed) {
        final message = _pendingBuffer.peek();
        if (message == null) return;
        final service = _storyBridgeService;
        final snapshot = _sessionLifecycle.snapshot;
        final canHandle =
            service != null &&
            (message.type == UnityToFlutterMessages.unityReady ||
                snapshot.isActive);
        if (!canHandle) return;
        final handled = await service.handleUnityMessage(message);
        if (!handled) return;
        _pendingBuffer.complete(message);
      }
    } finally {
      _pendingBuffer.finishDraining();
    }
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
    storyControlLeaseCoordinator: ref.read(
      storyControlLeaseCoordinatorProvider,
    ),
    unityDeviceBridge: ref.read(storyUnityDeviceBridgeProvider),
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
    pendingBuffer: ref.watch(storyUnityPendingMessageBufferProvider),
    onRequestExit: () {
      ref.read(storyUnityExitRequestProvider.notifier).state++;
    },
  );
  ref.onDispose(() {
    unawaited(coordinator.dispose());
  });
  return coordinator;
});

/// Monotonic event token used by the active story route to react to a Unity
/// requestExit without subscribing to the Unity broadcast stream itself.
final storyUnityExitRequestProvider = StateProvider<int>((ref) => 0);

/// Survives coordinator recreation while user storage changes state.
class StoryUnityPendingMessageBuffer {
  UnityMessage? _unityReady;
  UnityMessage? _configReady;
  UnityMessage? _progressRequest;
  var _draining = false;

  void enqueueUnityReady() =>
      _unityReady ??= const UnityMessage(
        type: UnityToFlutterMessages.unityReady,
      );

  void enqueueProgress(UnityMessage message) {
    if (message.type == UnityToFlutterMessages.configReady) {
      _configReady ??= message;
    } else if (message.type == UnityToFlutterMessages.requestUserProgress) {
      _progressRequest = message;
    }
  }

  UnityMessage? peek() => _unityReady ?? _configReady ?? _progressRequest;

  void complete(UnityMessage message) {
    if (identical(message, _unityReady)) _unityReady = null;
    if (identical(message, _configReady)) _configReady = null;
    if (identical(message, _progressRequest)) _progressRequest = null;
  }

  void clearAccountProgress() {
    _configReady = null;
    _progressRequest = null;
  }

  bool tryStartDraining() {
    if (_draining) return false;
    _draining = true;
    return true;
  }

  void finishDraining() => _draining = false;
}

final storyUnityPendingMessageBufferProvider =
    Provider<StoryUnityPendingMessageBuffer>(
      (ref) => StoryUnityPendingMessageBuffer(),
    );
