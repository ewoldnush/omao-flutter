import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';

void main() {
  test('device.configuration-scope.products.have-distinct-stable-codes', () {
    expect(
      ConfigurationScope.forProduct(OmaoProductId.omaoOne).storageCode,
      'omao_one',
    );
    expect(
      ConfigurationScope.forProduct(OmaoProductId.omaoMio).storageCode,
      'omao_mio',
    );
    expect(ConfigurationScope.tryParse('omao_one'), ConfigurationScope.omaoOne);
    expect(ConfigurationScope.tryParse('omao_mio'), ConfigurationScope.omaoMio);
    expect(ConfigurationScope.tryParse('unknown'), isNull);
  });

  test('device.configuration-scope.storage-parse.rejects-unknown-values', () {
    expect(ConfigurationScope.parse(' omao_mio '), ConfigurationScope.omaoMio);
    expect(() => ConfigurationScope.parse('unknown'), throwsArgumentError);
  });
}
