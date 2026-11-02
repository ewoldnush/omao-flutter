import '../../../../core/bluetooth/ble_device_profile.dart';
import '../../../../core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import '../../../../core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import '../../../../core/devices/models/omao_product_id.dart';

/// Maps a confirmed BLE protocol profile to its stable product identity.
///
/// Product identity intentionally outlives a profile ID: future protocol or
/// firmware variants can be added here without changing local history rows.
class BleProfileProductResolver {
  const BleProfileProductResolver._();

  static OmaoProductId? tryResolve(BleDeviceProfile? profile) =>
      profile == null ? null : tryResolveProfileId(profile.id);

  static OmaoProductId? tryResolveProfileId(String profileId) =>
      switch (profileId) {
        OmaoOneBleProfileConfiguration.profileId => OmaoProductId.omaoOne,
        OmaoMioBleProfileConfiguration.profileId => OmaoProductId.omaoMio,
        _ => null,
      };
}
