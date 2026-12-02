import 'dart:async';

import '../../../device/application/control/device_control_target.dart';
import '../../../device/application/control/device_output_contract.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/waveform_strength_policy.dart';
import 'waveform_playback_registry.dart';

typedef WaveformSchedulerTimerFactory =
    Timer Function(Duration interval, void Function(Timer timer) callback);

/// Controller-owned waveform timing and interpolation.
///
/// This class has no Device output or BLE dependency. It emits logical
/// 0..100 frames to the supplied callback and records target-scoped playback
/// activity for edit protection.
class WaveformPlaybackScheduler {
  static const tickInterval = Duration(milliseconds: 200);

  WaveformPlaybackScheduler({
    this.playbackRegistry,
    this.target,
    required this.onFrame,
    WaveformSchedulerTimerFactory timerFactory = Timer.periodic,
  }) : _timerFactory = timerFactory;

  final WaveformPlaybackRegistry? playbackRegistry;
  DeviceSignalControlTarget? target;
  final void Function(DeviceSignalFrame frame) onFrame;
  final WaveformSchedulerTimerFactory _timerFactory;

  Timer? _timer;
  Waveform? _swingWaveform;
  Waveform? _vibrationWaveform;
  var _elapsedMs = 0;
  var _swingIntensity = 0;
  var _vibrationIntensity = 0;

  bool get isPlaying => _timer != null;
  Waveform? get swingWaveform => _swingWaveform;
  Waveform? get vibrationWaveform => _vibrationWaveform;

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    final wasSwingActive = _swingIntensity > 0;
    final wasVibrationActive = _vibrationIntensity > 0;
    _swingWaveform = swingWaveform;
    _vibrationWaveform = vibrationWaveform;
    _swingIntensity =
        _hasStableWaveformIdentity(swingWaveform)
            ? swingIntensity.clamp(0, 100)
            : 0;
    _vibrationIntensity =
        _hasStableWaveformIdentity(vibrationWaveform)
            ? vibrationIntensity.clamp(0, 100)
            : 0;
    _syncPlaybackRegistry();
    if (_swingIntensity == 0 && _vibrationIntensity == 0) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    // ONE's two motors share a product frame, but their strength controls are
    // independent.  If one running channel is switched off while its sibling
    // remains active, send the updated frame immediately so the peripheral
    // receives a zero for that channel rather than retaining its last value
    // until the next periodic tick.
    if ((wasSwingActive && _swingIntensity == 0) ||
        (wasVibrationActive && _vibrationIntensity == 0)) {
      _tick();
    }
    _timer ??= _timerFactory(tickInterval, (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _swingWaveform = null;
    _vibrationWaveform = null;
    _elapsedMs = 0;
    _swingIntensity = 0;
    _vibrationIntensity = 0;
    playbackRegistry?.clearSource(
      WaveformPlaybackSource.controllerPreset,
      logicalDeviceId: target?.logicalDeviceId,
      connectionSessionId: target?.connectionSessionId,
    );
  }

  void _tick() {
    if (_swingIntensity == 0 && _vibrationIntensity == 0) return;
    onFrame(
      DeviceSignalFrame(
        levels: {
          WaveformChannel.swing: _compute(_swingWaveform, _swingIntensity),
          WaveformChannel.vibration: _compute(
            _vibrationWaveform,
            _vibrationIntensity,
          ),
        },
      ),
    );
    _elapsedMs += tickInterval.inMilliseconds;
  }

  void _syncPlaybackRegistry() {
    _syncChannel(
      channel: WaveformChannel.swing,
      waveform: _swingWaveform,
      intensity: _swingIntensity,
    );
    _syncChannel(
      channel: WaveformChannel.vibration,
      waveform: _vibrationWaveform,
      intensity: _vibrationIntensity,
    );
  }

  void _syncChannel({
    required WaveformChannel channel,
    required Waveform? waveform,
    required int intensity,
  }) {
    final waveformKey = waveform?.waveformKey.trim();
    final fallbackKey =
        waveform == null || waveform.name.trim().isEmpty
            ? null
            : 'controller:${channel.name}:${waveform.name.trim()}';
    final identity =
        waveform == null ||
                (waveform.id <= 0 &&
                    (waveformKey == null || waveformKey.isEmpty) &&
                    fallbackKey == null)
            ? null
            : WaveformPlaybackIdentity(
              // Some bundled/debug waveforms are not persisted yet and use
              // id 0. A stable name/key can still protect their edits;
              // completely anonymous transient waveforms are not registered.
              waveformId: waveform.id > 0 ? waveform.id : null,
              waveformKey:
                  waveformKey == null || waveformKey.isEmpty
                      ? fallbackKey
                      : waveformKey,
              logicalDeviceId: target?.logicalDeviceId,
              connectionSessionId: target?.connectionSessionId,
            );
    if (identity == null || intensity <= 0) {
      playbackRegistry?.stop(
        source: WaveformPlaybackSource.controllerPreset,
        channel: channel,
        logicalDeviceId: target?.logicalDeviceId,
        connectionSessionId: target?.connectionSessionId,
      );
      return;
    }
    playbackRegistry?.tryRegister(
      WaveformPlaybackActivity(
        source: WaveformPlaybackSource.controllerPreset,
        channel: channel,
        identity: identity,
        outputActive: true,
        intensity: intensity,
      ),
    );
  }

  bool _hasStableWaveformIdentity(Waveform? waveform) {
    if (waveform == null) return false;
    return waveform.id > 0 ||
        waveform.waveformKey.trim().isNotEmpty ||
        waveform.name.trim().isNotEmpty;
  }

  int _compute(Waveform? waveform, int intensity) {
    if (waveform == null || intensity == 0) return 0;
    final position =
        waveform.durationMs > 0 ? _elapsedMs % waveform.durationMs : 0;
    final keyframes = waveform.keyframes;
    if (keyframes.isEmpty) return 50;
    var value = keyframes.last.value;
    if (keyframes.length == 1 || position <= keyframes.first.timeMs) {
      value = keyframes.first.value;
    } else if (position < keyframes.last.timeMs) {
      for (var i = 0; i < keyframes.length - 1; i++) {
        final a = keyframes[i];
        final b = keyframes[i + 1];
        if (position >= a.timeMs && position <= b.timeMs) {
          final range = b.timeMs - a.timeMs;
          value =
              range == 0
                  ? a.value
                  : (a.value +
                          (b.value - a.value) * ((position - a.timeMs) / range))
                      .round();
          break;
        }
      }
    }
    return WaveformStrengthPolicy.applyStrengthMode(
      waveformValue: value,
      intensity: intensity,
    );
  }
}
