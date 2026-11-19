import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../connection/device_connection_store.dart';
import 'device_signal_control_registry.dart';

enum DeviceTargetUnavailableReason {
  deviceMissing,
  productUnknown,
  productConflict,
  connectionNotReady,
  outputUnavailable,
  sessionInvalid,
}

sealed class DeviceTargetAvailability {
  const DeviceTargetAvailability();
}

class DeviceTargetAvailable extends DeviceTargetAvailability {
  const DeviceTargetAvailable({required this.target, required this.product});

  final DeviceSignalControlTarget target;
  final OmaoProductId product;
}

class DeviceTargetUnavailable extends DeviceTargetAvailability {
  const DeviceTargetUnavailable(this.reason);

  final DeviceTargetUnavailableReason reason;
}

/// Resolves the exact, requested device only; it never selects a fallback.
DeviceTargetAvailability resolveDeviceTargetAvailability(
  DeviceConnectionStoreState state,
  String logicalDeviceId,
) {
  final device = state.deviceOf(logicalDeviceId);
  if (device == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    );
  }
  final product = device.product;
  if (product == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.productUnknown,
    );
  }
  if (state.hasConflictingDevicesForProduct(product)) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.productConflict,
    );
  }
  if (device.connectionState != BleConnectionState.ready) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.connectionNotReady,
    );
  }
  if (!device.isOutputAvailable) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.outputUnavailable,
    );
  }
  final target = DeviceSignalControlTarget(
    logicalDeviceId: device.logicalDeviceId,
    connectionSessionId: device.connectionSessionId,
  );
  if (!target.isValid) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.sessionInvalid,
    );
  }
  return DeviceTargetAvailable(target: target, product: product);
}

/// Availability of an explicitly requested logical device's current session.
final deviceTargetProvider = Provider.family<DeviceTargetAvailability, String>(
  (ref, logicalDeviceId) => resolveDeviceTargetAvailability(
    ref.watch(deviceConnectionStoreProvider),
    logicalDeviceId,
  ),
);
