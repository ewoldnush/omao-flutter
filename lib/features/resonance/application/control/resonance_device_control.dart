import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_output_mode.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../providers/signal_providers.dart';
import 'resonance_device_target.dart';

/// Resonance UI commands for the explicitly selected Device target.
///
/// Resonance owns this Feature-facing facade. Device remains responsible for
/// target eligibility, target-session routing and output safety through its
/// control domain; the facade deliberately exposes no BLE ownership type.
class DeviceResonanceControl {
  DeviceResonanceControl(
    this._signalMode, {
    required DeviceTargetAvailability Function() targetAvailability,
    required void Function(int value) setSwingIntensity,
    required void Function(int value) setVibrationIntensity,
  }) : _targetAvailability = targetAvailability,
       _setSwingIntensity = setSwingIntensity,
       _setVibrationIntensity = setVibrationIntensity;

  final SignalModeNotifier _signalMode;
  final DeviceTargetAvailability Function() _targetAvailability;
  final void Function(int value) _setSwingIntensity;
  final void Function(int value) _setVibrationIntensity;

  /// Returns false when there is no explicitly selected output-capable Device.
  Future<bool> selectSynchronousResonance() async {
    if (_targetAvailability() is! DeviceTargetAvailable) return false;
    await _signalMode.setMode(SignalMode.resonance);
    return true;
  }

  bool setSwingIntensity(int value) {
    if (_targetAvailability() is! DeviceTargetAvailable ||
        !_signalMode.setResonanceSwingIntensity(value)) {
      return false;
    }
    _setSwingIntensity(value);
    return true;
  }

  bool setVibrationIntensity(int value) {
    if (_targetAvailability() is! DeviceTargetAvailable ||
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
    targetAvailability: () => ref.read(resonanceDeviceTargetProvider),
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
