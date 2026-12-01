import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../device/application/connection/device_connection_orchestrator.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/domain/models/device_connection_state.dart';
import '../../domain/models/device_connection_status.dart';
import 'controller_product_providers.dart';

class ControllerConnectionFlowState {
  const ControllerConnectionFlowState({
    this.devices = const [],
    this.deviceName = 'OMAO',
    this.batteryLevel = 0,
    this.connectionStatus = DeviceConnectionStatus.disconnected,
    this.isSearching = false,
    this.errorMessage,
    this.infoMessage,
    this.connectedDevice,
    this.connectedProduct,
    this.operationProduct,
    this.pendingSingleDevice,
    this.connectingDeviceId,
    this.connectionStatesByLogicalDeviceId = const {},
    this.connectedDevices = const [],
    this.productLogicalDeviceId,
    this.deviceSheetRequestToken = 0,
    this.isAwaitingDeviceSelection = false,
    this.productPageFocusIntent,
  });

  /// Feature-visible, yet-to-be-confirmed BLE candidates.
  final List<DeviceDiscoveryCandidate> devices;
  final String deviceName;
  final int batteryLevel;
  final DeviceConnectionStatus connectionStatus;
  final bool isSearching;
  final String? errorMessage;
  final String? infoMessage;
  final DeviceRuntimeSnapshot? connectedDevice;

  /// Compatibility projection for the currently selected control device.
  /// Shared connection facts live in Device's runtime directory.
  final OmaoProductId? connectedProduct;

  /// Product page that started the current scan or connection operation.
  /// This is UI intent, not a BLE profile-selection rule.
  final OmaoProductId? operationProduct;
  final DeviceDiscoveryCandidate? pendingSingleDevice;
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

  /// The device represented by a product-scoped [forProduct] projection.
  /// It is null on the global scan-flow state and for an unconnected product.
  final String? productLogicalDeviceId;
  final int deviceSheetRequestToken;
  final bool isAwaitingDeviceSelection;
  final ControllerProductPageFocusIntent? productPageFocusIntent;

  bool get hasMultipleDevices => devices.length > 1;

  bool get hasDevices => devices.isNotEmpty;

  bool get isConnected => connectionStatus == DeviceConnectionStatus.connected;

  bool get isConnecting =>
      connectionStatus == DeviceConnectionStatus.connecting;

  bool get hasPendingSingleDevice => pendingSingleDevice != null;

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
    runtimeConnectedDevices: runtimeCatalog.devices,
  );

  DeviceConnectionState connectionStateFor(String logicalDeviceId) =>
      connectionStatesByLogicalDeviceId[logicalDeviceId] ??
      DeviceConnectionState.offline;

  bool get shouldKeepSearchContent =>
      isSearching ||
      isConnecting ||
      hasDevices ||
      hasPendingSingleDevice ||
      isAwaitingDeviceSelection;

  ControllerConnectionFlowState copyWith({
    List<DeviceDiscoveryCandidate>? devices,
    String? deviceName,
    int? batteryLevel,
    DeviceConnectionStatus? connectionStatus,
    bool? isSearching,
    Object? errorMessage = _sentinel,
    Object? infoMessage = _sentinel,
    Object? connectedDevice = _sentinel,
    Object? connectedProduct = _sentinel,
    Object? operationProduct = _sentinel,
    Object? pendingSingleDevice = _sentinel,
    Object? connectingDeviceId = _sentinel,
    Map<String, DeviceConnectionState>? connectionStatesByLogicalDeviceId,
    List<DeviceRuntimeSnapshot>? connectedDevices,
    Object? productLogicalDeviceId = _sentinel,
    int? deviceSheetRequestToken,
    bool? isAwaitingDeviceSelection,
    Object? productPageFocusIntent = _sentinel,
  }) {
    return ControllerConnectionFlowState(
      devices: devices ?? this.devices,
      deviceName: deviceName ?? this.deviceName,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      isSearching: isSearching ?? this.isSearching,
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
              : pendingSingleDevice as DeviceDiscoveryCandidate?,
      connectingDeviceId:
          identical(connectingDeviceId, _sentinel)
              ? this.connectingDeviceId
              : connectingDeviceId as String?,
      connectionStatesByLogicalDeviceId:
          connectionStatesByLogicalDeviceId ??
          this.connectionStatesByLogicalDeviceId,
      connectedDevices: connectedDevices ?? this.connectedDevices,
      productLogicalDeviceId:
          identical(productLogicalDeviceId, _sentinel)
              ? this.productLogicalDeviceId
              : productLogicalDeviceId as String?,
      deviceSheetRequestToken:
          deviceSheetRequestToken ?? this.deviceSheetRequestToken,
      isAwaitingDeviceSelection:
          isAwaitingDeviceSelection ?? this.isAwaitingDeviceSelection,
      productPageFocusIntent:
          identical(productPageFocusIntent, _sentinel)
              ? this.productPageFocusIntent
              : productPageFocusIntent as ControllerProductPageFocusIntent?,
    );
  }
}

class ControllerProductPageFocusIntent {
  const ControllerProductPageFocusIntent({
    required this.product,
    required this.successToken,
  });

  final OmaoProductId product;
  final int successToken;
}

/// Product-scoped contract for a Controller page.
///
/// Device's runtime directory is the sole source of confirmed connection facts.
class ControllerProductConnectionView {
  const ControllerProductConnectionView({
    required this.product,
    required this.flow,
    required this.device,
    required this.hasConflictingDevices,
    required this.runtimeConnectedDevices,
  });

  final OmaoProductId product;
  final ControllerConnectionFlowState flow;
  final DeviceRuntimeSnapshot? device;
  final bool hasConflictingDevices;
  final List<DeviceRuntimeSnapshot> runtimeConnectedDevices;

  bool get isConnected =>
      !hasConflictingDevices &&
      device?.connectionState == DeviceConnectionState.ready;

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
    if (flow.operationProduct == product) return flow.connectionStatus;
    return DeviceConnectionStatus.disconnected;
  }

  String get deviceName {
    if (device != null) return device!.displayName;
    return 'OMAO';
  }

  int get batteryLevel {
    return 0;
  }

  String? get productLogicalDeviceId => device?.logicalDeviceId;

  /// A page is always bound to its own exact product device, never a global
  /// Controller selection.
  bool get isSelectedControlTarget => isConnected;

  List<DeviceRuntimeSnapshot> get connectedDevices => runtimeConnectedDevices;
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
  String? _operationLogicalDeviceId;
  String? _pendingProductPageFocusLogicalDeviceId;
  String? _processedCompletedLogicalDeviceId;
  var _nextProductPageSuccessToken = 0;

  @override
  ControllerConnectionFlowState build() {
    final runtimeCatalog = ref.read(deviceConnectionRuntimeCatalogProvider);
    ref.listen<DeviceConnectionRuntimeCatalog>(
      deviceConnectionRuntimeCatalogProvider,
      (_, next) => _handleRuntimeCatalog(next),
    );
    ref.listen<DeviceConnectionOperationState>(
      deviceConnectionOperationStateProvider,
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
    Future<void>.microtask(() {
      _handleRuntimeCatalog(runtimeCatalog);
    });

    return const ControllerConnectionFlowState(
      connectionStatus: DeviceConnectionStatus.disconnected,
    );
  }

  Future<void> startScan({OmaoProductId? targetProduct}) {
    // Device owns discovery/connection lifecycle. Controller only records
    // which product page initiated this transient operation so that its own
    // page, rather than every Controller page, can render the progress state.
    state = state.copyWith(
      operationProduct: targetProduct,
      connectionStatus:
          targetProduct == null
              ? state.connectionStatus
              : DeviceConnectionStatus.connecting,
      errorMessage: null,
    );
    return ref
        .read(deviceConnectionActionsProvider)
        .startDiscovery(productIntent: targetProduct);
  }

  Future<void> connectPendingSingleDevice() async {
    final candidate = state.pendingSingleDevice;
    if (candidate != null) {
      await connectCandidate(candidate);
    }
  }

  Future<void> stopScan({bool clearDevices = true}) {
    return ref.read(deviceConnectionActionsProvider).stopDiscovery();
  }

  Future<void> cancelDeviceSelection() {
    return ref.read(deviceConnectionActionsProvider).cancelCandidateSelection();
  }

  Future<void> connectCandidate(
    DeviceDiscoveryCandidate publicCandidate,
  ) async {
    await ref
        .read(deviceConnectionActionsProvider)
        .connectCandidate(publicCandidate.ref);
    final completed = ref.read(deviceConnectionOperationStateProvider);
    if (completed case DeviceConnectionCompleted(:final logicalDeviceId)) {
      _handleCompletedDeviceConnection(logicalDeviceId);
    }
  }

  /// Disconnects exactly one Registry-owned logical device.
  Future<void> disconnectDevice(String logicalDeviceId) async {
    await ref.read(deviceConnectionActionsProvider).disconnect(logicalDeviceId);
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

  void consumeProductPageFocusIntent(int successToken) {
    if (state.productPageFocusIntent?.successToken != successToken) return;
    state = state.copyWith(productPageFocusIntent: null);
  }

  SessionLease? get _activeSessionLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  void _clearForSessionTermination() {
    _knownLogicalDeviceIds.clear();
    _operationLogicalDeviceId = null;
    _pendingProductPageFocusLogicalDeviceId = null;
    _processedCompletedLogicalDeviceId = null;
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
      connectionStatesByLogicalDeviceId: const {},
      connectedDevices: const [],
      productPageFocusIntent: null,
    );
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
    final operationDevice = switch (_operationLogicalDeviceId) {
      final logicalDeviceId? => catalog.deviceOf(logicalDeviceId),
      null => null,
    };
    if (operationDevice != null) {
      _projectOperationDevice(operationDevice);
      _publishPendingProductPageFocus(operationDevice);
    } else if (_operationLogicalDeviceId != null) {
      state = state.copyWith(
        connectionStatus: DeviceConnectionStatus.disconnected,
        connectedDevice: null,
        connectedProduct: null,
      );
    }
  }

  void _handleDeviceOperation(DeviceConnectionOperationState operation) {
    if (operation is! DeviceConnectionCompleted) {
      _processedCompletedLogicalDeviceId = null;
    }
    final candidates = switch (operation) {
      DeviceDiscovering(:final candidates) ||
      DeviceCandidateSelectionRequired(:final candidates) => candidates,
      _ => const <DeviceDiscoveryCandidate>[],
    };
    final isAwaitingSelection = operation is DeviceCandidateSelectionRequired;
    final isBusy =
        operation is DeviceDiscovering ||
        operation is DeviceCandidateSelectionRequired ||
        operation is DeviceConnecting;
    final isTerminal =
        operation is DeviceConnectionIdle ||
        operation is DeviceDiscoveryCompleted ||
        operation is DeviceConnectionCompleted ||
        operation is DeviceConnectionFailed;
    state = state.copyWith(
      devices: candidates,
      isSearching: operation is DeviceDiscovering,
      pendingSingleDevice: candidates.length == 1 ? candidates.single : null,
      connectingDeviceId:
          operation is DeviceConnecting ? operation.attempt.displayName : null,
      isAwaitingDeviceSelection: isAwaitingSelection,
      deviceSheetRequestToken:
          !state.isAwaitingDeviceSelection && isAwaitingSelection
              ? state.deviceSheetRequestToken + 1
              : state.deviceSheetRequestToken,
      connectionStatus:
          isBusy
              ? DeviceConnectionStatus.connecting
              : operation is DeviceConnectionFailed
              ? DeviceConnectionStatus.disconnected
              : operation is DeviceConnectionIdle ||
                  operation is DeviceDiscoveryCompleted
              ? DeviceConnectionStatus.disconnected
              : state.connectionStatus,
      operationProduct: isTerminal ? null : state.operationProduct,
      errorMessage:
          operation is DeviceConnectionFailed
              ? _operationFailureMessage(operation.reason)
              : null,
    );
    if (operation case DeviceConnectionCompleted(:final logicalDeviceId)) {
      _handleCompletedDeviceConnection(logicalDeviceId);
    }
  }

  void _handleCompletedDeviceConnection(String logicalDeviceId) {
    if (_processedCompletedLogicalDeviceId == logicalDeviceId) return;
    _processedCompletedLogicalDeviceId = logicalDeviceId;
    _operationLogicalDeviceId = logicalDeviceId;
    _pendingProductPageFocusLogicalDeviceId = logicalDeviceId;
    final runtime = ref
        .read(deviceConnectionRuntimeCatalogProvider)
        .deviceOf(logicalDeviceId);
    if (runtime != null) {
      _projectOperationDevice(runtime);
      _publishPendingProductPageFocus(runtime);
    }
    ref.read(controllerProductHistoryReadRefreshProvider.notifier).state++;
  }

  void _publishPendingProductPageFocus(DeviceRuntimeSnapshot runtime) {
    if (_pendingProductPageFocusLogicalDeviceId != runtime.logicalDeviceId ||
        runtime.product == null) {
      return;
    }
    _pendingProductPageFocusLogicalDeviceId = null;
    state = state.copyWith(
      productPageFocusIntent: ControllerProductPageFocusIntent(
        product: runtime.product!,
        successToken: ++_nextProductPageSuccessToken,
      ),
    );
  }

  /// Keeps scan/connect feedback for the operation that this flow initiated.
  /// This is not a control selection: pages resolve their own output target
  /// from the Device runtime catalog and never read these compatibility fields.
  void _projectOperationDevice(DeviceRuntimeSnapshot device) {
    state = state.copyWith(
      connectedDevice: device,
      connectedProduct: device.product,
      deviceName: device.displayName,
      batteryLevel: 0,
      connectionStatus: _deviceConnectionStatusFor(device.connectionState),
    );
  }
}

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
