import 'omao_product_id.dart';

/// Stable per-product ownership of controller configuration.
enum ConfigurationScope {
  omaoOne('omao_one'),
  omaoMio('omao_mio');

  const ConfigurationScope(this.storageCode);

  final String storageCode;

  static ConfigurationScope forProduct(OmaoProductId product) => switch (product) {
    OmaoProductId.omaoOne => ConfigurationScope.omaoOne,
    OmaoProductId.omaoMio => ConfigurationScope.omaoMio,
  };

  static ConfigurationScope? tryParse(String value) {
    for (final scope in values) {
      if (scope.storageCode == value) return scope;
    }
    return null;
  }
}

