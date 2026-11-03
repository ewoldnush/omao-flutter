import 'package:freezed_annotation/freezed_annotation.dart';

part 'device_binding.freezed.dart';
part 'device_binding.g.dart';

@freezed
class DeviceBinding with _$DeviceBinding {
  const factory DeviceBinding({
    /// Legacy platform id retained for existing local callers.
    required String deviceId,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? serialNumber,
    required String deviceName,
    required DateTime boundAt,
    @Default(true) bool isActive,
  }) = _DeviceBinding;

  factory DeviceBinding.fromJson(Map<String, dynamic> json) =>
      _$DeviceBindingFromJson(json);
}
