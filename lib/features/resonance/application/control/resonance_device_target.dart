import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/control/device_target_provider.dart';

/// Resonance-owned selected target.  Product features must not derive their
/// runtime target from the deprecated app-wide connection projection.
///
/// Route/UI composition selects this id explicitly. A missing or stale id is
/// deliberately unavailable rather than falling back to another ready device.
final resonanceSelectedLogicalDeviceIdProvider = StateProvider<String?>(
  (ref) => null,
);

/// Resonance resolves availability from its own explicit target and Device's
/// runtime catalog. All output validation remains in DeviceTargetProvider.
final resonanceDeviceTargetProvider = Provider<DeviceTargetAvailability>((ref) {
  final logicalDeviceId = ref.watch(resonanceSelectedLogicalDeviceIdProvider);
  if (logicalDeviceId == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    );
  }
  // Watching the catalog makes removal of this exact entry immediately
  // visible and documents that connection facts originate in Device Runtime.
  ref.watch(deviceConnectionRuntimeCatalogProvider);
  return ref.watch(deviceTargetProvider(logicalDeviceId));
});
