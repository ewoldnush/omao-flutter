import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_loader.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/mio_initial_catalog.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('controller.mio.catalog.uses-vibration-official-template', () async {
    final source = await const BundledOfficialCatalogLoader().load();
    final capability =
        const DeviceProfileFactCatalog()
            .resolveConfirmed(OmaoMioBleProfileConfiguration.profileId)!
            .capability;
    final result = MioInitialCatalog.fromBundled(
      source: source,
      capability: capability,
    );
    expect(result.waveforms, hasLength(12));
    expect(
      result.waveforms.every(
        (waveform) =>
            waveform.channel == WaveformChannel.vibration &&
            waveform.effectiveKind == WaveformKind.official,
      ),
      isTrue,
    );
    expect(
      result.defaultWaveformKeys,
      source.defaultWaveformKeysByChannel[WaveformChannel.vibration],
    );
    expect(() => result.waveforms.clear(), throwsUnsupportedError);
    expect(() => result.defaultWaveformKeys.clear(), throwsUnsupportedError);
  });

  test('controller.mio.catalog.rejects-custom-or-invalid-defaults', () async {
    final capability = DeviceCapability.create(
      supportedChannels: [WaveformChannel.vibration],
      version: 1,
    );
    const custom = Waveform(
      id: 1,
      waveformKey: 'custom:user',
      name: 'user',
      channel: WaveformChannel.vibration,
      kind: WaveformKind.custom,
    );
    final source = BundledOfficialCatalogSnapshot(
      catalog: [custom],
      catalogRevision: 1,
      catalogHash: 'hash',
      defaultWaveformKeysByChannel: {
        WaveformChannel.vibration: ['custom:user'],
      },
    );
    expect(
      () =>
          MioInitialCatalog.fromBundled(source: source, capability: capability),
      throwsArgumentError,
    );
    final valid = await const BundledOfficialCatalogLoader().load();
    final invalidDefaults = BundledOfficialCatalogSnapshot(
      catalog: valid.catalog,
      catalogRevision: valid.catalogRevision,
      catalogHash: valid.catalogHash,
      defaultWaveformKeysByChannel: {
        WaveformChannel.vibration: ['official.swing.1'],
      },
    );
    expect(
      () => MioInitialCatalog.fromBundled(
        source: invalidDefaults,
        capability: capability,
      ),
      throwsArgumentError,
    );
  });

  test('controller.mio.catalog.rejects-unsupported-capability', () {
    final source = BundledOfficialCatalogSnapshot(
      catalog: [],
      catalogRevision: 1,
      catalogHash: 'hash',
    );
    final capability = DeviceCapability.create(
      supportedChannels: [WaveformChannel.swing],
      version: 1,
    );
    expect(
      () =>
          MioInitialCatalog.fromBundled(source: source, capability: capability),
      throwsArgumentError,
    );
  });

  test('controller.mio.catalog.accepts-independent-single-channel', () async {
    final bundled = await const BundledOfficialCatalogLoader().load();
    final independent = BundledOfficialCatalogSnapshot(
      catalog: bundled.catalog.where(
        (waveform) => waveform.channel == WaveformChannel.vibration,
      ),
      catalogRevision: 7,
      catalogHash: 'mio-independent',
      defaultWaveformKeysByChannel: bundled.defaultWaveformKeysByChannel,
    );
    final capability = DeviceCapability.create(
      supportedChannels: [WaveformChannel.vibration],
      version: 1,
    );
    final result = MioInitialCatalog.fromBundled(
      source: independent,
      capability: capability,
    );
    expect(result.sourceRevision, 7);
    expect(result.waveforms, hasLength(12));
  });
}
