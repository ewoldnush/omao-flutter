import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/devices/profile_product_mapping.dart';

void main() {
  test(
    'core.devices.profile-product-mapping.maps-supported-and-legacy-profiles',
    () {
      expect(
        productForBleProfile(OmaoOneBleProfileConfiguration.profileId),
        OmaoProductId.omaoOne,
      );
      expect(
        productForBleProfile(OmaoMioBleProfileConfiguration.profileId),
        OmaoProductId.omaoMio,
      );
      expect(
        productForBleProfile(OmaoMioBleProfileConfiguration.legacyProfileId),
        OmaoProductId.omaoMio,
      );
      expect(productForBleProfile('unknown-profile'), isNull);
    },
  );
}
