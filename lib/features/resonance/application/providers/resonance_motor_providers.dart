import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_output_mode.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../controller/application/models/mio_controller_preset.dart';
import '../../../controller/domain/models/controller_preset_candidates.dart';
import '../../../controller/domain/models/waveform.dart';
import '../models/resonance_motor.dart';
import '../models/resonance_motor_preset.dart';
import 'signal_providers.dart';

/// The motors belonging to products that are currently ready for output.
///
/// This is a runtime projection, not a product-history projection. The
/// descriptor order is stable: ONE swing, ONE vibration, then MIO suction.
final activeResonanceMotorsProvider = Provider<List<ResonanceMotorDescriptor>>((
  ref,
) {
  final activeProducts =
      ref
          .watch(deviceConnectionRuntimeCatalogProvider)
          .readyOutputDevices
          .map((device) => device.product)
          .whereType<OmaoProductId>()
          .toSet();
  if (activeProducts.isEmpty) {
    return const <ResonanceMotorDescriptor>[];
  }

  return List<ResonanceMotorDescriptor>.unmodifiable([
    for (final descriptor in resonanceMotorDescriptors)
      if (activeProducts.contains(descriptor.product)) descriptor,
  ]);
});

/// Compatibility name for Resonance callers while MIO's runtime selection
/// state is owned by Controller alongside the MIO product page.
@Deprecated('Use mioControllerStateNotifierProvider.')
final mioSuctionPresetNotifierProvider = mioControllerStateNotifierProvider;

/// Productized control read model used by the panel and preset picker.
///
/// ONE adapts the existing Controller candidates and selection state, while
/// MIO owns its own candidate/selection/intensity state. The return value stays
/// asynchronous only when active ONE motors need their shared catalog.
final activeResonanceMotorControlsProvider = Provider<
  AsyncValue<List<ResonanceMotorControlState>>
>((ref) {
  final motors = ref.watch(activeResonanceMotorsProvider);
  final includesOne = motors.any(
    (motor) => motor.product == OmaoProductId.omaoOne,
  );
  final mioState = ref.watch(mioControllerStateNotifierProvider);
  final resonanceIntensity = ref.watch(resonanceIntensityNotifierProvider);
  final controllerState =
      includesOne ? ref.watch(oneControllerStateNotifierProvider) : null;

  List<ResonanceMotorControlState> controls(
    ControllerPresetCandidates? oneCandidates,
  ) {
    return List<ResonanceMotorControlState>.unmodifiable([
      for (final motor in motors)
        switch (motor.id) {
          ResonanceMotorId.oneSwing => _oneControl(
            motor: motor,
            waveforms: oneCandidates!.swing,
            selected: controllerState!.selectedSwingWaveform,
            intensity: controllerState.swingIntensity,
          ),
          ResonanceMotorId.oneVibration => _oneControl(
            motor: motor,
            waveforms: oneCandidates!.vibration,
            selected: controllerState!.selectedVibrationWaveform,
            intensity: controllerState.vibrationIntensity,
          ),
          ResonanceMotorId.mioSuction => ResonanceMotorControlState(
            motor: motor,
            candidates: List<ResonanceMotorPreset>.unmodifiable([
              for (final preset in mioControllerPresetCandidates.presets)
                ResonanceMotorPreset(
                  id: MioControllerPresetCandidates.idFor(preset),
                  name: preset.waveform.name,
                ),
            ]),
            selectedPresetId: mioState.selectedPresetId,
            // In resonance mode MIO receives the shared audio timeline
            // through the Device target fan-out. Preset mode retains its
            // own Controller intensity and preset selection.
            intensity:
                ref.watch(signalModeNotifierProvider) == SignalMode.resonance
                    ? resonanceIntensity.vibration
                    : mioState.intensity,
            isOutputImplemented: true,
          ),
        },
    ]);
  }

  if (!includesOne) return AsyncData(controls(null));
  return ref.watch(oneControllerPresetCandidatesProvider).whenData(controls);
});

ResonanceMotorControlState _oneControl({
  required ResonanceMotorDescriptor motor,
  required List<Waveform> waveforms,
  required Waveform? selected,
  required int intensity,
}) => ResonanceMotorControlState(
  motor: motor,
  candidates: List<ResonanceMotorPreset>.unmodifiable([
    for (final waveform in waveforms)
      ResonanceMotorPreset(id: _onePresetId(waveform), name: waveform.name),
  ]),
  selectedPresetId: selected == null ? null : _onePresetId(selected),
  intensity: intensity,
  isOutputImplemented: true,
);

String oneResonancePresetId(Waveform waveform) => _onePresetId(waveform);

String _onePresetId(Waveform waveform) => 'controller:${waveform.id}';
