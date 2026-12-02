import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../controller/application/models/mio_controller_preset.dart';
import '../../../controller/application/providers/mio_controller_preset_providers.dart';
import '../../../controller/domain/models/controller_preset_candidates.dart';
import '../../../controller/domain/models/waveform.dart';
import '../models/resonance_motor.dart';
import '../models/resonance_motor_preset.dart';
import 'resonance_runtime_projection.dart';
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
          .watch(resonanceReadyProductRuntimesProvider)
          .map((group) => group.product)
          .toSet();
  if (activeProducts.isEmpty) {
    return const <ResonanceMotorDescriptor>[];
  }

  return List<ResonanceMotorDescriptor>.unmodifiable([
    for (final descriptor in resonanceMotorDescriptors)
      if (activeProducts.contains(descriptor.product)) descriptor,
  ]);
});

/// Productized control read model used by the panel and preset picker.
///
/// ONE and MIO both read candidates from committed scoped catalogs.
final activeResonanceMotorControlsProvider =
    Provider<AsyncValue<List<ResonanceMotorControlState>>>((ref) {
      final motors = ref.watch(activeResonanceMotorsProvider);
      final includesOne = motors.any(
        (motor) => motor.product == OmaoProductId.omaoOne,
      );
      final includesMio = motors.any(
        (motor) => motor.product == OmaoProductId.omaoMio,
      );
      final mioState = ref.watch(mioControllerStateNotifierProvider);
      final resonanceIntensity = ref.watch(resonanceIntensityNotifierProvider);
      final isResonanceMode = ref.watch(resonanceOutputActiveProvider);
      final controllerState =
          includesOne ? ref.watch(oneControllerStateNotifierProvider) : null;

      List<ResonanceMotorControlState> controls(
        ControllerPresetCandidates? oneCandidates,
        MioControllerPresetCandidates? mioCandidates,
      ) {
        return List<ResonanceMotorControlState>.unmodifiable([
          for (final motor in motors)
            switch (motor.id) {
              ResonanceMotorId.oneSwing => _oneControl(
                motor: motor,
                waveforms: oneCandidates!.swing,
                // Preset choice is Controller-owned memory. Resonance only
                // projects it, so switching surfaces never creates a stale
                // second selected-waveform state.
                selected: controllerState!.selectedSwingWaveform,
                intensity:
                    isResonanceMode
                        ? resonanceIntensity.swing
                        : controllerState.swingIntensity,
              ),
              ResonanceMotorId.oneVibration => _oneControl(
                motor: motor,
                waveforms: oneCandidates!.vibration,
                selected: controllerState!.selectedVibrationWaveform,
                intensity:
                    isResonanceMode
                        ? resonanceIntensity.vibration
                        : controllerState.vibrationIntensity,
              ),
              ResonanceMotorId.mioSuction => ResonanceMotorControlState(
                motor: motor,
                candidates: List<ResonanceMotorPreset>.unmodifiable([
                  for (final preset in mioCandidates!.presets)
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
                    isResonanceMode
                        ? resonanceIntensity.mioSuction
                        : mioState.intensity,
                isOutputImplemented: true,
              ),
            },
        ]);
      }

      final AsyncValue<ControllerPresetCandidates?> oneCandidates =
          includesOne
              ? ref.watch(oneControllerPresetCandidatesProvider)
              : const AsyncData<ControllerPresetCandidates?>(null);
      final AsyncValue<MioControllerPresetCandidates?> mioCandidates =
          includesMio
              ? ref.watch(mioControllerPresetCandidatesProvider)
              : const AsyncData<MioControllerPresetCandidates?>(null);
      if (oneCandidates.hasValue && mioCandidates.hasValue) {
        return AsyncData(
          controls(oneCandidates.requireValue, mioCandidates.requireValue),
        );
      }
      if (oneCandidates case AsyncError(:final error, :final stackTrace)) {
        return AsyncError(error, stackTrace);
      }
      if (mioCandidates case AsyncError(:final error, :final stackTrace)) {
        return AsyncError(error, stackTrace);
      }
      return const AsyncLoading();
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
