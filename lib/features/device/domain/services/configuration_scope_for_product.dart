import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/devices/models/omao_product_id.dart';

/// The single Device-owned mapping from a confirmed product to its
/// configuration namespace.
final class ConfigurationScopeForProduct {
  const ConfigurationScopeForProduct._();

  static ConfigurationScope resolve(OmaoProductId product) => switch (product) {
    OmaoProductId.omaoOne => ConfigurationScope.omaoOne,
    OmaoProductId.omaoMio => ConfigurationScope.omaoMio,
  };
}
