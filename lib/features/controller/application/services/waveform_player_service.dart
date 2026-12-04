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
  }) {
    if (output != null) {
      _sessionOutput = _createSessionOutput(output);
    }
    _scheduler = WaveformPlaybackScheduler(
      playbackRegistry: playbackRegistry,
      target: outputTarget,
      onFrame: _submitFrame,
      timerFactory: periodicTimerFactory,
    );
  }

  late final WaveformPlaybackScheduler _scheduler;
  WaveformSessionOutputAdapter? _sessionOutput;

  WaveformSessionOutputAdapter _createSessionOutput(DeviceSignalOutput output) {
    late final WaveformSessionOutputAdapter adapter;
    adapter = WaveformSessionOutputAdapter(
      output: output,
      onRejected: (result) => _handleRejected(adapter, result),
    );
    return adapter;
  }

  void _handleRejected(
    WaveformSessionOutputAdapter source,
    DeviceOutputSubmissionResult result,
  ) {
    if (!identical(_sessionOutput, source)) return;
    AppLogger().warning(
      '$_tag: session output rejected '
      'status=${result.status.name} '
      'reason=${result.reason} '
      'target=${_scheduler.target?.key} '
      'playerPlaying=${_scheduler.isPlaying} '
      'outputBound=${_sessionOutput != null}',
    );
    // A rejected exact-session output cannot become valid by retrying the
    // same grant on the next scheduler tick. The owning feature will observe
    // the revoked/unavailable Device state and acquire a new grant if needed.
    _scheduler.stop();
    _sessionOutput = null;
    _scheduler.target = null;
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
    _sessionOutput = output == null ? null : _createSessionOutput(output);
    _scheduler.target = target;
  }

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    final wasPlaying = _scheduler.isPlaying;
    _scheduler.update(
      swingWaveform: swingWaveform,
      vibrationWaveform: vibrationWaveform,
      swingIntensity: swingIntensity,
      vibrationIntensity: vibrationIntensity,
    );
    // Cancelling the waveform timer is not itself a device stop.  The last
    // non-zero frame remains latched by the peripheral until its exact output
    // session receives an idle request.  Emit that request only for a genuine
    // running -> idle transition; updates that were already idle stay silent.
    if (wasPlaying && !_scheduler.isPlaying) {
      unawaited(_submitIdle());
    }
  }

  void stop() {
    _scheduler.stop();
    unawaited(_submitIdle());
  }

  /// Stops local scheduling and drops its output reference without submitting
  /// an idle frame.
  ///
  /// Callers that own a [DeviceOutputGrant] must use this while releasing the
  /// grant: Device owns the one authoritative safety-stop request for that
  /// transition. Sending an independent idle frame here races that stop and
  /// can make an otherwise live target appear unavailable.
  void detachOutputForManagedRelease() {
    _scheduler.stop();
    _sessionOutput = null;
    _scheduler.target = null;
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
