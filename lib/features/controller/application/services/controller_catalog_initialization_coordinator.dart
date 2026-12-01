import 'dart:async';

import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/official_catalog_authority_resolver.dart';
import '../../domain/services/official_catalog_snapshot_validator.dart';
import 'controller_configuration_repair_coordinator.dart';

class ControllerCatalogInitializationRequest {
  const ControllerCatalogInitializationRequest({
    required this.lease,
    required this.storageEpoch,
  });

  final SessionLease lease;
  final int storageEpoch;
}

enum ControllerCatalogInitializationFailureKind {
  authorityUnavailable,
  invalidAuthority,
  storageFailure,
  readRefreshPublicationFailure,
  staleSession,
}

/// Why an otherwise selected Authority cannot safely identify a catalog
/// application. These checks are independent of waveform-content validation.
enum ControllerCatalogAuthorityMetadataIssue { nonPositiveRevision, blankHash }

sealed class ControllerCatalogInitializationOutcome {
  const ControllerCatalogInitializationOutcome();
}

class ControllerCatalogInitializationSuccess
    extends ControllerCatalogInitializationOutcome {
  const ControllerCatalogInitializationSuccess({
    required this.authoritySource,
    required this.authorityRevision,
    required this.authorityHash,
    required this.repairSummary,
    required this.readRefreshRevision,
  });

  final OfficialCatalogAuthoritySource authoritySource;
  final int authorityRevision;
  final String authorityHash;
  final ControllerConfigurationRepairSummary repairSummary;
  final int readRefreshRevision;
}

class ControllerCatalogInitializationFailure
    extends ControllerCatalogInitializationOutcome {
  ControllerCatalogInitializationFailure({
    required this.kind,
    Iterable<Object> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  final ControllerCatalogInitializationFailureKind kind;
  final List<Object> diagnostics;
}

typedef ControllerCatalogReadRefreshPublisher = FutureOr<int> Function();

/// Session-scoped orchestration for the first safe controller-data read.
///
/// It has no in-flight cache: Provider owns coalescing and stale-result
/// suppression. The lease is passed in by that Provider, never looked up here.
class ControllerCatalogInitializationCoordinator {
  const ControllerCatalogInitializationCoordinator({
    required OfficialCatalogAuthorityResolver authorityResolver,
    required OfficialCatalogSnapshotValidator snapshotValidator,
    required ControllerConfigurationRepairCoordinator repairCoordinator,
    required ControllerCatalogReadRefreshPublisher publishReadRefresh,
    Set<WaveformChannel> targetChannels = const {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
  }) : _authorityResolver = authorityResolver,
       _snapshotValidator = snapshotValidator,
       _repairCoordinator = repairCoordinator,
       _publishReadRefresh = publishReadRefresh,
       _targetChannels = targetChannels;

  final OfficialCatalogAuthorityResolver _authorityResolver;
  final OfficialCatalogSnapshotValidator _snapshotValidator;
  final ControllerConfigurationRepairCoordinator _repairCoordinator;
  final ControllerCatalogReadRefreshPublisher _publishReadRefresh;
  final Set<WaveformChannel> _targetChannels;

  Future<ControllerCatalogInitializationOutcome> initialize(
    ControllerCatalogInitializationRequest request,
  ) async {
    if (!request.lease.isCurrent) return _stale();
    final resolution = await _authorityResolver.resolve(
      OfficialCatalogAuthorityResolutionRequest(
        storageEpoch: request.storageEpoch,
      ),
    );
    if (!request.lease.isCurrent) return _stale();
    if (resolution is OfficialCatalogAuthorityUnavailable) {
      return ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.authorityUnavailable,
        diagnostics: resolution.diagnostics,
      );
    }
    final resolved = resolution as ResolvedOfficialCatalogAuthority;
    final metadataIssues = _authorityMetadataIssues(resolved);
    if (metadataIssues.isNotEmpty) {
      return ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.invalidAuthority,
        diagnostics: metadataIssues,
      );
    }
    final validated = _snapshotValidator.validate(
      resolved.catalog,
      requiredChannels: _targetChannels,
    );
    if (!request.lease.isCurrent) return _stale();
    if (validated is InvalidOfficialCatalogSnapshot) {
      return ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.invalidAuthority,
        diagnostics: validated.issues,
      );
    }
    final snapshot = (validated as ValidOfficialCatalogSnapshot).snapshot;
    final defaults = _authorityDefaultsByChannel(
      snapshot: snapshot,
      authority: resolved,
    );
    if (defaults == null) {
      return ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
    }
    late final ControllerConfigurationRepairSummary repairSummary;
    try {
      repairSummary = await _repairCoordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          customIntegrityAudit: true,
          authority: validated,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: _targetChannels,
          authorityDefaultWaveformKeysByChannel: defaults,
          catalogState: OfficialCatalogStateWrite(
            source: resolved.source.name,
            catalogRevision: resolved.catalogRevision,
            catalogHash: resolved.catalogHash,
          ),
        ),
      );
    } catch (error) {
      return ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.storageFailure,
        diagnostics: [error],
      );
    }
    if (!request.lease.isCurrent) return _stale();
    try {
      final readRefreshRevision = await _publishReadRefresh();
      if (!request.lease.isCurrent) return _stale();
      return ControllerCatalogInitializationSuccess(
        authoritySource: resolved.source,
        authorityRevision: resolved.catalogRevision,
        authorityHash: resolved.catalogHash,
        repairSummary: repairSummary,
        readRefreshRevision: readRefreshRevision,
      );
    } catch (error) {
      return ControllerCatalogInitializationFailure(
        kind:
            ControllerCatalogInitializationFailureKind
                .readRefreshPublicationFailure,
        diagnostics: [error],
      );
    }
  }

  Map<WaveformChannel, List<String>>? _authorityDefaultsByChannel({
    required OfficialCatalogSnapshot snapshot,
    required ResolvedOfficialCatalogAuthority authority,
  }) {
    final defaults = <WaveformChannel, List<String>>{};
    for (final channel in _targetChannels) {
      final keys =
          authority.defaultWaveformKeysByChannel[channel] ?? const <String>[];
      if (keys.isEmpty) return null;
      final validKeys =
          snapshot.waveforms
              .where((item) => item.channel == channel)
              .map((item) => item.waveformKey)
              .toSet();
      if (keys.length > 12 || keys.toSet().length != keys.length) return null;
      if (keys.any((key) => !validKeys.contains(key))) return null;
      defaults[channel] = List.unmodifiable(keys);
    }
    return Map.unmodifiable(defaults);
  }

  List<ControllerCatalogAuthorityMetadataIssue> _authorityMetadataIssues(
    ResolvedOfficialCatalogAuthority authority,
  ) => [
    if (authority.catalogRevision <= 0)
      ControllerCatalogAuthorityMetadataIssue.nonPositiveRevision,
    if (authority.catalogHash.trim().isEmpty)
      ControllerCatalogAuthorityMetadataIssue.blankHash,
  ];

  ControllerCatalogInitializationFailure _stale() =>
      ControllerCatalogInitializationFailure(
        kind: ControllerCatalogInitializationFailureKind.staleSession,
      );
}
