import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../device/application/providers/connected_omao_product_connections_provider.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../controller/domain/models/controller_preset_candidates.dart';
import '../../../controller/domain/models/waveform.dart';
import '../models/resonance_motor.dart';
import '../models/resonance_motor_preset.dart';

/// The motors belonging to products that are currently ready for output.
///
/// This is a runtime projection, not a product-history projection. Loading or
/// Registry failure intentionally produces no functional controls; consumers
/// that need to render a loading/error state can watch the Device provider
/// directly. The descriptor order is stable: ONE swing, ONE vibration, then
/// MIO suction.
final activeResonanceMotorsProvider = Provider<List<ResonanceMotorDescriptor>>((
  ref,
) {
  final activeProducts =
      ref
          .watch(connectedOmaoProductConnectionsProvider)
          .valueOrNull
          ?.map((connection) => connection.product)
          .toSet();
  if (activeProducts == null || activeProducts.isEmpty) {
    return const <ResonanceMotorDescriptor>[];
  }

  return List<ResonanceMotorDescriptor>.unmodifiable([
    for (final descriptor in resonanceMotorDescriptors)
      if (activeProducts.contains(descriptor.product)) descriptor,
  ]);
});

/// MIO-only preset state. It is intentionally independent from Controller's
/// TWO ONE channels and is reset whenever the account session is no longer
/// active, preventing an old account's UI selection from leaking forward.
final mioSuctionPresetNotifierProvider =
    NotifierProvider<MioSuctionPresetNotifier, MioSuctionPresetState>(
      MioSuctionPresetNotifier.new,
    );

class MioSuctionPresetNotifier extends Notifier<MioSuctionPresetState> {
  @override
  MioSuctionPresetState build() {
    final lifecycle = ref.watch(sessionLifecycleProvider);
    final subscription = lifecycle.changes.listen((next) {
      if (!next.isActive) reset();
    });
    ref.onDispose(subscription.cancel);
    return const MioSuctionPresetState();
  }

  bool applySelection(String? presetId) {
    if (!mioSuctionPresetCandidates.any(
      (candidate) => candidate.id == presetId,
    )) {
      return false;
    }
    state = state.copyWith(selectedPresetId: presetId);
    return true;
  }

  void setIntensity(int intensity) {
    state = state.copyWith(intensity: intensity.clamp(0, 100));
  }

  void reset() => state = const MioSuctionPresetState();
}

/// Productized control read model used by the panel and preset picker.
///
/// ONE adapts the existing Controller candidates and selection state, while
/// MIO owns its own candidate/selection/intensity state. The return value stays
/// asynchronous only when active ONE motors need their shared catalog.
final activeResonanceMotorControlsProvider =
    Provider<AsyncValue<List<ResonanceMotorControlState>>>((ref) {
      final motors = ref.watch(activeResonanceMotorsProvider);
      final includesOne = motors.any(
        (motor) => motor.product == OmaoProductId.omaoOne,
      );
      final mioState = ref.watch(mioSuctionPresetNotifierProvider);
      final controllerState =
          includesOne ? ref.watch(controllerStateNotifierProvider) : null;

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
                candidates: mioSuctionPresetCandidates,
                selectedPresetId: mioState.selectedPresetId,
                intensity: mioState.intensity,
                isOutputImplemented: false,
              ),
            },
        ]);
      }

      if (!includesOne) return AsyncData(controls(null));
      return ref.watch(controllerPresetCandidatesProvider).whenData(controls);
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
