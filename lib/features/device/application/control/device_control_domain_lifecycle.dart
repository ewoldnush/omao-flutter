import 'dart:async';

import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import 'device_control_domain.dart';
import 'device_signal_control_registry.dart';

/// Application bridge from Registry-owned Router target facts to independent
/// device-control domains.
///
/// This class deliberately has no Riverpod or UI dependency. A provider owns
/// one instance for the application session; tests can compose it directly.
class DeviceControlDomainLifecycle {
  DeviceControlDomainLifecycle({
    required Stream<BleOutputTargetLifecycleEvent> targetLifecycle,
    required Iterable<BleDeviceOutputTarget> Function() readyTargetsSnapshot,
    required DeviceSignalControlRegistry controlRegistry,
    required DeviceControlDomain Function(DeviceSignalControlTarget target)
    createDomain,
  }) : _targetLifecycle = targetLifecycle,
       _readyTargetsSnapshot = readyTargetsSnapshot,
       _controlRegistry = controlRegistry,
       _createDomain = createDomain;

  final Stream<BleOutputTargetLifecycleEvent> _targetLifecycle;
  final Iterable<BleDeviceOutputTarget> Function() _readyTargetsSnapshot;
  final DeviceSignalControlRegistry _controlRegistry;
  final DeviceControlDomain Function(DeviceSignalControlTarget target)
  _createDomain;
  final Map<String, DeviceControlDomain> _domains = {};

  StreamSubscription<BleOutputTargetLifecycleEvent>? _subscription;
  bool _sessionOutputEnabled = false;
  int? _sessionGeneration;
  bool _disposed = false;

  void start() {
    if (_disposed) throw StateError('DeviceControlDomainLifecycle is disposed');
    if (_subscription != null) return;
    _subscription = _targetLifecycle.listen(_onTargetLifecycle);
    // Subscribe before reconciling: an invalidation that races this initial
    // snapshot is then observed in order and cannot leave a phantom domain.
    for (final target in _readyTargetsSnapshot()) {
      _registerReadyTarget(target);
    }
  }

  /// Opens output gates for domains that are already known, without acquiring
  /// a lease or replaying intensity.
  void activateSessionOutput({required int sessionGeneration}) {
    if (_disposed) return;
    _sessionOutputEnabled = true;
    _sessionGeneration = sessionGeneration;
    for (final domain in _domains.values) {
      domain.activateSessionOutput(sessionGeneration: sessionGeneration);
    }
  }

  /// Closes all producer/lease gates while retaining no stale domain for a
  /// future account session.
  Future<void> terminateSessionOutput() async {
    _sessionOutputEnabled = false;
    _sessionGeneration = null;
    final domains = _domains.values.toList(growable: false);
    _domains.clear();
    await Future.wait(domains.map((domain) => domain.terminateSessionOutput()));
    for (final domain in domains) {
      await _controlRegistry.removeTarget(domain.target);
    }
  }

  DeviceControlDomain? domainOf(DeviceSignalControlTarget target) =>
      _domains[target.key];

  void _onTargetLifecycle(BleOutputTargetLifecycleEvent event) {
    if (_disposed) return;
    switch (event) {
      case BleOutputTargetReady(:final target):
        _registerReadyTarget(target);
      case BleOutputTargetInvalidated(:final target, :final reason):
        _invalidateTarget(target, reason);
    }
  }

  void _registerReadyTarget(target) {
    final controlTarget = DeviceSignalControlTarget(
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
    if (_domains.containsKey(controlTarget.key)) return;
    final domain = _createDomain(controlTarget);
    _domains[controlTarget.key] = domain;
    final generation = _sessionGeneration;
    if (_sessionOutputEnabled && generation != null) {
      domain.activateSessionOutput(sessionGeneration: generation);
    }
    _controlRegistry.registerDomain(
      domain: domain,
      isSessionOutputEnabled: () => _sessionOutputEnabled && !_disposed,
      isDeviceReady: () => _domains[controlTarget.key] == domain,
    );
  }

  void _invalidateTarget(target, BleOutputTargetInvalidationReason reason) {
    final controlTarget = DeviceSignalControlTarget(
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
    if (!_domains.containsKey(controlTarget.key)) return;
    unawaited(
      _controlRegistry.invalidateTarget(
        controlTarget,
        reason: switch (reason) {
          BleOutputTargetInvalidationReason.disconnected =>
            ControlRevocationReason.disconnected,
          BleOutputTargetInvalidationReason.degraded =>
            ControlRevocationReason.degraded,
          BleOutputTargetInvalidationReason.replaced =>
            ControlRevocationReason.sessionReplaced,
          BleOutputTargetInvalidationReason.terminated =>
            ControlRevocationReason.sessionTerminated,
        },
      ),
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription?.cancel();
    await terminateSessionOutput();
  }
}
