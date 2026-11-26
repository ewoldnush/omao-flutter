import '../../domain/models/device_status.dart';
import 'device_profile_fact_catalog.dart';

class DeviceTelemetryFailure {
  const DeviceTelemetryFailure(this.kind, {this.diagnostic});

  final DeviceStatusReadFailureReason kind;
  final String? diagnostic;
}

sealed class DeviceTelemetryObservation<T extends Object> {
  const DeviceTelemetryObservation();
}

final class DeviceTelemetryAvailable<T extends Object>
    extends DeviceTelemetryObservation<T> {
  const DeviceTelemetryAvailable(this.value);

  final T value;
}

final class DeviceTelemetryReadFailed<T extends Object>
    extends DeviceTelemetryObservation<T> {
  const DeviceTelemetryReadFailed(this.failure);

  final DeviceTelemetryFailure failure;
}

class DeviceTelemetryPatch {
  const DeviceTelemetryPatch({
    required this.sourceRevision,
    this.batteryLevel,
    this.remainingTimeMinutes,
  });

  /// Monotonic sequence issued by the exact BLE session before any async
  /// parsing. Store uses it per field to prevent late callbacks rolling back
  /// a newer observation from the same session.
  final int sourceRevision;

  final DeviceTelemetryObservation<int>? batteryLevel;
  final DeviceTelemetryObservation<int>? remainingTimeMinutes;

  bool get isEmpty => batteryLevel == null && remainingTimeMinutes == null;
}

class DeviceTelemetryFacts {
  const DeviceTelemetryFacts({this.batteryLevel, this.remainingTimeMinutes});

  final DeviceTelemetryObservation<int>? batteryLevel;
  final DeviceTelemetryObservation<int>? remainingTimeMinutes;

  DeviceTelemetryFacts merge(DeviceTelemetryPatch patch) =>
      DeviceTelemetryFacts(
        batteryLevel: patch.batteryLevel ?? batteryLevel,
        remainingTimeMinutes:
            patch.remainingTimeMinutes ?? remainingTimeMinutes,
      );
}

/// The sole Device boundary that interprets Registry telemetry maps.
class DeviceTelemetryFactMapper {
  const DeviceTelemetryFactMapper();

  DeviceTelemetryPatch mapPatch({
    required Map<String, Object?> deviceInfo,
    required DeviceProfileFacts profile,
    required int sourceRevision,
  }) {
    if (sourceRevision <= 0) {
      throw ArgumentError.value(
        sourceRevision,
        'sourceRevision',
        'must be positive',
      );
    }
    return DeviceTelemetryPatch(
      sourceRevision: sourceRevision,
      batteryLevel:
          profile.telemetrySupport.batteryLevel
              ? _mapInteger(deviceInfo, 'batteryLevel', min: 0, max: 100)
              : null,
      remainingTimeMinutes: _mapRemainingTime(deviceInfo, profile),
    );
  }

  DeviceTelemetryObservation<int>? _mapRemainingTime(
    Map<String, Object?> deviceInfo,
    DeviceProfileFacts profile,
  ) {
    if (!profile.telemetrySupport.remainingTime) return null;
    final failure = deviceInfo['remainingTimeFailure'];
    if (failure is String && failure.trim().isNotEmpty) {
      return DeviceTelemetryReadFailed(
        DeviceTelemetryFailure(
          DeviceStatusReadFailureReason.transportReadFailed,
          diagnostic: failure.trim(),
        ),
      );
    }
    return _mapInteger(deviceInfo, 'remainingTime', min: 0, max: 60);
  }

  DeviceTelemetryObservation<int>? _mapInteger(
    Map<String, Object?> deviceInfo,
    String key, {
    required int min,
    required int max,
  }) {
    if (!deviceInfo.containsKey(key)) return null;
    final raw = deviceInfo[key];
    if (raw is! int) {
      return _failure(DeviceStatusReadFailureReason.malformedValue);
    }
    if (raw < min || raw > max) {
      return _failure(DeviceStatusReadFailureReason.outOfRange);
    }
    return DeviceTelemetryAvailable(raw);
  }

  DeviceTelemetryReadFailed<int> _failure(DeviceStatusReadFailureReason kind) =>
      DeviceTelemetryReadFailed(DeviceTelemetryFailure(kind));
}
