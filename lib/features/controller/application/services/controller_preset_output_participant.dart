import 'dart:async';

import '../../../device/application/control/device_feature_signal_output.dart';
import '../../../device/application/control/device_output_participant_registry.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../../domain/models/waveform.dart';
import 'waveform_player_service.dart';
import 'waveform_playback_registry.dart';

/// Controller's target/session-bound preset producer.
///
/// Waveform scheduling remains Controller-owned. Device owns the port and
/// decides when this participant may emit; before grant, intents are retained
/// but no non-zero frame is produced.
class ControllerPresetOutputParticipant implements DeviceOutputParticipant {
  ControllerPresetOutputParticipant({
    required this.target,
    required DeviceFeatureSignalOutput output,
    required WaveformPlaybackRegistry playbackRegistry,
    WaveformPeriodicTimerFactory periodicTimerFactory = Timer.periodic,
  }) : _player = WaveformPlayerService(
         output: output,
         playbackRegistry: playbackRegistry,
         periodicTimerFactory: periodicTimerFactory,
       );

  final DeviceSignalControlTarget target;
  final WaveformPlayerService _player;
  Waveform? _swingWaveform;
  Waveform? _vibrationWaveform;
  int _swingIntensity = 0;
  int _vibrationIntensity = 0;
  bool _outputGranted = false;
  bool _disposed = false;
  var _playbackReleased = false;

  bool get isOutputGranted => _outputGranted;

  void update({
    Waveform? swingWaveform,
    Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    if (_disposed) return;
    _swingWaveform = swingWaveform;
    _vibrationWaveform = vibrationWaveform;
    _swingIntensity = swingIntensity.clamp(0, 100);
    _vibrationIntensity = vibrationIntensity.clamp(0, 100);
    _applyIntent();
  }

  @override
  void onOutputGranted() {
    if (_disposed) return;
    _outputGranted = true;
    _applyIntent();
  }

  @override
  void onOutputRevoked() {
    _outputGranted = false;
    _releasePlayback();
  }

  @override
  void stop() => _releasePlayback();

  @override
  void clearIntent() {
    _swingWaveform = null;
    _vibrationWaveform = null;
    _swingIntensity = 0;
    _vibrationIntensity = 0;
    _releasePlayback();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _outputGranted = false;
    _releasePlayback();
  }

  void _applyIntent() {
    if (!_outputGranted) {
      _releasePlayback();
      return;
    }
    _playbackReleased = false;
    _player.update(
      swingWaveform: _swingWaveform,
      vibrationWaveform: _vibrationWaveform,
      swingIntensity: _swingIntensity,
      vibrationIntensity: _vibrationIntensity,
    );
  }

  void _releasePlayback() {
    if (_playbackReleased) return;
    _playbackReleased = true;
    _player.stop();
  }
}

/// Owns the Controller registration and guarantees unregister on provider
/// disposal. It intentionally does not own Device target selection.
class ControllerPresetOutputRegistration {
  ControllerPresetOutputRegistration({
    required DeviceOutputParticipantRegistry registry,
    required WaveformPlaybackRegistry playbackRegistry,
  }) : _registry = registry,
       _playbackRegistry = playbackRegistry;

  final DeviceOutputParticipantRegistry _registry;
  final WaveformPlaybackRegistry _playbackRegistry;
  var _registered = false;

  void register() {
    if (_registered) return;
    _registry.registerFactory(
      source: DeviceOutputParticipantSource.preset,
      factory:
          (context) => ControllerPresetOutputParticipant(
            target: context.target,
            output: context.output,
            playbackRegistry: _playbackRegistry,
          ),
    );
    _registered = true;
  }

  void dispose() {
    if (!_registered) return;
    _registry.unregisterFactory(DeviceOutputParticipantSource.preset);
    _registered = false;
  }
}
