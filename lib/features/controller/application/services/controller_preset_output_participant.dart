import '../../../device/application/control/device_feature_signal_output.dart';
import '../../../device/application/control/device_output_participant_registry.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../../domain/models/waveform.dart';
import 'waveform_player_service.dart';

/// Controller's target/session-bound preset producer.
///
/// Waveform scheduling remains Controller-owned. Device owns the port and
/// decides when this participant may emit; before grant, intents are retained
/// but no non-zero frame is produced.
class ControllerPresetOutputParticipant implements DeviceOutputParticipant {
  ControllerPresetOutputParticipant({
    required this.target,
    required DeviceFeatureSignalOutput output,
    required WaveformPlayerService player,
  }) : _output = output,
       _player = player;

  final DeviceSignalControlTarget target;
  final DeviceFeatureSignalOutput _output;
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
    _player.bindOutput(_output);
    _outputGranted = true;
    _applyIntent();
  }

  @override
  void onOutputRevoked() {
    _outputGranted = false;
    _releasePlayback(unbind: true);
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
    _releasePlayback(unbind: true);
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

  void _releasePlayback({bool unbind = false}) {
    if (!_player.isBoundTo(target)) return;
    if (!_playbackReleased) {
      _playbackReleased = true;
      _player.stop();
    }
    if (unbind) _player.bindOutput(null);
  }
}

/// Owns the Controller registration and guarantees unregister on provider
/// disposal. It intentionally does not own Device target selection.
class ControllerPresetOutputRegistration {
  ControllerPresetOutputRegistration({
    required DeviceOutputParticipantRegistry registry,
    required WaveformPlayerService Function(
      DeviceOutputParticipantContext context,
    )
    createPlayer,
  }) : _registry = registry,
       _createPlayer = createPlayer;

  final DeviceOutputParticipantRegistry _registry;
  final WaveformPlayerService Function(DeviceOutputParticipantContext context)
  _createPlayer;
  var _registered = false;

  void register() {
    if (_registered) return;
    _registry.registerFactory(
      source: DeviceOutputParticipantSource.preset,
      factory:
          (context) => ControllerPresetOutputParticipant(
            target: context.target,
            output: context.output,
            // A player is target/session-local. Sharing a scheduler here made
            // the later grant rebind and stop the earlier device.
            player: _createPlayer(context),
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
