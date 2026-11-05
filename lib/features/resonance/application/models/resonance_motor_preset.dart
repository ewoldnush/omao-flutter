import 'resonance_motor.dart';

/// Product-neutral reference displayed in the Resonance preset UI.
///
/// It deliberately contains no ONE [WaveformChannel] or BLE payload. Product
/// adapters keep their own configuration/output contracts behind this small UI
/// selection identity.
class ResonanceMotorPreset {
  const ResonanceMotorPreset({required this.id, required this.name});

  final String id;
  final String name;
}

/// Read model for one active motor's preset selection and intensity.
class ResonanceMotorControlState {
  const ResonanceMotorControlState({
    required this.motor,
    required this.candidates,
    required this.selectedPresetId,
    required this.intensity,
    required this.isOutputImplemented,
  });

  final ResonanceMotorDescriptor motor;
  final List<ResonanceMotorPreset> candidates;
  final String? selectedPresetId;
  final int intensity;

  /// MIO's UI state is available before its profile-specific signal output.
  final bool isOutputImplemented;

  ResonanceMotorPreset? get selectedPreset {
    for (final candidate in candidates) {
      if (candidate.id == selectedPresetId) return candidate;
    }
    return null;
  }

  bool containsPreset(String? presetId) =>
      presetId != null &&
      candidates.any((candidate) => candidate.id == presetId);
}

/// Independent temporary MIO UI candidates.
///
/// The future MIO configuration source replaces this list without affecting
/// ONE's Controller waveform catalog or the shared selection UI contract.
const mioSuctionPresetCandidates = <ResonanceMotorPreset>[
  ResonanceMotorPreset(id: 'mio.suction.default', name: '默认吮吸'),
  ResonanceMotorPreset(id: 'mio.suction.rhythm', name: '律动吮吸'),
];

class MioSuctionPresetState {
  const MioSuctionPresetState({
    this.selectedPresetId = 'mio.suction.default',
    this.intensity = 0,
  });

  final String? selectedPresetId;
  final int intensity;

  MioSuctionPresetState copyWith({String? selectedPresetId, int? intensity}) =>
      MioSuctionPresetState(
        selectedPresetId: selectedPresetId ?? this.selectedPresetId,
        intensity: intensity ?? this.intensity,
      );
}
