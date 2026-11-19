import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/control/device_target_provider.dart';

/// Resonance's temporary target projection while its UI still receives the
/// app-wide selected logical-device id. All availability validation is
/// delegated to Device's explicit-id target interface.
final resonanceDeviceTargetProvider = Provider<DeviceTargetAvailability>((ref) {
  final logicalDeviceId = ref.watch(
    deviceConnectionStoreProvider.select(
      (state) => state.selectedLogicalDeviceId,
    ),
  );
  if (logicalDeviceId == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    );
  }
  return ref.watch(deviceTargetProvider(logicalDeviceId));
});
