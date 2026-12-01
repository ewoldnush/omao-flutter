import '../../domain/services/official_catalog_authority_resolver.dart';

/// The externally observable result of one controller catalog initialization.
///
/// This is intentionally separate from the coordinator's internal outcome: the
/// Provider additionally owns user-storage readiness and turns every expected
/// failure into data that UI and read providers can handle consistently.
sealed class ControllerCatalogInitializationResult {
  const ControllerCatalogInitializationResult();
}

class ControllerCatalogInitializationSucceeded
    extends ControllerCatalogInitializationResult {
  const ControllerCatalogInitializationSucceeded({
    required this.authoritySource,
    required this.authorityRevision,
    required this.authorityHash,
    required this.readRefreshRevision,
  });

  final OfficialCatalogAuthoritySource authoritySource;
  final int authorityRevision;
  final String authorityHash;
  final int readRefreshRevision;

  @override
  String toString() =>
      'ControllerCatalogInitializationSucceeded('
      'authoritySource: $authoritySource, '
      'authorityRevision: $authorityRevision, '
      'readRefreshRevision: $readRefreshRevision)';
}

class ControllerCatalogInitializationFailed
    extends ControllerCatalogInitializationResult {
  ControllerCatalogInitializationFailed({
    required this.code,
    required this.phase,
    Iterable<Object> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  final ControllerCatalogInitializationFailureCode code;
  final ControllerCatalogInitializationPhase phase;
  final List<Object> diagnostics;

  @override
  String toString() =>
      'ControllerCatalogInitializationFailed('
      'code: $code, phase: $phase, diagnostics: $diagnostics)';
}

class ControllerCatalogInitializationStale
    extends ControllerCatalogInitializationResult {
  const ControllerCatalogInitializationStale();

  @override
  String toString() => 'ControllerCatalogInitializationStale()';
}

enum ControllerCatalogInitializationFailureCode {
  authorityUnavailable,
  invalidAuthority,
  configurationRepairFailed,
  readRefreshPublicationFailed,
  userStorageUnavailable,
  unexpected,
}

enum ControllerCatalogInitializationPhase {
  awaitingUserStorage,
  resolvingAuthority,
  validatingAuthority,
  repairingConfiguration,
  publishingReadRefresh,
}

/// Thrown by read providers when initialization did not produce a safe,
/// committed controller catalog. The repository is deliberately not queried.
class ControllerCatalogInitializationReadBlocked implements Exception {
  const ControllerCatalogInitializationReadBlocked(this.result);

  final ControllerCatalogInitializationResult result;

  @override
  String toString() => 'ControllerCatalogInitializationReadBlocked($result)';
}
