import 'package:flutter/foundation.dart';

import '../../domain/models/waveform.dart';

/// The subsystem that is producing a controller waveform.
///
/// A source can have one activity per channel, allowing the controller preset
/// player to output swing and vibration simultaneously.
enum WaveformPlaybackSource { controllerPreset, resonance }

/// Stable identity of a waveform that is being played or mutated.
///
/// Callers should provide both fields whenever both are known. That lets the
/// registry protect a mutation requested by database id from a player which
/// currently only holds the stable waveform key (and vice versa).
@immutable
class WaveformPlaybackIdentity {
  WaveformPlaybackIdentity({
    this.waveformId,
    String? waveformKey,
    this.logicalDeviceId,
    this.connectionSessionId,
  }) : waveformKey = waveformKey?.trim() {
    if (waveformId == null &&
        (this.waveformKey == null || this.waveformKey!.isEmpty)) {
      throw ArgumentError(
        'A waveform identity requires an id or a non-empty key',
      );
    }
    if (waveformId != null && waveformId! <= 0) {
      throw ArgumentError.value(waveformId, 'waveformId', 'must be positive');
    }
  }

  final int? waveformId;
  final String? waveformKey;
  final String? logicalDeviceId;
  final int? connectionSessionId;

  bool overlaps(WaveformPlaybackIdentity other) {
    if (logicalDeviceId != null &&
        connectionSessionId != null &&
        other.logicalDeviceId != null &&
        other.connectionSessionId != null &&
        (logicalDeviceId != other.logicalDeviceId ||
            connectionSessionId != other.connectionSessionId)) {
      return false;
    }
    return (waveformId != null && waveformId == other.waveformId) ||
        (waveformKey != null && waveformKey == other.waveformKey);
  }

  @override
  bool operator ==(Object other) =>
      other is WaveformPlaybackIdentity &&
      waveformId == other.waveformId &&
      waveformKey == other.waveformKey;

  @override
  int get hashCode => Object.hash(waveformId, waveformKey);
}

/// A playback fact reported by a concrete output producer.
@immutable
class WaveformPlaybackActivity {
  WaveformPlaybackActivity({
    required this.source,
    required this.channel,
    required this.outputActive,
    required this.intensity,
    this.identity,
  }) {
    if (intensity < 0 || intensity > 100) {
      throw ArgumentError.value(intensity, 'intensity', 'must be in 0..100');
    }
  }

  final WaveformPlaybackSource source;
  final WaveformChannel channel;
  final WaveformPlaybackIdentity? identity;
  final bool outputActive;
  final int intensity;

  /// A selected waveform at zero strength is not physically outputting and
  /// therefore must not lock user edits.
  bool get isActuallyOutputting => outputActive && intensity > 0;
}

enum WaveformMutationLeaseDenial {
  playbackActive,
  mutationInProgress,
  disposed,
}

sealed class WaveformMutationLeaseAcquisition {
  const WaveformMutationLeaseAcquisition();
}

class WaveformMutationLeaseGranted extends WaveformMutationLeaseAcquisition {
  const WaveformMutationLeaseGranted(this.lease);

  final WaveformMutationLease lease;
}

class WaveformMutationLeaseDenied extends WaveformMutationLeaseAcquisition {
  WaveformMutationLeaseDenied({
    required this.reason,
    Iterable<WaveformPlaybackActivity> blockingActivities = const [],
  }) : blockingActivities = List.unmodifiable(blockingActivities);

  final WaveformMutationLeaseDenial reason;
  final List<WaveformPlaybackActivity> blockingActivities;
}

/// Idempotently releases a short mutation lock obtained from the registry.
class WaveformMutationLease {
  WaveformMutationLease._(
    this._registry,
    this._id,
    Iterable<WaveformPlaybackIdentity> targets,
  ) : targets = Set.unmodifiable(targets);

  final WaveformPlaybackRegistry _registry;
  final int _id;
  final Set<WaveformPlaybackIdentity> targets;

  bool get isActive => _registry._hasLease(_id);

  void release() => _registry._releaseLease(_id);
}

/// Process-local source of truth for actual waveform output activity.
///
/// It deliberately has no database or UI dependency. Database serialisation
/// remains the Repository/write-coordinator responsibility; this service only
/// prevents a playback start racing a user mutation of the same waveform.
class WaveformPlaybackRegistry extends ChangeNotifier {
  final Map<_PlaybackActivityKey, WaveformPlaybackActivity> _activities = {};
  final Map<int, Set<WaveformPlaybackIdentity>> _leases = {};
  var _nextLeaseId = 0;
  var _disposed = false;

  List<WaveformPlaybackActivity> get activities {
    final entries =
        _activities.entries.toList()..sort((left, right) {
          final source = left.key.source.index.compareTo(
            right.key.source.index,
          );
          return source != 0
              ? source
              : left.key.channel.index.compareTo(right.key.channel.index);
        });
    return List.unmodifiable(
      entries.map<WaveformPlaybackActivity>((entry) => entry.value),
    );
  }

  /// Whether [identity] is currently being physically output by any source.
  ///
  /// This is the read-only query used for immediate UI feedback. Persistent
  /// mutations must still perform their own final check immediately before
  /// writing, because activity can change after this result is read.
  bool isActuallyOutputting(WaveformPlaybackIdentity identity) {
    return _activities.values.any(
      (activity) =>
          activity.isActuallyOutputting &&
          activity.identity != null &&
          activity.identity!.overlaps(identity),
    );
  }

  /// Registers or updates a source/channel activity.
  ///
  /// Returns false when a matching mutation lease is active. In that case the
  /// previously reported activity, if any, remains unchanged.
  bool tryRegister(WaveformPlaybackActivity activity) {
    if (_disposed ||
        (activity.isActuallyOutputting &&
            _conflictsWithLease(activity.identity))) {
      return false;
    }
    _activities[_PlaybackActivityKey(
          activity.source,
          activity.channel,
          activity.identity,
        )] =
        activity;
    notifyListeners();
    return true;
  }

  void stop({
    required WaveformPlaybackSource source,
    required WaveformChannel channel,
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (_disposed) return;
    final keys = _activities.keys
        .where(
          (key) =>
              key.source == source &&
              key.channel == channel &&
              (logicalDeviceId == null ||
                  key.identity?.logicalDeviceId == logicalDeviceId) &&
              (connectionSessionId == null ||
                  key.identity?.connectionSessionId == connectionSessionId),
        )
        .toList(growable: false);
    if (keys.isEmpty) return;
    for (final key in keys) {
      _activities.remove(key);
    }
    notifyListeners();
  }

  void clearSource(
    WaveformPlaybackSource source, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (_disposed) return;
    final removed = _activities.keys
        .where(
          (key) =>
              key.source == source &&
              (logicalDeviceId == null ||
                  key.identity?.logicalDeviceId == logicalDeviceId) &&
              (connectionSessionId == null ||
                  key.identity?.connectionSessionId == connectionSessionId),
        )
        .toList(growable: false);
    if (removed.isEmpty) return;
    for (final key in removed) {
      _activities.remove(key);
    }
    notifyListeners();
  }

  WaveformMutationLeaseAcquisition tryAcquireMutationLease(
    Iterable<WaveformPlaybackIdentity> targets,
  ) {
    final targetSet = Set<WaveformPlaybackIdentity>.of(targets);
    if (_disposed) {
      return WaveformMutationLeaseDenied(
        reason: WaveformMutationLeaseDenial.disposed,
      );
    }

    final active = _activities.values
        .where(
          (activity) =>
              activity.isActuallyOutputting &&
              activity.identity != null &&
              targetSet.any(activity.identity!.overlaps),
        )
        .toList(growable: false);
    if (active.isNotEmpty) {
      return WaveformMutationLeaseDenied(
        reason: WaveformMutationLeaseDenial.playbackActive,
        blockingActivities: active,
      );
    }

    if (_leases.values.any(
      (leaseTargets) =>
          targetSet.any((target) => leaseTargets.any(target.overlaps)),
    )) {
      return WaveformMutationLeaseDenied(
        reason: WaveformMutationLeaseDenial.mutationInProgress,
      );
    }

    final id = ++_nextLeaseId;
    _leases[id] = targetSet;
    return WaveformMutationLeaseGranted(
      WaveformMutationLease._(this, id, targetSet),
    );
  }

  bool _conflictsWithLease(WaveformPlaybackIdentity? identity) {
    if (identity == null) return false;
    return _leases.values.any((targets) => targets.any(identity.overlaps));
  }

  bool _hasLease(int id) => !_disposed && _leases.containsKey(id);

  void _releaseLease(int id) {
    if (_leases.remove(id) != null && !_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _activities.clear();
    _leases.clear();
    super.dispose();
  }
}

@immutable
class _PlaybackActivityKey {
  const _PlaybackActivityKey(this.source, this.channel, this.identity);

  final WaveformPlaybackSource source;
  final WaveformChannel channel;
  final WaveformPlaybackIdentity? identity;

  @override
  bool operator ==(Object other) =>
      other is _PlaybackActivityKey &&
      source == other.source &&
      channel == other.channel &&
      identity?.logicalDeviceId == other.identity?.logicalDeviceId &&
      identity?.connectionSessionId == other.identity?.connectionSessionId;

  @override
  int get hashCode => Object.hash(
    source,
    channel,
    identity?.logicalDeviceId,
    identity?.connectionSessionId,
  );
}
