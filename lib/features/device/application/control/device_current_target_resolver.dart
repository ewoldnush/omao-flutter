import '../connection/device_connection_store.dart';
import 'device_signal_control_registry.dart';

/// Converts an available Device target into the exact control-domain key.
///
/// Every unavailable Device state maps to `null`; callers must not reconstruct
/// a target from a selected logical ID themselves.
DeviceSignalControlTarget? resolveDeviceSignalControlTarget(
  DeviceCurrentTarget currentTarget,
) {
  final logicalDeviceId = currentTarget.logicalDeviceId;
  final connectionSessionId = currentTarget.connectionSessionId;
  if (!currentTarget.isAvailable ||
      logicalDeviceId == null ||
      connectionSessionId == null) {
    return null;
  }
  final target = DeviceSignalControlTarget(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
  );
  return target.isValid ? target : null;
}
