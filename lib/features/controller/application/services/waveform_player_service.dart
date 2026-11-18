import 'dart:async';

import '../../../device/application/control/device_feature_signal_output.dart';
import '../../../device/application/control/device_session_signal_output_port.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../../../device/application/control/device_signal_output_port.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/waveform.dart';
import 'waveform_playback_registry.dart';
import 'waveform_playback_scheduler.dart';
import 'waveform_session_output_adapter.dart';

typedef WaveformPeriodicTimerFactory =
    Timer Function(Duration interval, void Function(Timer timer) callback);

/// Compatibility facade for Controller waveform playback.
///
/// Scheduling/interpolation lives in [WaveformPlaybackScheduler]. This class
/// only binds that scheduler to a target/session output adapter. The legacy
/// [outputPort] path remains for migration tests and must not be used by new
/// Controller code.
class WaveformPlayerService {
  static const _tag = 'WaveformPlayerService';

  WaveformPlayerService({
    DeviceSignalOutputPort? outputPort,
    DeviceFeatureSignalOutput? output,
    WaveformPlaybackRegistry? playbackRegistry,
    WaveformPeriodicTimerFactory periodicTimerFactory = Timer.periodic,
  }) : _outputPort = outputPort,
       _sessionOutput =
           output == null
               ? null
               : WaveformSessionOutputAdapter(
                 output: output,
                 onRejected: _logRejected,
               ) {
    _scheduler = WaveformPlaybackScheduler(
      playbackRegistry: playbackRegistry,
      target: output?.target ?? outputPort?.target,
      onFrame: _submitFrame,
      timerFactory: periodicTimerFactory,
    );
  }

  late final WaveformPlaybackScheduler _scheduler;
  DeviceSignalOutputPort? _outputPort;
  WaveformSessionOutputAdapter? _sessionOutput;

  static void _logRejected(DeviceOutputSubmissionResult result) {
    AppLogger().debug('$_tag: session output rejected ${result.status.name}');
  }

  bool get isPlaying => _scheduler.isPlaying;
  Waveform? get swingWaveform => _scheduler.swingWaveform;
  Waveform? get vibrationWaveform => _scheduler.vibrationWaveform;
  DeviceSignalControlTarget? get target => _sessionOutput?.output.target;

  /// Whether this global scheduler is currently owned by [candidate].
  bool isBoundTo(DeviceSignalControlTarget candidate) => target == candidate;

  void bindOutputPort(DeviceSignalOutputPort? outputPort) {
    if (identical(_outputPort, outputPort)) return;
    unawaited(_submitIdle());
    _outputPort = outputPort;
    _scheduler.target = outputPort?.target;
  }

  void bindOutput(DeviceFeatureSignalOutput? output) {
    if (identical(_sessionOutput?.output, output)) return;
    unawaited(_submitIdle());
    _sessionOutput =
        output == null
            ? null
            : WaveformSessionOutputAdapter(
              output: output,
              onRejected: _logRejected,
            );
    _scheduler.target = output?.target;
  }

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    _scheduler.update(
      swingWaveform: swingWaveform,
      vibrationWaveform: vibrationWaveform,
      swingIntensity: swingIntensity,
      vibrationIntensity: vibrationIntensity,
    );
  }

  void stop() {
    _scheduler.stop();
    unawaited(_submitIdle());
  }

  void dispose() => stop();

  void _submitFrame(DeviceSignalFrame frame) {
    final output = _sessionOutput;
    if (output != null) {
      unawaited(output.submit(frame));
      return;
    }
    final port = _outputPort;
    final handle = port?.handleFor(
      DeviceSessionSignalOutputPort.presetProducer,
    );
    if (port == null || handle == null) return;
    unawaited(port.submit(handle: handle, frame: frame));
  }

  Future<void> _submitIdle() async {
    final output = _sessionOutput;
    if (output != null) {
      await output.submitIdle();
      return;
    }
    final port = _outputPort;
    final handle = port?.handleFor(
      DeviceSessionSignalOutputPort.presetProducer,
    );
    if (port == null || handle == null) return;
    await port.stop(handle: handle);
  }
}
