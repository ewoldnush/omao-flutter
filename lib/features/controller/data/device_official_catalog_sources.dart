import '../../../core/devices/models/configuration_scope.dart';
import '../../device/domain/models/device_capability.dart';
import '../domain/models/configuration_scope_capabilities.dart';
import '../domain/services/official_catalog_authority_resolver.dart';
import '../domain/services/scoped_official_catalog_source.dart';
import 'bundled_official_catalog_source.dart';
import 'bundled_official_catalog_loader.dart';
import 'bundled_scoped_official_catalog_source.dart';

/// Composition point for product-specific official catalog sources.
class DeviceOfficialCatalogSources {
  DeviceOfficialCatalogSources({
    BundledOfficialCatalogSource? one,
    BundledOfficialCatalogSource? mio,
  }) : one = one ?? const DefaultBundledOfficialCatalogSource(),
       mio =
           mio ??
           DefaultBundledOfficialCatalogSource(
             loader: BundledOfficialCatalogLoader(
               catalogAssetPath: BundledOfficialCatalogLoader.mioAssetPath,
               requiredChannels:
                   ConfigurationScope.omaoMio.supportedWaveformChannels,
             ),
           );

  final BundledOfficialCatalogSource one;
  final BundledOfficialCatalogSource mio;

  ScopedOfficialCatalogSource forScope(
    ConfigurationScope scope,
    DeviceCapability capability,
  ) => BundledScopedOfficialCatalogSource(
    scope: scope,
    capability: capability,
    source: switch (scope) {
      ConfigurationScope.omaoOne => one,
      ConfigurationScope.omaoMio => mio,
    },
  );
}
