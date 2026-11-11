import 'omao_product_id.dart';

/// Stable per-product ownership of controller configuration.
enum ConfigurationScope {
  omaoOne('omao_one'),
  omaoMio('omao_mio');

  const ConfigurationScope(this.storageCode);

  final String storageCode;

  static ConfigurationScope forProduct(OmaoProductId product) =>
      switch (product) {
        OmaoProductId.omaoOne => ConfigurationScope.omaoOne,
        OmaoProductId.omaoMio => ConfigurationScope.omaoMio,
      };

  static ConfigurationScope? tryParse(String value) {
    final normalized = value.trim();
    for (final scope in values) {
      if (scope.storageCode == normalized) return scope;
    }
    return null;
  }

  /// Parses only storage codes owned by the current app build.
  ///
  /// Database callers must use this instead of persisting an arbitrary string:
  /// an unknown scope must not silently fall back to ONE and expose another
  /// product's configuration.
  static ConfigurationScope parse(String value) {
    final scope = tryParse(value);
    if (scope == null) {
      throw ArgumentError.value(
        value,
        'value',
        'Unsupported controller configuration scope',
      );
    }
    return scope;
  }
}
