import '../models/waveform.dart';

enum WaveformDuplicateConflictKind { waveformKey, displayName, officialKey }

enum WaveformDuplicateCandidatePriority {
  authorityConfirmedOfficial,
  preferred,
  normal,
}

enum WaveformDuplicateSurvivorReason {
  authorityConfirmedOfficial,
  preferred,
  latestUpdatedAtThenLargestId,
}

/// A member of one already-identified duplicate group.
class WaveformDuplicateCandidate {
  const WaveformDuplicateCandidate({
    required this.waveform,
    this.priority = WaveformDuplicateCandidatePriority.normal,
  });

  final Waveform waveform;
  final WaveformDuplicateCandidatePriority priority;
}

class WaveformDuplicateSurvivorSelectionRequest {
  WaveformDuplicateSurvivorSelectionRequest({
    required this.conflictKind,
    required this.channel,
    required Iterable<WaveformDuplicateCandidate> candidates,
  }) : candidates = List.unmodifiable(candidates) {
    if (this.candidates.isEmpty) {
      throw ArgumentError.value(candidates, 'candidates', 'Must not be empty.');
    }

    var authorityCandidateCount = 0;
    final ids = <int>{};
    for (final candidate in this.candidates) {
      final waveform = candidate.waveform;
      if (waveform.channel != channel) {
        throw ArgumentError.value(
          waveform,
          'candidates',
          'Every candidate must belong to request.channel.',
        );
      }
      if (waveform.waveformKey.trim().isEmpty) {
        throw ArgumentError.value(
          waveform,
          'candidates',
          'Every candidate must have a stable waveformKey.',
        );
      }
      if (candidate.priority ==
          WaveformDuplicateCandidatePriority.authorityConfirmedOfficial) {
        authorityCandidateCount++;
      } else if (waveform.id <= 0) {
        throw ArgumentError.value(
          waveform,
          'candidates',
          'Non-authority candidates must have a persisted positive id.',
        );
      }
      if (waveform.id > 0 && !ids.add(waveform.id)) {
        throw ArgumentError.value(
          waveform.id,
          'candidates',
          'Candidate ids must be unique.',
        );
      }
    }
    if (authorityCandidateCount > 1) {
      throw ArgumentError.value(
        candidates,
        'candidates',
        'At most one Authority-confirmed candidate is allowed.',
      );
    }
  }

  final WaveformDuplicateConflictKind conflictKind;
  final WaveformChannel channel;
  final List<WaveformDuplicateCandidate> candidates;
}

class WaveformDuplicateSurvivorSelection {
  WaveformDuplicateSurvivorSelection({
    required this.survivorId,
    required this.survivorWaveformKey,
    required Iterable<int> discardedIds,
    required this.reason,
  }) : discardedIds = Set.unmodifiable(discardedIds);

  /// Null when the chosen Authority row is going to be inserted later.
  final int? survivorId;
  final String survivorWaveformKey;
  final Set<int> discardedIds;
  final WaveformDuplicateSurvivorReason reason;
}

/// Picks one row from an already-identified duplicate group.
///
/// The selector does not decide whether rows are duplicates. Callers supply a
/// conflict group and explicitly mark Authority or content-preferred rows.
class WaveformDuplicateSurvivorSelector {
  const WaveformDuplicateSurvivorSelector();

  WaveformDuplicateSurvivorSelection select(
    WaveformDuplicateSurvivorSelectionRequest request,
  ) {
    final highestPriority = request.candidates
        .map((candidate) => candidate.priority)
        .reduce(_higherPriority);
    final preferredCandidates = request.candidates
      .where((candidate) => candidate.priority == highestPriority)
      .toList(growable: false)..sort(_compareWithinPriority);
    final survivor = preferredCandidates.first;
    final survivorId = survivor.waveform.id > 0 ? survivor.waveform.id : null;

    return WaveformDuplicateSurvivorSelection(
      survivorId: survivorId,
      survivorWaveformKey: survivor.waveform.waveformKey.trim(),
      discardedIds: request.candidates
          .where((candidate) => candidate != survivor)
          .map((candidate) => candidate.waveform.id)
          .where((id) => id > 0),
      reason: switch (highestPriority) {
        WaveformDuplicateCandidatePriority.authorityConfirmedOfficial =>
          WaveformDuplicateSurvivorReason.authorityConfirmedOfficial,
        WaveformDuplicateCandidatePriority.preferred =>
          WaveformDuplicateSurvivorReason.preferred,
        WaveformDuplicateCandidatePriority.normal =>
          WaveformDuplicateSurvivorReason.latestUpdatedAtThenLargestId,
      },
    );
  }

  WaveformDuplicateCandidatePriority _higherPriority(
    WaveformDuplicateCandidatePriority left,
    WaveformDuplicateCandidatePriority right,
  ) => _priorityValue(left) >= _priorityValue(right) ? left : right;

  int _priorityValue(WaveformDuplicateCandidatePriority priority) =>
      switch (priority) {
        WaveformDuplicateCandidatePriority.authorityConfirmedOfficial => 3,
        WaveformDuplicateCandidatePriority.preferred => 2,
        WaveformDuplicateCandidatePriority.normal => 1,
      };

  int _compareWithinPriority(
    WaveformDuplicateCandidate left,
    WaveformDuplicateCandidate right,
  ) {
    final leftUpdated = left.waveform.updatedAt;
    final rightUpdated = right.waveform.updatedAt;
    final timestampComparison = switch ((leftUpdated, rightUpdated)) {
      (final DateTime left, final DateTime right) => right.compareTo(left),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    };
    if (timestampComparison != 0) return timestampComparison;
    return right.waveform.id.compareTo(left.waveform.id);
  }
}
