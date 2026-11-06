import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../resonance/domain/models/player_state.dart';
import 'signal_arbitration_policy.dart';

enum SignalControlFailure { rejected, connectionUnavailable, safetyStopFailed }

sealed class SignalControlResult {
  const SignalControlResult();
}

class SignalControlApplied extends SignalControlResult {
  const SignalControlApplied({required this.mode, this.lease});

  final SignalMode mode;
  final BleOutputLease? lease;
}

class SignalControlRejected extends SignalControlResult {
  const SignalControlRejected(this.failure, {this.reason});

  final SignalControlFailure failure;
  final String? reason;
}

/// Executes policy decisions without owning UI state or Riverpod dependencies.
class SignalControlCoordinator {
  SignalControlCoordinator({
    required BleSignalArbitrator arbitrator,
    required SignalArbitrationPolicy policy,
    required DeviceOutputCapability capability,
    required void Function() stopPreset,
    required void Function() stopResonance,
    required void Function() clearPreset,
    required void Function() clearResonance,
    required void Function(BleOutputLease? lease) bindPresetLease,
    required void Function(BleOutputLease? lease) bindResonanceLease,
    required void Function(BleOutputLease? lease) bindStoryLease,
  }) : _arbitrator = arbitrator,
       _policy = policy,
       _capability = capability,
       _stopPreset = stopPreset,
       _stopResonance = stopResonance,
       _clearPreset = clearPreset,
       _clearResonance = clearResonance,
       _bindPresetLease = bindPresetLease,
       _bindResonanceLease = bindResonanceLease,
       _bindStoryLease = bindStoryLease;

  final BleSignalArbitrator _arbitrator;
  final SignalArbitrationPolicy _policy;
  final DeviceOutputCapability _capability;
  final void Function() _stopPreset;
  final void Function() _stopResonance;
  final void Function() _clearPreset;
  final void Function() _clearResonance;
  final void Function(BleOutputLease? lease) _bindPresetLease;
  final void Function(BleOutputLease? lease) _bindResonanceLease;
  final void Function(BleOutputLease? lease) _bindStoryLease;
  int _transitionGeneration = 0;
  BleDeviceOutputTarget? _outputTarget;

  /// Binds this independent coordinator domain to one Registry-confirmed
  /// logical-device session. The registry forbids sharing a coordinator
  /// across targets, so this cannot retarget a live producer accidentally.
  void bindOutputTarget(BleDeviceOutputTarget target) {
    final existing = _outputTarget;
    if (existing != null && existing != target) {
      throw StateError(
        'SignalControlCoordinator is already bound to '
        '${existing.logicalDeviceId}/${existing.connectionSessionId}.',
      );
    }
    _outputTarget = target;
  }

  /// Releases the binding only when Registry removes this exact target.
  void unbindOutputTarget(BleDeviceOutputTarget target) {
    if (_outputTarget == target) _outputTarget = null;
  }

  Future<SignalControlResult> handle({
    required SignalControlState state,
    required SignalControlIntent intent,
  }) async {
    final decision = _policy.decide(state, intent, _capability);
    if (!decision.accepted) {
      return SignalControlRejected(
        SignalControlFailure.rejected,
        reason: decision.rejectionReason,
      );
    }
    // This part deliberately runs before the first await. UI callers may
    // update their mode synchronously, while all producers are already
    // prevented from taking the legacy source fallback during the BLE barrier.
    final transition = ++_transitionGeneration;
    _applyBusinessHandoff(decision);

    if (decision.nextMode == SignalMode.off) {
      final stopped = await _arbitrator.stopAllOutput();
      if (transition != _transitionGeneration) return _superseded();
      return stopped
          ? const SignalControlApplied(mode: SignalMode.off)
          : const SignalControlRejected(SignalControlFailure.safetyStopFailed);
    }

    final target = _outputTarget;
    if (target == null) {
      return const SignalControlRejected(
        SignalControlFailure.connectionUnavailable,
        reason: 'outputTargetUnavailable',
      );
    }
    final acquired = await _arbitrator.acquire(
      BleOutputOwner(decision.nextMode.name),
      exclusive: decision.exclusive,
      target: target,
    );
    if (transition != _transitionGeneration) {
      if (acquired case BleOutputLeaseGranted(:final lease)) {
        await _arbitrator.release(lease);
      }
      return _superseded();
    }
    switch (acquired) {
      case BleOutputLeaseGranted(:final lease):
        _bind(decision.nextMode, lease);
        return SignalControlApplied(mode: decision.nextMode, lease: lease);
      case BleOutputLeaseRejected(:final reason):
        return SignalControlRejected(switch (reason) {
          BleOutputAcquireFailure.sessionNotReady =>
            SignalControlFailure.connectionUnavailable,
          BleOutputAcquireFailure.safetyStopFailed =>
            SignalControlFailure.safetyStopFailed,
          _ => SignalControlFailure.rejected,
        }, reason: reason.name);
    }
  }

  Future<SignalControlResult> terminateForSession() => handle(
    state: const SignalControlState(
      mode: SignalMode.off,
      requestedMode: SignalMode.off,
      sessionOutputEnabled: true,
      deviceReady: false,
    ),
    intent: const SelectSignalMode(SignalMode.off),
  );

  /// Stops every local producer after its current lease was revoked outside a
  /// normal UI hand-off (for example by a link loss or another control entry).
  ///
  /// This deliberately does not call the arbitrator: the caller is reacting
  /// to an arbitration fact that has already made the lease invalid.
  void revokeOutput() {
    _transitionGeneration += 1;
    _stopPreset();
    _stopResonance();
    _clearPreset();
    _clearResonance();
    _unbindAll();
  }

  void _applyBusinessHandoff(ArbitrationDecision decision) {
    if (decision.stopPreset) _stopPreset();
    if (decision.stopResonance) _stopResonance();
    if (decision.clearPreset) _clearPreset();
    if (decision.clearResonance) _clearResonance();
    // Binding null means lease-only output from now on. Producers must remain
    // silent until the safety stop completes and a new lease is issued.
    _unbindAll();
  }

  SignalControlRejected _superseded() => const SignalControlRejected(
    SignalControlFailure.rejected,
    reason: 'superseded',
  );

  void _bind(SignalMode mode, BleOutputLease lease) {
    switch (mode) {
      case SignalMode.preset:
        _bindPresetLease(lease);
      case SignalMode.resonance:
        _bindResonanceLease(lease);
      case SignalMode.story:
        _bindStoryLease(lease);
      case SignalMode.off:
        break;
    }
  }

  void _unbindAll() {
    _bindPresetLease(null);
    _bindResonanceLease(null);
    _bindStoryLease(null);
  }
}
