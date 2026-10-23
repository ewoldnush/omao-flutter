import 'dart:async';

import '../models/waveform.dart';

enum OfficialCatalogAuthoritySource { remoteCache, bundled }

enum OfficialCatalogAuthorityDiagnosticKind {
  remoteCacheMissing,
  remoteCacheUnreadable,
  remoteCacheIncomplete,
  remoteCacheUnverified,
  remoteCacheSchemaIncompatible,
  remoteCacheMetadataInvalid,
  bundledUnavailable,
}

class OfficialCatalogAuthorityDiagnostic {
  const OfficialCatalogAuthorityDiagnostic(this.kind);

  final OfficialCatalogAuthorityDiagnosticKind kind;
}

/// The complete metadata and payload written by the remote-catalog cache.
///
/// Resolver deliberately does not validate waveform content. [isVerified]
/// records that validation succeeded when this cache entry was persisted; the
/// current initialization still validates the selected candidate again.
class OfficialCatalogRemoteCacheRecord {
  OfficialCatalogRemoteCacheRecord({
    required Iterable<Waveform> catalog,
    required this.cacheSchemaVersion,
    required this.catalogRevision,
    required this.catalogHash,
    required this.fetchedAt,
    required this.isComplete,
    required this.isVerified,
  }) : catalog = List.unmodifiable(catalog);

  final List<Waveform> catalog;
  final int cacheSchemaVersion;
  final int catalogRevision;
  final String catalogHash;
  final DateTime fetchedAt;
  final bool isComplete;
  final bool isVerified;
}

/// Read-only port for the App-level remote official-catalog cache.
abstract interface class OfficialCatalogCacheStore {
  Future<OfficialCatalogRemoteCacheRecord?> readLatest();
}

class BundledOfficialCatalogSnapshot {
  BundledOfficialCatalogSnapshot({
    required Iterable<Waveform> catalog,
    required this.catalogRevision,
    required this.catalogHash,
    this.schemaVersion = 1,
    Map<WaveformChannel, Iterable<String>> defaultWaveformKeysByChannel =
        const {},
  }) : catalog = List.unmodifiable(catalog),
       defaultWaveformKeysByChannel =
           Map.unmodifiable(<WaveformChannel, List<String>>{
             for (final channel in WaveformChannel.values)
               channel: List.unmodifiable(
                 List<String>.from(
                   defaultWaveformKeysByChannel[channel] ?? const <String>[],
                 ),
               ),
           });

  final List<Waveform> catalog;
  final int schemaVersion;
  final int catalogRevision;
  final String catalogHash;
  final Map<WaveformChannel, List<String>> defaultWaveformKeysByChannel;
}

/// Read-only port for the offline official catalog packaged in the App.
///
/// Test sources may return a snapshot synchronously; the production source
/// loads its asset asynchronously.
abstract interface class BundledOfficialCatalogSource {
  FutureOr<BundledOfficialCatalogSnapshot> read();
}

class OfficialCatalogAuthorityResolutionRequest {
  const OfficialCatalogAuthorityResolutionRequest({required this.storageEpoch});

  /// Diagnostic/session context only; it is never used as the cache key.
  final int storageEpoch;
}

sealed class OfficialCatalogAuthorityResolution {
  OfficialCatalogAuthorityResolution({
    required Iterable<OfficialCatalogAuthorityDiagnostic> diagnostics,
  }) : diagnostics = List.unmodifiable(diagnostics);

  final List<OfficialCatalogAuthorityDiagnostic> diagnostics;
}

class ResolvedOfficialCatalogAuthority
    extends OfficialCatalogAuthorityResolution {
  ResolvedOfficialCatalogAuthority({
    required this.source,
    required Iterable<Waveform> catalog,
    required this.catalogRevision,
    required this.catalogHash,
    Map<WaveformChannel, Iterable<String>>? defaultWaveformKeysByChannel,
    this.fetchedAt,
    required super.diagnostics,
  }) : catalog = List.unmodifiable(catalog) {
    this.defaultWaveformKeysByChannel =
        Map.unmodifiable(<WaveformChannel, List<String>>{
          for (final channel in WaveformChannel.values)
            channel: List.unmodifiable(
              List<String>.from(
                defaultWaveformKeysByChannel?[channel] ??
                    _catalogOrderKeys(this.catalog, channel),
              ),
            ),
        });
  }

  final OfficialCatalogAuthoritySource source;
  final List<Waveform> catalog;
  final int catalogRevision;
  final String catalogHash;
  late final Map<WaveformChannel, List<String>> defaultWaveformKeysByChannel;
  final DateTime? fetchedAt;

  static Iterable<String> _catalogOrderKeys(
    Iterable<Waveform> catalog,
    WaveformChannel channel,
  ) => catalog
      .where((waveform) => waveform.channel == channel)
      .map((waveform) => waveform.waveformKey)
      .take(12);
}

class OfficialCatalogAuthorityUnavailable
    extends OfficialCatalogAuthorityResolution {
  OfficialCatalogAuthorityUnavailable({required super.diagnostics});
}

/// Selects a previously persisted remote Authority candidate or the bundled
/// fallback. It never performs network I/O, validates catalog content, or
/// writes the user database.
class OfficialCatalogAuthorityResolver {
  const OfficialCatalogAuthorityResolver({
    required OfficialCatalogCacheStore cacheStore,
    required BundledOfficialCatalogSource bundledSource,
    required this.supportedCacheSchemaVersion,
  }) : _cacheStore = cacheStore,
       _bundledSource = bundledSource;

  final OfficialCatalogCacheStore _cacheStore;
  final BundledOfficialCatalogSource _bundledSource;
  final int supportedCacheSchemaVersion;

  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) async {
    final diagnostics = <OfficialCatalogAuthorityDiagnostic>[];
    OfficialCatalogRemoteCacheRecord? cached;
    try {
      cached = await _cacheStore.readLatest();
    } catch (_) {
      diagnostics.add(
        const OfficialCatalogAuthorityDiagnostic(
          OfficialCatalogAuthorityDiagnosticKind.remoteCacheUnreadable,
        ),
      );
    }

    if (cached == null) {
      if (diagnostics.isEmpty) {
        diagnostics.add(
          const OfficialCatalogAuthorityDiagnostic(
            OfficialCatalogAuthorityDiagnosticKind.remoteCacheMissing,
          ),
        );
      }
    } else if (_isUsableRemoteCache(cached)) {
      return ResolvedOfficialCatalogAuthority(
        source: OfficialCatalogAuthoritySource.remoteCache,
        catalog: cached.catalog,
        catalogRevision: cached.catalogRevision,
        catalogHash: cached.catalogHash,
        defaultWaveformKeysByChannel: _catalogOrderDefaults(cached.catalog),
        fetchedAt: cached.fetchedAt,
        diagnostics: diagnostics,
      );
    } else {
      diagnostics.add(
        OfficialCatalogAuthorityDiagnostic(_rejectionKind(cached)),
      );
    }

    try {
      final bundled = await _bundledSource.read();
      return ResolvedOfficialCatalogAuthority(
        source: OfficialCatalogAuthoritySource.bundled,
        catalog: bundled.catalog,
        catalogRevision: bundled.catalogRevision,
        catalogHash: bundled.catalogHash,
        defaultWaveformKeysByChannel:
            bundled.defaultWaveformKeysByChannel.values.any(
                  (keys) => keys.isNotEmpty,
                )
                ? bundled.defaultWaveformKeysByChannel
                : null,
        diagnostics: diagnostics,
      );
    } catch (_) {
      return OfficialCatalogAuthorityUnavailable(
        diagnostics: [
          ...diagnostics,
          const OfficialCatalogAuthorityDiagnostic(
            OfficialCatalogAuthorityDiagnosticKind.bundledUnavailable,
          ),
        ],
      );
    }
  }

  bool _isUsableRemoteCache(OfficialCatalogRemoteCacheRecord cached) =>
      cached.isComplete &&
      cached.isVerified &&
      cached.cacheSchemaVersion == supportedCacheSchemaVersion &&
      cached.catalogRevision > 0 &&
      cached.catalogHash.trim().isNotEmpty;

  Map<WaveformChannel, List<String>> _catalogOrderDefaults(
    Iterable<Waveform> catalog,
  ) => Map.unmodifiable(<WaveformChannel, List<String>>{
    for (final channel in WaveformChannel.values)
      channel: List.unmodifiable(
        catalog
            .where((waveform) => waveform.channel == channel)
            .map((waveform) => waveform.waveformKey)
            .take(12)
            .toList(growable: false),
      ),
  });

  OfficialCatalogAuthorityDiagnosticKind _rejectionKind(
    OfficialCatalogRemoteCacheRecord cached,
  ) {
    if (!cached.isComplete) {
      return OfficialCatalogAuthorityDiagnosticKind.remoteCacheIncomplete;
    }
    if (!cached.isVerified) {
      return OfficialCatalogAuthorityDiagnosticKind.remoteCacheUnverified;
    }
    if (cached.cacheSchemaVersion != supportedCacheSchemaVersion) {
      return OfficialCatalogAuthorityDiagnosticKind
          .remoteCacheSchemaIncompatible;
    }
    return OfficialCatalogAuthorityDiagnosticKind.remoteCacheMetadataInvalid;
  }
}
