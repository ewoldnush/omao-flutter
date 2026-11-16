import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../resonance/domain/models/player_state.dart';
import '../connection/device_connection_store.dart';
import 'device_control_providers.dart';

/// Resonance-facing Device control commands for the current selected target.
///
/// This keeps Feature UI from depending on the global mode notifier directly.
/// Target eligibility, target-session routing and output safety remain owned
/// by Device's existing control domain while Resonance continues to own its
/// timeline, playback and presentation state.
class DeviceResonanceControl {
  DeviceResonanceControl(
    this._signalMode, {
    required DeviceCurrentTarget Function() currentTarget,
  }) : _currentTarget = currentTarget;

  final SignalModeNotifier _signalMode;
  final DeviceCurrentTarget Function() _currentTarget;

  /// Returns false when there is no explicitly selected output-capable Device.
  ///
  /// The notifier still protects against a target disappearing after this
  /// boundary check; this check makes the Feature-facing command itself reject
  /// unavailable targets instead of changing local Resonance state first.
  Future<bool> selectSynchronousResonance() async {
    if (!_currentTarget().isAvailable) return false;
    await _signalMode.setMode(SignalMode.resonance);
    return true;
  }

  bool setSwingIntensity(int value) =>
      _currentTarget().isAvailable &&
      _signalMode.setResonanceSwingIntensity(value);

  bool setVibrationIntensity(int value) =>
      _currentTarget().isAvailable &&
      _signalMode.setResonanceVibrationIntensity(value);
}

/// Public Resonance command entry point. Do not expose the notifier to new
/// Resonance code; it remains an implementation detail until all producers
/// have moved behind Device output ports.
final deviceResonanceControlProvider = Provider<DeviceResonanceControl>((ref) {
  return DeviceResonanceControl(
    ref.watch(signalModeNotifierProvider.notifier),
    currentTarget: () => ref.read(deviceCurrentTargetProvider),
  );
});
