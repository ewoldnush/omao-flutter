import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../ble_signal_frame_encoder.dart';
import '../models/device_signal.dart';

/// The normalized command supplied to a single-motor protocol encoder.
class SingleMotorBleCommand {
  const SingleMotorBleCommand({
    required this.level,
    this.durationMs,
    this.delayMs,
  });

  /// Motor strength normalized to the shared 0-100 range.
  final int level;
  final int? durationMs;
  final int? delayMs;
}

/// Encodes a normalized single-motor command into the device-specific frame.
///
/// The new peripheral's exact frame format has not yet been specified. Its
/// implementation is supplied when the hardware protocol is available.
typedef SingleMotorBleCommandEncoder =
    Uint8List Function(SingleMotorBleCommand command);

/// Encodes one selected logical output using a single-motor frame protocol.
class SingleMotorSignalFrameEncoder implements BleSignalFrameEncoder {
  const SingleMotorSignalFrameEncoder({
    required this.input,
    required this.commandEncoder,
  });

  final DeviceSignalOutput input;
  final SingleMotorBleCommandEncoder commandEncoder;

  @override
  Uint8List encode(DeviceSignal signal) => commandEncoder(
    SingleMotorBleCommand(
      level: signal.levelOf(input),
      durationMs: signal.durationMs,
      delayMs: signal.delayMs,
    ),
  );
}

/// Configuration for a single-motor profile using the generic model metadata.
class SingleMotorBleDeviceProfileConfig {
  const SingleMotorBleDeviceProfileConfig({
    required this.profile,
    this.input = DeviceSignalOutput.vibration,
  });

  final BleDeviceProfileConfig profile;
  final DeviceSignalOutput input;
}

/// Profile shell for a single-motor BLE peripheral.
///
/// This class is not registered in scanning, connection, or sending yet, so
/// constructing it cannot affect the current dual-motor runtime path. The
/// selected [input] is a logical output, not a physical protocol field.
class SingleMotorBleDeviceProfile extends ConfiguredBleDeviceProfile {
  SingleMotorBleDeviceProfile({
    required this.singleMotorConfiguration,
    required this.commandEncoder,
  }) : super(
         configuration: singleMotorConfiguration.profile,
         signalFrameEncoder: SingleMotorSignalFrameEncoder(
           input: singleMotorConfiguration.input,
           commandEncoder: commandEncoder,
         ),
       );

  final SingleMotorBleDeviceProfileConfig singleMotorConfiguration;
  final SingleMotorBleCommandEncoder commandEncoder;
}
