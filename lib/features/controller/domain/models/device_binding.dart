import 'package:freezed_annotation/freezed_annotation.dart';

part 'device_binding.freezed.dart';
part 'device_binding.g.dart';

enum DeviceBindingIdentityStatus { resolved, legacy }

/// Identifies one persisted binding write so that a stale account session can
/// compensate only the write it started, never another device's binding.
class BindingWriteReceipt {
  const BindingWriteReceipt({
    required this.logicalDeviceId,
    required this.writeToken,
  });

  final String logicalDeviceId;
  final String writeToken;
}

@freezed
class DeviceBinding with _$DeviceBinding {
  const factory DeviceBinding({
    /// Legacy platform id retained for existing local callers.
    required String deviceId,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? serialNumber,
    String? profileId,
    int? capabilityVersion,
    required String deviceName,
    required DateTime boundAt,
    @Default(true) bool isActive,
    @Default(DeviceBindingIdentityStatus.legacy)
    DeviceBindingIdentityStatus identityStatus,
    String? writeToken,
  }) = _DeviceBinding;

  factory DeviceBinding.fromJson(Map<String, dynamic> json) =>
      _$DeviceBindingFromJson(json);
}
