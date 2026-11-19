import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/connection/device_capability_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';

void main() {
  test('device.capability.one.exposes-immutable-channels', () {
    final capability =
        DeviceCapabilityCatalog.resolve(
          OmaoOneBleProfileConfiguration.profileId,
          version: 1,
        )!;
    expect(capability.supportsChannel(WaveformChannel.swing), isTrue);
    expect(capability.supportedChannels, [
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(() => capability.supportedChannels.clear(), throwsUnsupportedError);
    expect(
      DeviceCapabilityCatalog.resolve(
        OmaoOneBleProfileConfiguration.profileId,
        version: 2,
      ),
      isNull,
    );
    expect(DeviceCapabilityCatalog.resolve('unknown'), isNull);
  });

  test('device.capability.invalid-definition.rejects', () {
    expect(
      () => DeviceCapability.create(supportedChannels: [], version: 1),
      throwsArgumentError,
    );
    expect(
      () => DeviceCapability.create(
        supportedChannels: [WaveformChannel.swing, WaveformChannel.swing],
        version: 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => DeviceCapability.create(
        supportedChannels: [WaveformChannel.swing],
        version: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => DeviceCapability.create(
        supportedChannels: [WaveformChannel.swing],
        version: -1,
      ),
      throwsArgumentError,
    );
  });

  test('device.capability.single-channel.excludes-unsupported', () {
    final capability = DeviceCapability.create(
      supportedChannels: [WaveformChannel.vibration],
      version: 1,
    );
    expect(capability.supportsChannel(WaveformChannel.vibration), isTrue);
    expect(capability.supportsChannel(WaveformChannel.swing), isFalse);
  });

  test('device.capability.mio.exposes-vibration-only', () {
    final capability =
        DeviceCapabilityCatalog.resolve(
          OmaoMioBleProfileConfiguration.profileId,
          version: 1,
        )!;
    expect(capability.supportedChannels, [WaveformChannel.vibration]);
    expect(capability.supportsChannel(WaveformChannel.swing), isFalse);
    expect(
      DeviceCapabilityCatalog.resolve(
        OmaoMioBleProfileConfiguration.profileId,
        version: 2,
      ),
      isNull,
    );
  });

  test('device.capability.create.copies-sorts-and-freezes-channels', () {
    final source = <WaveformChannel>[
      WaveformChannel.vibration,
      WaveformChannel.swing,
    ];
    final capability = DeviceCapability.create(
      supportedChannels: source,
      version: 1,
    );
    source
      ..clear()
      ..add(WaveformChannel.vibration);

    expect(capability.supportedChannels, <WaveformChannel>[
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(
      () => capability.supportedChannels.add(WaveformChannel.swing),
      throwsUnsupportedError,
    );
  });

  test('device.capability.legacy-mio.remains-readable', () {
    final capability =
        DeviceCapabilityCatalog.resolve(
          OmaoMioBleProfileConfiguration.legacyProfileId,
          version: 1,
        )!;

    expect(capability.supportedChannels, [WaveformChannel.vibration]);
  });
}
