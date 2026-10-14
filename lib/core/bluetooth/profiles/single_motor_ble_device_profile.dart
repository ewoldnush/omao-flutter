import 'dart:typed_data';

import '../ble_device_profile.dart';
import '../models/ble_signal.dart';

/// Chooses which existing logical signal field drives a single-motor device.
///
/// This mapping is deliberately kept in the BLE profile while existing
/// controller, resonance, and story producers continue to emit [BleSignal].
enum SingleMotorSignalInput { swing, vibration }

/// The normalized command supplied to a single-motor protocol encoder.
class SingleMotorBleCommand {
  const SingleMotorBleCommand({
    required this.level,
    required this.source,
    this.durationMs,
    this.delayMs,
  });

  /// Motor strength normalized to the shared 0-100 range.
  final int level;
  final SignalSource source;
  final int? durationMs;
  final int? delayMs;
}

/// Encodes a normalized single-motor command into the device-specific frame.
///
/// The new peripheral's exact frame format has not yet been specified. Its
/// implementation is supplied when the hardware protocol is available.
typedef SingleMotorBleCommandEncoder =
    Uint8List Function(SingleMotorBleCommand command);

/// Profile shell for a single-motor BLE peripheral.
///
/// This class is not registered in scanning, connection, or sending yet, so
/// constructing it cannot affect the current dual-motor runtime path.
class SingleMotorBleDeviceProfile implements BleDeviceProfile {
  const SingleMotorBleDeviceProfile({
    required this.id,
    required this.signalEndpoints,
    required this.commandEncoder,
    this.input = SingleMotorSignalInput.vibration,
  });

  @override
  final String id;

  @override
  final BleSignalEndpoints signalEndpoints;

  final SingleMotorBleCommandEncoder commandEncoder;
  final SingleMotorSignalInput input;

  @override
  Uint8List encodeSignal(BleSignal signal) {
    final rawLevel = switch (input) {
      SingleMotorSignalInput.swing => signal.swing,
      SingleMotorSignalInput.vibration => signal.vibration,
    };
    return commandEncoder(
      SingleMotorBleCommand(
        level: rawLevel.clamp(0, 100),
        source: signal.source,
        durationMs: signal.durationMs,
        delayMs: signal.delayMs,
      ),
    );
  }
}
