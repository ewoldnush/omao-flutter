import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/device/application/connection/device_runtime_catalog.dart';
import '../../features/device/domain/models/device_connection_state.dart';
import 'compat/device_session_capability_adapter.dart';

/// One confirmed connection and its same-session capability, when known.
final class UnityDeviceObservation {
  const UnityDeviceObservation({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.capability,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final UnityDeviceCapabilitySnapshot? capability;
}

/// Catalog and capability changes produce a fresh, immutable observation.
final unityDeviceObservationsProvider = Provider<List<UnityDeviceObservation>>((ref) {
  final catalog = ref.watch(deviceConnectionRuntimeCatalogProvider);
  final result = <UnityDeviceObservation>[];
  for (final device in catalog.devices) {
    if (device.connectionState != DeviceConnectionState.ready) continue;
    final capability = ref.watch(deviceSessionCapabilityProvider(device.logicalDeviceId));
    result.add(UnityDeviceObservation(
      logicalDeviceId: device.logicalDeviceId,
      connectionSessionId: device.connectionSessionId,
      capability: capability?.connectionSessionId == device.connectionSessionId
          ? capability
          : null,
    ));
  }
  return List.unmodifiable(result);
});
