/// Evidence captured by the native host when it accepted a Unity message.
final class UnityIngressEvidence {
  const UnityIngressEvidence({
    required this.hostVisitToken,
    required this.gateGeneration,
    required this.allowedAtIngress,
    required this.closedSyncGeneration,
    required this.relayedRevision,
  });

  final int hostVisitToken;
  final int? gateGeneration;
  final bool allowedAtIngress;
  final int? closedSyncGeneration;
  final int? relayedRevision;
}

/// Local authority for one host cycle. Native evidence never replaces local
/// readiness or extends the startup deadline.
final class UnityIngressGate {
  String? _entryOperationId;
  int? _startupDeadlineMs;
  int? _hostVisitToken;
  int _gateGeneration = 0;
  int? _closedSyncGeneration;
  int? _minimumRelayRevision;
  bool _canAcceptStart = false;

  int? get hostVisitToken => _hostVisitToken;
  int get gateGeneration => _gateGeneration;
  bool get canAcceptStart => _canAcceptStart;

  /// Invalidate evidence already captured by the native ingress boundary.
  void invalidate({required bool close}) {
    _gateGeneration++;
    if (close) _canAcceptStart = false;
  }

  void begin({required String entryOperationId, required int deadlineMs}) {
    _entryOperationId = entryOperationId;
    _startupDeadlineMs = deadlineMs;
    _hostVisitToken = null;
    _closedSyncGeneration = null;
    _minimumRelayRevision = null;
    _canAcceptStart = false;
    _gateGeneration++;
  }

  bool bindHost({
    required String entryOperationId,
    required int hostVisitToken,
    required int nowMs,
  }) {
    if (_entryOperationId != entryOperationId ||
        _startupDeadlineMs == null ||
        nowMs >= _startupDeadlineMs! ||
        (_hostVisitToken != null && _hostVisitToken != hostVisitToken)) {
      return false;
    }
    _hostVisitToken = hostVisitToken;
    return true;
  }

  void update({
    required bool canAcceptStart,
    required int closedSyncGeneration,
    required int minimumRelayRevision,
  }) {
    if (closedSyncGeneration < 0 ||
        minimumRelayRevision < 0 ||
        (_closedSyncGeneration != null &&
            closedSyncGeneration < _closedSyncGeneration!)) {
      throw ArgumentError('Invalid or stale close synchronization identity');
    }
    if (closedSyncGeneration == _closedSyncGeneration &&
        _minimumRelayRevision != null &&
        minimumRelayRevision < _minimumRelayRevision!) {
      throw ArgumentError('Relay revision cannot move backwards');
    }
    if (_canAcceptStart != canAcceptStart) _gateGeneration++;
    _canAcceptStart = canAcceptStart;
    _closedSyncGeneration = closedSyncGeneration;
    _minimumRelayRevision = minimumRelayRevision;
  }

  bool permits(UnityIngressEvidence? evidence) =>
      evidence != null &&
      _entryOperationId != null &&
      _hostVisitToken != null &&
      evidence.hostVisitToken == _hostVisitToken &&
      evidence.gateGeneration == _gateGeneration &&
      evidence.closedSyncGeneration == _closedSyncGeneration &&
      _minimumRelayRevision != null &&
      evidence.relayedRevision != null &&
      evidence.relayedRevision! >= _minimumRelayRevision! &&
      evidence.allowedAtIngress &&
      _canAcceptStart;

  /// Only the current close synchronization's completed relay can establish
  /// entry readiness; queued or unityReady alone are not equivalent.
  bool permitsClosedRelay({required int hostVisitToken,
      required int closedSyncGeneration, required int relayedRevision}) =>
      _entryOperationId != null && _hostVisitToken == hostVisitToken &&
      _closedSyncGeneration == closedSyncGeneration && _minimumRelayRevision != null &&
      relayedRevision >= _minimumRelayRevision! && _canAcceptStart;

  /// Stop messages do not require an open start gate, but still belong to the
  /// current host visit. This cannot identify messages delayed before ingress.
  bool permitsStop(UnityIngressEvidence? evidence) =>
      evidence != null &&
      _entryOperationId != null &&
      _hostVisitToken != null &&
      evidence.hostVisitToken == _hostVisitToken;

  void end(String entryOperationId) {
    if (_entryOperationId != entryOperationId) return;
    _entryOperationId = null;
    _hostVisitToken = null;
    _closedSyncGeneration = null;
    _minimumRelayRevision = null;
    _canAcceptStart = false;
    _gateGeneration++;
  }
}
