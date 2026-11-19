import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/domain/services/configuration_scope_for_product.dart';

void main() {
  test('device.configuration-scope.mapping.resolves-one-to-one', () {
    expect(
      ConfigurationScopeForProduct.resolve(OmaoProductId.omaoOne).storageCode,
      'omao_one',
    );
    expect(
      ConfigurationScopeForProduct.resolve(OmaoProductId.omaoMio).storageCode,
      'omao_mio',
    );
    expect(
      ConfigurationScopeForProduct.resolve(OmaoProductId.omaoOne),
      isNot(ConfigurationScopeForProduct.resolve(OmaoProductId.omaoMio)),
    );
  });

  test(
    'device.configuration-scope.storage-code.parses-known-and-rejects-unknown',
    () {
      expect(
        ConfigurationScope.tryParse('omao_one'),
        ConfigurationScope.omaoOne,
      );
      expect(
        ConfigurationScope.tryParse('omao_mio'),
        ConfigurationScope.omaoMio,
      );
      expect(ConfigurationScope.tryParse('unknown'), isNull);
      expect(
        ConfigurationScope.parse(' omao_mio '),
        ConfigurationScope.omaoMio,
      );
      expect(() => ConfigurationScope.parse('unknown'), throwsArgumentError);
    },
  );
}
