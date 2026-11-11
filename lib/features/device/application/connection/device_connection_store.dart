import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/models/ble_device.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/services/ble_profile_product_resolver.dart';

/// Feature-safe projection of one Registry-owned logical device.
///
/// This is the shared application-layer connection fact for Controller,
/// Resonance, Story and background-control features. It does not expose GATT,
/// protocol encoders or a mutable connection manager.
class DeviceConnectionViewState {
  DeviceConnectionViewState({
    required this.logicalDeviceId,
    required this.platformDeviceId,
    required this.connectionSessionId,
    required this.connectionState,
    required this.displayName,
    required this.batteryLevel,
    required this.isOutputAvailable,
    required this.profileId,
    required this.managedConnection,
    this.product,
    this.serialNumber,
  });

  final String logicalDeviceId;
  final String platformDeviceId;
  final int connectionSessionId;
  final BleConnectionState connectionState;
  final String displayName;
  final int batteryLevel;
  final bool isOutputAvailable;
  final String profileId;
  final OmaoProductId? product;
  final String? serialNumber;

  /// Transitional compatibility handle for existing consumers that need the
  /// Registry's feature-safe connection projection. New consumers should use
  /// the scalar fields above wherever possible.
  final BleManagedConnection managedConnection;

  /// Temporary compatibility projection for screens that have not yet migrated
  /// away from `ControllerConnectionFlowState.connectedDevice`.
  BleDevice get legacyDevice => BleDevice(
    id: platformDeviceId,
    name: displayName,
    rssi: 0,
    isConnected: connectionState == BleConnectionState.ready,
  );

  factory DeviceConnectionViewState.fromManagedConnection(
    BleManagedConnection connection,
  ) {
    final profileId = connection.connectionRecord.profileId;
    final telemetryName = connection.deviceInfo['deviceName'];
    final displayName =
        telemetryName is String && telemetryName.trim().isNotEmpty
            ? telemetryName.trim()
            : connection.displayName;
    final batteryValue = connection.deviceInfo['batteryLevel'];
    final batteryLevel = switch (batteryValue) {
      int() => batteryValue,
      num() => batteryValue.toInt(),
      String() => int.tryParse(batteryValue),
      _ => null,
    };
    final serialNumber = connection.serialNumber?.trim();
    return DeviceConnectionViewState(
      logicalDeviceId: connection.logicalDeviceId,
      platformDeviceId: connection.platformDeviceId,
      connectionSessionId: connection.connectionSessionId,
      connectionState: _featureConnectionState(connection.state),
      displayName: displayName,
      batteryLevel: batteryLevel?.clamp(0, 100) ?? 0,
      isOutputAvailable: connection.isOutputAvailable,
      profileId: profileId,
      product: BleProfileProductResolver.tryResolveProfileId(profileId),
      serialNumber:
          serialNumber == null || serialNumber.isEmpty ? null : serialNumber,
      managedConnection: connection,
    );
  }

  static BleConnectionState _featureConnectionState(BleConnectionState state) =>
      switch (state) {
        BleConnectionState.discovering => BleConnectionState.connecting,
        BleConnectionState.degraded => BleConnectionState.disconnected,
        _ => state,
      };
}

/// Typed availability result for the explicitly selected Device target.
///
/// Consumers use this instead of inferring control eligibility from a nullable
/// selected ID or from individual connection fields. The result contains only
/// stable Device facts; it deliberately does not expose a BLE manager.
enum DeviceCurrentTargetAvailability {
  noSelection,
  selectedDeviceMissing,
  unknownProduct,
  productConflict,
  connectionNotReady,
  outputUnavailable,
  invalidConnectionSession,
  available,
}

class DeviceCurrentTarget {
  const DeviceCurrentTarget._({
    required this.availability,
    this.logicalDeviceId,
    this.product,
    this.connectionSessionId,
    this.connectionState,
  });

  DeviceCurrentTarget._forDevice({
    required DeviceCurrentTargetAvailability availability,
    required DeviceConnectionViewState device,
  }) : this._(
         availability: availability,
         logicalDeviceId: device.logicalDeviceId,
         product: device.product,
         connectionSessionId: device.connectionSessionId,
         connectionState: device.connectionState,
       );

  final DeviceCurrentTargetAvailability availability;
  final String? logicalDeviceId;
  final OmaoProductId? product;
  final int? connectionSessionId;
  final BleConnectionState? connectionState;

  bool get isAvailable =>
      availability == DeviceCurrentTargetAvailability.available;
}

/// Shared, read-only connection facts plus the explicit app-wide control
/// target. Connection lifecycle remains owned by [BleConnectionRegistry].
class DeviceConnectionStoreState {
  DeviceConnectionStoreState({
    Map<String, DeviceConnectionViewState> devicesByLogicalDeviceId =
        const <String, DeviceConnectionViewState>{},
    this.selectedLogicalDeviceId,
  }) : devicesByLogicalDeviceId = Map.unmodifiable(devicesByLogicalDeviceId);

  final Map<String, DeviceConnectionViewState> devicesByLogicalDeviceId;
  final String? selectedLogicalDeviceId;

  DeviceConnectionViewState? get selectedDevice =>
      selectedLogicalDeviceId == null
          ? null
          : devicesByLogicalDeviceId[selectedLogicalDeviceId];

  /// The selected target and the exact reason it cannot currently output.
  DeviceCurrentTarget get currentTarget {
    final logicalDeviceId = selectedLogicalDeviceId;
    if (logicalDeviceId == null) {
      return const DeviceCurrentTarget._(
        availability: DeviceCurrentTargetAvailability.noSelection,
      );
    }
    final selected = devicesByLogicalDeviceId[logicalDeviceId];
    if (selected == null) {
      return DeviceCurrentTarget._(
        availability: DeviceCurrentTargetAvailability.selectedDeviceMissing,
        logicalDeviceId: logicalDeviceId,
      );
    }
    final product = selected.product;
    if (product == null) {
      return DeviceCurrentTarget._forDevice(
        availability: DeviceCurrentTargetAvailability.unknownProduct,
        device: selected,
      );
    }
    if (hasConflictingDevicesForProduct(product)) {
      return DeviceCurrentTarget._forDevice(
        availability: DeviceCurrentTargetAvailability.productConflict,
        device: selected,
      );
    }
    if (selected.connectionState != BleConnectionState.ready) {
      return DeviceCurrentTarget._forDevice(
        availability: DeviceCurrentTargetAvailability.connectionNotReady,
        device: selected,
      );
    }
    if (!selected.isOutputAvailable) {
      return DeviceCurrentTarget._forDevice(
        availability: DeviceCurrentTargetAvailability.outputUnavailable,
        device: selected,
      );
    }
    if (selected.connectionSessionId < 1) {
      return DeviceCurrentTarget._forDevice(
        availability: DeviceCurrentTargetAvailability.invalidConnectionSession,
        device: selected,
      );
    }
    return DeviceCurrentTarget._forDevice(
      availability: DeviceCurrentTargetAvailability.available,
      device: selected,
    );
  }

  DeviceConnectionViewState? deviceOf(String logicalDeviceId) =>
      devicesByLogicalDeviceId[logicalDeviceId];

  Iterable<DeviceConnectionViewState> devicesForProduct(
    OmaoProductId product,
  ) => devicesByLogicalDeviceId.values.where(
    (device) => device.product == product,
  );

  /// The Registry policy permits one active Entry per product. A malformed
  /// snapshot must never make a page silently control the first Entry.
  bool hasConflictingDevicesForProduct(OmaoProductId product) =>
      devicesForProduct(product).take(2).length > 1;

  DeviceConnectionViewState? activeDeviceForProduct(OmaoProductId product) {
    if (hasConflictingDevicesForProduct(product)) return null;
    for (final device in devicesForProduct(product)) {
      if (device.connectionState == BleConnectionState.ready) return device;
    }
    return devicesForProduct(product).firstOrNull;
  }

  bool hasReadyDeviceForProduct(OmaoProductId product) =>
      activeDeviceForProduct(product)?.connectionState ==
      BleConnectionState.ready;

  List<BleManagedConnection> get managedConnections =>
      List<BleManagedConnection>.unmodifiable(
        devicesByLogicalDeviceId.values.map(
          (device) => device.managedConnection,
        ),
      );

  DeviceConnectionStoreState copyWith({
    Map<String, DeviceConnectionViewState>? devicesByLogicalDeviceId,
    Object? selectedLogicalDeviceId = _sentinel,
  }) => DeviceConnectionStoreState(
    devicesByLogicalDeviceId:
        devicesByLogicalDeviceId ?? this.devicesByLogicalDeviceId,
    selectedLogicalDeviceId:
        identical(selectedLogicalDeviceId, _sentinel)
            ? this.selectedLogicalDeviceId
            : selectedLogicalDeviceId as String?,
  );
}

const _sentinel = Object();

/// The shared application entry point for device connection facts.
///
/// A feature may choose the current control target through [selectCurrent],
/// but it must ask [BleConnectionRegistry] for connect/disconnect lifecycle
/// changes. There is deliberately no "first ready device" fallback.
class DeviceConnectionStore extends Notifier<DeviceConnectionStoreState> {
  StreamSubscription<List<BleManagedConnection>>? _connectionsSubscription;
  BleConnectionRegistry? _registry;

  @override
  DeviceConnectionStoreState build() {
    final registry = ref.read(bleConnectionRegistryProvider);
    _registry = registry;
    _connectionsSubscription?.cancel();
    _connectionsSubscription = registry.watchConnections().listen(
      _setConnections,
    );
    ref.onDispose(() {
      _connectionsSubscription?.cancel();
      _connectionsSubscription = null;
      _registry = null;
    });
    return DeviceConnectionStoreState();
  }

  void _setConnections(List<BleManagedConnection> connections) {
    final devices = <String, DeviceConnectionViewState>{
      for (final connection in connections)
        connection.logicalDeviceId:
            DeviceConnectionViewState.fromManagedConnection(connection),
    };
    final selected = state.selectedLogicalDeviceId;
    final next = DeviceConnectionStoreState(
      devicesByLogicalDeviceId: devices,
      selectedLogicalDeviceId:
          selected != null && devices.containsKey(selected) ? selected : null,
    );
    for (final product in OmaoProductId.values) {
      if (next.hasConflictingDevicesForProduct(product)) {
        AppLogger().warning(
          'DeviceConnectionStore: conflicting active entries for '
          'product=${product.name}; product controls are blocked',
        );
      }
    }
    state = next;
  }

  /// Selects the app-wide control target without changing any BLE lifecycle.
  void selectCurrent(String? logicalDeviceId) {
    if (logicalDeviceId != null &&
        !state.devicesByLogicalDeviceId.containsKey(logicalDeviceId) &&
        _registry?.connectionOf(logicalDeviceId) == null) {
      return;
    }
    if (state.selectedLogicalDeviceId == logicalDeviceId) return;
    state = state.copyWith(selectedLogicalDeviceId: logicalDeviceId);
  }

  DeviceConnectionViewState? get selectedDevice => state.selectedDevice;
}

final deviceConnectionStoreProvider =
    NotifierProvider<DeviceConnectionStore, DeviceConnectionStoreState>(
      DeviceConnectionStore.new,
    );
