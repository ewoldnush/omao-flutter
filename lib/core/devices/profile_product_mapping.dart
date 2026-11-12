import '../bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import '../bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'models/omao_product_id.dart';

/// Shared product identity for a confirmed or candidate profile.
OmaoProductId? productForBleProfile(String profileId) => switch (profileId) {
  OmaoOneBleProfileConfiguration.profileId => OmaoProductId.omaoOne,
  OmaoMioBleProfileConfiguration.profileId => OmaoProductId.omaoMio,
  OmaoMioBleProfileConfiguration.legacyProfileId => OmaoProductId.omaoMio,
  _ => null,
};
