/// Identity verification state persisted with one logical Device binding.
enum DeviceBindingIdentityStatus { resolved, legacy }

/// One account-scoped, recoverable logical Device binding.
///
/// This is Device identity data, not Controller configuration data.  The
/// mutable database representation stays private to the Device repository.
class DeviceBinding {
  const DeviceBinding({
    required this.deviceId,
    required this.deviceName,
    required this.boundAt,
    this.logicalDeviceId,
    this.platformDeviceId,
    this.serialNumber,
    this.profileId,
    this.capabilityVersion,
    this.isActive = true,
    this.identityStatus = DeviceBindingIdentityStatus.legacy,
    this.writeToken,
  });

  final String deviceId;
  final String? logicalDeviceId;
  final String? platformDeviceId;
  final String? serialNumber;
  final String? profileId;
  final int? capabilityVersion;
  final String deviceName;
  final DateTime boundAt;
  final bool isActive;
  final DeviceBindingIdentityStatus identityStatus;
  final String? writeToken;

  DeviceBinding copyWith({
    String? deviceId,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? serialNumber,
    String? profileId,
    int? capabilityVersion,
    String? deviceName,
    DateTime? boundAt,
    bool? isActive,
    DeviceBindingIdentityStatus? identityStatus,
    String? writeToken,
  }) => DeviceBinding(
    deviceId: deviceId ?? this.deviceId,
    logicalDeviceId: logicalDeviceId ?? this.logicalDeviceId,
    platformDeviceId: platformDeviceId ?? this.platformDeviceId,
    serialNumber: serialNumber ?? this.serialNumber,
    profileId: profileId ?? this.profileId,
    capabilityVersion: capabilityVersion ?? this.capabilityVersion,
    deviceName: deviceName ?? this.deviceName,
    boundAt: boundAt ?? this.boundAt,
    isActive: isActive ?? this.isActive,
    identityStatus: identityStatus ?? this.identityStatus,
    writeToken: writeToken ?? this.writeToken,
  );
}

/// Identifies one persisted binding write for safe stale-session compensation.
class BindingWriteReceipt {
  const BindingWriteReceipt({
    required this.logicalDeviceId,
    required this.writeToken,
  });

  final String logicalDeviceId;
  final String writeToken;
}
