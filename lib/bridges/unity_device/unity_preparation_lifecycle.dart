import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/device/application/control/device_control_actions.dart';
import '../../features/device/application/control/device_target_provider.dart';
import 'device_preparation_coordinator.dart';
import 'story_unity_device_bridge.dart';
import 'unity_device_bridge.dart';
import 'unity_device_observation.dart';
import 'unity_ready_installer.dart';
import 'unity_communication_coordinator.dart';

final class UnityPreparationFact {
  const UnityPreparationFact(this.observation, this.target);
  final UnityDeviceObservation observation;
  final DeviceTargetAvailability target;
}

/// Catalog and target facts are read together; absent capability is not guessed.
final unityPreparationFactsProvider = Provider<List<UnityPreparationFact>>((ref) {
  final observations = ref.watch(unityDeviceObservationsProvider);
  return List.unmodifiable(observations.map((observation) => UnityPreparationFact(
    observation, ref.watch(deviceTargetProvider(observation.logicalDeviceId)),
  )));
});

typedef _SessionKey = ({String logicalDeviceId, int connectionSessionId});
typedef UnityPreparationGranted = void Function(DevicePreparationIdentity identity,
    DeviceOutputGrant grant, UnityDeviceObservation observation);
typedef UnityOwnIdleClassifier = bool Function(DeviceOutputGrant grant, DeviceOutputControlState state);

/// C5a must provide an evidence-backed classifier before production activation.
final unityOwnIdleClassifierProvider = Provider<UnityOwnIdleClassifier?>((ref) => null);

final class _TrackedPreparation {
  _TrackedPreparation(this.identity, this.observation);
  final DevicePreparationIdentity identity;
  UnityDeviceObservation observation;
  bool invalidated = false;
}

/// Visit-scoped registration over app-lifetime cleanup and exact-session facts.
/// Activation remains explicit until the old Story grant path is switched off.
final class UnityPreparationLifecycle {
  UnityPreparationLifecycle({required this.bridge, required this.preparations,
      required this.readFacts, required this.onGranted, this.canEnable, this.onRevalidate, this.onDisabled});

  final UnityDeviceBridge bridge;
  final DevicePreparationCoordinator preparations;
  final List<UnityPreparationFact> Function() readFacts;
  final UnityPreparationGranted onGranted;
  final bool Function()? canEnable;
  final void Function()? onRevalidate;
  final void Function()? onDisabled;
  final Map<_SessionKey, _TrackedPreparation> _tracked = {};
  UnityDeviceVisit? _visit;
  bool _enabled = false;

  bool get enabled => _enabled;
  int get trackedCount => _tracked.length;

  void enable() {
    if (_enabled) return;
    if (canEnable != null && !canEnable!()) {
      throw StateError('A verified own-idle classifier is required before enabling preparation');
    }
    _enabled = true;
    bridge.setPreparationLifecycleListener(reconcile);
    bridge.dispatchAsyncEvent(reconcile);
  }

  void disable() {
    if (!_enabled) return;
    _enabled = false;
    bridge.setPreparationLifecycleListener(null);
    final old = _visit;
    _visit = null;
    _tracked.clear();
    if (old != null) preparations.cancelVisit(old);
    onDisabled?.call();
  }

  void factsChanged() {
    if (_enabled) bridge.dispatchAsyncEvent(reconcile);
  }

  void reconcile() {
    if (!_enabled) return;
    onRevalidate?.call();
    final current = bridge.visit;
    final old = _visit;
    if (old != null && (current == null || old.token != current.token ||
        old.sessionGeneration != current.sessionGeneration)) {
      _visit = null;
      _tracked.clear();
      preparations.cancelVisit(old);
    }
    if (current == null) return;
    _visit = current;
    final facts = readFacts();
    final bySession = <_SessionKey, UnityPreparationFact>{
      for (final fact in facts)
        (logicalDeviceId: fact.observation.logicalDeviceId,
         connectionSessionId: fact.observation.connectionSessionId): fact,
    };
    for (final entry in _tracked.entries) {
      final tracked = entry.value;
      final fact = bySession[entry.key];
      if (tracked.invalidated) continue;
      final before = tracked.observation.capability;
      final after = fact?.observation.capability;
      final capabilityChanged = before != null && (after == null ||
        before.capabilityVersion != after.capabilityVersion ||
        before.supportedChannels.length != after.supportedChannels.length ||
        !before.supportedChannels.containsAll(after.supportedChannels));
      if (fact == null || capabilityChanged) {
        tracked.invalidated = true;
        preparations.cancel(tracked.identity);
      } else {
        tracked.observation = fact.observation;
      }
    }
    for (final entry in bySession.entries) {
      final tracked = _tracked.putIfAbsent(entry.key, () {
        final identity = preparations.register(visit: current,
          logicalDeviceId: entry.key.logicalDeviceId, connectionSessionId: entry.key.connectionSessionId);
        bridge.trackInitialPreparation(identity, preparations);
        return _TrackedPreparation(identity, entry.value.observation);
      });
      if (tracked.invalidated) continue;
      preparations.observeFacts(identity: tracked.identity,
        capability: entry.value.observation.capability, target: entry.value.target);
    }
  }

  /// Called by the preparation owner while still on the Bridge boundary.
  void handlePreparationEvent(DevicePreparationEvent event) {
    final accepted = bridge.observePreparationEvent(event, preparations);
    if (!accepted || event is! DevicePreparationResult || event.result is! DeviceOutputGranted) return;
    final key = (logicalDeviceId: event.identity.logicalDeviceId,
      connectionSessionId: event.identity.connectionSessionId);
    final tracked = _tracked[key];
    if (!_enabled || tracked == null || tracked.invalidated ||
        !identical(tracked.identity, event.identity)) {
      preparations.cancel(event.identity);
      return;
    }
    try {
      onGranted(event.identity, (event.result as DeviceOutputGranted).grant, tracked.observation);
    } catch (_) {
      preparations.cancel(event.identity);
      rethrow;
    }
  }
}

/// Constructed at app root but disabled until C5a and the production cutover.
final unityPreparationLifecycleProvider = Provider<UnityPreparationLifecycle>((ref) {
  final bridge = ref.read(unityDeviceBridgeProvider);
  final tracker = ref.read(unityDeviceCleanupTrackerProvider);
  late final UnityPreparationLifecycle lifecycle;
  late final DevicePreparationCoordinator preparations;
  final classifier = ref.read(unityOwnIdleClassifierProvider);
  final communication = ref.read(unityDeviceCommunicationProvider);
  preparations = DevicePreparationCoordinator(actions: tracker.actions, cleanupTracker: tracker,
    nowMs: () => bridge.clock.elapsedMilliseconds, timeout: bridge.timeouts.preparation,
    onEvent: (event) => lifecycle.handlePreparationEvent(event));
  final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations,
    isOwnIdleStopping: (grant, state) => classifier?.call(grant, state) ?? false,
    onReadyInstalled: communication.deviceReadyChanged);
  lifecycle = UnityPreparationLifecycle(bridge: bridge, preparations: preparations,
    readFacts: () => ref.read(unityPreparationFactsProvider),
    canEnable: () => classifier != null, onRevalidate: installer.revalidate, onDisabled: installer.dispose,
    onGranted: (identity, grant, observation) {
      final capability = observation.capability;
      if (capability == null || !installer.watch(identity: identity, grant: grant, capability: capability)) {
        preparations.cancel(identity);
      }
    });
  ref.listen(unityPreparationFactsProvider, (_, __) => lifecycle.factsChanged());
  ref.onDispose(() { lifecycle.disable(); installer.dispose(); });
  return lifecycle;
});
