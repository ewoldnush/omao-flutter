import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_output_mode.dart';
import '../providers/signal_providers.dart';

/// Resonance UI commands for the explicitly selected Device target.
///
/// Resonance owns this Feature-facing facade. Device remains responsible for
/// target eligibility, target-session routing and output safety through its
/// control domain; the facade deliberately exposes no BLE ownership type.
class DeviceResonanceControl {
  DeviceResonanceControl(
    this._signalMode, {
    required DeviceCurrentTarget Function() currentTarget,
    required void Function(int value) setSwingIntensity,
    required void Function(int value) setVibrationIntensity,
  }) : _currentTarget = currentTarget,
       _setSwingIntensity = setSwingIntensity,
       _setVibrationIntensity = setVibrationIntensity;

  final SignalModeNotifier _signalMode;
  final DeviceCurrentTarget Function() _currentTarget;
  final void Function(int value) _setSwingIntensity;
  final void Function(int value) _setVibrationIntensity;

  /// Returns false when there is no explicitly selected output-capable Device.
  Future<bool> selectSynchronousResonance() async {
    if (!_currentTarget().isAvailable) return false;
    await _signalMode.setMode(SignalMode.resonance);
    return true;
  }

  bool setSwingIntensity(int value) {
    if (!_currentTarget().isAvailable ||
        !_signalMode.setResonanceSwingIntensity(value)) {
      return false;
    }
    _setSwingIntensity(value);
    return true;
  }

  bool setVibrationIntensity(int value) {
    if (!_currentTarget().isAvailable ||
        !_signalMode.setResonanceVibrationIntensity(value)) {
      return false;
    }
    _setVibrationIntensity(value);
    return true;
  }
}

final deviceResonanceControlProvider = Provider<DeviceResonanceControl>((ref) {
  ref.watch(resonanceOutputLifecycleProvider);
  return DeviceResonanceControl(
    ref.watch(signalModeNotifierProvider.notifier),
    currentTarget: () => ref.read(deviceCurrentTargetProvider),
    setSwingIntensity:
        (value) => ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .setSwingIntensity(value),
    setVibrationIntensity:
        (value) => ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .setVibrationIntensity(value),
  );
});
