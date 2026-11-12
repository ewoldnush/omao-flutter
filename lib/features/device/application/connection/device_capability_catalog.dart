import '../../../../core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import '../../../../core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import '../../../../core/devices/models/device_channel.dart';
import '../../domain/models/device_capability.dart';

/// Business capability definitions indexed by confirmed profile identity.
class DeviceCapabilityCatalog {
  const DeviceCapabilityCatalog._();

  static DeviceCapability? resolve(String profileId, {int? version}) {
    if (version != null && version != 1) return null;
    final channels = switch (profileId) {
      OmaoOneBleProfileConfiguration.profileId => const [
        WaveformChannel.swing,
        WaveformChannel.vibration,
      ],
      OmaoMioBleProfileConfiguration.profileId => const [
        WaveformChannel.vibration,
      ],
      OmaoMioBleProfileConfiguration.legacyProfileId => const [
        WaveformChannel.vibration,
      ],
      _ => null,
    };
    if (channels == null) return null;
    return DeviceCapability(supportedChannels: channels, version: 1);
  }
}
