import '../../../../core/devices/models/device_channel.dart';
import 'device_signal_control_registry.dart';

/// Producer identity used by Device to keep independently authorized output
/// sources separate without depending on a feature implementation.
class DeviceOutputProducerId {
  DeviceOutputProducerId(String value) : value = value.trim() {
    if (this.value.isEmpty) {
      throw ArgumentError.value(
        value,
        'value',
        'Producer ID must not be blank.',
      );
    }
  }

  final String value;

  @override
  bool operator ==(Object other) =>
      other is DeviceOutputProducerId && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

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
  }) : levels = Map.unmodifiable(levels) {
    for (final entry in this.levels.entries) {
      if (entry.value < 0 || entry.value > 100) {
        throw ArgumentError.value(
          entry.value,
          'levels[${entry.key.name}]',
          'Device signal levels must be within 0..100.',
        );
      }
    }
  }

  final Map<WaveformChannel, int> levels;

  /// Optional timing supplied by producers such as Story. Device forwards
  /// this logical timing to the confirmed profile encoder without exposing a
  /// BLE signal model to the Feature.
  final int? durationMs;
  final int? delayMs;

  int levelOf(WaveformChannel channel) => levels[channel] ?? 0;

  bool get isIdle => levels.values.every((level) => level == 0);
}

/// Target/session-bound authorization presented by an output producer.
///
/// A future Device implementation issues and revokes handles with the control
/// lease. Consumers must treat a handle as opaque and always handle a stale or
/// unauthorized result from [DeviceSignalOutputPort].
class DeviceOutputHandle {
  DeviceOutputHandle({
    required this.producer,
    required String logicalDeviceId,
    required this.connectionSessionId,
  }) : logicalDeviceId = logicalDeviceId.trim() {
    if (this.logicalDeviceId.isEmpty || connectionSessionId < 1) {
      throw ArgumentError(
        'An output handle requires a non-blank logical device ID and a '
        'positive connection session ID.',
      );
    }
  }

  final DeviceOutputProducerId producer;
  final String logicalDeviceId;
  final int connectionSessionId;

  bool get isValid =>
      logicalDeviceId.trim().isNotEmpty && connectionSessionId > 0;
}

enum DeviceOutputSubmissionStatus {
  accepted,
  targetUnavailable,
  staleHandle,
  unsupportedChannel,
  notAuthorized,
}

/// Type-safe result for a frame or stop submission.
class DeviceOutputSubmissionResult {
  const DeviceOutputSubmissionResult._(this.status, {this.reason});

  const DeviceOutputSubmissionResult.accepted()
    : this._(DeviceOutputSubmissionStatus.accepted);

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
    return DeviceOutputSubmissionResult._(status, reason: reason);
  }

  final DeviceOutputSubmissionStatus status;
  final String? reason;

  bool get isAccepted => status == DeviceOutputSubmissionStatus.accepted;
}

/// Producer-neutral output boundary for the currently selected Device.
///
/// Implementations own lease validation, target/session matching, capability
/// filtering and BLE submission. Feature code must never reconstruct a target
/// from an ID, access a BLE lease, or talk to an arbitrator directly.
abstract interface class DeviceSignalOutputPort {
  /// Exact runtime session this port is permitted to address.
  DeviceSignalControlTarget get target;

  /// Returns the current authorization for [producer], or null after the
  /// lease was revoked. Callers must not cache a handle across submissions.
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer);

  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  });

  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  });
}
