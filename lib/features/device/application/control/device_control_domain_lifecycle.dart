import 'dart:async';

import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import 'device_control_domain.dart';
import 'device_output_mode.dart';
import 'device_output_participant_registry.dart';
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
    DeviceOutputParticipantRegistry? participantRegistry,
    required DeviceControlDomain Function(DeviceSignalControlTarget target)
    createDomain,
  }) : _targetLifecycle = targetLifecycle,
       _readyTargetsSnapshot = readyTargetsSnapshot,
       _controlRegistry = controlRegistry,
       _participantRegistry =
           participantRegistry ?? DeviceOutputParticipantRegistry(),
       _ownsParticipantRegistry = participantRegistry == null,
       _createDomain = createDomain;

  final Stream<BleOutputTargetLifecycleEvent> _targetLifecycle;
  final Iterable<BleDeviceOutputTarget> Function() _readyTargetsSnapshot;
  final DeviceSignalControlRegistry _controlRegistry;
  final DeviceOutputParticipantRegistry _participantRegistry;
  final bool _ownsParticipantRegistry;
  final DeviceControlDomain Function(DeviceSignalControlTarget target)
  _createDomain;
  final Map<String, DeviceControlDomain> _domains = {};
  final Map<String, StreamSubscription<DeviceControlState>>
  _participantControlSubscriptions = {};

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
      await _participantControlSubscriptions
          .remove(domain.target.key)
          ?.cancel();
      _participantRegistry.detachTarget(domain.target);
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
    _participantRegistry.attachTarget(
      controlTarget,
      outputPort: domain.outputPort,
    );
    final generation = _sessionGeneration;
    if (_sessionOutputEnabled && generation != null) {
      domain.activateSessionOutput(sessionGeneration: generation);
    }
    _controlRegistry.registerDomain(
      domain: domain,
      isSessionOutputEnabled: () => _sessionOutputEnabled && !_disposed,
      isDeviceReady: () => _domains[controlTarget.key] == domain,
    );
    _participantControlSubscriptions[controlTarget.key] = _controlRegistry
        .watch(controlTarget)
        .listen((state) {
          final source = switch (state.effectiveMode) {
            SignalMode.preset => DeviceOutputParticipantSource.preset,
            SignalMode.resonance => DeviceOutputParticipantSource.resonance,
            SignalMode.story => DeviceOutputParticipantSource.story,
            SignalMode.off => null,
          };
          if (state.status == DeviceControlStatus.granted && source != null) {
            _participantRegistry.grantTarget(controlTarget, source);
          } else if (state.status != DeviceControlStatus.granted) {
            _participantRegistry.revokeTarget(controlTarget);
          }
        });
  }

  void _invalidateTarget(target, BleOutputTargetInvalidationReason reason) {
    final controlTarget = DeviceSignalControlTarget(
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
    if (!_domains.containsKey(controlTarget.key)) return;
    unawaited(
      _participantControlSubscriptions.remove(controlTarget.key)?.cancel(),
    );
    _participantRegistry.detachTarget(controlTarget);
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
    if (_ownsParticipantRegistry) _participantRegistry.dispose();
  }
}
