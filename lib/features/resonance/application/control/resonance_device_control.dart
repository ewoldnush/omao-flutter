import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_output_mode.dart';

/// Resonance UI commands for the explicitly selected Device target.
///
/// Resonance owns this Feature-facing facade. Device remains responsible for
/// target eligibility, target-session routing and output safety through its
/// control domain; the facade deliberately exposes no BLE ownership type.
class DeviceResonanceControl {
  DeviceResonanceControl(
    this._signalMode, {
    required DeviceCurrentTarget Function() currentTarget,
  }) : _currentTarget = currentTarget;

  final SignalModeNotifier _signalMode;
  final DeviceCurrentTarget Function() _currentTarget;

  /// Returns false when there is no explicitly selected output-capable Device.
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

final deviceResonanceControlProvider = Provider<DeviceResonanceControl>((ref) {
  return DeviceResonanceControl(
    ref.watch(signalModeNotifierProvider.notifier),
    currentTarget: () => ref.read(deviceCurrentTargetProvider),
  );
});
