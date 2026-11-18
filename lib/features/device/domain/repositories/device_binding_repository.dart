import '../models/device_binding.dart';

/// Account-scoped persistence boundary for Device identity bindings.
abstract interface class DeviceBindingRepository {
  Future<DeviceBinding?> getByLogicalDeviceId(String logicalDeviceId);
  Future<List<DeviceBinding>> getActiveBindings();
  Future<BindingWriteReceipt> saveResolved(DeviceBinding binding);
  Future<bool> deleteIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  );
}
