import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import 'device_connection_state_mapper.dart';
import 'device_connection_store.dart';
import 'device_runtime_store.dart';

/// Lightweight, feature-safe facts for one currently connected device.
///
/// This is deliberately separate from [DeviceConnectionViewState]. The latter
/// remains the legacy connection projection, while this public runtime model
/// excludes raw BLE identity and telemetry so ordinary connection-list
/// subscriptions do not rebuild when those values change.
class DeviceRuntimeSnapshot {
  const DeviceRuntimeSnapshot({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.connectionState,
    required this.displayName,
    required this.isOutputAvailable,
    required this.product,
  });

  factory DeviceRuntimeSnapshot.fromConnectionView(
    DeviceConnectionViewState device,
  ) => DeviceRuntimeSnapshot(
    logicalDeviceId: device.logicalDeviceId,
    connectionSessionId: device.connectionSessionId,
    connectionState: deviceConnectionStateFromBle(device.connectionState),
    displayName: device.displayName,
    isOutputAvailable: device.isOutputAvailable,
    product: device.product,
  );

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceConnectionState connectionState;
  final String displayName;
  final bool isOutputAvailable;
  final OmaoProductId? product;
}

/// Read-only runtime directory for business features.
///
/// The directory is a projection of [DeviceConnectionStoreState]; it neither
/// owns connection lifecycle nor offers target selection or output control.
abstract interface class DeviceConnectionRuntimeCatalog {
  List<DeviceRuntimeSnapshot> get devices;

  List<DeviceRuntimeSnapshot> get readyOutputDevices;

  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId);
}

class _DeviceConnectionRuntimeCatalog
    implements DeviceConnectionRuntimeCatalog {
  _DeviceConnectionRuntimeCatalog(List<DeviceRuntimeSnapshot> devices)
    : _devices = List<DeviceRuntimeSnapshot>.unmodifiable(devices);

  final List<DeviceRuntimeSnapshot> _devices;

  @override
  List<DeviceRuntimeSnapshot> get devices => _devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      List<DeviceRuntimeSnapshot>.unmodifiable(
        _devices.where(
          (device) =>
              device.connectionState == DeviceConnectionState.ready &&
              device.isOutputAvailable,
        ),
      );

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final device in _devices) {
      if (device.logicalDeviceId == logicalDeviceId) return device;
    }
    return null;
  }
}

/// The selected runtime projection used to keep telemetry-only updates out of
/// runtime-directory subscriptions.
class _RuntimeCatalogSource {
  _RuntimeCatalogSource(DeviceRuntimeState state)
    : devices = List<DeviceRuntimeSnapshot>.unmodifiable(
        state.devicesByLogicalDeviceId.values.toList()..sort(
          (left, right) =>
              left.logicalDeviceId.compareTo(right.logicalDeviceId),
        ),
      );

  final List<DeviceRuntimeSnapshot> devices;

  @override
  bool operator ==(Object other) =>
      other is _RuntimeCatalogSource &&
      devices.length == other.devices.length &&
      _sameDevices(other.devices);

  bool _sameDevices(List<DeviceRuntimeSnapshot> other) {
    for (var index = 0; index < devices.length; index += 1) {
      final left = devices[index];
      final right = other[index];
      if (left.logicalDeviceId != right.logicalDeviceId ||
          left.connectionSessionId != right.connectionSessionId ||
          left.connectionState != right.connectionState ||
          left.displayName != right.displayName ||
          left.isOutputAvailable != right.isOutputAvailable ||
          left.product != right.product) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(
    devices.expand(
      (device) => <Object?>[
        device.logicalDeviceId,
        device.connectionSessionId,
        device.connectionState,
        device.displayName,
        device.isOutputAvailable,
        device.product,
      ],
    ),
  );
}

/// Public runtime directory sourced from accepted Device runtime sessions.
final deviceConnectionRuntimeCatalogProvider =
    Provider<DeviceConnectionRuntimeCatalog>((ref) {
      final source = ref.watch(
        deviceRuntimeStoreProvider.select(_RuntimeCatalogSource.new),
      );
      return _DeviceConnectionRuntimeCatalog(source.devices);
    });

/// Selects one entry from [deviceConnectionRuntimeCatalogProvider] without
/// initiating BLE, GATT, or telemetry work.
final deviceRuntimeProvider = Provider.family<DeviceRuntimeSnapshot?, String>(
  (ref, logicalDeviceId) => ref
      .watch(deviceConnectionRuntimeCatalogProvider)
      .deviceOf(logicalDeviceId),
);
