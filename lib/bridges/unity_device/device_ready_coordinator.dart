import 'dart:async';

import '../../features/device/application/control/device_control_actions.dart';
import 'compat/device_session_capability_adapter.dart';
import 'device_output_executor.dart';
import 'device_preparation_coordinator.dart';

/// Verifies the Device state stream before exposing a prepared resource.
/// All callbacks must be routed to the Bridge's synchronous reducer.
final class DeviceReadyCoordinator {
  DeviceReadyCoordinator({
    required this.actions,
    required this.preparations,
    required this.isCurrent,
    required this.onReady,
    required this.onInvalidated,
  });

  final DeviceControlActions actions;
  final DevicePreparationCoordinator preparations;
  final bool Function(DevicePreparationIdentity identity, UnityDeviceCapabilitySnapshot capability) isCurrent;
  final void Function(DevicePreparationIdentity identity, DeviceOutputGrant grant,
      DeviceOutputExecutor executor, DeviceOutputControlState state) onReady;
  final void Function(DevicePreparationIdentity identity, DeviceOutputGrant grant) onInvalidated;
  final Map<String, _ReadyWatch> _watches = {};

  /// Begins watching the exact grant; this never makes it ready by itself.
  bool watch({
    required DevicePreparationIdentity identity,
    required DeviceOutputGrant grant,
    required UnityDeviceCapabilitySnapshot capability,
  }) {
    // Do not cancel the legitimate preparation when a foreign or stale grant
    // arrives; it is not the resource owned by that operation.
    final existing = _watches[grant.target.key];
    if (!preparations.isPendingGrant(identity, grant) &&
        !(existing != null && existing.ready && !existing.invalidated &&
          identical(existing.identity, identity) && identical(existing.grant.id, grant.id))) return false;
    if (grant.owner != DeviceOutputOwner.story ||
        grant.target.logicalDeviceId != identity.logicalDeviceId ||
        grant.target.connectionSessionId != identity.connectionSessionId ||
        capability.logicalDeviceId != identity.logicalDeviceId ||
        capability.connectionSessionId != identity.connectionSessionId ||
        preparations.cleanupTracker.isIsolated(grant.target) ||
        preparations.grantLedger.isIsolated(grant.target) ||
        !isCurrent(identity, capability)) {
      preparations.cancel(identity);
      return false;
    }
    final key = grant.target.key;
    final prior = _watches[key];
    if (prior != null && identical(prior.identity, identity) &&
        identical(prior.grant.id, grant.id)) return true;
    if (prior != null) {
      _invalidate(prior);
      if (preparations.cleanupTracker.isIsolated(grant.target) ||
          preparations.grantLedger.isIsolated(grant.target)) {
        preparations.cancel(identity);
        return false;
      }
    }
    final watch = _ReadyWatch(
      identity,
      grant,
      DeviceOutputExecutor(grant: grant, capability: capability),
    );
    _watches[key] = watch;
    try {
      final subscription = actions.watchOutputState(
        logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: identity.connectionSessionId,
      ).listen(
        (state) => preparations.dispatch(() => _observe(watch, state)),
        onError: (Object error, StackTrace stack) => preparations.dispatch(() => _invalidate(watch)),
        onDone: () => preparations.dispatch(() => _invalidate(watch)),
      );
      watch.subscription = subscription;
      if (watch.invalidated) unawaited(subscription.cancel());
      return !watch.invalidated;
    } catch (_) {
      _invalidate(watch);
      return false;
    }
  }

  void _observe(_ReadyWatch watch, DeviceOutputControlState state) {
    final grant = watch.grant;
    if (!identical(_watches[grant.target.key], watch) || watch.invalidated ||
        state.target != grant.target || state.revision <= watch.revision) return;
    final latest = preparations.grantLedger.currentState(grant.target);
    if (latest != null && state.revision < latest.revision) return;
    if (latest != null && state.revision == latest.revision &&
        (state.status != latest.status || state.activeOwner != latest.activeOwner ||
         !identical(state.activeGrantId, latest.activeGrantId) ||
         state.revocationReason != latest.revocationReason)) {
      _invalidate(watch);
      return;
    }
    watch.revision = state.revision;
    if (preparations.cleanupTracker.isIsolated(grant.target) ||
        preparations.grantLedger.isIsolated(grant.target) ||
        !isCurrent(watch.identity, watch.executor.capability) || !watch.executor.isUsable) {
      _invalidate(watch);
      return;
    }
    if (state.isActive(grant)) {
      if (watch.ready) {
        try {
          onReady(watch.identity, grant, watch.executor, state);
        } catch (_) {
          _invalidate(watch);
        }
        return;
      }
      if (!preparations.confirm(watch.identity)) {
        _invalidate(watch);
        return;
      }
      watch.ready = true;
      try {
        onReady(watch.identity, grant, watch.executor, state);
      } catch (_) {
        _invalidate(watch);
      }
      return;
    }
    _invalidate(watch);
  }

  /// Removes only the subscription belonging to this exact grant.
  void invalidate(DeviceOutputGrant grant) {
    final watch = _watches[grant.target.key];
    if (watch != null && identical(watch.grant.id, grant.id)) {
      _invalidate(watch);
    }
  }

  /// Called by the device-observation reducer after session/capability changes.
  void revalidate() {
    for (final watch in _watches.values.toList(growable: false)) {
      if (!isCurrent(watch.identity, watch.executor.capability)) {
        _invalidate(watch);
      }
    }
  }

  void dispose() {
    for (final watch in _watches.values.toList(growable: false)) {
      _invalidate(watch);
    }
  }

  void _invalidate(_ReadyWatch watch) {
    if (watch.invalidated) return;
    watch.invalidated = true;
    final grant = watch.grant;
    if (identical(_watches[grant.target.key], watch)) {
      _watches.remove(grant.target.key);
    }
    watch.executor.invalidate();
    final subscription = watch.subscription;
    if (subscription != null) unawaited(subscription.cancel());
    if (watch.ready) {
      preparations.grantLedger.endRoute(grant);
      onInvalidated(watch.identity, grant);
    } else {
      preparations.cancel(watch.identity);
    }
  }
}

final class _ReadyWatch {
  _ReadyWatch(this.identity, this.grant, this.executor);
  final DevicePreparationIdentity identity;
  final DeviceOutputGrant grant;
  final DeviceOutputExecutor executor;
  StreamSubscription<DeviceOutputControlState>? subscription;
  int revision = -1;
  bool ready = false;
  bool invalidated = false;
}
