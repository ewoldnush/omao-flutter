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
import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/connection/device_capability_catalog.dart';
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
    this.productLogicalDeviceId,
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

  /// Compatibility projection for the currently selected control device.
  /// Shared connection facts live in DeviceConnectionStore.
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

  /// The device represented by a product-scoped [forProduct] projection.
  /// It is null on the global scan-flow state and for an unconnected product.
  final String? productLogicalDeviceId;
  final int deviceSheetRequestToken;
  final bool isAwaitingDeviceSelection;

  bool get hasMultipleDevices => devices.length > 1;

  bool get hasDevices => devices.isNotEmpty;

  bool get isConnected => connectionStatus == DeviceConnectionStatus.connected;

  bool get isConnecting =>
      connectionStatus == DeviceConnectionStatus.connecting;

  bool get hasPendingSingleDevice => pendingSingleDevice != null;

  bool get isSelectedControlTarget =>
      productLogicalDeviceId == null
          ? isConnected
          : productLogicalDeviceId == selectedLogicalDeviceId;

  bool isConnectedTo(OmaoProductId product) =>
      isConnected && connectedProduct == product;

  bool isOperatingFor(OmaoProductId product) =>
      operationProduct == product && !isConnected;

  /// Builds the product-scoped page contract from the shared Store.
  /// Confirmed connection facts belong to the Store; this Flow only supplies
  /// scan and candidate-selection state.
  ControllerProductConnectionView productView(
    OmaoProductId product,
    DeviceConnectionStoreState store,
  ) => ControllerProductConnectionView(
    product: product,
    flow: this,
    device: store.activeDeviceForProduct(product),
    hasConflictingDevices: store.hasConflictingDevicesForProduct(product),
    usesStoreSnapshot: store.devicesByLogicalDeviceId.isNotEmpty,
    storeManagedConnections: store.managedConnections,
    storeSelectedLogicalDeviceId: store.selectedLogicalDeviceId,
  );

  /// Returns a product-scoped compatibility projection.
  ///
  /// Connection facts come from the shared Device Connection Store and may
  /// contain multiple products. This method lets older Controller pages render
  /// their own device without treating the selected control target as the only
  /// connected device.
  @Deprecated('Use productView(product, store) from Controller pages.')
  ControllerConnectionFlowState forProduct(OmaoProductId product) {
    BleManagedConnection? productConnection;
    for (final connection in managedConnections) {
      final resolvedProduct = BleProfileProductResolver.tryResolveProfileId(
        connection.connectionRecord.profileId,
      );
      if (resolvedProduct == product) {
        productConnection = connection;
        break;
      }
    }
    if (productConnection != null) {
      final connection = productConnection;
      final featureState = _featureConnectionStateForController(
        connection.state,
      );
      return copyWith(
        connectedDevice: BleDevice(
          id: connection.platformDeviceId,
          name: _deviceNameFromConnection(connection),
          rssi: 0,
          isConnected: featureState == BleConnectionState.ready,
        ),
        connectedProduct: product,
        connectionStatus: _deviceConnectionStatusFor(featureState),
        deviceName: _deviceNameFromConnection(connection),
        batteryLevel: _batteryLevelFromConnection(connection),
        productLogicalDeviceId: connection.logicalDeviceId,
      );
    }
    // Test fixtures and a small number of compatibility callers may still
    // construct the legacy single-device projection directly. Preserve that
    // behavior while production connection facts migrate through the Store.
    if (isConnectedTo(product)) return this;
    if (isOperatingFor(product)) return this;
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
    Object? productLogicalDeviceId = _sentinel,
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
      productLogicalDeviceId:
          identical(productLogicalDeviceId, _sentinel)
              ? this.productLogicalDeviceId
              : productLogicalDeviceId as String?,
      deviceSheetRequestToken:
          deviceSheetRequestToken ?? this.deviceSheetRequestToken,
      isAwaitingDeviceSelection:
          isAwaitingDeviceSelection ?? this.isAwaitingDeviceSelection,
    );
  }
}

/// Product-scoped contract for a Controller page.
///
/// Once Registry has produced a Store snapshot this view never falls back to
/// the Flow's selected-device compatibility fields. The empty-Store branch is
/// retained only for existing widget fixtures that construct legacy Flow state
/// directly while they are migrated to provide a Store snapshot.
class ControllerProductConnectionView {
  const ControllerProductConnectionView({
    required this.product,
    required this.flow,
    required this.device,
    required this.hasConflictingDevices,
    required this.usesStoreSnapshot,
    required this.storeManagedConnections,
    required this.storeSelectedLogicalDeviceId,
  });

  final OmaoProductId product;
  final ControllerConnectionFlowState flow;
  final DeviceConnectionViewState? device;
  final bool hasConflictingDevices;
  final bool usesStoreSnapshot;
  final List<BleManagedConnection> storeManagedConnections;
  final String? storeSelectedLogicalDeviceId;

  bool get isConnected =>
      !hasConflictingDevices &&
      (device?.connectionState == BleConnectionState.ready ||
          (!usesStoreSnapshot && flow.isConnectedTo(product)));

  bool get isConnecting =>
      !hasConflictingDevices &&
      (device?.connectionState == BleConnectionState.connecting ||
          device?.connectionState == BleConnectionState.reconnecting ||
          (flow.operationProduct == product && flow.isConnecting));

  DeviceConnectionStatus get connectionStatus {
    if (hasConflictingDevices) return DeviceConnectionStatus.disconnected;
    final current = device;
    if (current != null) {
      return _deviceConnectionStatusFor(current.connectionState);
    }
    if (!usesStoreSnapshot && flow.isConnectedTo(product)) {
      return flow.connectionStatus;
    }
    if (flow.operationProduct == product) return flow.connectionStatus;
    return DeviceConnectionStatus.disconnected;
  }

  String get deviceName {
    if (device != null) return device!.displayName;
    if (!usesStoreSnapshot && flow.isConnectedTo(product)) {
      return flow.deviceName;
    }
    return 'OMAO';
  }

  int get batteryLevel {
    if (device != null) return device!.batteryLevel;
    if (!usesStoreSnapshot && flow.isConnectedTo(product)) {
      return flow.batteryLevel;
    }
    return 0;
  }

  String? get productLogicalDeviceId => device?.logicalDeviceId;

  bool get isSelectedControlTarget =>
      productLogicalDeviceId != null &&
      productLogicalDeviceId == selectedLogicalDeviceId;

  List<BleManagedConnection> get managedConnections =>
      usesStoreSnapshot ? storeManagedConnections : flow.managedConnections;

  String? get selectedLogicalDeviceId =>
      usesStoreSnapshot
          ? storeSelectedLogicalDeviceId
          : flow.selectedLogicalDeviceId;
}

const _sentinel = Object();

final controllerConnectionFlowProvider = NotifierProvider<
  ControllerConnectionFlowController,
  ControllerConnectionFlowState
>(ControllerConnectionFlowController.new);

class ControllerConnectionFlowController
    extends Notifier<ControllerConnectionFlowState> {
  StreamSubscription<List<BleDeviceCandidate>>? _scanSub;
  StreamSubscription<SessionSnapshot>? _sessionSub;
  final Set<String> _knownLogicalDeviceIds = <String>{};
  Timer? _firstDeviceWindowTimer;
  Timer? _timeoutTimer;

  @override
  ControllerConnectionFlowState build() {
    final deviceConnectionStore = ref.read(deviceConnectionStoreProvider);
    ref.listen<DeviceConnectionStoreState>(
      deviceConnectionStoreProvider,
      (_, next) => _handleDeviceConnectionStore(next),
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
      _sessionSub?.cancel();
      _firstDeviceWindowTimer?.cancel();
      _timeoutTimer?.cancel();
    });

    // Registry lifecycle facts belong to the shared Device application layer.
    // Controller only projects the selected target for transitional UI APIs.
    Future<void>.microtask(
      () => _handleDeviceConnectionStore(deviceConnectionStore),
    );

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
    // A post-connect persistence failure must release only the Registry entry
    // established by this invocation. This local value replaces the former
    // single-device `_activeLogicalDeviceId` field now that multiple Registry
    // entries can coexist.
    String? connectedLogicalDeviceId;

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
      _knownLogicalDeviceIds.add(logicalDeviceId);
      connectedLogicalDeviceId = logicalDeviceId;
      // A Registry success is not complete for feature consumption until the
      // matching Entry snapshot is available. Bindings, UI details and backend
      // history must all use this one logical-device-scoped source rather than
      // the transient result or a legacy singleton Manager.
      final connection = registry.connectionOf(logicalDeviceId);
      if (connection == null) {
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
      final bindingWrite = await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: platformDeviceId,
          logicalDeviceId: logicalDeviceId,
          platformDeviceId: platformDeviceId,
          serialNumber:
              serialNumber == null || serialNumber.isEmpty
                  ? null
                  : serialNumber,
          profileId: record.profileId,
          capabilityVersion: DeviceCapabilityCatalog.resolve(record.profileId)?.version,
          deviceName: deviceName,
          boundAt: DateTime.now(),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      if (!lease.isCurrent) {
        // A write may finish after logout. The receipt limits compensation to
        // this exact write, so another product or a newer session cannot be
        // deactivated by a stale connection task.
        await repository.deleteBindingIfWriteTokenMatches(
          bindingWrite.logicalDeviceId,
          bindingWrite.writeToken,
        );
        return;
      }
      ref.invalidate(deviceBindingsProvider);
      ref.invalidate(deviceBindingByLogicalDeviceProvider(logicalDeviceId));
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

      // Selection is shared app state. It changes the current control target
      // but never owns or replaces other Registry entries.
      ref
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent(logicalDeviceId);
      state = state.copyWith(
        isSearching: false,
        operationProduct: null,
        devices: const [],
        connectingDeviceId: null,
        pendingSingleDevice: null,
        isAwaitingDeviceSelection: false,
        selectedLogicalDeviceId: logicalDeviceId,
      );
    } catch (error, stackTrace) {
      // A disconnect caused by logout can make the old connect future fail
      // after the session is already gone. Never surface that stale failure
      // in the anonymous or next-account UI.
      if (!lease.isCurrent) return;
      AppLogger().error(
        '[ControllerConnectionFlow] post-connect setup failed; '
        'releasing registry connection '
        'logicalDeviceId=$connectedLogicalDeviceId',
        error: error,
        stackTrace: stackTrace,
      );
      // A Registry connection may already be ready when a later feature-side
      // persistence step fails. Release it before reporting the failure so a
      // retry does not hit the one-device-per-profile limit.
      if (connectedLogicalDeviceId != null) {
        await registry.requestDisconnect(connectedLogicalDeviceId);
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

  /// Disconnects exactly one Registry-owned logical device.
  ///
  /// The old [disconnect] API remains as a selected-target wrapper while
  /// callers migrate to this explicit operation.
  Future<void> disconnectDevice(String logicalDeviceId) async {
    final registry = ref.read(bleConnectionRegistryProvider);
    final isSelectedTarget = state.selectedLogicalDeviceId == logicalDeviceId;
    // requestDisconnect synchronously invalidates the user connection intent
    // before it starts the asynchronous physical disconnect. Do this before
    // awaiting stopScan: a platform link-loss event during scan shutdown must
    // never be allowed to start an authorized recovery.
    final localScanCleanup =
        isSelectedTarget
            ? _stopScanInternal(
              clearDevices: false,
              stopManagerScan: false,
              clearPendingSingleDevice: true,
              nextStatus: DeviceConnectionStatus.disconnecting,
            )
            : Future<void>.value();
    final disconnectFuture = registry.requestDisconnect(logicalDeviceId);

    try {
      await localScanCleanup;
      if (isSelectedTarget) {
        await registry.stopDiscovery();
      }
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
          connectionStatus:
              isSelectedTarget
                  ? DeviceConnectionStatus.disconnected
                  : state.connectionStatus,
          connectedDevice: isSelectedTarget ? null : _sentinel,
          connectedProduct: isSelectedTarget ? null : _sentinel,
          operationProduct: isSelectedTarget ? null : _sentinel,
          connectingDeviceId: isSelectedTarget ? null : _sentinel,
          isSearching: isSelectedTarget ? false : null,
          devices: isSelectedTarget ? const [] : null,
          pendingSingleDevice: isSelectedTarget ? null : _sentinel,
          isAwaitingDeviceSelection: isSelectedTarget ? false : null,
          connectionStatesByLogicalDeviceId: _withConnectionState(
            logicalDeviceId,
            BleConnectionState.disconnected,
          ),
        );
        if (isSelectedTarget) {
          ref.read(deviceConnectionStoreProvider.notifier).selectCurrent(null);
        }
      }
    }
  }

  Future<void> disconnect() {
    final logicalDeviceId = state.selectedLogicalDeviceId;
    return logicalDeviceId == null
        ? Future<void>.value()
        : disconnectDevice(logicalDeviceId);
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
    ref
        .read(deviceConnectionStoreProvider.notifier)
        .selectCurrent(logicalDeviceId);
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

  void _handleDeviceConnectionStore(DeviceConnectionStoreState store) {
    final activeSessionLease = _activeSessionLease;
    if (activeSessionLease == null || !activeSessionLease.isCurrent) {
      return;
    }

    final connectionStates = <String, BleConnectionState>{
      for (final logicalDeviceId in _knownLogicalDeviceIds)
        logicalDeviceId: BleConnectionState.disconnected,
    };
    for (final device in store.devicesByLogicalDeviceId.values) {
      _knownLogicalDeviceIds.add(device.logicalDeviceId);
      connectionStates[device.logicalDeviceId] = device.connectionState;
    }
    state = state.copyWith(
      connectionStatesByLogicalDeviceId: Map.unmodifiable(connectionStates),
      managedConnections: store.managedConnections,
      selectedLogicalDeviceId: store.selectedLogicalDeviceId,
    );

    final selected = store.selectedDevice;
    if (selected == null) {
      if (state.selectedLogicalDeviceId == null) {
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnected,
          connectedDevice: null,
          connectedProduct: null,
          deviceName: 'OMAO',
          batteryLevel: 0,
        );
      }
      return;
    }
    _projectSelectedDevice(selected);
  }

  void _projectSelectedDevice(DeviceConnectionViewState device) {
    // This is a compatibility projection for Controller surfaces which have
    // not yet consumed DeviceConnectionStore directly. The shared Store stays
    // the single source of truth for all connection lifecycle facts.
    state = state.copyWith(
      connectedDevice: device.legacyDevice,
      connectedProduct: device.product,
      deviceName: device.displayName,
      batteryLevel: device.batteryLevel,
    );
    _handleConnectionState(device.connectionState);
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

BleConnectionState _featureConnectionStateForController(
  BleConnectionState connectionState,
) => switch (connectionState) {
  BleConnectionState.discovering => BleConnectionState.connecting,
  BleConnectionState.degraded => BleConnectionState.disconnected,
  _ => connectionState,
};

DeviceConnectionStatus _deviceConnectionStatusFor(
  BleConnectionState connectionState,
) => switch (connectionState) {
  BleConnectionState.ready => DeviceConnectionStatus.connected,
  BleConnectionState.connecting ||
  BleConnectionState.discovering ||
  BleConnectionState.reconnecting => DeviceConnectionStatus.connecting,
  BleConnectionState.disconnecting => DeviceConnectionStatus.disconnecting,
  BleConnectionState.disconnected ||
  BleConnectionState.degraded => DeviceConnectionStatus.disconnected,
};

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
