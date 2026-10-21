import 'dart:async';

import '../../domain/models/favorite_slot_configuration_commit.dart';
import '../../domain/models/waveform.dart';
import '../../domain/repositories/controller_repository.dart';
import 'waveform_playback_registry.dart';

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

/// The requested final slot layout would remove a waveform that is currently
/// being output. This is a non-persistent rejection: callers keep their draft
/// and may retry after playback stops.
class WaveformMutationBlocked extends WaveformMutationOutcome {
  WaveformMutationBlocked({
    required Iterable<WaveformPlaybackActivity> blockingActivities,
  }) : blockingActivities = List.unmodifiable(blockingActivities);

  final List<WaveformPlaybackActivity> blockingActivities;
}

sealed class CustomWaveformMutationOutcome {
  const CustomWaveformMutationOutcome();
}

class CustomWaveformMutationSucceeded extends CustomWaveformMutationOutcome {
  const CustomWaveformMutationSucceeded({
    required this.commitResult,
    required this.readRefreshRevision,
  });

  final CustomWaveformConfigurationCommitResult commitResult;
  int get waveformId => commitResult.waveformId;
  final int readRefreshRevision;
}

class CustomWaveformMutationBlocked extends CustomWaveformMutationOutcome {
  CustomWaveformMutationBlocked({
    required this.reason,
    required Iterable<WaveformPlaybackActivity> activities,
  }) : activities = List.unmodifiable(activities);

  final WaveformMutationLeaseDenial reason;
  final List<WaveformPlaybackActivity> activities;
}

class CustomWaveformMutationRejected extends CustomWaveformMutationOutcome {
  const CustomWaveformMutationRejected(this.reason);

  final CustomWaveformConfigurationRejection reason;
}

class CustomWaveformMutationFailed extends CustomWaveformMutationOutcome {
  CustomWaveformMutationFailed({required this.error, required this.stackTrace});

  final Object error;
  final StackTrace stackTrace;
}

class CustomWaveformMutationCommittedButUnpublished
    extends CustomWaveformMutationOutcome {
  CustomWaveformMutationCommittedButUnpublished({
    required this.waveformId,
    required this.error,
    required this.stackTrace,
  });

  final int waveformId;
  final Object error;
  final StackTrace stackTrace;
}

/// Application boundary for UI-initiated controller configuration mutations.
///
/// Before a favorite-slot commit, this coordinator verifies that each concrete
/// active playback record remains referenced by the final plan for the channel
/// being changed. It does not acquire a mutation lease: changing a slot layout
/// is allowed while playback continues, as long as the playing waveform stays
/// available in that channel.
class WaveformMutationCoordinator {
  const WaveformMutationCoordinator({
    required ControllerRepository repository,
    required WaveformPlaybackRegistry playbackRegistry,
    required WaveformMutationReadRefreshPublisher publishReadRefresh,
  }) : _repository = repository,
       _playbackRegistry = playbackRegistry,
       _publishReadRefresh = publishReadRefresh;

  final ControllerRepository _repository;
  final WaveformPlaybackRegistry _playbackRegistry;
  final WaveformMutationReadRefreshPublisher _publishReadRefresh;

  Future<WaveformMutationOutcome> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    final List<WaveformPlaybackActivity> blockingActivities;
    try {
      blockingActivities = await _findRemovedActiveWaveforms(request);
    } catch (error, stackTrace) {
      return WaveformMutationFailed(error: error, stackTrace: stackTrace);
    }
    if (blockingActivities.isNotEmpty) {
      return WaveformMutationBlocked(blockingActivities: blockingActivities);
    }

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

  /// Commits a custom waveform behind a playback mutation lease.
  ///
  Future<CustomWaveformMutationOutcome> commitCustomWaveform(
    Waveform waveform,
  ) => _commitCustom(
    waveform: waveform,
    write: () => _repository.commitCustomWaveformConfiguration(waveform),
  );

  Future<CustomWaveformMutationOutcome> deleteCustomWaveform(
    Waveform waveform,
  ) => _commitCustom(
    waveform: waveform,
    write: () => _repository.deleteCustomWaveformConfiguration(waveform),
  );

  Future<CustomWaveformMutationOutcome> _commitCustom({
    required Waveform waveform,
    required Future<CustomWaveformConfigurationCommitResult> Function() write,
  }) async {
    WaveformMutationLease? lease;
    if (waveform.id > 0) {
      final acquisition = _playbackRegistry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
      ]);
      if (acquisition is WaveformMutationLeaseDenied) {
        return CustomWaveformMutationBlocked(
          reason: acquisition.reason,
          activities: acquisition.blockingActivities,
        );
      }
      lease = (acquisition as WaveformMutationLeaseGranted).lease;
    }

    try {
      final commitResult = await write();
      try {
        return CustomWaveformMutationSucceeded(
          commitResult: commitResult,
          readRefreshRevision: await _publishReadRefresh(),
        );
      } catch (error, stackTrace) {
        return CustomWaveformMutationCommittedButUnpublished(
          waveformId: commitResult.waveformId,
          error: error,
          stackTrace: stackTrace,
        );
      }
    } on CustomWaveformConfigurationRejected catch (rejection) {
      return CustomWaveformMutationRejected(rejection.reason);
    } catch (error, stackTrace) {
      return CustomWaveformMutationFailed(error: error, stackTrace: stackTrace);
    } finally {
      lease?.release();
    }
  }

  Future<List<WaveformPlaybackActivity>> _findRemovedActiveWaveforms(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    final candidates = _playbackRegistry.activities
        .where(
          (activity) =>
              activity.isActuallyOutputting &&
              activity.identity != null &&
              request.plansByChannel.containsKey(activity.channel),
        )
        .toList(growable: false);
    if (candidates.isEmpty) return const [];

    // Favorite-slot plans intentionally reference database ids. A producer
    // that has only a stable key therefore needs one read-side resolution
    // before its activity can be compared with the final plan.
    final needsKeyResolution = candidates.any(
      (activity) => activity.identity!.waveformId == null,
    );
    final waveformsByKey = <String, int>{};
    final ambiguousKeys = <String>{};
    if (needsKeyResolution) {
      for (final waveform in await _repository.getAllWaveforms()) {
        final key = waveform.waveformKey.trim();
        if (key.isEmpty) continue;
        if (waveformsByKey.containsKey(key)) {
          ambiguousKeys.add(key);
        } else {
          waveformsByKey[key] = waveform.id;
        }
      }
    }

    return candidates
        .where((activity) {
          final identity = activity.identity!;
          var waveformId = identity.waveformId;
          final waveformKey = identity.waveformKey;
          if (waveformId == null &&
              waveformKey != null &&
              !ambiguousKeys.contains(waveformKey)) {
            waveformId = waveformsByKey[waveformKey];
          }

          // A concrete active key which cannot be resolved cannot be proven to
          // remain referenced. Block conservatively until playback stops.
          if (waveformId == null) return true;
          final plan = request.plansByChannel[activity.channel]!;
          return !plan.slots.any((slot) => slot.waveformId == waveformId);
        })
        .toList(growable: false);
  }
}
