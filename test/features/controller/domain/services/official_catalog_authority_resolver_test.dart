import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_source.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';

void main() {
  group('controller.official-catalog-authority', () {
    test('default-bundled-source-exposes-packaged-catalog-metadata', () {
      final snapshot = const DefaultBundledOfficialCatalogSource().read();

      expect(snapshot.catalog, BundledOfficialWaveformCatalog.buildAll());
      expect(
        snapshot.catalogRevision,
        BundledOfficialWaveformCatalog.bundledContentRevision,
      );
      expect(snapshot.catalogHash, BundledOfficialWaveformCatalog.catalogHash);
    });

    test('prefers-a-complete-verified-compatible-remote-cache', () async {
      final cache = _CacheStore(_remoteRecord());
      final bundled = _BundledSource(_bundledCatalog());
      final result = await _resolver(cache, bundled).resolve(_request());

      expect(result, isA<ResolvedOfficialCatalogAuthority>());
      final resolved = result as ResolvedOfficialCatalogAuthority;
      expect(resolved.source, OfficialCatalogAuthoritySource.remoteCache);
      expect(resolved.catalog.map((waveform) => waveform.name), ['remote']);
      expect(resolved.catalogRevision, 7);
      expect(resolved.catalogHash, 'remote-hash');
      expect(resolved.fetchedAt, DateTime.utc(2026, 1, 2));
      expect(resolved.diagnostics, isEmpty);
      expect(bundled.readCount, 0);
    });

    test('uses-a-structurally-valid-stale-cache-without-network', () async {
      final stale = _remoteRecord(fetchedAt: DateTime.utc(2000, 1, 1));
      final bundled = _BundledSource(_bundledCatalog());
      final result = await _resolver(
        _CacheStore(stale),
        bundled,
      ).resolve(_request());

      final resolved = result as ResolvedOfficialCatalogAuthority;
      expect(resolved.source, OfficialCatalogAuthoritySource.remoteCache);
      expect(resolved.fetchedAt, DateTime.utc(2000, 1, 1));
      expect(bundled.readCount, 0);
    });

    test('falls-back-to-bundled-when-remote-cache-is-missing', () async {
      final bundled = _BundledSource(_bundledCatalog());
      final result = await _resolver(
        _CacheStore(null),
        bundled,
      ).resolve(_request());

      final resolved = result as ResolvedOfficialCatalogAuthority;
      expect(resolved.source, OfficialCatalogAuthoritySource.bundled);
      expect(_kinds(resolved), [
        OfficialCatalogAuthorityDiagnosticKind.remoteCacheMissing,
      ]);
      expect(bundled.readCount, 1);
    });

    test('falls-back-for-each-unusable-remote-cache-state', () async {
      final cases = <
        (
          OfficialCatalogRemoteCacheRecord,
          OfficialCatalogAuthorityDiagnosticKind,
        )
      >[
        (
          _remoteRecord(isComplete: false),
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheIncomplete,
        ),
        (
          _remoteRecord(isVerified: false),
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheUnverified,
        ),
        (
          _remoteRecord(cacheSchemaVersion: 2),
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheSchemaIncompatible,
        ),
      ];
      for (final (record, diagnostic) in cases) {
        final result = await _resolver(
          _CacheStore(record),
          _BundledSource(_bundledCatalog()),
        ).resolve(_request());

        expect(
          (result as ResolvedOfficialCatalogAuthority).source,
          OfficialCatalogAuthoritySource.bundled,
        );
        expect(_kinds(result), [diagnostic]);
      }
    });

    test('rejects-cache-with-missing-or-invalid-required-metadata', () async {
      final cases = [
        _remoteRecord(catalogRevision: 0),
        _remoteRecord(catalogRevision: -1),
        _remoteRecord(catalogHash: ''),
        _remoteRecord(catalogHash: '   '),
      ];
      for (final record in cases) {
        final result = await _resolver(
          _CacheStore(record),
          _BundledSource(_bundledCatalog()),
        ).resolve(_request());

        expect(
          (result as ResolvedOfficialCatalogAuthority).source,
          OfficialCatalogAuthoritySource.bundled,
        );
        expect(_kinds(result), [
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheMetadataInvalid,
        ]);
      }
    });

    test('uses-deterministic-cache-rejection-diagnostic-precedence', () async {
      final result = await _resolver(
        _CacheStore(
          _remoteRecord(
            isComplete: false,
            isVerified: false,
            cacheSchemaVersion: 2,
            catalogRevision: 0,
            catalogHash: '',
          ),
        ),
        _BundledSource(_bundledCatalog()),
      ).resolve(_request());

      expect(_kinds(result), [
        OfficialCatalogAuthorityDiagnosticKind.remoteCacheIncomplete,
      ]);
    });

    test('falls-back-when-reading-remote-cache-throws', () async {
      final result = await _resolver(
        _CacheStore.error(),
        _BundledSource(_bundledCatalog()),
      ).resolve(_request());

      expect(
        (result as ResolvedOfficialCatalogAuthority).source,
        OfficialCatalogAuthoritySource.bundled,
      );
      expect(_kinds(result), [
        OfficialCatalogAuthorityDiagnosticKind.remoteCacheUnreadable,
      ]);
    });

    test(
      'returns-unavailable-when-no-remote-candidate-and-bundled-fails',
      () async {
        final result = await _resolver(
          _CacheStore(null),
          _BundledSource.error(),
        ).resolve(_request());

        expect(result, isA<OfficialCatalogAuthorityUnavailable>());
        expect(_kinds(result), [
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheMissing,
          OfficialCatalogAuthorityDiagnosticKind.bundledUnavailable,
        ]);
      },
    );

    test('unavailable-retains-cache-rejection-diagnostic', () async {
      final result = await _resolver(
        _CacheStore(_remoteRecord(isVerified: false)),
        _BundledSource.error(),
      ).resolve(_request());

      expect(result, isA<OfficialCatalogAuthorityUnavailable>());
      expect(_kinds(result), [
        OfficialCatalogAuthorityDiagnosticKind.remoteCacheUnverified,
        OfficialCatalogAuthorityDiagnosticKind.bundledUnavailable,
      ]);
    });

    test('does-not-validate-or-replace-a-selected-remote-catalog', () async {
      final invalidLookingCatalog = [
        const Waveform(id: 1, name: '', channel: WaveformChannel.swing),
      ];
      final result = await _resolver(
        _CacheStore(_remoteRecord(catalog: invalidLookingCatalog)),
        _BundledSource(_bundledCatalog()),
      ).resolve(_request());

      final resolved = result as ResolvedOfficialCatalogAuthority;
      expect(resolved.source, OfficialCatalogAuthoritySource.remoteCache);
      expect(resolved.catalog, invalidLookingCatalog);
    });

    test('does-not-validate-or-replace-a-selected-bundled-catalog', () async {
      final invalidLookingCatalog = [
        const Waveform(id: 1, name: '', channel: WaveformChannel.swing),
      ];
      final result = await _resolver(
        _CacheStore(null),
        _BundledSource(
          BundledOfficialCatalogSnapshot(
            catalog: invalidLookingCatalog,
            catalogRevision: 2,
            catalogHash: 'bundled-hash',
          ),
        ),
      ).resolve(_request());

      final resolved = result as ResolvedOfficialCatalogAuthority;
      expect(resolved.source, OfficialCatalogAuthoritySource.bundled);
      expect(resolved.catalog, invalidLookingCatalog);
    });

    test('snapshots-catalogs-and-diagnostics-as-immutable-output', () async {
      final remoteCatalog = [_waveform('remote')];
      final record = _remoteRecord(catalog: remoteCatalog);
      final result =
          await _resolver(
                _CacheStore(record),
                _BundledSource(_bundledCatalog()),
              ).resolve(_request())
              as ResolvedOfficialCatalogAuthority;
      remoteCatalog.clear();

      expect(result.catalog.map((waveform) => waveform.name), ['remote']);
      expect(() => result.catalog.clear(), throwsUnsupportedError);
      expect(() => result.diagnostics.clear(), throwsUnsupportedError);
    });

    test('snapshots-bundled-catalog-and-clears-remote-only-metadata', () async {
      final bundledCatalog = [_waveform('bundled')];
      final result =
          await _resolver(
                _CacheStore(null),
                _BundledSource(
                  BundledOfficialCatalogSnapshot(
                    catalog: bundledCatalog,
                    catalogRevision: 2,
                    catalogHash: 'bundled-hash',
                  ),
                ),
              ).resolve(_request())
              as ResolvedOfficialCatalogAuthority;
      bundledCatalog.clear();

      expect(result.source, OfficialCatalogAuthoritySource.bundled);
      expect(result.fetchedAt, isNull);
      expect(result.catalog.map((waveform) => waveform.name), ['bundled']);
      expect(() => result.catalog.clear(), throwsUnsupportedError);
    });

    test(
      'reads-cache-once-per-resolution-and-does-not-read-bundled-on-remote-success',
      () async {
        final cache = _CacheStore(_remoteRecord());
        final bundled = _BundledSource(_bundledCatalog());

        await _resolver(cache, bundled).resolve(_request());

        expect(cache.readCount, 1);
        expect(bundled.readCount, 0);
      },
    );
  });
}

OfficialCatalogAuthorityResolver _resolver(
  OfficialCatalogCacheStore cache,
  BundledOfficialCatalogSource bundled,
) => OfficialCatalogAuthorityResolver(
  cacheStore: cache,
  bundledSource: bundled,
  supportedCacheSchemaVersion: 1,
);

OfficialCatalogAuthorityResolutionRequest _request() =>
    const OfficialCatalogAuthorityResolutionRequest(storageEpoch: 42);

OfficialCatalogRemoteCacheRecord _remoteRecord({
  Iterable<Waveform>? catalog,
  int cacheSchemaVersion = 1,
  int catalogRevision = 7,
  String catalogHash = 'remote-hash',
  DateTime? fetchedAt,
  bool isComplete = true,
  bool isVerified = true,
}) => OfficialCatalogRemoteCacheRecord(
  catalog: catalog ?? [_waveform('remote')],
  cacheSchemaVersion: cacheSchemaVersion,
  catalogRevision: catalogRevision,
  catalogHash: catalogHash,
  fetchedAt: fetchedAt ?? DateTime.utc(2026, 1, 2),
  isComplete: isComplete,
  isVerified: isVerified,
);

BundledOfficialCatalogSnapshot _bundledCatalog() =>
    BundledOfficialCatalogSnapshot(
      catalog: [_waveform('bundled')],
      catalogRevision: 2,
      catalogHash: 'bundled-hash',
    );

Waveform _waveform(String name) =>
    Waveform(id: name.hashCode, name: name, channel: WaveformChannel.swing);

List<OfficialCatalogAuthorityDiagnosticKind> _kinds(
  OfficialCatalogAuthorityResolution resolution,
) => resolution.diagnostics.map((diagnostic) => diagnostic.kind).toList();

class _CacheStore implements OfficialCatalogCacheStore {
  _CacheStore(this.record) : _error = null;
  _CacheStore.error() : record = null, _error = StateError('cache unavailable');

  final OfficialCatalogRemoteCacheRecord? record;
  final Object? _error;
  int readCount = 0;

  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async {
    readCount++;
    if (_error != null) throw _error;
    return record;
  }
}

class _BundledSource implements BundledOfficialCatalogSource {
  _BundledSource(this.snapshot) : _error = null;
  _BundledSource.error()
    : snapshot = null,
      _error = StateError('bundled unavailable');

  final BundledOfficialCatalogSnapshot? snapshot;
  final Object? _error;
  int readCount = 0;

  @override
  BundledOfficialCatalogSnapshot read() {
    readCount++;
    if (_error != null) throw _error;
    return snapshot!;
  }
}
