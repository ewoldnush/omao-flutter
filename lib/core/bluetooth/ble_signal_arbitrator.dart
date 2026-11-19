import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logging/app_logger.dart';
import 'ble_connection_manager.dart';
import 'ble_device_profile.dart';
import 'ble_device_output_router.dart';
import 'ble_signal_output_dispatcher.dart';
import 'ble_signal_transport.dart';
import 'models/ble_signal.dart';
import 'models/device_signal.dart';

part 'ble_signal_arbitrator.g.dart';

/// Opaque application-owned label for one output intent.
class BleOutputOwner {
  const BleOutputOwner(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is BleOutputOwner && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'BleOutputOwner($id)';
}

/// Capability issued for one output owner in one BLE output generation.
class BleOutputLease {
  const BleOutputLease._({
    required this.id,
    required this.owner,
    required this.generation,
    required this.exclusive,
    required this.target,
  });

  final int id;
  final BleOutputOwner owner;
  final int generation;
  final bool exclusive;

  /// Exact Registry entry and Manager connection generation authorized to
  /// receive output. A lease must never survive a reconnect to the same
  /// logical device.
  final BleDeviceOutputTarget target;

  String get logicalDeviceId => target.logicalDeviceId;
  int get connectionSessionId => target.connectionSessionId;
}

enum BleOutputAcquireFailure {
  sessionOutputInactive,
  sessionNotReady,
  safetyStopFailed,
  superseded,
}

sealed class BleOutputAcquireResult {
  const BleOutputAcquireResult();
}

class BleOutputLeaseGranted extends BleOutputAcquireResult {
  const BleOutputLeaseGranted(this.lease);

  final BleOutputLease lease;
}

class BleOutputLeaseRejected extends BleOutputAcquireResult {
  const BleOutputLeaseRejected(this.reason);

  final BleOutputAcquireFailure reason;
}

enum BleOutputSubmitRejection {
  sessionOutputInactive,
  leaseInvalid,
  sessionNotReady,
  targetMismatch,
}

sealed class BleOutputSubmitResult {
  const BleOutputSubmitResult();
}

class BleOutputSubmitAccepted extends BleOutputSubmitResult {
  const BleOutputSubmitAccepted();
}

class BleOutputSubmitBuffered extends BleOutputSubmitResult {
  const BleOutputSubmitBuffered();
}

class BleOutputSubmitRejected extends BleOutputSubmitResult {
  const BleOutputSubmitRejected(this.reason);

  final BleOutputSubmitRejection reason;
}

enum BleOutputReleaseResult { released, alreadyInvalid, safetyStopFailed }

enum BleSessionInvalidation { disconnected, degraded, replaced, terminated }

/// Why a previously granted output lease can no longer submit signals.
///
/// This is a BLE-Core fact. Application code may translate it into product
/// state such as a disabled control surface, but must not infer it from a
/// rejected write after the fact.
enum BleOutputLeaseRevocationReason {
  replaced,
  released,
  stopped,
  disconnected,
  degraded,
  sessionReplaced,
  sessionTerminated,
}

enum BleOutputArbitrationEventType {
  leaseGranted,
  leaseRejected,
  leaseRevoked,
  leaseReleased,
  sessionInvalidated,
  safetyStopFailed,
}

class BleOutputArbitrationEvent {
  const BleOutputArbitrationEvent({
    required this.type,
    this.owner,
    this.generation,
    this.lease,
    this.revocationReason,
    this.invalidationReason,
  });

  final BleOutputArbitrationEventType type;
  final BleOutputOwner? owner;
  final int? generation;
  final BleOutputLease? lease;
  final BleOutputLeaseRevocationReason? revocationReason;
  final BleSessionInvalidation? invalidationReason;
}

/// Serializes signal writes from preset, resonance, and story sources.
///
/// Normal ownership is explicitly selected by the control coordinator. Before
/// authorization is established, ordinary sources are rejected rather than
/// guessing from enum order.
class BleSignalArbitrator {
  static const _tag = 'BleSignalArbitrator';

  final BleSignalOutputDispatcher _dispatcher;
  final BleDeviceOutputRouter? _ownedTestRouter;

  SignalSource? _activeSource;
  SignalSource? _exclusiveSource;
  SignalSource? _authorizedSource;
  bool _sessionOutputEnabled = false;
  final StreamController<BleOutputArbitrationEvent> _events =
      StreamController<BleOutputArbitrationEvent>.broadcast();
  BleOutputLease? _activeLease;
  bool _leaseHandoffInProgress = false;
  int _leaseSequence = 0;
  int _outputGeneration = 0;

  /// Production Router-based constructor. It owns no Manager and can fan one
  /// arbitrated signal out to one or more explicit output targets.
  BleSignalArbitrator.forRouter(BleDeviceOutputRouter router)
    : _dispatcher = BleRouterSignalOutputDispatcher(router),
      _ownedTestRouter = null;

  /// Test-only single-target composition.
  ///
  /// It intentionally uses the same Router registration path as production,
  /// while keeping fixture setup compact for feature tests that only need one
  /// fake peripheral. The router is owned and disposed with this arbitrator.
  factory BleSignalArbitrator.forTestTarget({
    required BleDeviceOutputTransport transport,
    required BleDeviceProfile profile,
    String logicalDeviceId = 'test-logical-device',
    int connectionSessionId = 1,
  }) {
    final router = BleDeviceOutputRouter();
    final manager = transport is BleConnectionManager ? transport : null;
    final confirmedDevice = manager?.connectedDevice;
    final target = BleDeviceOutputTarget(
      logicalDeviceId: confirmedDevice?.id ?? logicalDeviceId,
      connectionSessionId:
          manager != null && manager.connectionSessionId > 0
              ? manager.connectionSessionId
              : connectionSessionId,
    );
    // Production Registry registers output only after its Entry is ready.
    // Keep an offline fake unregistered so lease tests exercise the same
    // unavailable-target branch rather than a synthetic connected sender.
    if (transport.isConnected) {
      unawaited(
        router.registerReadySession(
          target: target,
          profile: profile,
          transport: transport,
        ),
      );
    }
    return BleSignalArbitrator._withOwnedTestRouter(router, target);
  }

  BleSignalArbitrator._withOwnedTestRouter(
    BleDeviceOutputRouter router,
    BleDeviceOutputTarget target,
  ) : _dispatcher = BleRouterSignalOutputDispatcher(
        router,
        testFallbackTargets: [target],
      ),
      _ownedTestRouter = router;

  /// Replaces the explicit output set without changing source arbitration.
  void replaceOutputTargets(Iterable<BleDeviceOutputTarget> targets) {
    final dispatcher = _dispatcher;
    if (dispatcher is BleRouterSignalOutputDispatcher) {
      dispatcher.replaceTargets(targets);
    }
  }

  SignalSource? get activeSource => _activeSource;

  SignalSource? get exclusiveSource => _exclusiveSource;

  /// Source currently allowed by the control coordinator. `null` means no
  /// normal source is allowed.
  SignalSource? get authorizedSource => _authorizedSource;

  /// Last logical signal accepted by the Router dispatcher.
  ///
  /// This is diagnostic state only. Consumers must not use it to select a
  /// device or access a sender; actual delivery always remains target-based.
  DeviceSignal? get lastDispatchedDeviceSignal =>
      _dispatcher is BleRouterSignalOutputDispatcher
          ? _routerDispatcher.lastSignal
          : null;

  BleRouterSignalOutputDispatcher get _routerDispatcher =>
      _dispatcher as BleRouterSignalOutputDispatcher;

  bool get isSessionOutputEnabled => _sessionOutputEnabled;

  /// The lease currently allowed to submit output for this arbitrator.
  BleOutputLease? get activeLease => _activeLease;

  /// Lifecycle and rejection diagnostics. Events never grant authority by
  /// themselves; callers must retain the issued [BleOutputLease].
  Stream<BleOutputArbitrationEvent> get events => _events.stream;

  /// Reopens BLE output only after a new account session is initialized.
  void activateSessionOutput({int? sessionGeneration}) {
    _sessionOutputEnabled = true;
    _dispatcher.activateSessionOutput(sessionGeneration: sessionGeneration);
  }

  /// Revokes all producers and sends a best-effort zero-strength packet.
  ///
  /// Once called, stale timers, reconnect callbacks and Unity messages are
  /// rejected at the arbitrator and sender boundaries until explicitly
  /// activated for a new session.
  Future<bool> terminateSessionOutput() async {
    _sessionOutputEnabled = false;
    _authorizedSource = null;
    _exclusiveSource = null;
    _activeSource = null;
    _invalidateLeaseState(BleSessionInvalidation.terminated);
    return _dispatcher.terminateSessionOutput();
  }

  /// Acquires exclusive or ordinary output ownership for the active session.
  ///
  /// A replacement revokes the old lease before awaiting the safety-stop
  /// barrier. A new lease is returned only after that barrier succeeds.
  Future<BleOutputAcquireResult> acquire(
    BleOutputOwner owner, {
    required bool exclusive,
    required BleDeviceOutputTarget target,
  }) async {
    if (!_sessionOutputEnabled) {
      _emit(BleOutputArbitrationEventType.leaseRejected, owner: owner);
      return const BleOutputLeaseRejected(
        BleOutputAcquireFailure.sessionOutputInactive,
      );
    }
    if (!_dispatcher.isReadyFor(target)) {
      _emit(BleOutputArbitrationEventType.leaseRejected, owner: owner);
      return const BleOutputLeaseRejected(
        BleOutputAcquireFailure.sessionNotReady,
      );
    }

    final previousLease = _activeLease;
    final hadLegacyProducer = _activeSource != null || _exclusiveSource != null;
    if (previousLease != null &&
        previousLease.owner == owner &&
        previousLease.exclusive == exclusive &&
        previousLease.target == target) {
      return BleOutputLeaseGranted(previousLease);
    }

    final requestGeneration = ++_outputGeneration;
    _revokeActiveLease(BleOutputLeaseRevocationReason.replaced);
    // The lease API is replacing the former source-based API incrementally.
    // A source may therefore still be producing when a feature first moves to
    // leases. Revoke it before the barrier so it cannot write during handoff.
    _activeSource = null;
    _authorizedSource = null;
    _exclusiveSource = null;
    _leaseHandoffInProgress = true;
    final compatibilitySource = _sourceForOwner(owner);
    // The selected owner remains synchronously observable to existing UI
    // state, while legacy submitSignal remains blocked until a lease exists.
    _activeSource = compatibilitySource;
    _authorizedSource = compatibilitySource;
    _exclusiveSource = exclusive ? compatibilitySource : null;
    if (previousLease != null || hadLegacyProducer) {
      final stopped =
          previousLease == null
              ? await _dispatcher.stopAndSendSafetyStop()
              : await _dispatcher.stopAndSendSafetyStopForTarget(
                previousLease.target,
              );
      if (requestGeneration != _outputGeneration) {
        return const BleOutputLeaseRejected(BleOutputAcquireFailure.superseded);
      }
      if (!stopped) {
        _clearPendingHandoff(requestGeneration);
        _emit(BleOutputArbitrationEventType.safetyStopFailed, owner: owner);
        _emit(BleOutputArbitrationEventType.leaseRejected, owner: owner);
        return const BleOutputLeaseRejected(
          BleOutputAcquireFailure.safetyStopFailed,
        );
      }
    }

    if (!_sessionOutputEnabled || !_dispatcher.isReadyFor(target)) {
      _clearPendingHandoff(requestGeneration);
      _emit(BleOutputArbitrationEventType.leaseRejected, owner: owner);
      return const BleOutputLeaseRejected(BleOutputAcquireFailure.superseded);
    }
    final lease = BleOutputLease._(
      id: ++_leaseSequence,
      owner: owner,
      generation: requestGeneration,
      exclusive: exclusive,
      target: target,
    );
    _activeLease = lease;
    _leaseHandoffInProgress = false;
    _emit(
      BleOutputArbitrationEventType.leaseGranted,
      owner: owner,
      generation: lease.generation,
    );
    return BleOutputLeaseGranted(lease);
  }

  /// Accepts one profile-independent signal only from the current lease.
  BleOutputSubmitResult submit(
    BleOutputLease lease,
    DeviceSignal signal, {
    required String logicalDeviceId,
  }) {
    if (!_sessionOutputEnabled) {
      return const BleOutputSubmitRejected(
        BleOutputSubmitRejection.sessionOutputInactive,
      );
    }
    if (!identical(_activeLease, lease) ||
        lease.generation != _outputGeneration) {
      return const BleOutputSubmitRejected(
        BleOutputSubmitRejection.leaseInvalid,
      );
    }
    if (logicalDeviceId != lease.logicalDeviceId) {
      return const BleOutputSubmitRejected(
        BleOutputSubmitRejection.targetMismatch,
      );
    }
    if (!_dispatcher.isReadyFor(lease.target)) {
      return const BleOutputSubmitRejected(
        BleOutputSubmitRejection.sessionNotReady,
      );
    }
    final alreadyRunning = _dispatcher.isRunning;
    if (_dispatcher.isProfileAware) {
      _dispatcher.updateDeviceSignalForTarget(
        lease.target,
        signal,
        source: _sourceForOwner(lease.owner) ?? SignalSource.preset,
      );
    } else {
      _dispatcher.updateSignal(
        BleSignal(
          swing: signal.levelOf(DeviceSignalOutput.swing),
          vibration: signal.levelOf(DeviceSignalOutput.vibration),
          durationMs: signal.durationMs,
          delayMs: signal.delayMs,
          source: _sourceForOwner(lease.owner) ?? SignalSource.preset,
        ),
      );
    }
    return alreadyRunning
        ? const BleOutputSubmitBuffered()
        : const BleOutputSubmitAccepted();
  }

  /// Revokes [lease] and sends a zero-strength safety packet if it was active.
  Future<BleOutputReleaseResult> release(BleOutputLease lease) async {
    if (!identical(_activeLease, lease) ||
        lease.generation != _outputGeneration) {
      return BleOutputReleaseResult.alreadyInvalid;
    }
    _activeLease = null;
    _leaseHandoffInProgress = false;
    _activeSource = null;
    _authorizedSource = null;
    _exclusiveSource = null;
    _outputGeneration += 1;
    final stopped = await _dispatcher.stopAndSendSafetyStopForTarget(
      lease.target,
    );
    if (!stopped && _dispatcher.isReadyFor(lease.target)) {
      _emit(BleOutputArbitrationEventType.safetyStopFailed, owner: lease.owner);
      return BleOutputReleaseResult.safetyStopFailed;
    }
    _emit(
      BleOutputArbitrationEventType.leaseReleased,
      owner: lease.owner,
      generation: lease.generation,
      lease: lease,
      revocationReason: BleOutputLeaseRevocationReason.released,
    );
    return BleOutputReleaseResult.released;
  }

  /// Revokes every output API for this session and writes the zero-strength
  /// safety frame when a physical link is still available.
  ///
  /// This is the off/termination boundary for callers that do not hold a
  /// lease yet (for example while migrating an existing source producer).
  Future<bool> stopAllOutput() async {
    final hadOutput =
        _activeLease != null ||
        _activeSource != null ||
        _exclusiveSource != null;
    _revokeActiveLease(BleOutputLeaseRevocationReason.stopped);
    _leaseHandoffInProgress = false;
    _activeSource = null;
    _authorizedSource = null;
    _exclusiveSource = null;
    _outputGeneration += 1;
    if (!hadOutput || !_dispatcher.hasActiveLink) {
      _dispatcher.stop();
      return true;
    }
    final stopped = await _dispatcher.stopAndSendSafetyStop();
    if (!stopped) {
      _emit(BleOutputArbitrationEventType.safetyStopFailed);
    }
    return stopped;
  }

  /// Invalidates every lease for the current physical/device session.
  Future<void> invalidateSession(BleSessionInvalidation reason) async {
    final hadLease = _activeLease != null;
    _invalidateLeaseState(reason);
    _activeSource = null;
    _authorizedSource = null;
    _exclusiveSource = null;
    _dispatcher.stop();
    if (hadLease && _dispatcher.hasActiveLink) {
      final stopped = await _dispatcher.stopAndSendSafetyStop();
      if (!stopped) {
        _emit(BleOutputArbitrationEventType.safetyStopFailed);
      }
    }
  }

  /// Selects the only non-exclusive source allowed to write BLE signals.
  ///
  /// This is the normal ownership path used by [SignalModeNotifier]. A source
  /// that was active before the hand-off is stopped instead of being allowed to
  /// win later by enum ordering.
  void authorizeSource(SignalSource? source) {
    if (!_sessionOutputEnabled) {
      _authorizedSource = null;
      return;
    }
    _authorizedSource = source;
    if (_exclusiveSource != null || _activeSource == source) return;

    _activeSource = null;
    _dispatcher.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
  }

  void submitSignal(BleSignal signal) {
    if (!_sessionOutputEnabled) {
      AppLogger().info(
        '$_tag: rejected ${signal.source.name}; session output is inactive',
      );
      return;
    }
    final lease = _activeLease;
    if (_leaseHandoffInProgress) {
      AppLogger().info(
        '$_tag: rejected legacy ${signal.source.name}; lease handoff pending',
      );
      return;
    }
    if (lease != null) {
      // Story is the final producer awaiting lease callback injection. During
      // that bounded transition, allow only the source represented by the
      // current lease; it cannot pre-empt another owner or survive a handoff.
      if (signal.source != _sourceForOwner(lease.owner)) {
        AppLogger().info(
          '$_tag: rejected legacy ${signal.source.name}; lease owner=${lease.owner.id}',
        );
        return;
      }
      _dispatcher.updateSignal(signal);
      return;
    }
    if (_shouldAccept(signal.source)) {
      _activeSource = signal.source;
      _dispatcher.updateSignal(signal);
      AppLogger().info(
        '$_tag: [BT-Sync] accepted ${signal.source.name} '
        'swing=${signal.swing} vibration=${signal.vibration} '
        'connected=${_dispatcher.isReady} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    } else {
      AppLogger().info(
        '$_tag: [BT-Sync] rejected ${signal.source.name} '
        'active=${_activeSource?.name} '
        'swing=${signal.swing} vibration=${signal.vibration} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    }
  }

  void releaseSource(SignalSource source) {
    if (_activeLease != null) return;
    if (_activeSource == source) {
      AppLogger().info(
        '$_tag: [BT-Sync] released ${source.name} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      _activeSource = null;
      _dispatcher.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
    }
  }

  /// Blocks every other producer until [endExclusiveControl] is called.
  ///
  /// Story enters this state before Unity sends its first packet, so an old
  /// preset or resonance timer cannot resume output during that gap.
  void beginExclusiveControl(SignalSource source) {
    if (!_sessionOutputEnabled) return;
    _authorizedSource = source;
    _exclusiveSource = source;
    if (_activeSource != source) {
      _activeSource = null;
      _dispatcher.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
    }
  }

  void endExclusiveControl(SignalSource source) {
    if (_exclusiveSource != source) return;
    _exclusiveSource = null;
    releaseSource(source);
  }

  /// Restarts the BLE sender after Unity show/hide cycles that call [stop].
  void prepareForStorySession() {
    if (!_sessionOutputEnabled) {
      AppLogger().info(
        '$_tag: story prepare rejected; session output inactive',
      );
      return;
    }
    if (!_dispatcher.isReady) {
      AppLogger().info(
        '$_tag: [BT-Sync] prepareForStorySession skipped, not connected '
        'ts=${DateTime.now().toIso8601String()}',
      );
      return;
    }

    _dispatcher.start();
    AppLogger().info(
      '$_tag: [BT-Sync] prepareForStorySession sender restarted '
      'running=${_dispatcher.isRunning} ts=${DateTime.now().toIso8601String()}',
    );
  }

  bool _shouldAccept(SignalSource source) {
    final exclusiveSource = _exclusiveSource;
    if (exclusiveSource != null) return source == exclusiveSource;

    // Deny by default. A stale timer or an old caller must never take control
    // before the coordinator explicitly authorizes its source.
    return source == _authorizedSource;
  }

  SignalSource? _sourceForOwner(BleOutputOwner owner) => switch (owner.id) {
    'preset' => SignalSource.preset,
    'resonance' => SignalSource.resonance,
    'story' => SignalSource.story,
    _ => null,
  };

  void _clearPendingHandoff(int generation) {
    if (generation != _outputGeneration) return;
    _leaseHandoffInProgress = false;
    _activeSource = null;
    _authorizedSource = null;
    _exclusiveSource = null;
  }

  void _invalidateLeaseState(BleSessionInvalidation reason) {
    final leaseTarget = _activeLease?.target;
    final configuredTargets =
        _dispatcher is BleRouterSignalOutputDispatcher
            ? _routerDispatcher.targets
                .map(
                  (target) =>
                      '${target.logicalDeviceId}#${target.connectionSessionId}',
                )
                .join(',')
            : '';
    _revokeActiveLease(_revocationReasonForSessionInvalidation(reason));
    _leaseHandoffInProgress = false;
    _outputGeneration += 1;
    _emit(
      BleOutputArbitrationEventType.sessionInvalidated,
      invalidationReason: reason,
    );
    AppLogger().info(
      '$_tag: invalidated output leases reason=${reason.name} '
      'target=${leaseTarget?.logicalDeviceId ?? 'none'}'
      '#${leaseTarget?.connectionSessionId ?? 0} '
      'configuredTargets=${configuredTargets.isEmpty ? 'none' : configuredTargets} '
      'ts=${DateTime.now().toIso8601String()}',
    );
  }

  void _emit(
    BleOutputArbitrationEventType type, {
    BleOutputOwner? owner,
    int? generation,
    BleOutputLease? lease,
    BleOutputLeaseRevocationReason? revocationReason,
    BleSessionInvalidation? invalidationReason,
  }) {
    if (_events.isClosed) return;
    _events.add(
      BleOutputArbitrationEvent(
        type: type,
        owner: owner,
        generation: generation,
        lease: lease,
        revocationReason: revocationReason,
        invalidationReason: invalidationReason,
      ),
    );
  }

  void _revokeActiveLease(BleOutputLeaseRevocationReason reason) {
    final lease = _activeLease;
    _activeLease = null;
    if (lease == null) return;
    _emit(
      BleOutputArbitrationEventType.leaseRevoked,
      owner: lease.owner,
      generation: lease.generation,
      lease: lease,
      revocationReason: reason,
    );
  }

  BleOutputLeaseRevocationReason _revocationReasonForSessionInvalidation(
    BleSessionInvalidation reason,
  ) => switch (reason) {
    BleSessionInvalidation.disconnected =>
      BleOutputLeaseRevocationReason.disconnected,
    BleSessionInvalidation.degraded => BleOutputLeaseRevocationReason.degraded,
    BleSessionInvalidation.replaced =>
      BleOutputLeaseRevocationReason.sessionReplaced,
    BleSessionInvalidation.terminated =>
      BleOutputLeaseRevocationReason.sessionTerminated,
  };

  void dispose() {
    _dispatcher.stop();
    _events.close();
    final ownedRouter = _ownedTestRouter;
    if (ownedRouter != null) {
      unawaited(ownedRouter.dispose());
    }
  }
}

@Riverpod(keepAlive: true)
BleSignalArbitrator bleSignalArbitrator(Ref ref) {
  final router = ref.watch(bleDeviceOutputRouterProvider);
  final arbitrator = BleSignalArbitrator.forRouter(router);
  ref.onDispose(arbitrator.dispose);
  return arbitrator;
}
