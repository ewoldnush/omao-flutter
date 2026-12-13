import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_communication_coordinator.dart';
import '../../../../bridges/unity_device/unity_host_visit_lifecycle.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/platform/unity_ingress_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../providers/story_providers.dart';
import 'story_bridge_service.dart';
import 'story_control_lease_coordinator.dart';
import 'story_entry_coordinator.dart';

/// App-lifetime owner of Unity → Flutter story messages.
///
/// [UnityBridge.messages] is a broadcast stream and cannot replay ready events
/// to a late subscriber. Creating this coordinator from [OmaoApp] guarantees
/// the story handler is registered before a route or Unity Activity needs it.
class StoryUnitySyncCoordinator {
  StoryUnitySyncCoordinator({
    required UnityBridge unityBridge,
    required StoryBridgeService? storyBridgeService,
    StoryDataBindingRegistry? bindingRegistry,
    StoryBridgeSessionState? sessionState,
    required StoryControlLeaseCoordinator storyControlLeaseCoordinator,
    StoryUnityDeviceBridge? unityDeviceBridge,
    required SessionLifecycle sessionLifecycle,
    required StoryUnityPendingMessageBuffer pendingBuffer,
    this.onRequestExit,
    this.onVisitExit,
    this.hostVisitToken,
    this.requireExitEvidence = false,
  }) : _fixedService = storyBridgeService,
       _bindingRegistry = bindingRegistry,
       _sessionState = sessionState,
       _storyControlLeaseCoordinator = storyControlLeaseCoordinator,
       _unityDeviceBridge = unityDeviceBridge,
       _sessionLifecycle = sessionLifecycle,
       _pendingBuffer = pendingBuffer,
       instanceId = ++_nextInstanceId {
    AppLogger().info('[StorySync] coordinator created instance=$instanceId');
    _unitySubscription = unityBridge.storyIngress.listen(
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
    _contextGeneration = _sessionLifecycle.snapshot.generation;
    _contextVisit = _storyControlLeaseCoordinator.currentLease?.token;
    _detachVisit = _storyControlLeaseCoordinator.observeVisit(_handleVisit);
    _bindingSubscription = _bindingRegistry?.changes.listen((_) {
      if (!_disposed) unawaited(_flushPendingMessages());
    });
    unawaited(_flushPendingMessages());
  }

  static var _nextInstanceId = 0;

  final int instanceId;
  final StoryBridgeService? _fixedService;
  final StoryDataBindingRegistry? _bindingRegistry;
  final StoryBridgeSessionState? _sessionState;
  StoryBridgeService? get _storyBridgeService =>
      _bindingRegistry != null ? _bindingRegistry.current?.service : _fixedService;
  final StoryControlLeaseCoordinator _storyControlLeaseCoordinator;
  final StoryUnityDeviceBridge? _unityDeviceBridge;
  final SessionLifecycle _sessionLifecycle;
  final StoryUnityPendingMessageBuffer _pendingBuffer;
  final VoidCallback? onRequestExit;
  final void Function(StoryControlLease lease)? onVisitExit;
  final int? Function()? hostVisitToken;
  final bool requireExitEvidence;
  late final StreamSubscription<UnityIngressMessage> _unitySubscription;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  StreamSubscription<void>? _bindingSubscription;
  late final void Function() _detachVisit;
  late int _contextGeneration;
  int? _contextVisit;
  bool _configStarted = false;
  int _visitSerial = 0;
  var _disposed = false;

  Future<void> _handleUnityMessage(UnityIngressMessage ingress) async {
    if (_disposed) return;
    final message = ingress.message;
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
      final evidence = ingress.nativeEvidence;
      if (lease == null || lease.sessionGeneration != snapshot.generation ||
          (requireExitEvidence && (evidence == null || evidence.hostVisitToken != hostVisitToken?.call()))) {
        AppLogger().warning('[StorySync] reject requestExit without matching current host');
        return;
      }
      final exitSerial = _visitSerial + 1;
      final localExit = service
          ?.exitScene(notifyUnity: false, releaseStoryControl: false)
          .catchError((Object error, StackTrace stackTrace) {
            AppLogger().error(
              '[StorySync] requestExit service cleanup failed instance=$instanceId',
              error: error,
              stackTrace: stackTrace,
            );
          });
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
        await _storyControlLeaseCoordinator.release(
          lease.token,
          reason: 'unity-request-exit',
          sessionGeneration: lease.sessionGeneration,
        );
      } catch (error, stackTrace) {
        AppLogger().error(
          '[StorySync] requestExit control release failed '
          'instance=$instanceId',
          error: error,
          stackTrace: stackTrace,
        );
      }
      try {
        await localExit;
      } catch (error, stackTrace) {
        AppLogger().error(
          '[StorySync] requestExit service cleanup failed '
          'instance=$instanceId',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        if (!_disposed && _storyControlLeaseCoordinator.currentLease == null &&
            _sessionLifecycle.snapshot.generation == lease.sessionGeneration &&
            _visitSerial == exitSerial) {
          onVisitExit?.call(lease);
          onRequestExit?.call();
        }
      }
      return;
    }

    if (_isAccountProgressMessage(message)) {
      if (!snapshot.isActive) {
        if (snapshot.status == SessionStatus.anonymous &&
            snapshot.generation == 0) {
          _pendingBuffer.enqueueProgress(message, sceneRevision: _sessionState?.sceneRevision);
        } else {
          AppLogger().warning(
            '[StorySync] ignore stale account progress request '
            'type=${message.type} instance=$instanceId '
            'session=${snapshot.status.name}',
          );
        }
        return;
      }
      if (message.type == UnityToFlutterMessages.configReady && _configStarted) return;
      _pendingBuffer.enqueueProgress(message, sceneRevision: _sessionState?.sceneRevision);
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
      if (message.type == UnityToFlutterMessages.storyEntered) {
        _sessionState?.rememberUnityStory(message.data);
      }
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
    if (snapshot.generation != _contextGeneration) {
      final adoptInitialAnonymous = _contextGeneration == 0 && _contextVisit == null && snapshot.isActive;
      if (!adoptInitialAnonymous) {
        _pendingBuffer.clearAccountProgress();
      } else {
        _pendingBuffer.rebaseInitialAnonymous(_sessionState?.sceneRevision);
      }
      _contextGeneration = snapshot.generation;
      _configStarted = false;
    }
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

  void _handleVisit(StoryControlLease? lease) {
    final token = lease?.token;
    if (token == _contextVisit && (lease == null || lease.sessionGeneration == _contextGeneration)) return;
    _contextVisit = token;
    _visitSerial++;
    _pendingBuffer.clearAccountProgress();
    _configStarted = false;
  }

  bool _isAccountProgressMessage(UnityMessage message) {
    return message.type == UnityToFlutterMessages.configReady ||
        message.type == UnityToFlutterMessages.requestUserProgress;
  }

  /// A confirmed loss ends only the visit whose native identity was checked
  /// by the host lifecycle. Pause and temporary relay loss never call this.
  void handleRuntimeLost(UnityDeviceVisit visit) {
    if (_disposed) return;
    final lease = _storyControlLeaseCoordinator.currentLease;
    if (lease == null || lease.token != visit.token ||
        lease.sessionGeneration != visit.sessionGeneration) return;
    final exitSerial = _visitSerial + 1;
    void notifyIfReleased() {
      if (!_disposed && _storyControlLeaseCoordinator.currentLease == null &&
          _sessionLifecycle.snapshot.generation == lease.sessionGeneration && _visitSerial == exitSerial) {
        onVisitExit?.call(lease);
      }
    }
    unawaited(_storyControlLeaseCoordinator.release(lease.token,
      reason: 'unity-runtime-lost', sessionGeneration: lease.sessionGeneration).then((released) {
      if (released) notifyIfReleased();
    }, onError: (Object error, StackTrace stack) {
      AppLogger().error('[StorySync] runtime loss cleanup failed', error: error, stackTrace: stack);
      notifyIfReleased();
    }));
  }

  Future<void> _flushPendingMessages() async {
    if (_disposed || !_pendingBuffer.tryStartDraining()) return;
    try {
      while (!_disposed) {
        final currentSnapshot = _sessionLifecycle.snapshot;
        if (currentSnapshot.generation != _contextGeneration) {
          final adoptInitialAnonymous = _contextGeneration == 0 && _contextVisit == null && currentSnapshot.isActive;
          if (!adoptInitialAnonymous) {
            _pendingBuffer.clearAccountProgress();
          } else {
            _pendingBuffer.rebaseInitialAnonymous(_sessionState?.sceneRevision);
          }
          _contextGeneration = currentSnapshot.generation;
          _configStarted = false;
        }
        final message = _pendingBuffer.peek(sceneRevision: _sessionState?.sceneRevision);
        if (message == null) return;
        final service = _storyBridgeService;
        final snapshot = _sessionLifecycle.snapshot;
        final canHandle =
            service != null &&
            (message.type == UnityToFlutterMessages.unityReady ||
                snapshot.isActive);
        if (!canHandle) return;
        // Once dispatch begins, its effect may be unknown. A later binding
        // must not replay the request or complete a possibly partial pair.
        _pendingBuffer.complete(message);
        if (message.type == UnityToFlutterMessages.configReady) _configStarted = true;
        final handled = await service.handleUnityMessage(message);
        if (!handled) return;
      }
    } finally {
      _pendingBuffer.finishDraining();
      if (!_disposed && _storyBridgeService != null &&
          _pendingBuffer.peek(sceneRevision: _sessionState?.sceneRevision) != null &&
          (_sessionLifecycle.snapshot.isActive || _pendingBuffer.hasUnityReady)) {
        scheduleMicrotask(_flushPendingMessages);
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _detachVisit();
    AppLogger().info('[StorySync] coordinator disposed instance=$instanceId');
    await _unitySubscription.cancel();
    await _sessionSubscription.cancel();
    await _bindingSubscription?.cancel();
  }
}

/// The coordinator must be watched from [OmaoApp], rather than lazily from a
/// story screen, so it is ready before Unity emits its non-replayable signals.
final storyUnitySyncCoordinatorProvider = Provider<StoryUnitySyncCoordinator>((
  ref,
) {
  ref.read(storySceneFaultCoordinatorProvider);
  ref.read(storyEntryBindingPublisherProvider);
  final registry = ref.read(storyDataBindingRegistryProvider);
  final communication = ref.read(unityDeviceCommunicationProvider);
  final host = ref.read(unityHostVisitLifecycleProvider);
  final coordinator = StoryUnitySyncCoordinator(
    unityBridge: ref.read(unityBridgeProvider),
    storyBridgeService: null,
    bindingRegistry: registry,
    sessionState: ref.read(storyBridgeSessionStateProvider),
    storyControlLeaseCoordinator: ref.read(
      storyControlLeaseCoordinatorProvider,
    ),
    unityDeviceBridge: ref.read(storyUnityDeviceBridgeProvider),
    sessionLifecycle: ref.read(sessionLifecycleProvider),
    pendingBuffer: ref.read(storyUnityPendingMessageBufferProvider),
    hostVisitToken: () => communication.hostVisitToken,
    requireExitEvidence: true,
    onVisitExit: (lease) => ref.read(storyUnityVisitExitProvider.notifier).state =
        (sessionGeneration: lease.sessionGeneration, visitToken: lease.token),
  );
  host.setRuntimeLostObserver(coordinator.handleRuntimeLost);
  try {
    ref.read(storyEntryDataBindingProvider);
  } catch (error, stack) {
    registry.fail(error, stack);
  }
  ref.onDispose(() {
    host.setRuntimeLostObserver(null);
    unawaited(coordinator.dispose());
  });
  return coordinator;
});

/// Exit notification preserves the original account and visit identities.
final storyUnityVisitExitProvider = StateProvider<({int sessionGeneration, int visitToken})?>((ref) => null);

/// Survives coordinator recreation while user storage changes state.
class StoryUnityPendingMessageBuffer {
  UnityMessage? _unityReady;
  UnityMessage? _configReady;
  UnityMessage? _progressRequest;
  int? _configRevision;
  int? _progressRevision;
  var _draining = false;

  void enqueueUnityReady() =>
      _unityReady ??= const UnityMessage(
        type: UnityToFlutterMessages.unityReady,
      );

  void enqueueProgress(UnityMessage message, {int? sceneRevision}) {
    if (message.type == UnityToFlutterMessages.configReady) {
      if (_configReady == null) { _configReady = message; _configRevision = sceneRevision; }
    } else if (message.type == UnityToFlutterMessages.requestUserProgress) {
      _progressRequest = message;
      _progressRevision = sceneRevision;
    }
  }

  bool get hasUnityReady => _unityReady != null;
  void rebaseInitialAnonymous(int? sceneRevision) {
    if (_configReady != null) _configRevision = sceneRevision;
    if (_progressRequest != null) _progressRevision = sceneRevision;
  }
  UnityMessage? peek({int? sceneRevision}) {
    if (_configReady != null && _configRevision != sceneRevision) { _configReady = null; _configRevision = null; }
    if (_progressRequest != null && _progressRevision != sceneRevision) { _progressRequest = null; _progressRevision = null; }
    return _unityReady ?? _configReady ?? _progressRequest;
  }

  void complete(UnityMessage message) {
    if (identical(message, _unityReady)) _unityReady = null;
    if (identical(message, _configReady)) _configReady = null;
    if (identical(message, _progressRequest)) _progressRequest = null;
  }

  void clearAccountProgress() {
    _configReady = null;
    _progressRequest = null;
    _configRevision = null;
    _progressRevision = null;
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
