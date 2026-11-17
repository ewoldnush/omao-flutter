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

/// Resonance producer output contract.
abstract interface class DeviceResonanceSignalOutput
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
