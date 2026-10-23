import '../domain/services/official_catalog_authority_resolver.dart';
import 'bundled_official_catalog_loader.dart';

/// Adapter that exposes the App-packaged catalog through the Resolver port.
class DefaultBundledOfficialCatalogSource
    implements BundledOfficialCatalogSource {
  const DefaultBundledOfficialCatalogSource({
    BundledOfficialCatalogLoader? loader,
  }) : _loader = loader ?? const BundledOfficialCatalogLoader();

  final BundledOfficialCatalogLoader _loader;

  @override
  Future<BundledOfficialCatalogSnapshot> read() => _loader.load();
}
