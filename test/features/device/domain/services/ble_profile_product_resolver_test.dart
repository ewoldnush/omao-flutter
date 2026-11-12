import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/domain/services/ble_profile_product_resolver.dart';

void main() {
  test('device.product-profile.resolve.maps-known-profiles', () {
    expect(
      BleProfileProductResolver.tryResolveProfileId(
        OmaoOneBleProfileConfiguration.profileId,
      ),
      OmaoProductId.omaoOne,
    );
    expect(
      BleProfileProductResolver.tryResolveProfileId(
        OmaoMioBleProfileConfiguration.profileId,
      ),
      OmaoProductId.omaoMio,
    );
    expect(
      BleProfileProductResolver.tryResolveProfileId(
        OmaoMioBleProfileConfiguration.legacyProfileId,
      ),
      OmaoProductId.omaoMio,
    );
  });

  test('device.product-profile.resolve.rejects-unknown-profile', () {
    expect(
      BleProfileProductResolver.tryResolveProfileId('unknown.profile'),
      isNull,
    );
  });
}
