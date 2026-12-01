import '../../../../core/devices/models/configuration_scope.dart';
import '../../../device/domain/models/device_capability.dart';
import '../models/configuration_scope_capabilities.dart';
import '../models/waveform.dart';
import 'official_catalog_authority_resolver.dart';
import 'official_catalog_snapshot_validator.dart';

/// Official template inputs for a new MIO configuration.
///
/// This is not a persisted catalog or a remote synchronization snapshot.
/// Scope-specific persistence and catalog identity are assigned separately.
class MioInitialCatalog {
  MioInitialCatalog._({
    required Iterable<Waveform> waveforms,
    required Iterable<String> defaultWaveformKeys,
    required this.sourceRevision,
  }) : waveforms = List.unmodifiable(waveforms),
       defaultWaveformKeys = List.unmodifiable(defaultWaveformKeys);

  final List<Waveform> waveforms;
  final List<String> defaultWaveformKeys;
  final int sourceRevision;

  static MioInitialCatalog fromBundled({
    required BundledOfficialCatalogSnapshot source,
    required DeviceCapability capability,
  }) {
    final supportedChannels =
        ConfigurationScope.omaoMio.supportedWaveformChannels;
    if (capability.supportedChannels.toSet().length !=
            supportedChannels.length ||
        !capability.supportedChannels.toSet().containsAll(supportedChannels)) {
      throw ArgumentError('MIO requires the vibration-only capability');
    }
    if (source.catalogRevision <= 0 || source.catalogHash.trim().isEmpty) {
      throw ArgumentError('Bundled catalog identity is invalid');
    }
    final waveforms = source.catalog
        .where((waveform) => supportedChannels.contains(waveform.channel))
        .toList(growable: false);
    if (const OfficialCatalogSnapshotValidator().validate(
          waveforms,
          requiredChannels: supportedChannels,
        )
        is! ValidOfficialCatalogSnapshot) {
      throw ArgumentError('MIO official catalog is invalid');
    }
    if (waveforms.isEmpty ||
        waveforms.any(
          (waveform) =>
              waveform.effectiveKind != WaveformKind.official ||
              waveform.officialKey == null ||
              waveform.officialKey!.trim().isEmpty ||
              waveform.waveformKey != waveform.officialKey,
        )) {
      throw ArgumentError('MIO template contains an invalid official waveform');
    }
    final keys = waveforms.map((waveform) => waveform.waveformKey).toSet();
    final defaults =
        source.defaultWaveformKeysByChannel[WaveformChannel.vibration] ??
        const <String>[];
    if (keys.length != waveforms.length ||
        defaults.isEmpty ||
        defaults.length > 12 ||
        defaults.toSet().length != defaults.length ||
        defaults.any((key) => !keys.contains(key))) {
      throw ArgumentError('MIO template has invalid default slots');
    }
    return MioInitialCatalog._(
      waveforms: waveforms,
      defaultWaveformKeys: defaults,
      sourceRevision: source.catalogRevision,
    );
  }
}
