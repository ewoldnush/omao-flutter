import 'ble_device_output_router.dart';
import 'models/ble_signal.dart';
import 'models/device_signal.dart';

/// Output boundary used by [BleSignalArbitrator].
///
/// Arbitration chooses one authorized signal source; a dispatcher is only
/// responsible for delivering that already-authorized signal to explicit
/// device targets.
abstract interface class BleSignalOutputDispatcher {
  bool get isReady;
  bool get hasActiveLink;
  bool get isRunning;
  bool get isProfileAware;

  void activateSessionOutput({int? sessionGeneration});
  Future<bool> terminateSessionOutput();
  void start();
  void stop();
  bool updateSignal(BleSignal signal);
  bool updateDeviceSignal(DeviceSignal signal, {required SignalSource source});
  bool isReadyFor(BleDeviceOutputTarget target);
  bool updateDeviceSignalForTarget(
    BleDeviceOutputTarget target,
    DeviceSignal signal, {
    required SignalSource source,
  });
  Future<bool> stopAndSendSafetyStopForTarget(BleDeviceOutputTarget target);
  Future<bool> stopAndSendSafetyStop();
}

/// Shared Router-backed output endpoint for the production arbitrator.
///
/// Targets are intentionally explicit. It never discovers devices or falls
/// back to another ready Entry when the selected target set is empty.
class BleRouterSignalOutputDispatcher implements BleSignalOutputDispatcher {
  BleRouterSignalOutputDispatcher(
    this._router, {
    Iterable<BleDeviceOutputTarget> testFallbackTargets =
        const <BleDeviceOutputTarget>[],
  }) : _testFallbackTargets = testFallbackTargets.toSet(),
       _targets = testFallbackTargets.toSet();

  final BleDeviceOutputRouter _router;
  final Set<BleDeviceOutputTarget> _testFallbackTargets;
  Set<BleDeviceOutputTarget> _targets;
  bool _sessionOutputEnabled = false;
  DeviceSignal? _lastSignal;

  Set<BleDeviceOutputTarget> get targets => Set.unmodifiable(_targets);

  /// Latest logical signal accepted for the current explicit target set.
  ///
  /// Exposed read-only for diagnostics and fixture assertions; it does not
  /// identify or expose any per-device sender.
  DeviceSignal? get lastSignal => _lastSignal;

  void replaceTargets(Iterable<BleDeviceOutputTarget> targets) {
    final explicitTargets = targets.toSet();
    final hasReadyExplicitTarget = explicitTargets.any(
      (target) =>
          _router.availabilityOf(target) == DeviceOutputAvailability.ready,
    );
    final nextTargets =
        _testFallbackTargets.isNotEmpty &&
            (explicitTargets.isEmpty || !hasReadyExplicitTarget)
        ? _testFallbackTargets
        : explicitTargets;
    if (_targets.length != nextTargets.length ||
        !_targets.containsAll(nextTargets)) {
      _lastSignal = null;
    }
    _targets = nextTargets;
  }

  @override
  bool get isReady => _targets.any(
    (target) =>
        _router.availabilityOf(target) == DeviceOutputAvailability.ready,
  );

  @override
  bool isReadyFor(BleDeviceOutputTarget target) =>
      _router.availabilityOf(target) == DeviceOutputAvailability.ready;

  @override
  bool get hasActiveLink => isReady;

  @override
  bool get isRunning => _lastSignal != null;

  @override
  bool get isProfileAware => true;

  @override
  void activateSessionOutput({int? sessionGeneration}) {
    _sessionOutputEnabled = true;
  }

  @override
  Future<bool> terminateSessionOutput() async {
    _sessionOutputEnabled = false;
    return stopAndSendSafetyStop();
  }

  @override
  void start() {}

  @override
  void stop() {
    _lastSignal = null;
  }

  @override
  bool updateSignal(BleSignal signal) {
    return updateDeviceSignal(
      DeviceSignal(
        levels: <DeviceSignalOutput, int>{
          DeviceSignalOutput.swing: signal.swing,
          DeviceSignalOutput.vibration: signal.vibration,
        },
        durationMs: signal.durationMs,
        delayMs: signal.delayMs,
      ),
      source: signal.source,
    );
  }

  @override
  bool updateDeviceSignal(DeviceSignal signal, {required SignalSource source}) {
    if (!_sessionOutputEnabled) return false;
    final result = _router.submitAll(_targets, source: source, signal: signal);
    if (result.hasAcceptedTarget) _lastSignal = signal;
    return result.hasAcceptedTarget;
  }

  @override
  bool updateDeviceSignalForTarget(
    BleDeviceOutputTarget target,
    DeviceSignal signal, {
    required SignalSource source,
  }) {
    if (!_sessionOutputEnabled || !isReadyFor(target)) return false;
    if (!_router.submit(target, source: source, signal: signal)) return false;
    _lastSignal = signal;
    return true;
  }

  @override
  Future<bool> stopAndSendSafetyStopForTarget(
    BleDeviceOutputTarget target,
  ) async {
    if (!isReadyFor(target)) return true;
    _lastSignal = null;
    return _router.stop(target);
  }

  @override
  Future<bool> stopAndSendSafetyStop() async {
    final targets = _targets;
    stop();
    if (targets.isEmpty) return true;
    final result = await _router.stopAll(targets);
    return result.allAccepted;
  }
}
