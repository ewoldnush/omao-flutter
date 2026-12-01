import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../core/devices/models/configuration_scope.dart';
import '../../device/domain/models/device_capability.dart';
import '../domain/models/configuration_scope_capabilities.dart';
import '../domain/models/waveform.dart';
import '../domain/services/official_catalog_authority_resolver.dart';
import '../domain/services/official_catalog_snapshot_validator.dart';
import '../domain/services/scoped_official_catalog_source.dart';

/// Projects a bundled source into a validated product-specific directory.
///
/// MIO can initially receive ONE's source and later an independent source
/// implementing the same port, without changing consumers.
class BundledScopedOfficialCatalogSource
    implements ScopedOfficialCatalogSource {
  const BundledScopedOfficialCatalogSource({
    required this.scope,
    required this.capability,
    required this.source,
  });

  final ConfigurationScope scope;
  final DeviceCapability capability;
  final BundledOfficialCatalogSource source;

  @override
  Future<ScopedOfficialCatalogSnapshot> read() async {
    final expected = scope.supportedWaveformChannels;
    final channels = capability.supportedChannels.toSet();
    if (channels.length != expected.length || !channels.containsAll(expected)) {
      throw ArgumentError('Capability does not match configuration scope');
    }
    final bundled = await source.read();
    if (bundled.catalogRevision <= 0 || bundled.catalogHash.trim().isEmpty) {
      throw ArgumentError('Bundled catalog identity is invalid');
    }
    final waveforms =
        bundled.catalog.where((w) => channels.contains(w.channel)).toList();
    final validated = const OfficialCatalogSnapshotValidator().validate(
      waveforms,
      requiredChannels: channels,
    );
    if (validated is! ValidOfficialCatalogSnapshot) {
      throw ArgumentError('Scoped official catalog is invalid');
    }
    final canonical = validated.snapshot.waveforms;
    final defaults = <WaveformChannel, List<String>>{};
    for (final channel in WaveformChannel.values.where(channels.contains)) {
      final keys =
          canonical
              .where((w) => w.channel == channel)
              .map((w) => w.waveformKey)
              .toSet();
      final selected =
          bundled.defaultWaveformKeysByChannel[channel] ?? const <String>[];
      if (selected.isEmpty ||
          selected.length > 12 ||
          selected.toSet().length != selected.length ||
          selected.any((key) => !keys.contains(key))) {
        throw ArgumentError('Invalid default slots for ${channel.name}');
      }
      defaults[channel] = List.unmodifiable(selected);
    }
    final payload = {
      'scope': scope.storageCode,
      'waveforms': [
        for (final waveform in canonical)
          {
            'key': waveform.waveformKey,
            'channel': waveform.channel.name,
            'name': waveform.name,
            'durationMs': waveform.durationMs,
            'signalIntervalMs': waveform.signalIntervalMs,
            'signalDelayMs': waveform.signalDelayMs,
            'contentRevision': waveform.contentRevision,
            'keyframes': [
              for (final frame in waveform.keyframes)
                [frame.timeMs, frame.value],
            ],
          },
      ],
      'defaults': {
        for (final channel in defaults.keys) channel.name: defaults[channel],
      },
    };
    return ScopedOfficialCatalogSnapshot(
      scope: scope,
      revision: bundled.catalogRevision,
      contentHash: sha256.convert(utf8.encode(jsonEncode(payload))).toString(),
      waveforms: canonical,
      defaultKeys: defaults,
    );
  }
}
