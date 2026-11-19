import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../device/application/connection/device_connection_orchestrator.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/connection/selected_device_context_provider.dart';
import '../../../device/domain/models/device_connection_state.dart';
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
  final DeviceRuntimeSnapshot? connectedDevice;

  /// Compatibility projection for the currently selected control device.
  /// Shared connection facts live in Device's runtime directory.
  final OmaoProductId? connectedProduct;

  /// Product page that started the current scan or connection operation.
  /// This is UI intent, not a BLE profile-selection rule.
  final OmaoProductId? operationProduct;
  final BleDeviceCandidate? pendingSingleDevice;
  final String? connectingDeviceId;

  /// Latest Device lifecycle state for every logical device seen by this
  /// session. Entries that leave the runtime directory remain observable as
  /// [DeviceConnectionState.offline], so consumers do not need to infer a
  /// terminal state from a missing map key.
  final Map<String, DeviceConnectionState> connectionStatesByLogicalDeviceId;

  /// Device snapshots currently available for the Controller target picker.
  ///
  /// This is a read-only projection: selecting one of these entries changes
  /// only the Controller page target. It never connects, disconnects, or
  /// otherwise changes the lifecycle of any Registry entry.
  final List<DeviceRuntimeSnapshot> connectedDevices;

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

  /// Builds the product-scoped page contract from the runtime directory.
  /// Confirmed connection facts belong to Device; this Flow only supplies
  /// scan and candidate-selection state.
  ControllerProductConnectionView productView(
    OmaoProductId product,
    DeviceConnectionRuntimeCatalog runtimeCatalog,
  ) => ControllerProductConnectionView(
    product: product,
    flow: this,
    device: _singleRuntimeDeviceForProduct(runtimeCatalog.devices, product),
    hasConflictingDevices:
        runtimeCatalog.devices
            .where((device) => device.product == product)
            .length >
        1,
    usesRuntimeCatalog: runtimeCatalog.devices.isNotEmpty,
    runtimeConnectedDevices: runtimeCatalog.devices,
    runtimeSelectedLogicalDeviceId: selectedLogicalDeviceId,
  );

  /// Returns a product-scoped compatibility projection.
  ///
  /// Connection facts come from the shared Device runtime directory and may
  /// contain multiple products. This method lets older Controller pages render
  /// their own device without treating the selected control target as the only
  /// connected device.
  @Deprecated('Use productView(product, store) from Controller pages.')
  ControllerConnectionFlowState forProduct(OmaoProductId product) {
    DeviceRuntimeSnapshot? productConnection;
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
        connectedDevice: connection,
        connectedProduct: product,
        connectionStatus: _deviceConnectionStatusFor(featureState),
        deviceName: connection.displayName,
        batteryLevel: 0,
        productLogicalDeviceId: connection.logicalDeviceId,
      );
    }
    // Test fixtures and a small number of compatibility callers may still
    // construct the legacy single-device projection directly. Preserve that
    // behavior while production connection facts migrate through Device.
    if (isConnectedTo(product)) return this;
    if (isOperatingFor(product)) return this;
    return const ControllerConnectionFlowState();
  }

  DeviceConnectionState connectionStateFor(String logicalDeviceId) =>
      connectionStatesByLogicalDeviceId[logicalDeviceId] ??
      DeviceConnectionState.offline;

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
    Map<String, DeviceConnectionState>? connectionStatesByLogicalDeviceId,
    List<DeviceRuntimeSnapshot>? connectedDevices,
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
              : connectedDevice as DeviceRuntimeSnapshot?,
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
/// Once Device has produced a runtime snapshot this view never falls back to
/// the Flow's selected-device compatibility fields. The empty-directory branch is
/// retained only for existing widget fixtures that construct legacy Flow state
/// directly while they are migrated to provide a runtime snapshot.
class ControllerProductConnectionView {
  const ControllerProductConnectionView({
    required this.product,
    required this.flow,
    required this.device,
    required this.hasConflictingDevices,
    required this.usesRuntimeCatalog,
    required this.runtimeConnectedDevices,
    required this.runtimeSelectedLogicalDeviceId,
  });

  final OmaoProductId product;
  final ControllerConnectionFlowState flow;
  final DeviceRuntimeSnapshot? device;
  final bool hasConflictingDevices;
  final bool usesRuntimeCatalog;
  final List<DeviceRuntimeSnapshot> runtimeConnectedDevices;
  final String? runtimeSelectedLogicalDeviceId;

  bool get isConnected =>
      !hasConflictingDevices &&
      (device?.connectionState == DeviceConnectionState.ready ||
          (!usesRuntimeCatalog && flow.isConnectedTo(product)));

  bool get isConnecting =>
      !hasConflictingDevices &&
      (device?.connectionState == DeviceConnectionState.connecting ||
          device?.connectionState == DeviceConnectionState.reconnecting ||
          (flow.operationProduct == product && flow.isConnecting));

  DeviceConnectionStatus get connectionStatus {
    if (hasConflictingDevices) return DeviceConnectionStatus.disconnected;
    final current = device;
    if (current != null) {
      return _deviceConnectionStatusFor(current.connectionState);
    }
    if (!usesRuntimeCatalog && flow.isConnectedTo(product)) {
      return flow.connectionStatus;
    }
    if (flow.operationProduct == product) return flow.connectionStatus;
    return DeviceConnectionStatus.disconnected;
  }

  String get deviceName {
    if (device != null) return device!.displayName;
    if (!usesRuntimeCatalog && flow.isConnectedTo(product)) {
      return flow.deviceName;
    }
    return 'OMAO';
  }

  int get batteryLevel {
    if (!usesRuntimeCatalog && flow.isConnectedTo(product)) {
      return flow.batteryLevel;
    }
    return 0;
  }

  String? get productLogicalDeviceId => device?.logicalDeviceId;

  bool get isSelectedControlTarget =>
      productLogicalDeviceId != null &&
      productLogicalDeviceId == selectedLogicalDeviceId;

  List<DeviceRuntimeSnapshot> get connectedDevices =>
      usesRuntimeCatalog ? runtimeConnectedDevices : flow.connectedDevices;

  String? get selectedLogicalDeviceId =>
      usesRuntimeCatalog
          ? runtimeSelectedLogicalDeviceId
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
    final runtimeCatalog = ref.read(deviceConnectionRuntimeCatalogProvider);
    final selectedLogicalDeviceId =
        ref.read(selectedDeviceContextProvider).logicalDeviceId;
    ref.listen<DeviceConnectionRuntimeCatalog>(
      deviceConnectionRuntimeCatalogProvider,
      (_, next) => _handleRuntimeCatalog(next),
    );
    ref.listen<SelectedDeviceContext>(
      selectedDeviceContextProvider,
      (_, next) => _handleSelectedLogicalDeviceId(next.logicalDeviceId),
    );
    ref.listen<DeviceConnectionOrchestratorState>(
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

    // Runtime lifecycle facts belong to the shared Device application layer.
    // Controller only projects the selected target for transitional UI APIs.
    Future<void>.microtask(() {
      _handleSelectedLogicalDeviceId(selectedLogicalDeviceId);
      _handleRuntimeCatalog(runtimeCatalog);
    });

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
    final previousTarget = state.selectedLogicalDeviceId;
    await ref
        .read(deviceConnectionOrchestratorProvider.notifier)
        .connect(candidate);
    final selected = ref.read(controllerSelectedDeviceRuntimeProvider);
    if (selected != null &&
        selected.logicalDeviceId != previousTarget &&
        selected.connectionState == DeviceConnectionState.ready) {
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

  void _handleSelectedLogicalDeviceId(String? selectedLogicalDeviceId) {
    if (state.selectedLogicalDeviceId == selectedLogicalDeviceId) return;
    state = state.copyWith(selectedLogicalDeviceId: selectedLogicalDeviceId);
    final selected =
        selectedLogicalDeviceId == null
            ? null
            : ref.read(deviceRuntimeProvider(selectedLogicalDeviceId));
    if (selected == null) {
      state = state.copyWith(
        connectionStatus: DeviceConnectionStatus.disconnected,
        connectedDevice: null,
        connectedProduct: null,
        deviceName: 'OMAO',
        batteryLevel: 0,
      );
      return;
    }
    _projectSelectedDevice(selected);
  }

  void _handleRuntimeCatalog(DeviceConnectionRuntimeCatalog catalog) {
    final activeSessionLease = _activeSessionLease;
    if (activeSessionLease == null || !activeSessionLease.isCurrent) {
      return;
    }

    final connectionStates = <String, DeviceConnectionState>{
      for (final logicalDeviceId in _knownLogicalDeviceIds)
        logicalDeviceId: DeviceConnectionState.offline,
    };
    for (final device in catalog.devices) {
      _knownLogicalDeviceIds.add(device.logicalDeviceId);
      connectionStates[device.logicalDeviceId] = device.connectionState;
    }
    state = state.copyWith(
      connectionStatesByLogicalDeviceId: Map.unmodifiable(connectionStates),
      connectedDevices: catalog.devices,
    );

    final selectedLogicalDeviceId = state.selectedLogicalDeviceId;
    final selected =
        selectedLogicalDeviceId == null
            ? null
            : catalog.deviceOf(selectedLogicalDeviceId);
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

  void _handleDeviceOperation(DeviceConnectionOrchestratorState operation) {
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

  void _projectSelectedDevice(DeviceRuntimeSnapshot device) {
    // This remains a compatibility projection for Controller surfaces. The
    // Device runtime directory is the single source of connection facts.
    state = state.copyWith(
      connectedDevice: device,
      connectedProduct: device.product,
      deviceName: device.displayName,
      batteryLevel: 0,
    );
    _handleConnectionState(device.connectionState);
  }

  void _handleConnectionState(DeviceConnectionState connectionState) {
    switch (connectionState) {
      case DeviceConnectionState.ready:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.connected,
          devices: const [],
          connectingDeviceId: null,
          pendingSingleDevice: null,
          isAwaitingDeviceSelection: false,
        );
        return;
      case DeviceConnectionState.connecting:
      case DeviceConnectionState.reconnecting:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.connecting,
        );
        return;
      case DeviceConnectionState.offline:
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
      case DeviceConnectionState.disconnecting:
        state = state.copyWith(
          connectionStatus: DeviceConnectionStatus.disconnecting,
        );
        return;
    }
  }
}

DeviceConnectionState _featureConnectionStateForController(
  DeviceConnectionState connectionState,
) => switch (connectionState) {
  _ => connectionState,
};

DeviceConnectionStatus _deviceConnectionStatusFor(
  DeviceConnectionState connectionState,
) => switch (connectionState) {
  DeviceConnectionState.ready => DeviceConnectionStatus.connected,
  DeviceConnectionState.connecting ||
  DeviceConnectionState.reconnecting => DeviceConnectionStatus.connecting,
  DeviceConnectionState.disconnecting => DeviceConnectionStatus.disconnecting,
  DeviceConnectionState.offline => DeviceConnectionStatus.disconnected,
};

DeviceRuntimeSnapshot? _singleRuntimeDeviceForProduct(
  List<DeviceRuntimeSnapshot> devices,
  OmaoProductId product,
) {
  final matches = devices.where((device) => device.product == product);
  return matches.length == 1 ? matches.single : null;
}

String? _operationFailureMessage(
  DeviceConnectionOperationFailure? failure,
) => switch (failure) {
  null => null,
  DeviceConnectionOperationFailure.scanFailed => '扫描失败，请重试',
  DeviceConnectionOperationFailure.candidateUnavailable => '设备已离开扫描范围，请重新搜索',
  DeviceConnectionOperationFailure.identityUnconfirmed => '设备识别失败，请重新搜索',
  DeviceConnectionOperationFailure.unsupportedProfile => '该设备暂不受支持，请重新选择',
  DeviceConnectionOperationFailure.productMismatch => '搜索到的设备与当前产品不匹配，请重新选择',
  DeviceConnectionOperationFailure.productConnectionLimitReached =>
    '该类型设备已连接，请先断开当前设备',
  DeviceConnectionOperationFailure.connectionFailed => '连接失败，请重试',
};
