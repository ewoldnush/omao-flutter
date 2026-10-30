import 'ble_connection_manager.dart';
import 'ble_device_discovery_service.dart';

/// Performs authorized recovery attempts for one profile-aware connection.
///
/// This coordinator owns only the lifetime of an in-memory connection request.
/// It does not scan, connect, inspect GATT, or decide whether a profile is
/// compatible. Its caller supplies [attemptRecovery], which receives the
/// retained discovery context as an expected-candidate key, must scan or
/// otherwise locate a valid current candidate, then create a new session and
/// return whether it reached a ready, confirmed state.
class BleConnectionRecoveryCoordinator {
  BleConnectionRecoveryCoordinator({
    required BleRecoveryAttempt attemptRecovery,
    List<Duration> retryDelays = const <Duration>[
      Duration(seconds: 1),
      Duration(seconds: 2),
    ],
    BleRecoveryDelay? wait,
  }) : _attemptRecovery = attemptRecovery,
       _retryDelays = List<Duration>.unmodifiable(retryDelays),
       _wait = wait ?? _defaultWait;

  final BleRecoveryAttempt _attemptRecovery;
  final List<Duration> _retryDelays;
  final BleRecoveryDelay _wait;

  _RecoveryRequest? _request;
  Future<bool>? _recoveryInFlight;
  var _generation = 0;

  bool get hasActiveRequest => _request != null;

  /// Whether the retained request authorizes a new physical connection after
  /// link loss. A request with [BleReconnectPolicy.none] is retained only for
  /// the current successful connection; it must not keep a disconnected
  /// Registry entry or Profile slot alive.
  bool get hasRecoveryAuthorization =>
      _request?.request.reconnectPolicy ==
      BleReconnectPolicy.whileRequestIsActive;
  BleConnectionRequest? get activeRequest => _request?.request;
  BleDiscoveredDevice? get activeDevice => _request?.device;

  /// Replaces any previous in-memory request with a newly confirmed device.
  ///
  /// Replacing a request invalidates a running recovery operation. The old
  /// native/session attempt cannot necessarily be interrupted here, but its
  /// late result will never be accepted by this coordinator.
  void activate({
    required BleDiscoveredDevice device,
    required BleConnectionRequest request,
  }) {
    _generation++;
    _request = _RecoveryRequest(device: device, request: request);
    _recoveryInFlight = null;
  }

  /// Invalidates the current request and rejects all late recovery results.
  void revokeRequest() {
    _generation++;
    _request = null;
    _recoveryInFlight = null;
  }

  /// Returns [true] when an existing ready session needs no recovery.
  ///
  /// When the active request does not permit automatic recovery, or when it
  /// has been revoked, no attempt callback is invoked.
  Future<bool> ensureReady({required bool isReady}) {
    if (isReady) return Future<bool>.value(true);

    final request = _request;
    if (request == null ||
        request.request.reconnectPolicy !=
            BleReconnectPolicy.whileRequestIsActive) {
      return Future<bool>.value(false);
    }

    final inFlight = _recoveryInFlight;
    if (inFlight != null) return inFlight;

    final generation = _generation;
    final recovery = _recover(request, generation);
    _recoveryInFlight = recovery;
    return recovery.whenComplete(() {
      if (identical(_recoveryInFlight, recovery)) {
        _recoveryInFlight = null;
      }
    });
  }

  Future<bool> _recover(_RecoveryRequest request, int generation) async {
    for (var attempt = 0; attempt <= _retryDelays.length; attempt++) {
      if (attempt > 0) {
        await _wait(_retryDelays[attempt - 1], attempt);
      }
      if (!_isCurrent(request, generation)) return false;

      final recovered = await _attemptRecoverySafely(request.device);
      if (!_isCurrent(request, generation)) return false;
      if (recovered) return true;
    }
    return false;
  }

  bool _isCurrent(_RecoveryRequest request, int generation) =>
      generation == _generation && identical(_request, request);

  Future<bool> _attemptRecoverySafely(BleDiscoveredDevice device) async {
    try {
      return await _attemptRecovery(device);
    } catch (_) {
      // A native/session recovery failure is equivalent to an unsuccessful
      // attempt. The caller may expose detailed diagnostics separately.
      return false;
    }
  }

  static Future<void> _defaultWait(Duration duration, int _) =>
      Future<void>.delayed(duration);
}

/// Establishes a new profile-confirmed session for [device].
typedef BleRecoveryAttempt = Future<bool> Function(BleDiscoveredDevice device);

/// Locates the current advertisement for a previously confirmed device.
///
/// Production managers receive this from [BleConnectionRegistry] so recovery
/// shares the Registry-owned discovery task with UI scanning.
typedef BleRecoveryCandidateLocator =
    Future<BleDiscoveredDevice?> Function(BleDiscoveredDevice expected);

/// Waits before the next recovery attempt. [attempt] starts at one.
typedef BleRecoveryDelay = Future<void> Function(Duration delay, int attempt);

class _RecoveryRequest {
  const _RecoveryRequest({required this.device, required this.request});

  final BleDiscoveredDevice device;
  final BleConnectionRequest request;
}
