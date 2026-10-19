import '../domain/models/waveform.dart';
import '../domain/models/waveform_config_snapshot.dart';
import 'controller_waveform_config_codec.dart';

/// Converts transport-decoded remote slots into a locally meaningful snapshot.
///
/// The caller supplies only the current channel's official identity indexes.
/// This component does not read a database, make requests, compare local and
/// remote configuration, or write any sync state.
class RemoteWaveformConfigNormalizer {
  const RemoteWaveformConfigNormalizer();

  RemoteWaveformConfigNormalizationResult normalize(
    RemoteWaveformConfigNormalizationRequest request,
  ) {
    final nonEmptySlots = request.slots
        .where((slot) => !slot.isEmpty)
        .toList(growable: false);
    final slotsWithKeys =
        nonEmptySlots
            .where((slot) => slot.waveform.waveformKey.isNotEmpty)
            .length;
    if (slotsWithKeys != 0 && slotsWithKeys != nonEmptySlots.length) {
      return InvalidRemoteWaveformConfigNormalization([
        'Remote configuration mixes keyed and keyless waveform slots.',
      ]);
    }
    final keyMode =
        slotsWithKeys == nonEmptySlots.length && nonEmptySlots.isNotEmpty;

    for (final slot in nonEmptySlots) {
      if (keyMode) {
        final localOfficialKey =
            request.officialKeysByWaveformKey[slot.waveform.waveformKey];
        if (slot.kind == WaveformKind.official && localOfficialKey == null) {
          return InvalidRemoteWaveformConfigNormalization([
            'Remote official waveform does not exist in the local catalog.',
          ]);
        }
        if (slot.kind == WaveformKind.custom && localOfficialKey != null) {
          return InvalidRemoteWaveformConfigNormalization([
            'Remote custom waveform key belongs to a local official waveform.',
          ]);
        }
        if (localOfficialKey != null &&
            slot.officialKey != null &&
            slot.officialKey != localOfficialKey) {
          return InvalidRemoteWaveformConfigNormalization([
            'Remote official identity conflicts with the local catalog.',
          ]);
        }
        if (localOfficialKey == null && slot.waveform.name.trim().isEmpty) {
          return InvalidRemoteWaveformConfigNormalization([
            'Remote custom waveform is missing a name.',
          ]);
        }
      } else if (slot.officialKey != null &&
          !request.officialKeysByWaveformKey.containsValue(slot.officialKey)) {
        return InvalidRemoteWaveformConfigNormalization([
          'Remote official key does not exist in the local catalog.',
        ]);
      }
    }

    return ValidRemoteWaveformConfigNormalization(
      ControllerWaveformConfigCodec.snapshotFromRemoteSlots(
        request.channel,
        request.slots,
        keyMode: keyMode,
        officialKeysByWaveformKey: request.officialKeysByWaveformKey,
        officialKeysByName: request.officialKeysByName,
      ),
    );
  }
}

class RemoteWaveformConfigNormalizationRequest {
  RemoteWaveformConfigNormalizationRequest({
    required this.channel,
    required Iterable<DecodedWaveformSlot> slots,
    required Map<String, String> officialKeysByWaveformKey,
    required Map<String, String> officialKeysByName,
  }) : slots = List.unmodifiable(slots),
       officialKeysByWaveformKey = Map.unmodifiable(officialKeysByWaveformKey),
       officialKeysByName = Map.unmodifiable(officialKeysByName);

  final WaveformChannel channel;
  final List<DecodedWaveformSlot> slots;
  final Map<String, String> officialKeysByWaveformKey;
  final Map<String, String> officialKeysByName;
}

sealed class RemoteWaveformConfigNormalizationResult {
  const RemoteWaveformConfigNormalizationResult();
}

class ValidRemoteWaveformConfigNormalization
    extends RemoteWaveformConfigNormalizationResult {
  const ValidRemoteWaveformConfigNormalization(this.snapshot);

  final WaveformConfigSnapshot snapshot;
}

class InvalidRemoteWaveformConfigNormalization
    extends RemoteWaveformConfigNormalizationResult {
  InvalidRemoteWaveformConfigNormalization(Iterable<String> diagnostics)
    : diagnostics = List.unmodifiable(diagnostics);

  final List<String> diagnostics;
}
