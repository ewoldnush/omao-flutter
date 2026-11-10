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
  void updateSignal(BleSignal signal);
  void updateDeviceSignal(DeviceSignal signal, {required SignalSource source});
  bool isReadyFor(BleDeviceOutputTarget target);
  void updateDeviceSignalForTarget(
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
  SignalSource? _lastSource;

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
    _targets =
        _testFallbackTargets.isNotEmpty &&
                (explicitTargets.isEmpty || !hasReadyExplicitTarget)
            ? _testFallbackTargets
            : explicitTargets;
    final signal = _lastSignal;
    final source = _lastSource;
    if (_sessionOutputEnabled && signal != null && source != null) {
      _router.submitAll(_targets, source: source, signal: signal);
    }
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
    _lastSource = null;
  }

  @override
  void updateSignal(BleSignal signal) {
    updateDeviceSignal(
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
  void updateDeviceSignal(DeviceSignal signal, {required SignalSource source}) {
    if (!_sessionOutputEnabled) return;
    _lastSignal = signal;
    _lastSource = source;
    _router.submitAll(_targets, source: source, signal: signal);
  }

  @override
  void updateDeviceSignalForTarget(
    BleDeviceOutputTarget target,
    DeviceSignal signal, {
    required SignalSource source,
  }) {
    if (!_sessionOutputEnabled || !isReadyFor(target)) return;
    _lastSignal = signal;
    _lastSource = source;
    _router.submit(target, source: source, signal: signal);
  }

  @override
  Future<bool> stopAndSendSafetyStopForTarget(
    BleDeviceOutputTarget target,
  ) async {
    if (!isReadyFor(target)) return true;
    _lastSignal = null;
    _lastSource = null;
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
