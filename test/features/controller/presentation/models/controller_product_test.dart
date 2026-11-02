import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';

void main() {
  group('controller.product-page.config', () {
    test('maps-device-product', () {
      expect(
        ControllerProduct.fromOmaoProductId(OmaoProductId.omaoOne),
        ControllerProduct.omaoOne,
      );
      expect(
        ControllerProduct.fromOmaoProductId(OmaoProductId.omaoMio),
        ControllerProduct.omaoMio,
      );
    });

    test('defines-distinct-page-contracts', () {
      final one = ControllerProduct.omaoOne.pageConfiguration;
      final mio = ControllerProduct.omaoMio.pageConfiguration;

      expect(one.title, 'OMAO-ONE');
      expect(one.description, isNot(mio.description));
      expect(one.semanticLabel, isNot(mio.semanticLabel));
      expect(one.motorCardCount, 2);

      expect(mio.title, 'OMAO-MIO');
      expect(mio.motorCardCount, 1);
    });
  });
}
