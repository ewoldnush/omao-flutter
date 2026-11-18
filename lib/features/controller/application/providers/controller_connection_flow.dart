import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/bluetooth/models/ble_device.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/connection/device_connection_orchestrator.dart';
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
    this.connectedDevices = const [],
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

  /// Device snapshots currently available for the Controller target picker.
  ///
  /// This is a read-only projection: selecting one of these entries changes
  /// only the Controller page target. It never connects, disconnects, or
  /// otherwise changes the lifecycle of any Registry entry.
  final List<DeviceConnectionViewState> connectedDevices;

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
    storeConnectedDevices: store.devicesByLogicalDeviceId.values.toList(),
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
    DeviceConnectionViewState? productConnection;
    for (final connection in connectedDevices) {
      if (connection.product == product) {
        productConnection = connection;
        break;
      }
    }
    if (productConnection != null) {
      final connection = productConnection;
      final featureState = _featureConnectionStateForController(
        connection.connectionState,
      );
      return copyWith(
        connectedDevice: connection.legacyDevice,
        connectedProduct: product,
        connectionStatus: _deviceConnectionStatusFor(featureState),
        deviceName: connection.displayName,
        batteryLevel: connection.batteryLevel,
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
    List<DeviceConnectionViewState>? connectedDevices,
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
      connectedDevices: connectedDevices ?? this.connectedDevices,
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
    required this.storeConnectedDevices,
    required this.storeSelectedLogicalDeviceId,
  });

  final OmaoProductId product;
  final ControllerConnectionFlowState flow;
  final DeviceConnectionViewState? device;
  final bool hasConflictingDevices;
  final bool usesStoreSnapshot;
  final List<DeviceConnectionViewState> storeConnectedDevices;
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

  List<DeviceConnectionViewState> get connectedDevices =>
      usesStoreSnapshot ? storeConnectedDevices : flow.connectedDevices;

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
  StreamSubscription<SessionSnapshot>? _sessionSub;
  final Set<String> _knownLogicalDeviceIds = <String>{};

  @override
  ControllerConnectionFlowState build() {
    final deviceConnectionStore = ref.read(deviceConnectionStoreProvider);
    ref.listen<DeviceConnectionStoreState>(
      deviceConnectionStoreProvider,
      (_, next) => _handleDeviceConnectionStore(next),
    );
    ref.listen<DeviceConnectionOperationState>(
      deviceConnectionOrchestratorProvider,
      (_, next) => _handleDeviceOperation(next),
    );
    _sessionSub ??= ref.read(sessionLifecycleProvider).changes.listen((
      snapshot,
    ) {
      if (!snapshot.isActive) {
        _clearForSessionTermination();
      }
    });
    ref.onDispose(() {
      _sessionSub?.cancel();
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
  }) {
    return ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .startDiscovery(productIntent: targetProduct, timeout: timeout);
  }

  Future<void> connectPendingSingleDevice() async {
    await ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .connectPendingSingleCandidate();
  }

  Future<void> stopScan({bool clearDevices = true}) {
    return ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .stopDiscovery();
  }

  Future<void> cancelDeviceSelection() {
    return ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .cancelCandidateSelection();
  }

  Future<void> connectCandidate(BleDeviceCandidate candidate) async {
    final previousTarget =
        ref.read(deviceConnectionStoreProvider).selectedLogicalDeviceId;
    await ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .connect(candidate);
    final store = ref.read(deviceConnectionStoreProvider);
    final selected = store.selectedDevice;
    if (selected != null &&
        selected.logicalDeviceId != previousTarget &&
        selected.connectionState == BleConnectionState.ready) {
      ref.read(oneControllerStateNotifierProvider.notifier).resetIntensities();
      ref.read(controllerProductHistoryReadRefreshProvider.notifier).state++;
    }
  }

  /// Disconnects exactly one Registry-owned logical device.
  ///
  /// The old [disconnect] API remains as a selected-target wrapper while
  /// callers migrate to this explicit operation.
  Future<void> disconnectDevice(String logicalDeviceId) async {
    await ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .disconnect(logicalDeviceId);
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
        .read(deviceConnectionOrchestratorProvider.notifier)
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

  SessionLease? get _activeSessionLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  void _clearForSessionTermination() {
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
      connectedDevices: const [],
      selectedLogicalDeviceId: null,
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
      connectedDevices: store.devicesByLogicalDeviceId.values.toList(),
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

  void _handleDeviceOperation(DeviceConnectionOperationState operation) {
    final wasAwaitingSelection = state.isAwaitingDeviceSelection;
    final isBusy =
        operation.isDiscovering ||
        operation.isConnecting ||
        operation.awaitingCandidateSelection;
    state = state.copyWith(
      devices: operation.candidates,
      isSearching: operation.isDiscovering,
      didTimeout: operation.didTimeout,
      operationProduct: operation.productIntent,
      pendingSingleDevice: operation.pendingSingleCandidate,
      connectingDeviceId: operation.connectingPlatformDeviceId,
      isAwaitingDeviceSelection: operation.awaitingCandidateSelection,
      deviceSheetRequestToken:
          !wasAwaitingSelection && operation.awaitingCandidateSelection
              ? state.deviceSheetRequestToken + 1
              : state.deviceSheetRequestToken,
      connectionStatus:
          isBusy
              ? DeviceConnectionStatus.connecting
              : operation.failure != null
              ? DeviceConnectionStatus.disconnected
              : state.connectionStatus,
      errorMessage: _operationFailureMessage(operation.failure),
    );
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

String? _operationFailureMessage(
  DeviceConnectionOperationFailure? failure,
) => switch (failure) {
  null => null,
  DeviceConnectionOperationFailure.scanFailed => '扫描失败，请重试',
  DeviceConnectionOperationFailure.candidateUnavailable => '设备已离开扫描范围，请重新搜索',
  DeviceConnectionOperationFailure.identityUnconfirmed => '设备识别失败，请重新搜索',
  DeviceConnectionOperationFailure.productMismatch => '搜索到的设备与当前产品不匹配，请重新选择',
  DeviceConnectionOperationFailure.productConnectionLimitReached =>
    '该类型设备已连接，请先断开当前设备',
  DeviceConnectionOperationFailure.connectionFailed => '连接失败，请重试',
};
