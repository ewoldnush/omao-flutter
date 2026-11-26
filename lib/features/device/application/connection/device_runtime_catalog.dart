import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import 'device_connection_state_mapper.dart';
import 'device_connection_store.dart';
import 'device_runtime_reducer.dart';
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

  /// Transitional mapper for legacy read models. Device runtime writes do not
  /// use this factory; they enter only through the Coordinator/Reducer path.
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

/// Business-facing projection of the current runtime entry or its most recent
/// bounded terminal fact. It never grants output permission.
sealed class DeviceConnectionAvailability {
  const DeviceConnectionAvailability();
}

final class DeviceConnectionAvailable extends DeviceConnectionAvailability {
  const DeviceConnectionAvailable(this.runtime);
  final DeviceRuntimeSnapshot runtime;
}

final class DeviceConnectionUnavailable extends DeviceConnectionAvailability {
  const DeviceConnectionUnavailable({
    required this.reason,
    required this.connectionSessionId,
  });

  final DeviceConnectionUnavailableReason reason;
  final int? connectionSessionId;
}

/// Read-only runtime directory for business features.
///
/// The directory is projected only from accepted Device runtime sessions; it
/// neither owns connection lifecycle nor offers target selection or output
/// control.
abstract interface class DeviceConnectionRuntimeCatalog {
  List<DeviceRuntimeSnapshot> get devices;

  List<DeviceRuntimeSnapshot> get readyOutputDevices;

  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId);

  DeviceConnectionAvailability availabilityOf(String logicalDeviceId);
}

class _DeviceConnectionRuntimeCatalog
    implements DeviceConnectionRuntimeCatalog {
  _DeviceConnectionRuntimeCatalog({
    required List<DeviceRuntimeSnapshot> devices,
    required Map<String, DeviceTerminalEntry> terminals,
    required Duration Function() now,
  }) : _devices = List<DeviceRuntimeSnapshot>.unmodifiable(devices),
       _terminals = Map<String, DeviceTerminalEntry>.unmodifiable(terminals),
       _now = now;

  final List<DeviceRuntimeSnapshot> _devices;
  final Map<String, DeviceTerminalEntry> _terminals;
  final Duration Function() _now;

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

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    if (runtime != null) return DeviceConnectionAvailable(runtime);
    final terminal = _terminals[logicalDeviceId];
    if (terminal == null ||
        _now() >= terminal.terminatedAt + DeviceRuntimeReducer.terminalTtl) {
      return const DeviceConnectionUnavailable(
        reason: DeviceConnectionUnavailableReason.unknown,
        connectionSessionId: null,
      );
    }
    return DeviceConnectionUnavailable(
      reason: terminal.reason,
      connectionSessionId: terminal.connectionSessionId,
    );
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
      ),
      terminals = Map<String, DeviceTerminalEntry>.unmodifiable(
        state.lastUnavailableByLogicalDeviceId,
      );

  final Map<String, DeviceTerminalEntry> terminals;
  final List<DeviceRuntimeSnapshot> devices;

  @override
  bool operator ==(Object other) =>
      other is _RuntimeCatalogSource &&
      devices.length == other.devices.length &&
      _sameDevices(other.devices) &&
      _sameTerminals(other.terminals);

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

  bool _sameTerminals(Map<String, DeviceTerminalEntry> other) {
    if (terminals.length != other.length) return false;
    for (final entry in terminals.entries) {
      final right = other[entry.key];
      final left = entry.value;
      if (right == null ||
          left.connectionSessionId != right.connectionSessionId ||
          left.reason != right.reason ||
          left.terminatedAt != right.terminatedAt) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
    ...devices.expand(
      (device) => <Object?>[
        device.logicalDeviceId,
        device.connectionSessionId,
        device.connectionState,
        device.displayName,
        device.isOutputAvailable,
        device.product,
      ],
    ),
    ...terminals.entries.expand(
      (entry) => <Object?>[
        entry.key,
        entry.value.connectionSessionId,
        entry.value.reason,
        entry.value.terminatedAt,
      ],
    ),
  ]);
}

/// Public runtime directory sourced from accepted Device runtime sessions.
final deviceConnectionRuntimeCatalogProvider =
    Provider<DeviceConnectionRuntimeCatalog>((ref) {
      final source = ref.watch(
        deviceRuntimeStoreProvider.select(_RuntimeCatalogSource.new),
      );
      final clock = ref.watch(deviceRuntimeClockProvider);
      return _DeviceConnectionRuntimeCatalog(
        devices: source.devices,
        terminals: source.terminals,
        now: () => clock.now,
      );
    });

/// Selects one entry from [deviceConnectionRuntimeCatalogProvider] without
/// initiating BLE, GATT, or telemetry work.
final deviceRuntimeProvider = Provider.family<DeviceRuntimeSnapshot?, String>(
  (ref, logicalDeviceId) => ref
      .watch(deviceConnectionRuntimeCatalogProvider)
      .deviceOf(logicalDeviceId),
);

/// The explicitly selected admitted runtime session.
///
/// Selection is a RuntimeCatalog fact; read-only business consumers must not
/// recover it from the legacy Registry projection.
final selectedDeviceRuntimeProvider = Provider<DeviceRuntimeSnapshot?>((ref) {
  final state = ref.watch(deviceRuntimeStoreProvider);
  final logicalDeviceId = state.currentLogicalDeviceId;
  return logicalDeviceId == null
      ? null
      : state.entriesByLogicalDeviceId[logicalDeviceId]?.snapshot;
});

/// Read-only availability projection; it is intentionally not usable as an
/// output target source.
final deviceConnectionAvailabilityProvider =
    Provider.family<DeviceConnectionAvailability, String>(
      (ref, logicalDeviceId) => ref
          .watch(deviceConnectionRuntimeCatalogProvider)
          .availabilityOf(logicalDeviceId),
    );
