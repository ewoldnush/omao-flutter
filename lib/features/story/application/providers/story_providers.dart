import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_communication_coordinator.dart';
import '../../../../bridges/unity_device/unity_host_visit_lifecycle.dart';
import '../../../../bridges/unity_device/unity_preparation_lifecycle.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/repositories/story_repository.dart';
import '../../data/story_repository_impl.dart';
import '../../../../core/database/app_database.dart' hide StoryCheckpoint;
import '../../../../core/network/api_client.dart';
import '../../../../core/platform/native_bridge.dart';
import '../../../../core/platform/page_switcher.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/platform/unity_surface_visibility.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../services/story_bridge_service.dart';
import '../services/story_control_lease_coordinator.dart';
import '../services/story_device_signal_output.dart';

part 'story_providers.g.dart';

final storyDeviceSignalOutputProvider = Provider<StoryDeviceSignalOutput>((
  ref,
) {
  final output = StoryDeviceSignalOutput();
  ref.onDispose(() => unawaited(output.deactivate()));
  return output;
});

/// Read-only Story projection of its user intent plus Device's exact output
/// fact. Unity/UI can display it, but only the lease coordinator may request.
enum StoryControlStatus {
  idle,
  requesting,
  granted,
  preempted,
  rejected,
  unavailable,
}

class StoryControlState {
  const StoryControlState({
    this.target,
    this.grantId,
    this.status = StoryControlStatus.idle,
    this.rejectionReason,
  });

  final DeviceSignalControlTarget? target;
  final DeviceOutputGrantId? grantId;
  final StoryControlStatus status;
  final DeviceOutputRejectionReason? rejectionReason;

  bool get isAuthorized =>
      status == StoryControlStatus.granted && grantId != null;
}

final storyControlStateProvider = StateProvider<StoryControlState>(
  (_) => const StoryControlState(),
);

/// Story's current target policy.
///
/// Unity has no device picker, therefore Story is available only when exactly
/// one Device Runtime target is ready for output. The policy is centralized so
/// acquisition and Unity's connection presentation cannot independently pick
/// or fall back to different devices.
final storyOutputTargetProvider = Provider<DeviceTargetAvailability>((ref) {
  final ready =
      ref.watch(deviceConnectionRuntimeCatalogProvider).readyOutputDevices;
  if (ready.length != 1) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    );
  }
  return ref.watch(deviceTargetProvider(ready.single.logicalDeviceId));
});

/// App-lifetime owner of the Story BLE control lease.
///
/// This provider deliberately does not watch user storage, repositories, or
/// route state. Those scopes can rebuild while Unity remains alive in the
/// background, whereas the control lease must retain its identity until the
/// application/session lifecycle explicitly releases it.
final storyControlLeaseCoordinatorProvider =
    Provider<StoryControlLeaseCoordinator>((ref) {
      final actions = ref.read(deviceControlActionsProvider);
      final output = ref.read(storyDeviceSignalOutputProvider);
      final stateNotifier = ref.read(storyControlStateProvider.notifier);
      final deviceBridge = ref.read(storyUnityDeviceBridgeProvider);
      final cutover = ref.read(unityDeviceIngressCutoverProvider);
      final host = cutover ? ref.read(unityHostVisitLifecycleProvider) : null;
      if (cutover) ref.read(unityPreparationLifecycleProvider);
      DeviceOutputGrant? grant;
      DeviceOutputRequest? request;
      StreamSubscription<DeviceOutputControlState>? stateSubscription;
      var requestGeneration = 0;

      Future<void> stopObserving() async {
        final subscription = stateSubscription;
        stateSubscription = null;
        if (subscription != null) await subscription.cancel();
      }

      void observe(DeviceOutputGrant issued) {
        unawaited(stopObserving());
        stateNotifier.state = StoryControlState(
          target: issued.target,
          grantId: issued.id,
          status: StoryControlStatus.granted,
        );
        stateSubscription = actions
            .watchOutputState(
              logicalDeviceId: issued.target.logicalDeviceId,
              connectionSessionId: issued.target.connectionSessionId,
            )
            .listen((deviceState) {
              // An old subscription can deliver while cancellation is being
              // drained. Its state is relevant only to the grant it began
              // observing, never to a later Story visit/grant.
              if (!identical(grant?.id, issued.id)) return;
              stateNotifier.state = StoryControlState(
                target: issued.target,
                grantId: issued.id,
                status:
                    deviceState.isActive(issued)
                        ? StoryControlStatus.granted
                        : deviceState.status ==
                            DeviceOutputControlStatus.unavailable
                        ? StoryControlStatus.unavailable
                        : StoryControlStatus.preempted,
              );
              final held = grant;
              if (held == null || deviceState.isActive(held)) return;
              grant = null;
              AppLogger().warning(
                '[StoryOutput] Device revoked grant '
                'target=${held.target.key} state=${deviceState.status.name}',
              );
              unawaited(output.deactivate());
            });
      }

      final coordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: ref.read(sessionLifecycleProvider),
        onLeaseRegistered: (lease) {
          final visit = UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration, token: lease.token,
          );
          if (!deviceBridge.beginVisit(visit)) throw StateError('Story visit is no longer current');
          if (host != null && !host.begin(visit)) throw StateError('Unity host entry is no longer current');
        },
        onLeaseReleased: (lease) {
          final visit = UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration, token: lease.token,
          );
          deviceBridge.endVisit(visit);
          host?.end(visit);
        },
        enterStoryControl: () async {
          if (cutover) return;
          final availability = ref.read(storyOutputTargetProvider);
          if (availability is! DeviceTargetAvailable) return;
          final generation = ++requestGeneration;
          final previousRequest = request;
          if (previousRequest != null) {
            unawaited(previousRequest.cancel().then<void>((_) {}, onError: (Object error, StackTrace stack) {
              AppLogger().error('[StoryOutput] request cancellation failed', error: error, stackTrace: stack);
            }));
          }
          final target = availability.target;
          stateNotifier.state = StoryControlState(
            target: target,
            status: StoryControlStatus.requesting,
          );
          final nextRequest = actions.requestOutput(
            logicalDeviceId: target.logicalDeviceId,
            connectionSessionId: target.connectionSessionId,
            owner: DeviceOutputOwner.story,
            requestId: 'story-${identityHashCode(output)}-$generation',
          );
          request = nextRequest;
          final result = await nextRequest.result;
          if (generation != requestGeneration) {
            if (result case DeviceOutputGranted(grant: final issued)) {
              await actions.releaseOutput(issued);
            }
            return;
          }
          if (result case DeviceOutputGranted(grant: final issued)) {
            // Do not leave a superseded grant reachable by Unity callbacks.
            final previous = grant;
            grant = issued;
            output.activate(issued);
            observe(issued);
            if (previous != null) await actions.releaseOutput(previous);
          } else {
            stateNotifier.state = StoryControlState(
              target: target,
              status:
                  result is DeviceOutputRejected &&
                          result.reason ==
                              DeviceOutputRejectionReason.targetUnavailable
                      ? StoryControlStatus.unavailable
                      : StoryControlStatus.rejected,
              rejectionReason:
                  result is DeviceOutputRejected ? result.reason : null,
            );
          }
        },
        exitStoryControl: () {
          if (cutover) return Future<void>.value();
          requestGeneration++;
          final pending = request;
          request = null;
          final subscription = stateSubscription;
          stateSubscription = null;
          final held = grant;
          grant = null;
          stateNotifier.state = const StoryControlState();
          final tasks = <Future<void>>[
            if (pending != null) Future<void>.sync(() async { await pending.cancel(); }),
            if (subscription != null) Future<void>.sync(subscription.cancel),
            Future<void>.sync(output.deactivate),
            if (held != null) Future<void>.sync(() => actions.releaseOutput(held)),
          ];
          return Future.wait(tasks).then<void>((_) {});
        },
      );
      ref.onDispose(() {
        unawaited(stopObserving());
        unawaited(coordinator.dispose());
      });
      return coordinator;
    });

@riverpod
StoryRepository storyRepository(Ref ref) {
  final db = ref.watch(appDatabaseProvider);
  final apiClient = ref.watch(apiClientProvider);
  return StoryRepositoryImpl(db.storyDao, apiClient);
}

@riverpod
Future<StoryProgress?> storyProgress(
  Ref ref, {
  required String characterId,
  required String storyId,
}) async {
  return ref.watch(storyRepositoryProvider).getProgress(characterId, storyId);
}

@riverpod
Future<List<StoryCheckpoint>> storyCheckpoints(
  Ref ref, {
  required String storyId,
}) async {
  return ref.watch(storyRepositoryProvider).getCheckpoints(storyId);
}

@Riverpod(keepAlive: true)
StoryBridgeService storyBridgeService(Ref ref) {
  final unityBridge = ref.watch(unityBridgeProvider);
  final storyRepository = ref.watch(storyRepositoryProvider);
  final storyOutput = ref.read(storyDeviceSignalOutputProvider);
  final deviceBridge = ref.read(storyUnityDeviceBridgeProvider);
  final leaseCoordinator = ref.read(storyControlLeaseCoordinatorProvider);
  final cutover = ref.read(unityDeviceIngressCutoverProvider);
  final host = cutover ? ref.read(unityHostVisitLifecycleProvider) : null;
  final nativeBridge = NativeBridge();
  final pageSwitcher = PageSwitcher(nativeBridge);
  // StoryBridgeService 会跨越 Unity 切换与认证/设备校验等异步边界存活。
  // 这些边界可能使本 provider 的依赖失效；回调中再使用 [ref] 会触发
  // Riverpod 的 `_didChangeDependency` 断言。因此在构建时捕获需要写入的
  // notifier，后续长生命周期回调不得再读取本 provider 的 ref。
  final unitySurfaceVisibility = ref.read(unitySurfaceVisibleProvider.notifier);
  final playerStateNotifier = ref.read(playerStateNotifierProvider.notifier);

  late final StoryBridgeService service;

  DeviceRuntimeSnapshot? currentReadyDevice() {
    final availability = ref.read(storyOutputTargetProvider);
    if (availability case DeviceTargetAvailable(:final target)) {
      return ref
          .read(deviceConnectionRuntimeCatalogProvider)
          .deviceOf(target.logicalDeviceId);
    }
    return null;
  }

  Future<void> syncBluetoothUiForUnity({String reason = 'unknown'}) async {
    if (cutover) return;
    final device = currentReadyDevice();
    final connected = device != null;
    final deviceModel = device?.displayName;
    AppLogger().info(
      '[BT-Sync] syncBluetoothUiForUnity reason=$reason '
      'visit=${service.unityVisitCount} flutterBluetoothEnabled=${service.bluetoothEnabled} '
      'connected=$connected deviceModel=$deviceModel '
      'ts=${DateTime.now().toIso8601String()}',
    );
    await service.syncBluetoothState(
      connected: connected,
      deviceModel: deviceModel,
    );
    await service.publishBluetoothUiStateToUnity();
  }

  Future<bool> ensureBleReadyForUnity() async {
    // Unity may recover only inside the current in-memory user-authorized BLE
    // session. A persisted binding alone must never create a connection.
    return currentReadyDevice() != null;
  }

  // 同一次 Unity 会话内只做一次连接准备：showUnity 与 onAfterUnityShown 都会
  // 调用本方法，重复连接会放大订阅泄漏与重连 churn。仅成功结果参与去重，失败
  // 仍允许重试（Unity 可能稍后才就绪）。
  int? bleReadyPreparedVisit;
  int? bleReadyPreparingVisit;
  int? bluetoothResetVisit;
  Future<bool>? bleReadyInFlight;
  var lastBleReady = false;

  Future<void> prepareBluetoothForUnity({String reason = 'unknown'}) async {
    if (cutover) return;
    final visit = service.unityVisitCount;
    if (bluetoothResetVisit != visit) {
      service.resetBluetoothForwardingForUnity();
      bluetoothResetVisit = visit;
    }

    final bool bleReady;
    if (bleReadyPreparedVisit == visit && lastBleReady) {
      bleReady = true;
      AppLogger().info(
        '[BT-Sync] prepareBluetoothForUnity reuse prepared ble '
        'reason=$reason visit=$visit',
      );
    } else if (bleReadyPreparingVisit == visit && bleReadyInFlight != null) {
      bleReady = await bleReadyInFlight!;
    } else {
      final preparing = ensureBleReadyForUnity();
      bleReadyPreparingVisit = visit;
      bleReadyInFlight = preparing;
      try {
        bleReady = await preparing;
        bleReadyPreparedVisit = visit;
        lastBleReady = bleReady;
      } finally {
        if (bleReadyPreparingVisit == visit) {
          bleReadyPreparingVisit = null;
          bleReadyInFlight = null;
        }
      }
    }

    AppLogger().info(
      '[BT-Sync] prepareBluetoothForUnity reason=$reason '
      'visit=${service.unityVisitCount} bleReady=$bleReady '
      'deviceConnected=${currentReadyDevice() != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );

    if (bleReady) {
      service.prepareSignalSenderForUnity();
    }

    await syncBluetoothUiForUnity(reason: reason);
  }

  service = StoryBridgeService(
    unityMessages: unityBridge.messages,
    sendToUnity: (message) {
      if (cutover && (message.type == FlutterToUnityMessages.bluetoothState ||
          message.type == FlutterToUnityMessages.bluetoothToggle)) {
        return Future<void>.value();
      }
      return unityBridge.sendToUnity(message);
    },
    showUnity: () async {
      AppLogger().info(
        '[BT-Sync] showUnity start nextVisit=${service.unityVisitCount + 1} '
        'flutterBluetoothEnabled=${service.bluetoothEnabled} '
        'deviceConnected=${currentReadyDevice() != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      if (host != null) {
        final lease = leaseCoordinator.currentLease;
        if (lease == null || !await host.showVisit(UnityDeviceVisit(
          sessionGeneration: lease.sessionGeneration, token: lease.token))) {
          throw StateError('Unity host visit was invalidated before display');
        }
      } else {
        await pageSwitcher.showUnity();
      }
      unitySurfaceVisibility.state = true;
      service.onUnitySurfaceShown();
      AppLogger().info(
        '[BT-Sync] showUnity switchToUnity done visit=${service.unityVisitCount} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      await prepareBluetoothForUnity(reason: 'showUnity');
    },
    showFlutter: () async {
      AppLogger().info(
        '[BT-Sync] showFlutter start visit=${service.unityVisitCount} '
        'flutterBluetoothEnabled=${service.bluetoothEnabled} '
        'deviceConnected=${currentReadyDevice() != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      if (!cutover) await pageSwitcher.showFlutter();
      unitySurfaceVisibility.state = false;
      AppLogger().info(
        '[BT-Sync] showFlutter done visit=${service.unityVisitCount} '
        'flutterBluetoothEnabled=${service.bluetoothEnabled} '
        'deviceConnected=${currentReadyDevice() != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    },
    initUnityEngine: nativeBridge.initUnityEngine,
    storyRepository: storyRepository,
    storyOutput: storyOutput,
    pauseResonancePlayback: () async {
      if (!playerStateNotifier.isPlaying) return;
      await playerStateNotifier.pause();
    },
    invalidateStoryProgress:
        (characterId, storyId) => ref.invalidate(
          storyProgressProvider(characterId: characterId, storyId: storyId),
        ),
    invalidateStoryCheckpoints:
        (storyId) => ref.invalidate(storyCheckpointsProvider(storyId: storyId)),
    onAfterUnityShown:
        () => prepareBluetoothForUnity(reason: 'onAfterUnityShown'),
    onNextStoryAccepted: () {
      final lease = leaseCoordinator.currentLease;
      if (lease != null) {
        final visit = UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration,
            token: lease.token,
          );
        if (deviceBridge.nextStory(visit)) host?.continueEntry(visit);
      }
    },
    onUnitySurfaceVisibilityChanged:
        (visible) => unitySurfaceVisibility.state = visible,
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
    // The app-lifetime coordinator is the only Unity message subscriber.
    // Keeping this service passive prevents duplicate progress publishes.
    listenToUnityMessages: false,
  );
  Future<void> syncBluetoothState(DeviceRuntimeSnapshot? device) {
    if (cutover) return Future<void>.value();
    final connected = device != null;
    AppLogger().info(
      '[BT-Sync] Device facts snapshot '
      'visit=${service.unityVisitCount} flutterBluetoothEnabled=${service.bluetoothEnabled} '
      'deviceConnected=$connected '
      'ts=${DateTime.now().toIso8601String()}',
    );
    if (connected) {
      service.prepareSignalSenderForUnity();
    }
    return service.syncBluetoothState(
      connected: connected,
      deviceModel: connected ? device.displayName : null,
    );
  }

  unawaited(syncBluetoothUiForUnity(reason: 'providerInit'));

  ref.listen<DeviceConnectionRuntimeCatalog>(
    deviceConnectionRuntimeCatalogProvider,
    (_, __) => unawaited(syncBluetoothState(currentReadyDevice())),
  );

  ref.onDispose(() {
    service.dispose();
  });

  return service;
}
