/// Result of submitting a MIO output intent to the standalone coordinator.
enum MioOutputSubmissionResult {
  accepted,
  noActiveTarget,
  staleTargetSession,
  invalidPreset,
  invalidStrength,
}

/// A target-scoped MIO single-motor control intent.
class MioControllerOutputIntent {
  const MioControllerOutputIntent({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.presetId,
    required this.strength,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final String presetId;
  final int strength;
}

/// A pure target/session coordinator for MIO output intent.
///
/// It deliberately has no BLE dependency. The future MIO Profile adapter can
/// consume [activeIntent] after this boundary has accepted and scoped it.
class MioSignalControlCoordinator {
  String? _logicalDeviceId;
  int? _connectionSessionId;
  MioControllerOutputIntent? _activeIntent;

  String? get logicalDeviceId => _logicalDeviceId;
  int? get connectionSessionId => _connectionSessionId;
  MioControllerOutputIntent? get activeIntent => _activeIntent;

  void bindTarget({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (_logicalDeviceId == logicalDeviceId &&
        _connectionSessionId == connectionSessionId) {
      return;
    }
    _logicalDeviceId = logicalDeviceId;
    _connectionSessionId = connectionSessionId;
    _activeIntent = null;
  }

  MioOutputSubmissionResult submit(MioControllerOutputIntent intent) {
    if (intent.presetId.trim().isEmpty) {
      return MioOutputSubmissionResult.invalidPreset;
    }
    if (intent.strength < 0 || intent.strength > 100) {
      return MioOutputSubmissionResult.invalidStrength;
    }
    if (_logicalDeviceId == null || _connectionSessionId == null) {
      return MioOutputSubmissionResult.noActiveTarget;
    }
    if (intent.logicalDeviceId != _logicalDeviceId ||
        intent.connectionSessionId != _connectionSessionId) {
      return MioOutputSubmissionResult.staleTargetSession;
    }
    _activeIntent = intent;
    return MioOutputSubmissionResult.accepted;
  }

  bool stopForTarget({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (logicalDeviceId != _logicalDeviceId ||
        connectionSessionId != _connectionSessionId) {
      return false;
    }
    _activeIntent = null;
    return true;
  }

  void clearTarget() {
    _logicalDeviceId = null;
    _connectionSessionId = null;
    _activeIntent = null;
  }
}

/// Standalone MIO output boundary.
///
/// This service currently validates and stores an accepted intent only. It is
/// intentionally not registered in the production Provider graph until the
/// MIO Profile and BLE command encoder are available.
class MioOutputService {
  MioOutputService({MioSignalControlCoordinator? coordinator})
    : coordinator = coordinator ?? MioSignalControlCoordinator();

  final MioSignalControlCoordinator coordinator;

  MioOutputSubmissionResult submitIntent(MioControllerOutputIntent intent) =>
      coordinator.submit(intent);

  void bindTarget({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) => coordinator.bindTarget(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
  );

  bool stopForTarget({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) => coordinator.stopForTarget(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
  );

  void clearTarget() => coordinator.clearTarget();
}
