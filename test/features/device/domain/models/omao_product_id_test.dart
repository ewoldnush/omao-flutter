import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';

void main() {
  test('device.product-id.storage-code.round-trips', () {
    expect(OmaoProductId.omaoOne.storageCode, 'omao_one');
    expect(OmaoProductId.omaoMio.storageCode, 'omao_mio');
    for (final product in OmaoProductId.values) {
      expect(OmaoProductId.tryParseStorageCode(product.storageCode), product);
    }
    expect(OmaoProductId.tryParseStorageCode('unsupported_product'), isNull);
    expect(OmaoProductId.tryParseStorageCode(''), isNull);
    expect(OmaoProductId.tryParseStorageCode(' OMAO_ONE '), isNull);
  });
}
