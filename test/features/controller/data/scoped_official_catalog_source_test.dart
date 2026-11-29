import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_source.dart';
import 'package:omao_app/features/controller/data/device_official_catalog_sources.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final mioCapability = DeviceCapability.create(
    supportedChannels: const [WaveformChannel.vibration],
    version: 1,
  );
  final oneCapability = DeviceCapability.create(
    supportedChannels: const [WaveformChannel.swing, WaveformChannel.vibration],
    version: 1,
  );

  test('controller.catalog.mio-source.accepts-independent-vibration', () async {
    final bundled = await const DefaultBundledOfficialCatalogSource().read();
    final independent = BundledOfficialCatalogSnapshot(
      catalog: bundled.catalog.where(
        (w) => w.channel == WaveformChannel.vibration,
      ),
      catalogRevision: 7,
      catalogHash: 'independent-source-hash',
      defaultWaveformKeysByChannel: bundled.defaultWaveformKeysByChannel,
    );
    final sources = DeviceOfficialCatalogSources(
      mio: _MemorySource(independent),
    );
    final mio =
        await sources
            .forScope(ConfigurationScope.omaoMio, mioCapability)
            .read();
    final one =
        await sources
            .forScope(ConfigurationScope.omaoOne, oneCapability)
            .read();
    expect(mio.revision, 7);
    expect(
      mio.waveforms.every((w) => w.channel == WaveformChannel.vibration),
      isTrue,
    );
    expect(mio.defaultKeys.keys, [WaveformChannel.vibration]);
    expect(mio.contentHash, isNot(one.contentHash));
    expect(
      one.waveforms.any((w) => w.channel == WaveformChannel.swing),
      isTrue,
    );
  });

  test('controller.catalog.mio-hash.ignores-one-swing-changes', () async {
    final original = await const DefaultBundledOfficialCatalogSource().read();
    final modified = BundledOfficialCatalogSnapshot(
      catalog: [
        for (final waveform in original.catalog)
          if (waveform.channel == WaveformChannel.swing)
            waveform.copyWith(name: '')
          else
            waveform,
      ],
      catalogRevision: original.catalogRevision + 1,
      catalogHash: 'different-source-hash',
      defaultWaveformKeysByChannel: original.defaultWaveformKeysByChannel,
    );
    final before =
        await DeviceOfficialCatalogSources(
          mio: _MemorySource(original),
        ).forScope(ConfigurationScope.omaoMio, mioCapability).read();
    final after =
        await DeviceOfficialCatalogSources(
          mio: _MemorySource(modified),
        ).forScope(ConfigurationScope.omaoMio, mioCapability).read();
    expect(after.contentHash, before.contentHash);
    expect(after.revision, original.catalogRevision + 1);
  });

  test('controller.catalog.scope.rejects-mismatched-capability', () async {
    final source = const DeviceOfficialCatalogSources().forScope(
      ConfigurationScope.omaoOne,
      mioCapability,
    );
    await expectLater(source.read(), throwsArgumentError);
  });

  test('controller.catalog.mio-hash.tracks-content-and-defaults', () async {
    final original = await const DefaultBundledOfficialCatalogSource().read();
    final base =
        await DeviceOfficialCatalogSources(
          mio: _MemorySource(original),
        ).forScope(ConfigurationScope.omaoMio, mioCapability).read();
    final firstVibration = original.catalog.firstWhere(
      (w) => w.channel == WaveformChannel.vibration,
    );
    final changedWaveforms = BundledOfficialCatalogSnapshot(
      catalog: [
        for (final waveform in original.catalog)
          if (waveform.waveformKey == firstVibration.waveformKey)
            waveform.copyWith(name: '${waveform.name} modified')
          else
            waveform,
      ],
      catalogRevision: original.catalogRevision,
      catalogHash: original.catalogHash,
      defaultWaveformKeysByChannel: original.defaultWaveformKeysByChannel,
    );
    final changedDefaults = BundledOfficialCatalogSnapshot(
      catalog: original.catalog,
      catalogRevision: original.catalogRevision,
      catalogHash: original.catalogHash,
      defaultWaveformKeysByChannel: {
        ...original.defaultWaveformKeysByChannel,
        WaveformChannel.vibration:
            original
                .defaultWaveformKeysByChannel[WaveformChannel.vibration]!
                .reversed,
      },
    );
    final content =
        await DeviceOfficialCatalogSources(
          mio: _MemorySource(changedWaveforms),
        ).forScope(ConfigurationScope.omaoMio, mioCapability).read();
    final defaults =
        await DeviceOfficialCatalogSources(
          mio: _MemorySource(changedDefaults),
        ).forScope(ConfigurationScope.omaoMio, mioCapability).read();
    expect(content.contentHash, isNot(base.contentHash));
    expect(defaults.contentHash, isNot(base.contentHash));
    expect(base.waveforms.first.name, isNot(content.waveforms.first.name));
    expect(
      () => base.defaultKeys[WaveformChannel.vibration]!.clear(),
      throwsUnsupportedError,
    );
  });

  test('controller.catalog.mio-source.failure-preserves-one', () async {
    final sources = DeviceOfficialCatalogSources(mio: _FailingSource());
    await expectLater(
      sources.forScope(ConfigurationScope.omaoMio, mioCapability).read(),
      throwsStateError,
    );
    final one =
        await sources
            .forScope(ConfigurationScope.omaoOne, oneCapability)
            .read();
    expect(one.scope, ConfigurationScope.omaoOne);
    expect(one.waveforms.map((w) => w.channel).toSet(), {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    });
  });

  test('controller.catalog.mio-source.rejects-invalid-defaults', () async {
    final original = await const DefaultBundledOfficialCatalogSource().read();
    final invalid = BundledOfficialCatalogSnapshot(
      catalog: original.catalog,
      catalogRevision: original.catalogRevision,
      catalogHash: original.catalogHash,
      defaultWaveformKeysByChannel: {
        WaveformChannel.vibration: ['official.swing.1'],
      },
    );
    await expectLater(
      DeviceOfficialCatalogSources(
        mio: _MemorySource(invalid),
      ).forScope(ConfigurationScope.omaoMio, mioCapability).read(),
      throwsArgumentError,
    );
  });

  test('controller.catalog.mio-source.rejects-invalid-content', () async {
    final original = await const DefaultBundledOfficialCatalogSource().read();
    final invalid = BundledOfficialCatalogSnapshot(
      catalog: [
        for (final waveform in original.catalog)
          if (waveform.channel == WaveformChannel.vibration)
            waveform.copyWith(keyframes: [])
          else
            waveform,
      ],
      catalogRevision: original.catalogRevision,
      catalogHash: original.catalogHash,
      defaultWaveformKeysByChannel: original.defaultWaveformKeysByChannel,
    );
    await expectLater(
      DeviceOfficialCatalogSources(
        mio: _MemorySource(invalid),
      ).forScope(ConfigurationScope.omaoMio, mioCapability).read(),
      throwsArgumentError,
    );
  });

  test('controller.catalog.mio-source.rejects-invalid-identity', () async {
    final original = await const DefaultBundledOfficialCatalogSource().read();
    final invalid = BundledOfficialCatalogSnapshot(
      catalog: original.catalog,
      catalogRevision: 0,
      catalogHash: ' ',
      defaultWaveformKeysByChannel: original.defaultWaveformKeysByChannel,
    );
    await expectLater(
      DeviceOfficialCatalogSources(
        mio: _MemorySource(invalid),
      ).forScope(ConfigurationScope.omaoMio, mioCapability).read(),
      throwsArgumentError,
    );
  });
}

class _MemorySource implements BundledOfficialCatalogSource {
  _MemorySource(this.snapshot);
  final BundledOfficialCatalogSnapshot snapshot;
  @override
  BundledOfficialCatalogSnapshot read() => snapshot;
}

class _FailingSource implements BundledOfficialCatalogSource {
  @override
  BundledOfficialCatalogSnapshot read() =>
      throw StateError('source unavailable');
}
