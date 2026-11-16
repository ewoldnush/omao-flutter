import 'dart:async';

import '../../../device/application/control/device_session_signal_output_port.dart';
import '../../../device/application/control/device_signal_output_port.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/waveform_strength_policy.dart';
import 'waveform_playback_registry.dart';

class WaveformPlayerService {
  static const _tag = 'WaveformPlayerService';
  static const _defaultTickInterval = Duration(milliseconds: 200);

  final WaveformPlaybackRegistry? _playbackRegistry;
  DeviceSignalOutputPort? _outputPort;

  Timer? _timer;
  Waveform? _swingWaveform;
  Waveform? _vibrationWaveform;
  int _elapsedMs = 0;
  int _swingIntensity = 0;
  int _vibrationIntensity = 0;

  WaveformPlayerService({
    DeviceSignalOutputPort? outputPort,
    WaveformPlaybackRegistry? playbackRegistry,
  }) : _outputPort = outputPort,
       _playbackRegistry = playbackRegistry;

  bool get isPlaying => _timer != null;

  /// Rebinds this Controller-owned playback session to one exact Device
  /// session. The port owns lease validation and silently rejects stale output.
  void bindOutputPort(DeviceSignalOutputPort? outputPort) {
    if (identical(_outputPort, outputPort)) return;
    _submitIdleOutput();
    _outputPort = outputPort;
  }

  Waveform? get swingWaveform => _swingWaveform;

  Waveform? get vibrationWaveform => _vibrationWaveform;

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    _swingWaveform = swingWaveform;
    _vibrationWaveform = vibrationWaveform;
    _swingIntensity = swingIntensity.clamp(0, 100);
    _vibrationIntensity = vibrationIntensity.clamp(0, 100);
    _syncPlaybackRegistry();

    AppLogger().debug(
      '$_tag: update '
      'swingWaveform=${_swingWaveform?.name} '
      'vibrationWaveform=${_vibrationWaveform?.name} '
      'swingIntensity=$_swingIntensity '
      'vibrationIntensity=$_vibrationIntensity',
    );

    if (_swingIntensity == 0 && _vibrationIntensity == 0) {
      _timer?.cancel();
      _timer = null;
      _submitIdleOutput();
    } else {
      _ensureTimer();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _swingWaveform = null;
    _vibrationWaveform = null;
    _elapsedMs = 0;
    _swingIntensity = 0;
    _vibrationIntensity = 0;
    _playbackRegistry?.clearSource(WaveformPlaybackSource.controllerPreset);
    _submitIdleOutput();
    AppLogger().debug('$_tag: stopped');
  }

  void _ensureTimer() {
    if (_swingIntensity == 0 && _vibrationIntensity == 0) return;
    _timer ??= Timer.periodic(_defaultTickInterval, (_) => _tick());
  }

  void _tick() {
    if (_swingIntensity == 0 && _vibrationIntensity == 0) return;

    final swing = _computeChannelValue(_swingWaveform, _swingIntensity);
    final vibration = _computeChannelValue(
      _vibrationWaveform,
      _vibrationIntensity,
    );

    // AppLogger().debug(
    //   '$_tag: tick elapsedMs=$_elapsedMs send=[$swing, $vibration]',
    // );

    final port = _outputPort;
    final handle = port?.handleFor(
      DeviceSessionSignalOutputPort.presetProducer,
    );
    if (port == null || handle == null) return;
    unawaited(
      port.submit(
        handle: handle,
        frame: DeviceSignalFrame(
          levels: {
            WaveformChannel.swing: swing,
            WaveformChannel.vibration: vibration,
          },
        ),
      ),
    );

    _elapsedMs += _defaultTickInterval.inMilliseconds;
  }

  void _submitIdleOutput() {
    final port = _outputPort;
    final handle = port?.handleFor(
      DeviceSessionSignalOutputPort.presetProducer,
    );
    if (port == null || handle == null) return;
    unawaited(port.stop(handle: handle));
  }

  void _syncPlaybackRegistry() {
    _syncChannelPlayback(
      channel: WaveformChannel.swing,
      waveform: _swingWaveform,
      intensity: _swingIntensity,
    );
    _syncChannelPlayback(
      channel: WaveformChannel.vibration,
      waveform: _vibrationWaveform,
      intensity: _vibrationIntensity,
    );
  }

  void _syncChannelPlayback({
    required WaveformChannel channel,
    required Waveform? waveform,
    required int intensity,
  }) {
    final registry = _playbackRegistry;
    if (registry == null) return;
    if (waveform == null || intensity <= 0) {
      registry.stop(
        source: WaveformPlaybackSource.controllerPreset,
        channel: channel,
      );
      return;
    }
    registry.tryRegister(
      WaveformPlaybackActivity(
        source: WaveformPlaybackSource.controllerPreset,
        channel: channel,
        identity: WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
        outputActive: true,
        intensity: intensity,
      ),
    );
  }

  int _computeChannelValue(Waveform? waveform, int intensity) {
    if (waveform == null || intensity == 0) return 0;

    final totalMs = waveform.durationMs;
    final positionMs = totalMs > 0 ? _elapsedMs % totalMs : 0;
    final baseValue = _interpolate(waveform.keyframes, positionMs);

    return WaveformStrengthPolicy.applyStrengthMode(
      waveformValue: baseValue,
      intensity: intensity,
    );
  }

  int _interpolate(List<WaveformKeyframe> keyframes, int positionMs) {
    if (keyframes.isEmpty) return 50;
    if (keyframes.length == 1) return keyframes.first.value;

    if (positionMs <= keyframes.first.timeMs) return keyframes.first.value;
    if (positionMs >= keyframes.last.timeMs) return keyframes.last.value;

    for (var i = 0; i < keyframes.length - 1; i++) {
      final a = keyframes[i];
      final b = keyframes[i + 1];

      if (positionMs >= a.timeMs && positionMs <= b.timeMs) {
        final range = b.timeMs - a.timeMs;
        if (range == 0) return a.value;

        final t = (positionMs - a.timeMs) / range;
        return (a.value + (b.value - a.value) * t).round();
      }
    }

    return keyframes.last.value;
  }

  void dispose() {
    stop();
  }
}
