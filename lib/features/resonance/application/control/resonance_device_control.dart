import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../providers/signal_providers.dart';
import 'resonance_device_target.dart';

/// Resonance UI commands for the explicitly selected Device target.
///
/// Resonance owns this Feature-facing facade. Device remains responsible for
/// target eligibility, target-session routing and output safety through its
/// control domain; the facade deliberately exposes no BLE ownership type.
class DeviceResonanceControl {
  DeviceResonanceControl({
    required DeviceTargetAvailability Function() targetAvailability,
    required DeviceControlActions actions,
    required ResonanceSignalOutputRouter output,
    required void Function(int value) setSwingIntensity,
    required void Function(int value) setVibrationIntensity,
  }) : _targetAvailability = targetAvailability,
       _actions = actions,
       _output = output,
       _setSwingIntensity = setSwingIntensity,
       _setVibrationIntensity = setVibrationIntensity;

  final DeviceTargetAvailability Function() _targetAvailability;
  final DeviceControlActions _actions;
  final ResonanceSignalOutputRouter _output;
  DeviceOutputGrant? _grant;
  final void Function(int value) _setSwingIntensity;
  final void Function(int value) _setVibrationIntensity;

  /// Returns false when there is no explicitly selected output-capable Device.
  Future<bool> selectSynchronousResonance() async {
    return _acquireResonanceOutput();
  }

  Future<bool> _acquireResonanceOutput() async {
    final availability = _targetAvailability();
    if (availability is! DeviceTargetAvailable) return false;
    final existing = _grant;
    if (existing != null &&
        existing.target == availability.target &&
        existing.owner == DeviceOutputOwner.resonance) {
      return true;
    }
    if (existing != null) {
      await _output.revokeGrant();
      await _actions.releaseOutput(existing);
      _grant = null;
    }
    final result = await _actions.acquireOutput(
      target: availability.target,
      owner: DeviceOutputOwner.resonance,
    );
    if (result is! DeviceOutputGranted) return false;
    _grant = result.grant;
    _output.activateGrant(result.grant);
    return true;
  }

  bool setSwingIntensity(int value) {
    if (_targetAvailability() is! DeviceTargetAvailable) {
      return false;
    }
    _setSwingIntensity(value.clamp(0, 100));
    return true;
  }

  bool setVibrationIntensity(int value) {
    if (_targetAvailability() is! DeviceTargetAvailable) {
      return false;
    }
    _setVibrationIntensity(value.clamp(0, 100));
    return true;
  }
}

final deviceResonanceControlProvider = Provider<DeviceResonanceControl>((ref) {
  ref.watch(resonanceOutputLifecycleProvider);
  return DeviceResonanceControl(
    targetAvailability: () => ref.read(resonanceDeviceTargetProvider),
    actions: ref.watch(deviceControlActionsProvider),
    output: ref.watch(resonanceSignalOutputProvider),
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
