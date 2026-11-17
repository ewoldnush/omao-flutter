import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';

/// Feature-facing, target/session-bound logical signal output contract.
///
/// Implementations keep the [DeviceSignalOutputPort] and its authorization
/// handle private. A Feature can therefore produce logical frames without
/// receiving a BLE lease, connection manager, or protocol type.
abstract interface class DeviceFeatureSignalOutput {
  /// Exact Device session this output instance may address.
  DeviceSignalControlTarget get target;

  /// Stable producer identity used for Device-side authorization.
  DeviceOutputProducerId get producer;

  /// Submits one 0..100 logical signal frame to the exact target/session.
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame);

  /// Explicitly clears this producer's logical output for the target/session.
  Future<DeviceOutputSubmissionResult> submitIdle();
}

/// Controller preset producer output contract.
abstract interface class DevicePresetSignalOutput
    implements DeviceFeatureSignalOutput {}

/// Device-owned adapter that exposes one producer's logical output without
/// leaking the underlying port or authorization handle to a Feature.
class DevicePresetSignalOutputAdapter implements DevicePresetSignalOutput {
  DevicePresetSignalOutputAdapter({
    required this.target,
    required DeviceSignalOutputPort? port,
    required this.producer,
  }) : _port = port;

  @override
  final DeviceSignalControlTarget target;
  @override
  final DeviceOutputProducerId producer;
  final DeviceSignalOutputPort? _port;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) {
    final port = _port;
    final handle = port?.handleFor(producer);
    if (port == null || handle == null) {
      return Future.value(
        DeviceOutputSubmissionResult.rejected(
          DeviceOutputSubmissionStatus.notAuthorized,
        ),
      );
    }
    return port.submit(handle: handle, frame: frame);
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() {
    final port = _port;
    final handle = port?.handleFor(producer);
    if (port == null || handle == null) {
      return Future.value(
        DeviceOutputSubmissionResult.rejected(
          DeviceOutputSubmissionStatus.notAuthorized,
        ),
      );
    }
    return port.stop(handle: handle);
  }
}

/// Resonance producer output contract.
abstract interface class DeviceResonanceFrameOutput
    implements DeviceFeatureSignalOutput {}

/// Story producer output contract.
///
/// `prepare` is deliberately separate from submitting a frame: Story may need
/// to establish its Unity-side session before it starts producing output, but
/// it still receives no BLE ownership object.
abstract interface class DeviceStorySignalOutput
    implements DeviceFeatureSignalOutput {
  Future<void> prepare();
}
