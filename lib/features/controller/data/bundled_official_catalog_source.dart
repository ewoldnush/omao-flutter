import '../domain/services/official_catalog_authority_resolver.dart';
import 'bundled_official_waveform_catalog.dart';

/// Adapter that exposes the App-packaged catalog through the Resolver port.
class DefaultBundledOfficialCatalogSource
    implements BundledOfficialCatalogSource {
  const DefaultBundledOfficialCatalogSource();

  @override
  BundledOfficialCatalogSnapshot read() => BundledOfficialCatalogSnapshot(
    catalog: BundledOfficialWaveformCatalog.buildAll(),
    catalogRevision: BundledOfficialWaveformCatalog.bundledContentRevision,
    catalogHash: BundledOfficialWaveformCatalog.catalogHash,
  );
}
