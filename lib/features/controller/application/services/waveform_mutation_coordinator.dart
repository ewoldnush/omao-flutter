import 'dart:async';

import '../../domain/models/favorite_slot_configuration_commit.dart';
import '../../domain/repositories/controller_repository.dart';

/// Publishes the committed controller configuration read-refresh revision used
/// by read providers. Publication happens only after the repository transaction has
/// succeeded.
typedef WaveformMutationReadRefreshPublisher = FutureOr<int> Function();

sealed class WaveformMutationOutcome {
  const WaveformMutationOutcome();
}

class WaveformMutationSucceeded extends WaveformMutationOutcome {
  const WaveformMutationSucceeded({
    required this.commitResult,
    this.readRefreshRevision,
  });

  final FavoriteSlotConfigurationCommitResult commitResult;

  /// Null when the transaction made no configuration change, so no provider
  /// reload was required.
  final int? readRefreshRevision;
}

/// The database commit succeeded, but refreshing in-memory readers failed.
/// Callers must reload reads rather than retrying the mutation as if it had
/// not committed.
class WaveformMutationCommittedButUnpublished extends WaveformMutationOutcome {
  WaveformMutationCommittedButUnpublished({
    required this.commitResult,
    required this.error,
    required this.stackTrace,
  });

  final FavoriteSlotConfigurationCommitResult commitResult;
  final Object error;
  final StackTrace stackTrace;
}

class WaveformMutationFailed extends WaveformMutationOutcome {
  WaveformMutationFailed({required this.error, required this.stackTrace});

  final Object error;
  final StackTrace stackTrace;
}

/// Application boundary for UI-initiated controller configuration mutations.
///
/// Playback registry/lease checks will be added here later. Until then this
/// coordinator owns only the repository commit and post-commit read-refresh
/// publication boundary; it deliberately does not infer playback state.
class WaveformMutationCoordinator {
  const WaveformMutationCoordinator({
    required ControllerRepository repository,
    required WaveformMutationReadRefreshPublisher publishReadRefresh,
  }) : _repository = repository,
       _publishReadRefresh = publishReadRefresh;

  final ControllerRepository _repository;
  final WaveformMutationReadRefreshPublisher _publishReadRefresh;

  Future<WaveformMutationOutcome> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    final FavoriteSlotConfigurationCommitResult commitResult;
    try {
      commitResult = await _repository.commitFavoriteSlotConfiguration(request);
    } catch (error, stackTrace) {
      return WaveformMutationFailed(error: error, stackTrace: stackTrace);
    }

    if (commitResult.changedChannels.isEmpty) {
      return WaveformMutationSucceeded(commitResult: commitResult);
    }

    try {
      final readRefreshRevision = await _publishReadRefresh();
      return WaveformMutationSucceeded(
        commitResult: commitResult,
        readRefreshRevision: readRefreshRevision,
      );
    } catch (error, stackTrace) {
      return WaveformMutationCommittedButUnpublished(
        commitResult: commitResult,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
