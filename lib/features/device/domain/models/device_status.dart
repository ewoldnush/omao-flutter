/// Device-readable status fields. New BLE characteristics are added here only
/// after Device has a business reason to expose them.
enum DeviceStatusKey { remainingTime }

enum DeviceStatusAvailability {
  available,
  deviceMissing,
  connectionNotReady,
  unsupported,
  pending,
  readFailed,
}

/// A typed availability envelope shared by every Device status field.
class DeviceStatusValue<T> {
  const DeviceStatusValue._({
    required this.availability,
    this.value,
    this.failureReason,
  });

  const DeviceStatusValue.available(T value)
    : this._(availability: DeviceStatusAvailability.available, value: value);

  const DeviceStatusValue.unavailable(
    DeviceStatusAvailability availability, {
    String? failureReason,
  }) : this._(availability: availability, failureReason: failureReason);

  final DeviceStatusAvailability availability;
  final T? value;
  final String? failureReason;
}

/// Immutable status snapshot for one logical device.
class DeviceStatusSnapshot {
  DeviceStatusSnapshot(Map<DeviceStatusKey, DeviceStatusValue<Object>> values)
    : _values = Map.unmodifiable(values);

  final Map<DeviceStatusKey, DeviceStatusValue<Object>> _values;

  DeviceStatusValue<T> valueOf<T>(DeviceStatusKey key) {
    final value = _values[key];
    if (value == null) {
      return DeviceStatusValue<T>.unavailable(
        DeviceStatusAvailability.unsupported,
      );
    }
    return DeviceStatusValue<T>._(
      availability: value.availability,
      value: value.value as T?,
      failureReason: value.failureReason,
    );
  }
}
