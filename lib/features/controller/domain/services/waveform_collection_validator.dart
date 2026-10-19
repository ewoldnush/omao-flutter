import '../models/waveform.dart';
import 'waveform_content_validator.dart';

enum WaveformCollectionValidationOperation { create, update, persistedAudit }

enum WaveformCollectionNamePolicy {
  customMustNotConflictWithAnyDisplayName,
  allWaveformsMustHaveUniqueDisplayName,
}

enum WaveformCollectionValidationIssueKind {
  duplicateWaveformKey,
  duplicateDisplayName,
  customLimitExceeded,
  mixedChannelInput,
}

class WaveformCollectionValidationIssue {
  const WaveformCollectionValidationIssue({required this.kind});

  final WaveformCollectionValidationIssueKind kind;
}

/// A waveform whose intrinsic content was accepted by [WaveformContentValidator].
class ValidatedWaveformCandidate {
  ValidatedWaveformCandidate({
    required this.waveform,
    required WaveformContentValidationResult contentValidation,
  }) : normalizedName = contentValidation.normalizedName {
    if (!contentValidation.isValid) {
      throw ArgumentError.value(
        contentValidation,
        'contentValidation',
        'Only content-valid waveforms can enter collection validation.',
      );
    }
  }

  final Waveform waveform;
  final String normalizedName;
}

class WaveformCollectionValidationRequest {
  WaveformCollectionValidationRequest({
    required this.candidate,
    required Iterable<ValidatedWaveformCandidate> channelWaveforms,
    required this.operation,
    this.selfId,
    this.customLimit,
    this.namePolicy =
        WaveformCollectionNamePolicy.customMustNotConflictWithAnyDisplayName,
  }) : channelWaveforms = List.unmodifiable(channelWaveforms) {
    final limit = customLimit;
    if (limit != null && limit < 0) {
      throw ArgumentError.value(limit, 'customLimit', 'Must be non-negative.');
    }
  }

  /// Existing members of the candidate's channel snapshot. For update/audit,
  /// [selfId] excludes the row being checked from this snapshot.
  final ValidatedWaveformCandidate candidate;
  final List<ValidatedWaveformCandidate> channelWaveforms;
  final WaveformCollectionValidationOperation operation;
  final int? selfId;
  final int? customLimit;
  final WaveformCollectionNamePolicy namePolicy;
}

class WaveformCollectionValidationResult {
  WaveformCollectionValidationResult({
    required Iterable<WaveformCollectionValidationIssue> issues,
    required Iterable<int> conflictingWaveformIds,
    required this.normalizedName,
  }) : issues = List.unmodifiable(issues),
       conflictingWaveformIds = Set.unmodifiable(conflictingWaveformIds);

  final List<WaveformCollectionValidationIssue> issues;
  final Set<int> conflictingWaveformIds;
  final String normalizedName;

  bool get isValid => issues.isEmpty;
}

/// Validates the relationships between an already content-valid candidate and
/// one channel's existing waveform collection. It never reads or writes storage.
class WaveformCollectionValidator {
  const WaveformCollectionValidator();

  WaveformCollectionValidationResult validate(
    WaveformCollectionValidationRequest request,
  ) {
    final candidate = request.candidate;
    final candidateWaveform = candidate.waveform;
    final issues = <WaveformCollectionValidationIssue>[];
    final conflictingIds = <int>{};
    final peerWaveforms = <ValidatedWaveformCandidate>[];

    void issue(WaveformCollectionValidationIssueKind kind) {
      issues.add(WaveformCollectionValidationIssue(kind: kind));
    }

    for (final waveform in request.channelWaveforms) {
      if (waveform.waveform.channel != candidateWaveform.channel) {
        issue(WaveformCollectionValidationIssueKind.mixedChannelInput);
        continue;
      }
      if (_isSelf(waveform.waveform.id, request)) {
        continue;
      }
      peerWaveforms.add(waveform);
    }

    final candidateKey = candidateWaveform.waveformKey.trim();
    if (candidateKey.isNotEmpty) {
      final duplicateKeyIds =
          peerWaveforms
              .where((peer) => peer.waveform.waveformKey.trim() == candidateKey)
              .map((peer) => peer.waveform.id)
              .toSet();
      if (duplicateKeyIds.isNotEmpty) {
        issue(WaveformCollectionValidationIssueKind.duplicateWaveformKey);
        conflictingIds.addAll(duplicateKeyIds);
      }
    }

    final shouldValidateDisplayName = switch (request.namePolicy) {
      WaveformCollectionNamePolicy.customMustNotConflictWithAnyDisplayName =>
        candidateWaveform.effectiveKind == WaveformKind.custom,
      WaveformCollectionNamePolicy.allWaveformsMustHaveUniqueDisplayName =>
        true,
    };
    if (shouldValidateDisplayName) {
      final duplicateNameIds =
          peerWaveforms
              .where((peer) => peer.normalizedName == candidate.normalizedName)
              .map((peer) => peer.waveform.id)
              .toSet();
      if (duplicateNameIds.isNotEmpty) {
        issue(WaveformCollectionValidationIssueKind.duplicateDisplayName);
        conflictingIds.addAll(duplicateNameIds);
      }
    }

    if (candidateWaveform.effectiveKind == WaveformKind.custom &&
        request.customLimit != null) {
      final customCountAfterOperation =
          peerWaveforms.where((peer) {
            return peer.waveform.effectiveKind == WaveformKind.custom;
          }).length +
          1;
      if (customCountAfterOperation > request.customLimit!) {
        issue(WaveformCollectionValidationIssueKind.customLimitExceeded);
      }
    }

    return WaveformCollectionValidationResult(
      issues: issues,
      conflictingWaveformIds: conflictingIds,
      normalizedName: candidate.normalizedName,
    );
  }

  bool _isSelf(int waveformId, WaveformCollectionValidationRequest request) {
    return request.operation != WaveformCollectionValidationOperation.create &&
        waveformId == (request.selfId ?? request.candidate.waveform.id);
  }
}
