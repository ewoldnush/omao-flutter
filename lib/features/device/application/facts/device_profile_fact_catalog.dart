import '../../../../core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import '../../../../core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_capability.dart';

class DeviceProfileFacts {
  const DeviceProfileFacts({
    required this.profileId,
    required this.product,
    required this.capability,
    required this.telemetrySupport,
  });

  final String profileId;
  final OmaoProductId product;
  final DeviceCapability capability;
  final DeviceProfileTelemetrySupport telemetrySupport;
}

class DeviceProfileTelemetrySupport {
  const DeviceProfileTelemetrySupport({
    required this.batteryLevel,
    required this.remainingTime,
  });

  final bool batteryLevel;
  final bool remainingTime;
}

/// Versioned Device-owned directory of confirmed profile facts.
class DeviceProfileFactCatalog {
  const DeviceProfileFactCatalog();

  /// The legacy MIO profile is deliberately binding-only.
  DeviceProfileFacts? resolveConfirmed(String profileId) =>
      _factsFor(profileId, allowLegacyBindingProfile: false);

  DeviceProfileFacts? resolveBinding(String profileId, int? capabilityVersion) {
    if (capabilityVersion == null) return null;
    final facts = _factsFor(profileId, allowLegacyBindingProfile: true);
    return facts?.capability.version == capabilityVersion ? facts : null;
  }

  static DeviceProfileFacts? _factsFor(
    String profileId, {
    required bool allowLegacyBindingProfile,
  }) => switch (profileId) {
    OmaoOneBleProfileConfiguration.profileId => _oneFacts,
    OmaoMioBleProfileConfiguration.profileId => _mioFacts,
    OmaoMioBleProfileConfiguration.legacyProfileId
        when allowLegacyBindingProfile =>
      _legacyMioFacts,
    _ => null,
  };

  static final _oneFacts = DeviceProfileFacts(
    profileId: OmaoOneBleProfileConfiguration.profileId,
    product: OmaoProductId.omaoOne,
    capability: DeviceCapability.create(
      supportedChannels: const <WaveformChannel>[
        WaveformChannel.swing,
        WaveformChannel.vibration,
      ],
      version: 1,
    ),
    telemetrySupport: const DeviceProfileTelemetrySupport(
      batteryLevel: true,
      remainingTime: true,
    ),
  );

  static final _mioFacts = DeviceProfileFacts(
    profileId: OmaoMioBleProfileConfiguration.profileId,
    product: OmaoProductId.omaoMio,
    capability: DeviceCapability.create(
      supportedChannels: const <WaveformChannel>[WaveformChannel.vibration],
      version: 1,
    ),
    telemetrySupport: const DeviceProfileTelemetrySupport(
      batteryLevel: true,
      remainingTime: true,
    ),
  );

  static final _legacyMioFacts = DeviceProfileFacts(
    profileId: OmaoMioBleProfileConfiguration.legacyProfileId,
    product: OmaoProductId.omaoMio,
    capability: DeviceCapability.create(
      supportedChannels: const <WaveformChannel>[WaveformChannel.vibration],
      version: 1,
    ),
    telemetrySupport: const DeviceProfileTelemetrySupport(
      batteryLevel: true,
      remainingTime: true,
    ),
  );
}
