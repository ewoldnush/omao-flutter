import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/story_output_lease_binding.dart';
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
import '../../../../core/platform/unity_surface_visibility.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../services/story_bridge_service.dart';
import '../services/story_control_lease_coordinator.dart';

part 'story_providers.g.dart';

/// App-lifetime owner of the Story BLE control lease.
///
/// This provider deliberately does not watch user storage, repositories, or
/// route state. Those scopes can rebuild while Unity remains alive in the
/// background, whereas the control lease must retain its identity until the
/// application/session lifecycle explicitly releases it.
final storyControlLeaseCoordinatorProvider =
    Provider<StoryControlLeaseCoordinator>((ref) {
      final signalMode = ref.read(signalModeNotifierProvider.notifier);
      final coordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: ref.read(sessionLifecycleProvider),
        enterStoryControl: signalMode.enterStoryControl,
        exitStoryControl: signalMode.exitStoryControl,
      );
      ref.onDispose(() {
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
  final signalArbitrator = ref.watch(bleSignalArbitratorProvider);
  final fallbackOutputLeaseBinding = ref.read(storyOutputLeaseBindingProvider);
  final controlRegistry = ref.watch(deviceSignalControlRegistryProvider);
  final connectionRegistry = ref.watch(bleConnectionRegistryProvider);
  final nativeBridge = NativeBridge();
  final pageSwitcher = PageSwitcher(nativeBridge);
  // StoryBridgeService 会跨越 Unity 切换与认证/设备校验等异步边界存活。
  // 这些边界可能使本 provider 的依赖失效；回调中再使用 [ref] 会触发
  // Riverpod 的 `_didChangeDependency` 断言。因此在构建时捕获需要写入的
  // notifier，后续长生命周期回调不得再读取本 provider 的 ref。
  final unitySurfaceVisibility = ref.read(unitySurfaceVisibleProvider.notifier);
  final playerStateNotifier = ref.read(playerStateNotifierProvider.notifier);

  late final StoryBridgeService service;
  late final void Function(BleOutputLease? lease) bindOutputLease;
  StoryOutputLeaseBinding? attachedOutputLeaseBinding;
  var selectedControlConnection = ref.read(
    activeSignalDeviceConnectionProvider,
  );

  BleSignalArbitrator arbitratorForTarget(DeviceSignalControlTarget? target) =>
      target == null
          ? signalArbitrator
          : controlRegistry.domainOf(target)?.arbitrator ?? signalArbitrator;

  BleSignalArbitrator arbitratorForLease(BleOutputLease lease) =>
      arbitratorForTarget(
        DeviceSignalControlTarget(
          logicalDeviceId: lease.logicalDeviceId,
          connectionSessionId: lease.connectionSessionId,
        ),
      );

  void syncSelectedStoryBinding() {
    final connection = selectedControlConnection;
    final target =
        connection == null
            ? null
            : DeviceSignalControlTarget(
              logicalDeviceId: connection.logicalDeviceId,
              connectionSessionId: connection.connectionSessionId,
            );
    final next =
        target == null
            ? fallbackOutputLeaseBinding
            : controlRegistry.domainOf(target)?.storyLeaseBinding ??
                fallbackOutputLeaseBinding;
    if (identical(attachedOutputLeaseBinding, next)) return;
    final previous = attachedOutputLeaseBinding;
    if (previous != null) previous.detach(bindOutputLease);
    attachedOutputLeaseBinding = next;
    next.attach(bindOutputLease);
  }

  BleManagedConnection? currentReadyConnection() {
    for (final connection in connectionRegistry.connectionsSnapshot) {
      if (connection.state == BleConnectionState.ready &&
          connection.isOutputAvailable) {
        return connection;
      }
    }
    return null;
  }

  Future<void> syncBluetoothUiForUnity({String reason = 'unknown'}) async {
    final connection = currentReadyConnection();
    final connected = connection != null;
    final deviceModel = connection?.displayName;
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
    return currentReadyConnection() != null;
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
      'registryConnected=${currentReadyConnection() != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );

    if (bleReady) {
      service.prepareSignalSenderForUnity();
    }

    await syncBluetoothUiForUnity(reason: reason);
  }

  service = StoryBridgeService(
    unityMessages: unityBridge.messages,
    sendToUnity: unityBridge.sendToUnity,
    showUnity: () async {
      AppLogger().info(
        '[BT-Sync] showUnity start nextVisit=${service.unityVisitCount + 1} '
        'flutterBluetoothEnabled=${service.bluetoothEnabled} '
        'registryConnected=${currentReadyConnection() != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      await pageSwitcher.showUnity();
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
        'registryConnected=${currentReadyConnection() != null} '
        'arbitratorSource=${signalArbitrator.activeSource?.name} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      await pageSwitcher.showFlutter();
      unitySurfaceVisibility.state = false;
      AppLogger().info(
        '[BT-Sync] showFlutter done visit=${service.unityVisitCount} '
        'flutterBluetoothEnabled=${service.bluetoothEnabled} '
        'registryConnected=${currentReadyConnection() != null} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    },
    initUnityEngine: nativeBridge.initUnityEngine,
    storyRepository: storyRepository,
    signalArbitrator: signalArbitrator,
    prepareStoryOutput: () {
      final connection = selectedControlConnection;
      final target =
          connection == null
              ? null
              : DeviceSignalControlTarget(
                logicalDeviceId: connection.logicalDeviceId,
                connectionSessionId: connection.connectionSessionId,
              );
      arbitratorForTarget(target).prepareForStorySession();
    },
    submitStoryOutput: (lease, signal) {
      arbitratorForLease(
        lease,
      ).submit(lease, signal, logicalDeviceId: lease.logicalDeviceId);
    },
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
    onUnitySurfaceVisibilityChanged:
        (visible) => unitySurfaceVisibility.state = visible,
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
    // The app-lifetime coordinator is the only Unity message subscriber.
    // Keeping this service passive prevents duplicate progress publishes.
    listenToUnityMessages: false,
  );
  bindOutputLease = service.bindOutputLease;
  syncSelectedStoryBinding();
  ref.listen(activeSignalDeviceConnectionProvider, (_, next) {
    selectedControlConnection = next;
    syncSelectedStoryBinding();
  });
  final domainSubscription = controlRegistry.domainRegistered.listen((domain) {
    final selected = selectedControlConnection;
    if (selected?.logicalDeviceId == domain.target.logicalDeviceId &&
        selected?.connectionSessionId == domain.target.connectionSessionId) {
      syncSelectedStoryBinding();
    }
  });

  Future<void> syncBluetoothState(BleManagedConnection? connection) {
    final state = connection?.state ?? BleConnectionState.disconnected;
    AppLogger().info(
      '[BT-Sync] Registry snapshot state=$state '
      'visit=${service.unityVisitCount} flutterBluetoothEnabled=${service.bluetoothEnabled} '
      'registryConnected=${connection != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );
    if (state == BleConnectionState.ready) {
      service.prepareSignalSenderForUnity();
    }
    final connected = connection != null && state == BleConnectionState.ready;
    return service.syncBluetoothState(
      connected: connected,
      deviceModel: connected ? connection.displayName : null,
    );
  }

  unawaited(syncBluetoothUiForUnity(reason: 'providerInit'));

  final bluetoothConnectionSub = connectionRegistry.watchConnections().listen((
    connections,
  ) {
    BleManagedConnection? connection;
    for (final candidate in connections) {
      if (candidate.state == BleConnectionState.ready &&
          candidate.isOutputAvailable) {
        connection = candidate;
        break;
      }
    }
    unawaited(syncBluetoothState(connection));
  });

  ref.onDispose(() {
    bluetoothConnectionSub.cancel();
    unawaited(domainSubscription.cancel());
    attachedOutputLeaseBinding?.detach(bindOutputLease);
    // A storage-driven provider rebuild may already have attached the lease to
    // its replacement service. Do not let this stale instance submit an idle
    // frame while disposing.
    service.bindOutputLease(null);
    service.dispose();
  });

  return service;
}
