import '../../../../core/bluetooth/ble_device_profile.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../application/facts/device_profile_fact_catalog.dart';

/// Maps a confirmed BLE protocol profile to its stable product identity.
///
/// Product identity intentionally outlives a profile ID: future protocol or
/// firmware variants can be added here without changing local history rows.
class BleProfileProductResolver {
  const BleProfileProductResolver._();

  static const _facts = DeviceProfileFactCatalog();

  static OmaoProductId? tryResolve(BleDeviceProfile? profile) =>
      profile == null ? null : tryResolveProfileId(profile.id);

  static OmaoProductId? tryResolveProfileId(String profileId) =>
      _facts.resolveConfirmed(profileId)?.product ??
      _facts.resolveBinding(profileId, 1)?.product;
}
