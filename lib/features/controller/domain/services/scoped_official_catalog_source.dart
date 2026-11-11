import '../../../../core/devices/models/configuration_scope.dart';
import '../models/waveform.dart';

/// A candidate directory with identity scoped to one product configuration.
class ScopedOfficialCatalogSnapshot {
  ScopedOfficialCatalogSnapshot({
    required this.scope,
    required this.revision,
    required this.contentHash,
    required Iterable<Waveform> waveforms,
    required Map<WaveformChannel, Iterable<String>> defaultKeys,
  }) : waveforms = List.unmodifiable(waveforms),
       defaultKeys = Map.unmodifiable({
         for (final entry in defaultKeys.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       });

  final ConfigurationScope scope;
  final int revision;
  final String contentHash;
  final List<Waveform> waveforms;
  final Map<WaveformChannel, List<String>> defaultKeys;
}

abstract interface class ScopedOfficialCatalogSource {
  Future<ScopedOfficialCatalogSnapshot> read();
}
