import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';

void main() {
  const catalog = DeviceProfileFactCatalog();

  test('device.profile-facts.confirmed-resolves-current-profile-facts', () {
    final one = catalog.resolveConfirmed(
      OmaoOneBleProfileConfiguration.profileId,
    )!;
    final mio = catalog.resolveConfirmed(
      OmaoMioBleProfileConfiguration.profileId,
    )!;

    expect(one.product, OmaoProductId.omaoOne);
    expect(one.capability.supportedChannels, <WaveformChannel>[
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(one.telemetrySupport.batteryLevel, isTrue);
    expect(one.telemetrySupport.remainingTime, isTrue);
    expect(mio.product, OmaoProductId.omaoMio);
    expect(mio.capability.supportedChannels, <WaveformChannel>[
      WaveformChannel.vibration,
    ]);
    expect(mio.telemetrySupport.batteryLevel, isTrue);
    expect(mio.telemetrySupport.remainingTime, isTrue);
  });

  test('device.profile-facts.confirmed-rejects-legacy-and-unknown-profile', () {
    expect(
      catalog.resolveConfirmed(OmaoMioBleProfileConfiguration.legacyProfileId),
      isNull,
    );
    expect(catalog.resolveConfirmed('unknown.profile'), isNull);
  });

  test('device.profile-facts.binding-requires-exact-capability-version', () {
    final current = catalog.resolveBinding(
      OmaoOneBleProfileConfiguration.profileId,
      1,
    );
    final legacy = catalog.resolveBinding(
      OmaoMioBleProfileConfiguration.legacyProfileId,
      1,
    );

    expect(current?.product, OmaoProductId.omaoOne);
    expect(legacy?.product, OmaoProductId.omaoMio);
    expect(
      catalog.resolveBinding(OmaoOneBleProfileConfiguration.profileId, null),
      isNull,
    );
    expect(
      catalog.resolveBinding(OmaoOneBleProfileConfiguration.profileId, 2),
      isNull,
    );
    expect(catalog.resolveBinding('unknown.profile', 1), isNull);
  });

  test(
    'device.profile-facts.binding.rejects-unsupported-versions-for-all-profiles',
    () {
      for (final profile in [
        OmaoOneBleProfileConfiguration.profileId,
        OmaoMioBleProfileConfiguration.profileId,
        OmaoMioBleProfileConfiguration.legacyProfileId,
      ]) {
        expect(catalog.resolveBinding(profile, 1)?.capability.version, 1);
        for (final version in <int?>[null, -1, 0, 2]) {
          expect(
            catalog.resolveBinding(profile, version),
            isNull,
            reason: '$profile version $version',
          );
        }
      }
    },
  );
}
