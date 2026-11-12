import '../../../core/devices/models/configuration_scope.dart';
import '../../device/domain/models/device_capability.dart';
import '../domain/services/official_catalog_authority_resolver.dart';
import '../domain/services/scoped_official_catalog_source.dart';
import 'bundled_official_catalog_source.dart';
import 'bundled_official_catalog_loader.dart';
import 'bundled_scoped_official_catalog_source.dart';
import '../domain/models/waveform.dart';

/// Composition point for product-specific official catalog sources.
class DeviceOfficialCatalogSources {
  const DeviceOfficialCatalogSources({
    this.one = const DefaultBundledOfficialCatalogSource(),
    this.mio = const DefaultBundledOfficialCatalogSource(
      loader: BundledOfficialCatalogLoader(
        catalogAssetPath: BundledOfficialCatalogLoader.mioAssetPath,
        requiredChannels: {WaveformChannel.vibration},
      ),
    ),
  });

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
