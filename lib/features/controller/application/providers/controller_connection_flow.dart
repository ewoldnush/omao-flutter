import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/bluetooth/ble_scanner.dart';
import '../../../../core/bluetooth/models/ble_device.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../device/application/providers/device_history_providers.dart';
import '../../../device/application/providers/device_product_history_providers.dart';
import '../../../device/domain/services/ble_profile_product_resolver.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/models/device_connection_status.dart';
import 'controller_providers.dart';
import 'controller_product_providers.dart';

class ControllerConnectionFlowState {
  const ControllerConnectionFlowState({
    this.devices = const [],
    this.deviceName = 'OMAO',
    this.batteryLevel = 0,
    this.connectionStatus = DeviceConnectionStatus.disconnected,
    this.isSearching = false,
    this.didTimeout = false,
    this.errorMessage,
    this.infoMessage,
    this.connectedDevice,
    this.pendingSingleDevice,
    this.connectingDeviceId,
    this.deviceSheetRequestToken = 0,
    this.isAwaitingDeviceSelection = false,
  });

  /// Feature-visible, yet-to-be-confirmed BLE candidates.
  final List<BleDeviceCandidate> devices;
  final String deviceName;
  final int batteryLevel;
  final DeviceConnectionStatus connectionStatus;
  final bool isSearching;
  final bool didTimeout;
  final String? errorMessage;
  final String? infoMessage;
  final BleDevice? connectedDevice;
  final BleDeviceCandidate? pendingSingleDevice;
  final String? connectingDeviceId;
  final int deviceSheetRequestToken;
  final bool isAwaitingDeviceSelection;

  bool get hasMultipleDevices => devices.length > 1;

  bool get hasDevices => devices.isNotEmpty;

  bool get isConnected => connectionStatus == DeviceConnectionStatus.connected;

  bool get isConnecting =>
      connectionStatus == DeviceConnectionStatus.connecting;

  bool get hasPendingSingleDevice => pendingSingleDevice != null;

  bool get shouldKeepSearchContent =>
      isSearching ||
      hasDevices ||
      hasPendingSingleDevice ||
      isAwaitingDeviceSelection;

  ControllerConnectionFlowState copyWith({
    List<BleDeviceCandidate>? devices,
    String? deviceName,
    int? batteryLevel,
    DeviceConnectionStatus? connectionStatus,
    bool? isSearching,
    bool? didTimeout,
    Object? errorMessage = _sentinel,
    Object? infoMessage = _sentinel,
    Object? connectedDevice = _sentinel,
    Object? pendingSingleDevice = _sentinel,
    Object? connectingDeviceId = _sentinel,
    int? deviceSheetRequestToken,
    bool? isAwaitingDeviceSelection,
  }) {
    return ControllerConnectionFlowState(
      devices: devices ?? this.devices,
      deviceName: deviceName ?? this.deviceName,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      isSearching: isSearching ?? this.isSearching,
      didTimeout: didTimeout ?? this.didTimeout,
      errorMessage:
          identical(errorMessage, _sentinel)
              ? this.errorMessage
              : errorMessage as String?,
      infoMessage:
          identical(infoMessage, _sentinel)
              ? this.infoMessage
              : infoMessage as String?,
      connectedDevice:
          identical(connectedDevice, _sentinel)
              ? this.connectedDevice
              : connectedDevice as BleDevice?,
      pendingSingleDevice:
          identical(pendingSingleDevice, _sentinel)
              ? this.pendingSingleDevice
              : pendingSingleDevice as BleDeviceCandidate?,
      connectingDeviceId:
          identical(connectingDeviceId, _sentinel)
              ? this.connectingDeviceId
              : connectingDeviceId as String?,
      deviceSheetRequestToken:
          deviceSheetRequestToken ?? this.deviceSheetRequestToken,
      isAwaitingDeviceSelection:
          isAwaitingDeviceSelection ?? this.isAwaitingDeviceSelection,
    );
  }
}

const _sentinel = Object();

final controllerConnectionFlowProvider = NotifierProvider<
  ControllerConnectionFlowController,
  ControllerConnectionFlowState
>(ControllerConnectionFlowController.new);

class ControllerConnectionFlowController
    extends Notifier<ControllerConnectionFlowState> {
  StreamSubscription<List<BleDeviceCandidate>>? _scanSub;
  StreamSubscription<BleConnectionState>? _connectionSub;
  StreamSubscription<Map<String, dynamic>>? _deviceInfoSub;
  StreamSubscription<SessionSnapshot>? _sessionSub;
  SessionLease? _connectionSessionLease;
  String? _activeLogicalDeviceId;
  Timer? _firstDeviceWindowTimer;
  Timer? _timeoutTimer;

  @override
  ControllerConnectionFlowState build() {
    final manager = ref.read(bleConnectionManagerProvider);
    final activeLease = _activeSessionLease;
    final cachedInfo =
        activeLease != null
            ? manager.lastDeviceInfo
            : const <String, dynamic>{};
    final initialConnectedDevice =
        activeLease != null && manager.isConnected
            ? manager.connectedDevice
            : null;
    if (initialConnectedDevice != null) {
      _connectionSessionLease ??= activeLease;
    }

    _connectionSub?.cancel();
    _deviceInfoSub?.cancel();

    _connectionSub = manager.connectionStateStream.listen(
      _handleConnectionState,
    );
    _deviceInfoSub = manager.deviceInfoStream.listen(_handleDeviceInfo);
    _sessionSub ??= ref.read(sessionLifecycleProvider).changes.listen((
      snapshot,
    ) {
      if (!snapshot.isActive) {
        unawaited(_stopForSessionTermination());
      }
    });
    ref.onDispose(() {
      _scanSub?.cancel();
      _connectionSub?.cancel();
      _deviceInfoSub?.cancel();
      _sessionSub?.cancel();
      _firstDeviceWindowTimer?.cancel();
      _timeoutTimer?.cancel();
    });

    Future<void>.microtask(_loadActiveBinding);

    return ControllerConnectionFlowState(
      deviceName:
          (cachedInfo['deviceName'] as String?) ??
          initialConnectedDevice?.name ??
          'OMAO',
      batteryLevel: (cachedInfo['batteryLevel'] as int?) ?? 0,
      connectionStatus:
          initialConnectedDevice != null
              ? DeviceConnectionStatus.connected
              : DeviceConnectionStatus.disconnected,
      connectedDevice: initialConnectedDevice,
    );
  }

  Future<void> startScan({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final registry = ref.read(bleConnectionRegistryProvider);

    await _stopScanInternal(
      clearDevices: true,
      // Releasing this UI subscription is enough. If an authorized recovery
      // owns shared discovery, Registry keeps that scan alive and this new UI
      // listener joins it instead of interrupting/restarting platform scan.
      stopManagerScan: false,
      clearPendingSingleDevice: true,
      nextStatus: DeviceConnectionStatus.connecting,
    );
    // stopScan may await platform work. Do not revive scanning if the account
    // session ended while that old scan was being torn down.
    if (!lease.isCurrent) return;

    state = state.copyWith(
      isSearching: true,
      didTimeout: false,
      errorMessage: null,
      infoMessage: null,
      devices: const [],
      pendingSingleDevice: null,
      connectingDeviceId: null,
      isAwaitingDeviceSelection: false,
      connectionStatus: DeviceConnectionStatus.connecting,
    );

    _timeoutTimer = Timer(timeout, () {
      if (!lease.isCurrent) return;
      if (!state.isSearching ||
          state.hasDevices ||
          state.isConnecting == false) {
        return;
      }
      state = state.copyWith(
        isSearching: false,
        didTimeout: true,
        infoMessage: '未搜索到设备',
        connectionStatus: DeviceConnectionStatus.disconnected,
      );
    });

    _scanSub = registry
        .discoverDevices(BleScanRequest(timeout: timeout))
        .listen(
          (devices) {
            if (lease.isCurrent) {
              _handleDiscoveredDevices(devices, lease);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!lease.isCurrent) return;
            final errorMessage =
                error is BleScannerException ? error.message : '扫描失败，请重试';
            state = state.copyWith(
              isSearching: false,
              connectionStatus: DeviceConnectionStatus.disconnected,
              errorMessage: errorMessage,
            );
          },
        );
  }

  Future<void> connectPendingSingleDevice() async {
    final candidate = state.pendingSingleDevice;
    if (candidate == null) {
      return;
    }
    await connectCandidate(candidate);
  }

  Future<void> stopScan({bool clearDevices = true}) {
    return _stopScanInternal(
      clearDevices: clearDevices,
      stopManagerScan: true,
      clearPendingSingleDevice: true,
      nextStatus:
          state.isConnected
              ? DeviceConnectionStatus.connected
              : DeviceConnectionStatus.disconnected,
    );
  }

  Future<void> cancelDeviceSelection() {
    return _stopScanInternal(
      clearDevices: true,
      stopManagerScan: true,
      clearPendingSingleDevice: true,
      nextStatus:
          state.isConnected
              ? DeviceConnectionStatus.connected
              : DeviceConnectionStatus.disconnected,
    ).then((_) {
      state = state.copyWith(isAwaitingDeviceSelection: false);
    });
  }

  Future<void> connectCandidate(BleDeviceCandidate candidate) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final device = candidate.device;
    if (state.isConnecting && state.connectingDeviceId == device.id) {
      return;
    }

    final manager = ref.read(bleConnectionManagerProvider);
    final registry = ref.read(bleConnectionRegistryProvider);
    await _stopScanInternal(
      clearDevices: false,
      stopManagerScan: true,
      preserveDiscoveryCandidates: true,
      clearPendingSingleDevice: true,
      nextStatus: DeviceConnectionStatus.connecting,
    );
    if (!lease.isCurrent) return;

    state = state.copyWith(
      connectionStatus: DeviceConnectionStatus.connecting,
      errorMessage: null,
      infoMessage: null,
      didTimeout: false,
      deviceName: device.name,
      connectingDeviceId: device.id,
      isAwaitingDeviceSelection: false,
    );
    _connectionSessionLease = lease;
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'ble-connect');

    try {
      final result = await registry.connectCandidate(
        candidate,
        const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      if (!lease.isCurrent) {
        // Session shutdown already owns invalidating the old connection intent
        // and disconnecting BLE. Do not issue a second, unscoped disconnect
        // here: this delayed callback may run after a new account reconnects.
        return;
      }
      if (result case BleConnectionFailed(:final reason)) {
        state = state.copyWith(
          isSearching: false,
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectingDeviceId: null,
          errorMessage: _connectionFailureMessage(reason),
        );
        return;
      }
      final success = result as BleConnectionSucceeded;
      final connectedDevice = success.device;
      _activeLogicalDeviceId = success.logicalDeviceId;

      final repository = ref.read(controllerRepositoryProvider);
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: connectedDevice.id,
          deviceName: connectedDevice.name,
          boundAt: DateTime.now(),
        ),
      );
      if (!lease.isCurrent) {
        // The write may have completed while logout was clearing this user's
        // storage. Compensate on the repository instance captured for the old
        // session; never leave an active binding behind for that session.
        await repository.deactivateAllBindings();
        return;
      }
      ref.invalidate(activeDeviceBindingProvider);
      await _recordConfirmedProductConnection(ref, manager, connectedDevice);
      if (!lease.isCurrent) return;
      ref.read(controllerProductHistoryReadRefreshProvider.notifier).state++;
      await _recordDeviceConnectionToBackend(ref, manager, connectedDevice);
      if (!lease.isCurrent) return;
      ref.read(controllerStateNotifierProvider.notifier).resetIntensities();

      state = state.copyWith(
        isSearching: false,
        connectionStatus: DeviceConnectionStatus.connected,
        connectedDevice: connectedDevice,
        deviceName: connectedDevice.name,
        devices: const [],
        connectingDeviceId: null,
        pendingSingleDevice: null,
        isAwaitingDeviceSelection: false,
      );
    } catch (_) {
      // A disconnect caused by logout can make the old connect future fail
      // after the session is already gone. Never surface that stale failure
      // in the anonymous or next-account UI.
      if (!lease.isCurrent) return;
      state = state.copyWith(
        isSearching: false,
        connectionStatus: DeviceConnectionStatus.disconnected,
        connectingDeviceId: null,
        errorMessage: '连接失败，请重试',
      );
    } finally {
      registration.complete();
    }
  }

  Future<void> disconnect() async {
    final manager = ref.read(bleConnectionManagerProvider);
    final registry = ref.read(bleConnectionRegistryProvider);
    // requestDisconnect synchronously invalidates the user connection intent
    // before it starts the asynchronous physical disconnect. Do this before
    // awaiting stopScan: a platform link-loss event during scan shutdown must
    // never be allowed to start an authorized recovery.
    final localScanCleanup = _stopScanInternal(
      clearDevices: false,
      stopManagerScan: false,
      clearPendingSingleDevice: true,
      nextStatus: DeviceConnectionStatus.disconnecting,
    );
    final logicalDeviceId = _activeLogicalDeviceId;
    final disconnectFuture =
        logicalDeviceId == null
            ? manager.requestDisconnect()
            : registry.requestDisconnect(logicalDeviceId);

    try {
      await localScanCleanup;
      await registry.stopDiscovery();
    } finally {
      // Even if scan shutdown fails, wait for the physical disconnect that
      // was already initiated above.
      try {
        await disconnectFuture;
      } finally {
        _activeLogicalDeviceId = null;
        // The Registry state stream is the normal source of this terminal
        // update. Still converge locally when the entry was already removed
        // by an external disconnect or a race, so UI never stays busy.
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectedDevice: null,
          connectingDeviceId: null,
          isSearching: false,
          devices: const [],
          pendingSingleDevice: null,
          isAwaitingDeviceSelection: false,
        );
      }
    }
  }

  void clearTimeoutFlag() {
    if (!state.didTimeout) {
      return;
    }
    state = state.copyWith(didTimeout: false);
  }

  void clearError() {
    if (state.errorMessage == null) {
      return;
    }
    state = state.copyWith(errorMessage: null);
  }

  void clearInfo() {
    if (state.infoMessage == null) {
      return;
    }
    state = state.copyWith(infoMessage: null);
  }

  void _handleDiscoveredDevices(
    List<BleDeviceCandidate> devices,
    SessionLease lease,
  ) {
    final sortedDevices = [...devices]
      ..sort((a, b) => b.device.rssi.compareTo(a.device.rssi));
    state = state.copyWith(devices: sortedDevices, isSearching: true);

    if (sortedDevices.isEmpty) {
      return;
    }

    if (_firstDeviceWindowTimer == null) {
      _firstDeviceWindowTimer = Timer(
        const Duration(seconds: 2),
        () => _handleSingleDeviceWindowElapsed(lease),
      );
      return;
    }

    if (sortedDevices.length > 1) {
      _presentMultipleDeviceSelection(sortedDevices);
    }
  }

  void _handleSingleDeviceWindowElapsed(SessionLease lease) {
    _firstDeviceWindowTimer?.cancel();
    _firstDeviceWindowTimer = null;

    if (!lease.isCurrent ||
        !state.isSearching ||
        state.devices.isEmpty ||
        state.hasMultipleDevices) {
      return;
    }

    unawaited(connectCandidate(state.devices.first));
  }

  SessionLease? get _activeSessionLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  Future<void> _stopForSessionTermination() {
    _connectionSessionLease = null;
    _activeLogicalDeviceId = null;
    // Do not leave a connected/searching UI visible while the platform scan
    // call is still awaiting. The lifecycle gate is already closed here.
    state = state.copyWith(
      isSearching: false,
      devices: const [],
      connectionStatus: DeviceConnectionStatus.disconnected,
      connectedDevice: null,
      deviceName: 'OMAO',
      batteryLevel: 0,
      pendingSingleDevice: null,
      connectingDeviceId: null,
      isAwaitingDeviceSelection: false,
      errorMessage: null,
      infoMessage: null,
      didTimeout: false,
    );
    return _stopScanInternal(
      clearDevices: true,
      stopManagerScan: true,
      clearPendingSingleDevice: true,
      nextStatus: DeviceConnectionStatus.disconnected,
    );
  }

  void _presentMultipleDeviceSelection(List<BleDeviceCandidate> devices) {
    _firstDeviceWindowTimer?.cancel();
    _firstDeviceWindowTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _scanSub?.cancel();
    _scanSub = null;
    // The user will choose one of the already rendered candidates next. Stop
    // the platform scan, but retain the Registry's discovered-device records
    // so `connectCandidate` can resolve that selection after the sheet opens.
    unawaited(
      ref
          .read(bleConnectionRegistryProvider)
          .stopDiscovery(clearCandidates: false),
    );

    state = state.copyWith(
      devices: devices,
      isSearching: false,
      pendingSingleDevice: null,
      isAwaitingDeviceSelection: true,
      deviceSheetRequestToken: state.deviceSheetRequestToken + 1,
      connectionStatus: DeviceConnectionStatus.connecting,
    );
  }

  Future<void> _loadActiveBinding() async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    // The connection-flow provider is often created while the user storage
    // service is still initializing (for example when storyBridgeService
    // eagerly captures signalModeNotifier). Do not read controllerRepository
    // until its required storage dependency has finished loading.
    // Avoid creating UserStorageNotifier from this background task. Some
    // controller-only contexts have no Flutter binding yet; instantiating the
    // storage notifier there would start SharedPreferences restoration too
    // early. It will be loaded by the owning session flow when needed.
    if (!ref.exists(userStorageNotifierProvider)) return;
    if (!ref.read(userStorageNotifierProvider).hasValue) return;
    if (!lease.isCurrent) return;
    final binding =
        await ref.read(controllerRepositoryProvider).getActiveDeviceBinding();
    if (!lease.isCurrent) return;
    if (binding == null || state.isConnected) {
      return;
    }

    state = state.copyWith(deviceName: binding.deviceName);
  }

  void _handleConnectionState(BleConnectionState connectionState) {
    final lease = _connectionSessionLease;
    if (lease == null || !lease.isCurrent) {
      return;
    }
    AppLogger().info(
      '[BT-Sync] ControllerConnectionFlow state=$connectionState '
      'managerConnected=${ref.read(bleConnectionManagerProvider).isConnected} '
      'ts=${DateTime.now().toIso8601String()}',
    );
    switch (connectionState) {
      case BleConnectionState.ready:
        final connectedDevice =
            ref.read(bleConnectionManagerProvider).connectedDevice;
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.connected,
          connectedDevice: connectedDevice,
          deviceName: connectedDevice?.name ?? state.deviceName,
          devices: const [],
          connectingDeviceId: null,
          pendingSingleDevice: null,
          isAwaitingDeviceSelection: false,
        );
        return;
      case BleConnectionState.connecting:
      case BleConnectionState.discovering:
      case BleConnectionState.reconnecting:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.connecting,
        );
        return;
      case BleConnectionState.disconnected:
      case BleConnectionState.degraded:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectedDevice: null,
          isSearching: false,
          devices: const [],
          pendingSingleDevice: null,
          connectingDeviceId: null,
          isAwaitingDeviceSelection: false,
        );
        return;
      case BleConnectionState.disconnecting:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnecting,
        );
        return;
    }
  }

  void _handleDeviceInfo(Map<String, dynamic> info) {
    final lease = _connectionSessionLease;
    if (lease == null || !lease.isCurrent) return;
    state = state.copyWith(
      deviceName: (info['deviceName'] as String?) ?? state.deviceName,
      batteryLevel: (info['batteryLevel'] as int?) ?? state.batteryLevel,
    );
  }

  Future<void> _stopScanInternal({
    required bool clearDevices,
    required bool stopManagerScan,
    bool preserveDiscoveryCandidates = false,
    required bool clearPendingSingleDevice,
    DeviceConnectionStatus? nextStatus,
  }) async {
    final scanSubscription = _scanSub;
    _scanSub = null;
    if (scanSubscription != null) {
      await scanSubscription.cancel();
    }
    _firstDeviceWindowTimer?.cancel();
    _firstDeviceWindowTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;

    if (stopManagerScan) {
      await ref
          .read(bleConnectionRegistryProvider)
          .stopDiscovery(clearCandidates: !preserveDiscoveryCandidates);
    }

    state = state.copyWith(
      isSearching: false,
      devices: clearDevices ? const [] : state.devices,
      pendingSingleDevice:
          clearPendingSingleDevice ? null : state.pendingSingleDevice,
      connectionStatus: nextStatus ?? state.connectionStatus,
      connectingDeviceId:
          nextStatus == DeviceConnectionStatus.connecting
              ? state.connectingDeviceId
              : null,
    );
  }
}

String _connectionFailureMessage(BleConnectionFailureReason reason) =>
    switch (reason) {
      BleConnectionFailureReason.candidateUnavailable => '设备已离开扫描范围，请重新搜索',
      BleConnectionFailureReason.incompatibleDevice ||
      BleConnectionFailureReason.identityVerificationFailed ||
      BleConnectionFailureReason.identityResolutionFailed ||
      BleConnectionFailureReason.ambiguousProfile => '设备识别失败，请重新搜索',
      BleConnectionFailureReason.profileConnectionLimitReached =>
        '该类型设备已连接，请先断开当前设备',
      BleConnectionFailureReason.cancelled => '连接已取消',
      BleConnectionFailureReason.linkFailed ||
      BleConnectionFailureReason.gattDiscoveryFailed ||
      BleConnectionFailureReason.routerRegistrationFailed ||
      BleConnectionFailureReason.logicalDeviceAlreadyManaged ||
      BleConnectionFailureReason.operationFailed => '连接失败，请重试',
    };

Future<void> _recordDeviceConnectionToBackend(
  Ref ref,
  BleConnectionManager manager,
  BleDevice device,
) async {
  final serial = manager.deviceSerialNumber?.trim();
  final deviceSn =
      serial != null && serial.isNotEmpty ? serial : device.id.trim();
  if (deviceSn.isEmpty) {
    AppLogger().warning(
      '[ControllerConnectionFlow] recordConnection skipped: empty deviceSn',
    );
    return;
  }

  final deviceName = device.name.trim();
  await ref
      .read(deviceHistoryRepositoryProvider)
      .recordConnection(
        deviceSn: deviceSn,
        deviceModel: deviceName.isNotEmpty ? deviceName : null,
      );
  ref.invalidate(hasEverConnectedDeviceProvider);
}

Future<void> _recordConfirmedProductConnection(
  Ref ref,
  BleConnectionManager manager,
  BleDevice device,
) async {
  final product = BleProfileProductResolver.tryResolve(manager.activeProfile);
  if (product == null) {
    AppLogger().info(
      '[ControllerConnectionFlow] product history skipped: '
      'unrecognized confirmed profile ${manager.activeProfile?.id ?? 'none'}',
    );
    return;
  }

  await ref
      .read(deviceProductHistoryRepositoryProvider)
      .recordProductConnected(
        product: product,
        connectedAt: DateTime.now(),
        deviceId: device.id,
        deviceName: device.name,
      );
}
