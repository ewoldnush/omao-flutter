enum DeviceStatusUnavailableReason { deviceMissing, connectionNotReady }

enum DeviceStatusReadFailureReason {
  transportReadFailed,
  malformedValue,
  outOfRange,
}

sealed class DeviceStatusValue<T extends Object> {
  const DeviceStatusValue();
}

final class DeviceStatusUnavailable<T extends Object>
    extends DeviceStatusValue<T> {
  const DeviceStatusUnavailable(this.reason);

  final DeviceStatusUnavailableReason reason;
}

sealed class DeviceStatusReadResult<T extends Object>
    extends DeviceStatusValue<T> {
  const DeviceStatusReadResult();
}

final class DeviceStatusAvailable<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusAvailable(this.value);

  final T value;
}

final class DeviceStatusNotObserved<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusNotObserved();
}

final class DeviceStatusUnsupported<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusUnsupported();
}

final class DeviceStatusReadFailed<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusReadFailed(this.reason);

  final DeviceStatusReadFailureReason reason;
}

/// Immutable status snapshot for one logical device.
class DeviceStatusSnapshot {
  const DeviceStatusSnapshot({
    required this.batteryLevel,
    required this.remainingTime,
  });

  /// Strongly typed status fields for ordinary Feature code.
  final DeviceStatusValue<int> batteryLevel;
  final DeviceStatusValue<int> remainingTime;
}
