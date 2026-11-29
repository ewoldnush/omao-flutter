import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_output_contract.dart';

/// Session-bound output side of Controller waveform playback.
///
/// Waveform timing and interpolation remain Controller-owned. Device owns
/// target/session and handle validation; rejected submissions are reported and
/// are never retried against another target.
class WaveformSessionOutputAdapter {
  WaveformSessionOutputAdapter({
    required DeviceSignalOutput output,
    this.onRejected,
  }) : _output = output;

  DeviceSignalOutput _output;
  final void Function(DeviceOutputSubmissionResult result)? onRejected;

  DeviceSignalOutput get output => _output;

  void rebind(DeviceSignalOutput output) {
    _output = output;
  }

  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    final result = await _output.submit(frame);
    if (!result.isAccepted) onRejected?.call(result);
    return result;
  }

  Future<DeviceOutputSubmissionResult> submitIdle() async {
    final result = await _output.submitIdle();
    if (!result.isAccepted) onRejected?.call(result);
    return result;
  }
}
