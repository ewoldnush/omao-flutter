import 'dart:async';

import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/official_catalog_authority_resolver.dart';
import '../../domain/services/official_catalog_snapshot_validator.dart';
import 'controller_configuration_repair_coordinator.dart';

class ControllerConfigurationResetRequest {
  ControllerConfigurationResetRequest({
    required this.lease,
    required this.storageEpoch,
    required this.resetAuthorized,
  }) {
    if (!resetAuthorized) {
      throw ArgumentError.value(
        resetAuthorized,
        'resetAuthorized',
        'explicit reset requires user authorization',
      );
    }
  }

  final SessionLease lease;
  final int storageEpoch;
  final bool resetAuthorized;
}

enum ControllerConfigurationResetFailureKind {
  authorityUnavailable,
  invalidAuthority,
  storageFailure,
  staleSession,
}

enum ControllerConfigurationResetAuthorityMetadataIssue {
  nonPositiveRevision,
  blankHash,
}

sealed class ControllerConfigurationResetOutcome {
  const ControllerConfigurationResetOutcome();
}

class ControllerConfigurationResetSuccess
    extends ControllerConfigurationResetOutcome {
  const ControllerConfigurationResetSuccess({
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

/// The database transaction has committed but the in-memory read-refresh
/// publication failed. Callers must refresh reads and must not retry reset as
/// though no write occurred.
class ControllerConfigurationResetCommittedButUnpublished
    extends ControllerConfigurationResetOutcome {
  ControllerConfigurationResetCommittedButUnpublished({
    required this.repairSummary,
    Iterable<Object> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  final ControllerConfigurationRepairSummary repairSummary;
  final List<Object> diagnostics;
}

class ControllerConfigurationResetFailure
    extends ControllerConfigurationResetOutcome {
  ControllerConfigurationResetFailure({
    required this.kind,
    Iterable<Object> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  final ControllerConfigurationResetFailureKind kind;
  final List<Object> diagnostics;
}

typedef ControllerConfigurationResetReadRefreshPublisher =
    FutureOr<int> Function();

/// Executes an explicitly-authorized complete controller-configuration reset.
///
/// Authority selection and validation happen before the repair transaction.
/// Remote favorite-configuration fetch/choice is intentionally outside this
/// coordinator.
class ControllerConfigurationResetCoordinator {
  const ControllerConfigurationResetCoordinator({
    required OfficialCatalogAuthorityResolver authorityResolver,
    required OfficialCatalogSnapshotValidator snapshotValidator,
    required ControllerConfigurationRepairCoordinator repairCoordinator,
    required ControllerConfigurationResetReadRefreshPublisher
    publishReadRefresh,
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
  final ControllerConfigurationResetReadRefreshPublisher _publishReadRefresh;
  final Set<WaveformChannel> _targetChannels;

  Future<ControllerConfigurationResetOutcome> reset(
    ControllerConfigurationResetRequest request,
  ) async {
    if (!request.lease.isCurrent) return _stale();
    final resolution = await _authorityResolver.resolve(
      OfficialCatalogAuthorityResolutionRequest(
        storageEpoch: request.storageEpoch,
      ),
    );
    if (!request.lease.isCurrent) return _stale();
    if (resolution is OfficialCatalogAuthorityUnavailable) {
      return ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.authorityUnavailable,
        diagnostics: resolution.diagnostics,
      );
    }
    final resolved = resolution as ResolvedOfficialCatalogAuthority;
    final metadataIssues = _authorityMetadataIssues(resolved);
    if (metadataIssues.isNotEmpty) {
      return ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.invalidAuthority,
        diagnostics: metadataIssues,
      );
    }
    final validation = _snapshotValidator.validate(
      resolved.catalog,
      requiredChannels: _targetChannels,
    );
    if (!request.lease.isCurrent) return _stale();
    if (validation is InvalidOfficialCatalogSnapshot) {
      return ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.invalidAuthority,
        diagnostics: validation.issues,
      );
    }
    final authority = validation as ValidOfficialCatalogSnapshot;
    final defaults = _authorityDefaultsByChannel(
      snapshot: authority.snapshot,
      resolvedAuthority: resolved,
    );
    if (defaults == null) {
      return ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.invalidAuthority,
      );
    }

    late final ControllerConfigurationRepairSummary repairSummary;
    try {
      repairSummary = await _repairCoordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: authority,
          customIntegrityAudit: false,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: _targetChannels,
          authorityDefaultWaveformKeysByChannel: defaults,
          catalogState: OfficialCatalogStateWrite(
            source: resolved.source.name,
            catalogRevision: resolved.catalogRevision,
            catalogHash: resolved.catalogHash,
          ),
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: request.resetAuthorized,
        ),
      );
    } catch (error) {
      return ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.storageFailure,
        diagnostics: [error],
      );
    }
    if (!request.lease.isCurrent) return _stale();

    try {
      final readRefreshRevision = await _publishReadRefresh();
      if (!request.lease.isCurrent) return _stale();
      return ControllerConfigurationResetSuccess(
        authoritySource: resolved.source,
        authorityRevision: resolved.catalogRevision,
        authorityHash: resolved.catalogHash,
        repairSummary: repairSummary,
        readRefreshRevision: readRefreshRevision,
      );
    } catch (error) {
      return ControllerConfigurationResetCommittedButUnpublished(
        repairSummary: repairSummary,
        diagnostics: [error],
      );
    }
  }

  Map<WaveformChannel, List<String>>? _authorityDefaultsByChannel({
    required OfficialCatalogSnapshot snapshot,
    required ResolvedOfficialCatalogAuthority resolvedAuthority,
  }) {
    final defaults = <WaveformChannel, List<String>>{};
    for (final channel in _targetChannels) {
      final keys =
          resolvedAuthority.defaultWaveformKeysByChannel[channel] ??
          const <String>[];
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

  List<ControllerConfigurationResetAuthorityMetadataIssue>
  _authorityMetadataIssues(ResolvedOfficialCatalogAuthority authority) => [
    if (authority.catalogRevision <= 0)
      ControllerConfigurationResetAuthorityMetadataIssue.nonPositiveRevision,
    if (authority.catalogHash.trim().isEmpty)
      ControllerConfigurationResetAuthorityMetadataIssue.blankHash,
  ];

  ControllerConfigurationResetFailure _stale() =>
      ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.staleSession,
      );
}
