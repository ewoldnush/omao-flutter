import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/bluetooth/ble_scanner.dart';
import '../../../../core/bluetooth/models/ble_device.dart';
import '../../../../core/devices/models/omao_product_id.dart';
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
    this.connectedProduct,
    this.operationProduct,
    this.pendingSingleDevice,
    this.connectingDeviceId,
    this.connectionStatesByLogicalDeviceId = const {},
    this.managedConnections = const [],
    this.selectedLogicalDeviceId,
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

  /// Confirmed product of the single device currently connected by this flow.
  final OmaoProductId? connectedProduct;

  /// Product page that started the current scan or connection operation.
  /// This is UI intent, not a BLE profile-selection rule.
  final OmaoProductId? operationProduct;
  final BleDeviceCandidate? pendingSingleDevice;
  final String? connectingDeviceId;

  /// Latest Registry lifecycle state for every logical device seen by this
  /// session. Entries that leave a Registry snapshot remain observable as
  /// [BleConnectionState.disconnected], so consumers do not need to infer a
  /// terminal state from a missing map key.
  final Map<String, BleConnectionState> connectionStatesByLogicalDeviceId;

  /// Registry entries currently available for the Controller target picker.
  ///
  /// This is a read-only projection: selecting one of these entries changes
  /// only the Controller page target. It never connects, disconnects, or
  /// otherwise changes the lifecycle of any Registry entry.
  final List<BleManagedConnection> managedConnections;

  /// The in-memory logical device selected for Controller operations.
  ///
  /// This is deliberately distinct from Registry ownership. It is cleared on
  /// account-session termination, not when another Registry entry changes.
  final String? selectedLogicalDeviceId;
  final int deviceSheetRequestToken;
  final bool isAwaitingDeviceSelection;

  bool get hasMultipleDevices => devices.length > 1;

  bool get hasDevices => devices.isNotEmpty;

  bool get isConnected => connectionStatus == DeviceConnectionStatus.connected;

  bool get isConnecting =>
      connectionStatus == DeviceConnectionStatus.connecting;

  bool get hasPendingSingleDevice => pendingSingleDevice != null;

  bool isConnectedTo(OmaoProductId product) =>
      isConnected && connectedProduct == product;

  bool isOperatingFor(OmaoProductId product) =>
      operationProduct == product && !isConnected;

  bool isConnectedToAnotherProduct(OmaoProductId product) =>
      isConnected && connectedProduct != null && connectedProduct != product;

  /// Returns the state a single product page is allowed to render.
  ///
  /// The actual connection flow remains global and single-device. A page that
  /// does not own the connected device or active operation must not display
  /// another product's device details or busy state.
  ControllerConnectionFlowState forProduct(OmaoProductId product) {
    if (isConnectedTo(product) || isOperatingFor(product)) return this;
    return const ControllerConnectionFlowState();
  }

  BleConnectionState connectionStateFor(String logicalDeviceId) =>
      connectionStatesByLogicalDeviceId[logicalDeviceId] ??
      BleConnectionState.disconnected;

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
    Object? connectedProduct = _sentinel,
    Object? operationProduct = _sentinel,
    Object? pendingSingleDevice = _sentinel,
    Object? connectingDeviceId = _sentinel,
    Map<String, BleConnectionState>? connectionStatesByLogicalDeviceId,
    List<BleManagedConnection>? managedConnections,
    Object? selectedLogicalDeviceId = _sentinel,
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
      connectedProduct:
          identical(connectedProduct, _sentinel)
              ? this.connectedProduct
              : connectedProduct as OmaoProductId?,
      operationProduct:
          identical(operationProduct, _sentinel)
              ? this.operationProduct
              : operationProduct as OmaoProductId?,
      pendingSingleDevice:
          identical(pendingSingleDevice, _sentinel)
              ? this.pendingSingleDevice
              : pendingSingleDevice as BleDeviceCandidate?,
      connectingDeviceId:
          identical(connectingDeviceId, _sentinel)
              ? this.connectingDeviceId
              : connectingDeviceId as String?,
      connectionStatesByLogicalDeviceId:
          connectionStatesByLogicalDeviceId ??
          this.connectionStatesByLogicalDeviceId,
      managedConnections: managedConnections ?? this.managedConnections,
      selectedLogicalDeviceId:
          identical(selectedLogicalDeviceId, _sentinel)
              ? this.selectedLogicalDeviceId
              : selectedLogicalDeviceId as String?,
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
  StreamSubscription<List<BleManagedConnection>>? _connectionsSub;
  StreamSubscription<SessionSnapshot>? _sessionSub;
  String? _activeLogicalDeviceId;
  final Set<String> _knownLogicalDeviceIds = <String>{};
  Timer? _firstDeviceWindowTimer;
  Timer? _timeoutTimer;

  @override
  ControllerConnectionFlowState build() {
    final registry = ref.read(bleConnectionRegistryProvider);
    _connectionsSub?.cancel();
    _connectionsSub = registry.watchConnections().listen(
      _handleManagedConnections,
    );
    _sessionSub ??= ref.read(sessionLifecycleProvider).changes.listen((
      snapshot,
    ) {
      if (!snapshot.isActive) {
        unawaited(_stopForSessionTermination());
      }
    });
    ref.onDispose(() {
      _scanSub?.cancel();
      _connectionsSub?.cancel();
      _sessionSub?.cancel();
      _firstDeviceWindowTimer?.cancel();
      _timeoutTimer?.cancel();
    });

    Future<void>.microtask(_loadActiveBinding);

    return const ControllerConnectionFlowState(
      connectionStatus: DeviceConnectionStatus.disconnected,
    );
  }

  Future<void> startScan({
    OmaoProductId? targetProduct,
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
      operationProduct: targetProduct,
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
        operationProduct: null,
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
              operationProduct: null,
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
          operationProduct: null,
        );
        return;
      }
      final success = result as BleConnectionSucceeded;
      final connectedDevice = success.device;
      final logicalDeviceId = success.logicalDeviceId?.trim();
      if (logicalDeviceId == null || logicalDeviceId.isEmpty) {
        state = state.copyWith(
          isSearching: false,
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectingDeviceId: null,
          errorMessage: '设备身份确认失败，请重试',
          operationProduct: null,
        );
        return;
      }
      _activeLogicalDeviceId = logicalDeviceId;
      _knownLogicalDeviceIds.add(logicalDeviceId);
      // A Registry success is not complete for feature consumption until the
      // matching Entry snapshot is available. Bindings, UI details and backend
      // history must all use this one logical-device-scoped source rather than
      // the transient result or a legacy singleton Manager.
      final connection = registry.connectionOf(logicalDeviceId);
      if (connection == null) {
        _activeLogicalDeviceId = null;
        await registry.requestDisconnect(logicalDeviceId);
        state = state.copyWith(
          isSearching: false,
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectingDeviceId: null,
          errorMessage: '设备连接状态同步失败，请重试',
          operationProduct: null,
        );
        return;
      }
      final record = connection.connectionRecord;
      final confirmedProduct = BleProfileProductResolver.tryResolveProfileId(
        record.profileId,
      );
      final operationProduct = state.operationProduct;
      if (operationProduct != null && confirmedProduct != operationProduct) {
        _activeLogicalDeviceId = null;
        await registry.requestDisconnect(logicalDeviceId);
        state = state.copyWith(
          isSearching: false,
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectedDevice: null,
          connectingDeviceId: null,
          operationProduct: null,
          errorMessage: '搜索到的设备与当前产品不匹配，请重新选择',
        );
        return;
      }
      AppLogger().info(
        '[ControllerConnectionFlow] registry connection confirmed '
        'logicalDeviceId=${connection.logicalDeviceId} '
        'profileId=${record.profileId} '
        'sessionId=${record.connectionSessionId}',
      );
      final platformDeviceId = connection.platformDeviceId;
      final serialNumber = connection.serialNumber?.trim();
      final deviceName = _deviceNameFromConnection(connection);

      final repository = ref.read(controllerRepositoryProvider);
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: platformDeviceId,
          logicalDeviceId: logicalDeviceId,
          platformDeviceId: platformDeviceId,
          serialNumber:
              serialNumber == null || serialNumber.isEmpty
                  ? null
                  : serialNumber,
          deviceName: deviceName,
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
      final didRecordProduct = await _recordConfirmedProductConnection(
        ref,
        connection,
      );
      if (!lease.isCurrent) return;
      if (didRecordProduct) {
        ref.read(controllerProductHistoryReadRefreshProvider.notifier).state++;
      }
      await _recordDeviceConnectionToBackend(ref, connection);
      if (!lease.isCurrent) return;
      ref.read(controllerStateNotifierProvider.notifier).resetIntensities();

      state = state.copyWith(
        isSearching: false,
        connectionStatus: DeviceConnectionStatus.connected,
        connectedDevice: connectedDevice,
        connectedProduct: confirmedProduct,
        operationProduct: null,
        deviceName: deviceName,
        batteryLevel: _batteryLevelFromConnection(connection),
        devices: const [],
        connectingDeviceId: null,
        pendingSingleDevice: null,
        isAwaitingDeviceSelection: false,
        connectionStatesByLogicalDeviceId: _withConnectionState(
          logicalDeviceId,
          BleConnectionState.ready,
        ),
        selectedLogicalDeviceId: logicalDeviceId,
      );
    } catch (error, stackTrace) {
      // A disconnect caused by logout can make the old connect future fail
      // after the session is already gone. Never surface that stale failure
      // in the anonymous or next-account UI.
      if (!lease.isCurrent) return;
      AppLogger().error(
        '[ControllerConnectionFlow] post-connect setup failed; '
        'releasing registry connection logicalDeviceId=$_activeLogicalDeviceId',
        error: error,
        stackTrace: stackTrace,
      );
      final logicalDeviceId = _activeLogicalDeviceId;
      _activeLogicalDeviceId = null;
      // A Registry connection may already be ready when a later feature-side
      // persistence step fails. Release it before reporting the failure so a
      // retry does not hit the one-device-per-profile limit.
      if (logicalDeviceId != null) {
        await registry.requestDisconnect(logicalDeviceId);
      }
      state = state.copyWith(
        isSearching: false,
        connectionStatus: DeviceConnectionStatus.disconnected,
        connectingDeviceId: null,
        errorMessage: '连接失败，请重试',
        operationProduct: null,
      );
    } finally {
      registration.complete();
    }
  }

  Future<void> disconnect() async {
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
            ? Future<void>.value()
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
        // The Registry state stream is the normal source of this terminal
        // update. Still converge locally when the entry was already removed
        // by an external disconnect or a race, so UI never stays busy.
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectedDevice: null,
          connectedProduct: null,
          operationProduct: null,
          connectingDeviceId: null,
          isSearching: false,
          devices: const [],
          pendingSingleDevice: null,
          isAwaitingDeviceSelection: false,
          connectionStatesByLogicalDeviceId:
              logicalDeviceId == null
                  ? null
                  : _withConnectionState(
                    logicalDeviceId,
                    BleConnectionState.disconnected,
                  ),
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

  /// Changes the Controller page's current-operation target without changing
  /// any BLE connection lifecycle. Callers may only select an Entry present
  /// in the latest Registry snapshot.
  void selectCurrentDevice(String logicalDeviceId) {
    final connection =
        state.managedConnections
            .where(
              (connection) => connection.logicalDeviceId == logicalDeviceId,
            )
            .firstOrNull;
    if (connection == null) return;

    _activeLogicalDeviceId = logicalDeviceId;
    state = state.copyWith(selectedLogicalDeviceId: logicalDeviceId);
    _projectSelectedConnection(connection);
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
    _activeLogicalDeviceId = null;
    _knownLogicalDeviceIds.clear();
    // Do not leave a connected/searching UI visible while the platform scan
    // call is still awaiting. The lifecycle gate is already closed here.
    state = state.copyWith(
      isSearching: false,
      devices: const [],
      connectionStatus: DeviceConnectionStatus.disconnected,
      connectedDevice: null,
      connectedProduct: null,
      operationProduct: null,
      deviceName: 'OMAO',
      batteryLevel: 0,
      pendingSingleDevice: null,
      connectingDeviceId: null,
      isAwaitingDeviceSelection: false,
      errorMessage: null,
      infoMessage: null,
      didTimeout: false,
      connectionStatesByLogicalDeviceId: const {},
      managedConnections: const [],
      selectedLogicalDeviceId: null,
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

  void _handleManagedConnections(List<BleManagedConnection> connections) {
    final activeSessionLease = _activeSessionLease;
    if (activeSessionLease == null || !activeSessionLease.isCurrent) {
      return;
    }

    final connectionStates = <String, BleConnectionState>{
      for (final logicalDeviceId in _knownLogicalDeviceIds)
        logicalDeviceId: BleConnectionState.disconnected,
    };
    for (final connection in connections) {
      _knownLogicalDeviceIds.add(connection.logicalDeviceId);
      connectionStates[connection.logicalDeviceId] = _featureConnectionState(
        connection.state,
      );
    }
    state = state.copyWith(
      connectionStatesByLogicalDeviceId: Map.unmodifiable(connectionStates),
      managedConnections: List<BleManagedConnection>.unmodifiable(connections),
    );

    final logicalDeviceId = _activeLogicalDeviceId;
    if (logicalDeviceId == null) {
      return;
    }
    final connection =
        connections
            .where(
              (connection) => connection.logicalDeviceId == logicalDeviceId,
            )
            .firstOrNull;
    if (connection == null) {
      state = state.copyWith(
        connectionStatus: DeviceConnectionStatus.disconnected,
        connectedDevice: null,
        connectedProduct: null,
        operationProduct: null,
        isSearching: false,
        devices: const [],
        pendingSingleDevice: null,
        connectingDeviceId: null,
        isAwaitingDeviceSelection: false,
      );
      return;
    }
    _projectSelectedConnection(connection);
  }

  void _projectSelectedConnection(BleManagedConnection connection) {
    // Device information UI is projected from the active Entry snapshot. A
    // telemetry update for another connected device must not alter this page.
    state = state.copyWith(
      deviceName: _deviceNameFromConnection(connection),
      batteryLevel: _batteryLevelFromConnection(connection),
    );
    _handleConnectionState(_featureConnectionState(connection.state));
  }

  Map<String, BleConnectionState> _withConnectionState(
    String logicalDeviceId,
    BleConnectionState connectionState,
  ) {
    _knownLogicalDeviceIds.add(logicalDeviceId);
    return Map.unmodifiable(<String, BleConnectionState>{
      ...state.connectionStatesByLogicalDeviceId,
      logicalDeviceId: connectionState,
    });
  }

  BleConnectionState _featureConnectionState(
    BleConnectionState connectionState,
  ) => switch (connectionState) {
    // Controller has no separate discovery/degraded visual state. Expose the
    // five product lifecycle states consistently for every logical device.
    BleConnectionState.discovering => BleConnectionState.connecting,
    BleConnectionState.degraded => BleConnectionState.disconnected,
    _ => connectionState,
  };

  void _handleConnectionState(BleConnectionState connectionState) {
    switch (connectionState) {
      case BleConnectionState.ready:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.connected,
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
          connectedProduct: null,
          operationProduct: null,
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
      operationProduct:
          nextStatus == DeviceConnectionStatus.connecting
              ? state.operationProduct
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
  BleManagedConnection connection,
) async {
  // Keep the historical backend contract unchanged: it expects the confirmed
  // serial when available and otherwise the platform id. The Registry id is
  // sent separately as an additive field.
  final deviceSn =
      connection.serialNumber?.trim().isNotEmpty == true
          ? connection.serialNumber!.trim()
          : connection.platformDeviceId.trim();
  if (deviceSn.isEmpty) {
    AppLogger().warning(
      '[ControllerConnectionFlow] recordConnection skipped: empty deviceSn',
    );
    return;
  }

  final deviceName = _deviceNameFromConnection(connection);
  await ref
      .read(deviceHistoryRepositoryProvider)
      .recordConnection(
        deviceSn: deviceSn,
        logicalDeviceId: connection.logicalDeviceId,
        platformDeviceId: connection.platformDeviceId,
        deviceModel: deviceName.isNotEmpty ? deviceName : null,
      );
  ref.invalidate(hasEverConnectedDeviceProvider);
}

Future<bool> _recordConfirmedProductConnection(
  Ref ref,
  BleManagedConnection connection,
) async {
  final product = BleProfileProductResolver.tryResolveProfileId(
    connection.connectionRecord.profileId,
  );
  if (product == null) {
    AppLogger().info(
      '[ControllerConnectionFlow] product history skipped: '
      'unrecognized confirmed profile ${connection.connectionRecord.profileId}',
    );
    return false;
  }

  await ref
      .read(deviceProductHistoryRepositoryProvider)
      .recordProductConnected(
        product: product,
        connectedAt: DateTime.now(),
        deviceId: connection.platformDeviceId,
        deviceName: _deviceNameFromConnection(connection),
      );
  return true;
}

String _deviceNameFromConnection(BleManagedConnection connection) {
  final telemetryName = connection.deviceInfo['deviceName'];
  if (telemetryName is String && telemetryName.trim().isNotEmpty) {
    return telemetryName.trim();
  }
  return connection.displayName;
}

int _batteryLevelFromConnection(BleManagedConnection connection) {
  final value = connection.deviceInfo['batteryLevel'];
  final batteryLevel = switch (value) {
    int() => value,
    num() => value.toInt(),
    String() => int.tryParse(value),
    _ => null,
  };
  return batteryLevel?.clamp(0, 100) ?? 0;
}
