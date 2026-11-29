import 'dart:async';

import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_control_target.dart';
import '../../../device/application/control/device_output_contract.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/waveform.dart';
import 'waveform_playback_registry.dart';
import 'waveform_playback_scheduler.dart';
import 'waveform_session_output_adapter.dart';

typedef WaveformPeriodicTimerFactory =
    Timer Function(Duration interval, void Function(Timer timer) callback);

/// Controller waveform playback bound only to a Device output grant.
class WaveformPlayerService {
  static const _tag = 'WaveformPlayerService';

  WaveformPlayerService({
    DeviceSignalOutput? output,
    DeviceSignalControlTarget? outputTarget,
    WaveformPlaybackRegistry? playbackRegistry,
    WaveformPeriodicTimerFactory periodicTimerFactory = Timer.periodic,
  }) : _sessionOutput =
           output == null
               ? null
               : WaveformSessionOutputAdapter(
                 output: output,
                 onRejected: _logRejected,
               ) {
    _scheduler = WaveformPlaybackScheduler(
      playbackRegistry: playbackRegistry,
      target: outputTarget,
      onFrame: _submitFrame,
      timerFactory: periodicTimerFactory,
    );
  }

  late final WaveformPlaybackScheduler _scheduler;
  WaveformSessionOutputAdapter? _sessionOutput;

  static void _logRejected(DeviceOutputSubmissionResult result) {
    AppLogger().debug('$_tag: session output rejected ${result.status.name}');
  }

  bool get isPlaying => _scheduler.isPlaying;
  Waveform? get swingWaveform => _scheduler.swingWaveform;
  Waveform? get vibrationWaveform => _scheduler.vibrationWaveform;
  DeviceSignalControlTarget? get target => _scheduler.target;

  /// Whether this global scheduler is currently owned by [candidate].
  bool isBoundTo(DeviceSignalControlTarget candidate) => target == candidate;

  void bindOutput(
    DeviceSignalOutput? output, {
    DeviceSignalControlTarget? target,
  }) {
    if (identical(_sessionOutput?.output, output)) return;
    unawaited(_submitIdle());
    _sessionOutput =
        output == null
            ? null
            : WaveformSessionOutputAdapter(
              output: output,
              onRejected: _logRejected,
            );
    _scheduler.target = target;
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
  }

  Future<void> _submitIdle() async {
    final output = _sessionOutput;
    if (output != null) {
      await output.submitIdle();
      return;
    }
  }
}
