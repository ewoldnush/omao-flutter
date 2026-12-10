import '../../core/platform/unity_host_protocol.dart';
import '../../core/platform/unity_message.dart';

/// Why the latest projection changed or was explicitly requested.
enum UnityAvailabilityReason {
  entry, readiness, playback, ordinaryPlayback, gate, forcedClose, resync, exit,
}

final class UnityAvailabilitySnapshot {
  const UnityAvailabilitySnapshot({
    required this.sessionGeneration, required this.visitToken,
    required this.playbackGeneration, required this.availabilityRevision,
    required this.connected, required this.enabled, required this.gateGeneration,
    required this.canAcceptStart, required this.reason, required this.publishRequested,
  });

  final int sessionGeneration;
  final int visitToken;
  final int? playbackGeneration;
  final int availabilityRevision;
  final bool connected;
  final bool enabled;
  final int gateGeneration;
  final bool canAcceptStart;
  final UnityAvailabilityReason reason;
  final bool publishRequested;

  /// The Unity protocol remains the original two payloads. Closed state is
  /// relayed toggle first; enabled state is relayed connection first.
  List<UnityMessage> get messages {
    final state = UnityMessage(type: FlutterToUnityMessages.bluetoothState,
      data: {'connected': connected, 'deviceModel': null});
    final toggle = UnityMessage(type: FlutterToUnityMessages.bluetoothToggle,
      data: {'enabled': enabled});
    return List.unmodifiable(enabled ? [state, toggle] : [toggle, state]);
  }

  UnityHostStateEnvelope envelope({required int hostVisitToken,
      required int attemptId, required int closedSyncGeneration, bool resync = false}) =>
    UnityHostStateEnvelope(hostVisitToken: hostVisitToken,
      availabilityRevision: availabilityRevision, attemptId: attemptId,
      closedSyncGeneration: closedSyncGeneration, gateGeneration: gateGeneration,
      canAcceptStart: canAcceptStart, connected: connected, enabled: enabled,
      resync: resync);
}

/// Application-lifetime projection owner. E6 supplies the bounded send pump;
/// recording a snapshot does not imply that the host has accepted it.
final class UnityDeviceAvailabilityPublisher {
  UnityAvailabilitySnapshot? _latest;
  UnityAvailabilitySnapshot? _lastQueued;
  int _revision = 0;
  bool _publishPending = false;
  void Function()? _onChanged;

  UnityAvailabilitySnapshot? get latest => _latest;
  UnityAvailabilitySnapshot? get lastQueued => _lastQueued;
  bool get publishPending => _publishPending;

  void attachSendPump(void Function() onChanged) {
    if (_onChanged != null) throw StateError('A send pump is already attached');
    _onChanged = onChanged;
  }

  void record({required int sessionGeneration, required int visitToken,
      required int? playbackGeneration, required bool connected,
      required bool enabled, required int gateGeneration,
      required bool canAcceptStart, required UnityAvailabilityReason reason,
      bool requestPublish = true, bool force = false}) {
    if (enabled && !connected || canAcceptStart && !connected) {
      throw StateError('Availability cannot open without a ready device');
    }
    final previous = _latest;
    final changed = previous == null || previous.sessionGeneration != sessionGeneration ||
      previous.visitToken != visitToken || previous.playbackGeneration != playbackGeneration ||
      previous.connected != connected || previous.enabled != enabled ||
      previous.gateGeneration != gateGeneration || previous.canAcceptStart != canAcceptStart;
    if (!changed && !force) return;
    _publishPending = _publishPending || requestPublish;
    _latest = UnityAvailabilitySnapshot(sessionGeneration: sessionGeneration,
      visitToken: visitToken, playbackGeneration: playbackGeneration,
      availabilityRevision: ++_revision, connected: connected, enabled: enabled,
      gateGeneration: gateGeneration, canAcceptStart: canAcceptStart,
      reason: reason, publishRequested: requestPublish);
    _onChanged?.call();
  }

  /// E6 calls this only after a matching queued receipt, never on Future success alone.
  bool markQueued(UnityAvailabilitySnapshot snapshot, UnityHostStateEnvelope envelope,
      UnityHostSubmissionResult result) {
    if (result.status != UnityHostSubmissionStatus.queued ||
        result.availabilityRevision != snapshot.availabilityRevision ||
        envelope.availabilityRevision != snapshot.availabilityRevision ||
        result.hostVisitToken != envelope.hostVisitToken || result.attemptId != envelope.attemptId ||
        _latest?.availabilityRevision != snapshot.availabilityRevision) return false;
    _lastQueued = snapshot;
    _publishPending = false;
    return true;
  }
}
