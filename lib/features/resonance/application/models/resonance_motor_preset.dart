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
