/// Stable, user-facing OMAO product identity.
///
/// This intentionally differs from a BLE profile ID: one product may gain
/// multiple protocol/profile variants over time, while its local controller
/// history and UI identity remain unchanged.
enum OmaoProductId {
  omaoOne('omao_one'),
  omaoMio('omao_mio');

  const OmaoProductId(this.storageCode);

  final String storageCode;

  static OmaoProductId? tryParseStorageCode(String storageCode) {
    for (final product in values) {
      if (product.storageCode == storageCode) return product;
    }
    return null;
  }
}
