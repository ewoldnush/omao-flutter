import '../../../../core/bluetooth/ble_device_profile.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/devices/profile_product_mapping.dart';

/// Maps a confirmed BLE protocol profile to its stable product identity.
///
/// Product identity intentionally outlives a profile ID: future protocol or
/// firmware variants can be added here without changing local history rows.
class BleProfileProductResolver {
  const BleProfileProductResolver._();

  static OmaoProductId? tryResolve(BleDeviceProfile? profile) =>
      profile == null ? null : tryResolveProfileId(profile.id);

  static OmaoProductId? tryResolveProfileId(String profileId) =>
      productForBleProfile(profileId);
}
