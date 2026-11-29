import '../../../../core/devices/models/device_channel.dart';

/// One device-independent logical output frame.
///
/// Values use the common 0..100 range. Device maps this logical frame to the
/// active profile's BLE protocol only after target, capability and authority
/// checks have passed.
class DeviceSignalFrame {
  DeviceSignalFrame({
    required Map<WaveformChannel, int> levels,
    this.durationMs,
    this.delayMs,
  }) : levels = Map.unmodifiable(levels);

  final Map<WaveformChannel, int> levels;

  /// Optional timing supplied by producers such as Story.
  final int? durationMs;
  final int? delayMs;

  int levelOf(WaveformChannel channel) => levels[channel] ?? 0;

  bool get isIdle => levels.values.every((level) => level == 0);
}

enum DeviceOutputSubmissionStatus {
  accepted,
  targetUnavailable,
  grantRevoked,
  unsupportedChannel,
  invalidFrame,
  notAuthorized,
  safetyStopFailed,
}

/// Type-safe result for a logical output submission or stop request.
class DeviceOutputSubmissionResult {
  const DeviceOutputSubmissionResult({required this.status, this.reason});

  const DeviceOutputSubmissionResult.accepted()
    : this(status: DeviceOutputSubmissionStatus.accepted);

  factory DeviceOutputSubmissionResult.rejected(
    DeviceOutputSubmissionStatus status, {
    String? reason,
  }) {
    if (status == DeviceOutputSubmissionStatus.accepted) {
      throw ArgumentError.value(
        status,
        'status',
        'Use DeviceOutputSubmissionResult.accepted for an accepted result.',
      );
    }
    return DeviceOutputSubmissionResult(status: status, reason: reason);
  }

  final DeviceOutputSubmissionStatus status;
  final String? reason;

  bool get isAccepted => status == DeviceOutputSubmissionStatus.accepted;
}
