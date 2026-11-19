import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:riverpod/riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_session_participant.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import '../connection/device_connection_store.dart';
import 'device_signal_control_registry.dart';
import 'device_current_target_resolver.dart';
import 'device_control_domain.dart';
import 'device_control_domain_lifecycle.dart';
import 'device_output_mode.dart';
import 'device_output_participant_providers.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

// Transitional export: callers should import the neutral output provider
// directly, while existing Device composition imports remain source-compatible.
export 'device_output_participant_providers.dart'
    show deviceOutputParticipantRegistryProvider;

part 'device_control_providers.g.dart';

/// The mode selected by the user, independent from a temporary story overlay.
final requestedSignalModeProvider = Provider<SignalMode>((ref) {
  ref.watch(signalModeNotifierProvider);
  return ref.read(signalModeNotifierProvider.notifier).requestedMode;
});

/// Compatibility intent for callers that historically changed resonance
/// strength through [SignalModeNotifier]. Device stores only scalar intent;
/// Resonance owns applying it to playback and signal synchronization.
final deviceResonanceIntensityIntentProvider =
    StateProvider<({int swing, int vibration})>(
      (ref) => (swing: 0, vibration: 0),
    );

/// Neutral preset-strength intent retained only for legacy control surfaces.
/// Controller consumes it from its own composition; Device never reads a
/// Controller notifier or player.
final devicePresetIntensityIntentProvider =
    StateProvider<({int swing, int vibration})>(
      (ref) => (swing: 0, vibration: 0),
    );

/// The typed current Device target consumed by signal control.
final activeSignalDeviceTargetProvider = Provider<DeviceCurrentTarget>((ref) {
  return ref.watch(deviceCurrentTargetProvider);
});

/// Live Device-owned control state for the selected exact connection session.
///
/// Feature projections use this to react after Device has completed a control
/// hand-off.  In particular, an output participant must not assume that a UI
/// mode change means it has already been granted the target-local output
/// port.  The stream is deliberately business-level: it exposes neither a
/// BLE lease nor a transport identifier.
final activeSignalDeviceControlStateProvider =
    StreamProvider<DeviceControlState?>((ref) {
      final currentTarget = ref.watch(activeSignalDeviceTargetProvider);
      final target = resolveDeviceSignalControlTarget(currentTarget);
      if (target == null) {
        return Stream<DeviceControlState?>.value(null);
      }

      final registry = ref.watch(deviceSignalControlRegistryProvider);
      final states = StreamController<DeviceControlState?>();
      StreamSubscription<DeviceControlState>? stateSubscription;
      var slotBindingGeneration = 0;

      void bindCurrentSlot() {
        final bindingGeneration = ++slotBindingGeneration;
        unawaited(stateSubscription?.cancel());
        final initial = registry.stateOf(target);
        states.add(initial);
        if (initial == null) {
          stateSubscription = null;
          return;
        }
        stateSubscription = registry
            .watch(target)
            .listen(
              (state) {
                if (!states.isClosed &&
                    bindingGeneration == slotBindingGeneration) {
                  states.add(state);
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!states.isClosed &&
                    bindingGeneration == slotBindingGeneration) {
                  states.addError(error, stackTrace);
                }
              },
            );
      }

      bindCurrentSlot();
      final domainSubscription = registry.domainRegistered.listen((domain) {
        if (domain.target.key == target.key) {
          // A production domain replaces a compatibility slot for the same
          // physical session. Rebind rather than continuing to observe the
          // disposed slot, otherwise feature output never sees the grant.
          bindCurrentSlot();
        }
      });
      ref.onDispose(() {
        slotBindingGeneration++;
        unawaited(stateSubscription?.cancel());
        unawaited(domainSubscription.cancel());
        unawaited(states.close());
      });
      return states.stream;
    });

final signalControlCoordinatorProvider = Provider<SignalControlCoordinator>((
  ref,
) {
  final arbitrator = ref.watch(bleSignalArbitratorProvider);
  return SignalControlCoordinator(
    arbitrator: arbitrator,
    policy: const SignalArbitrationPolicy(),
    capability: const DeviceOutputCapability(),
    stopPreset: () {},
    stopResonance: () {},
    clearPreset: () {},
    clearResonance: () {},
    // Compatibility coordinator has no target-scoped Device port. Production
    // output is granted through Feature-owned output participants.
    bindPresetLease: (_) {},
    // Resonance output is target-scoped and supplied by its Feature
    // participant. The legacy global coordinator never owns that port.
    bindResonanceLease: (_) {},
    bindStoryLease: (_) {},
  );
});

/// Application-owned state and routing for the currently active device.
///
/// The current UI only registers one target. Keeping the Registry in this
/// path prevents the global mode notifier from becoming BLE ownership state
/// when multiple device sessions are introduced.
final deviceSignalControlRegistryProvider =
    Provider<DeviceSignalControlRegistry>((ref) {
      final registry = DeviceSignalControlRegistry();
      ref.onDispose(registry.dispose);
      return registry;
    });

/// App-session owner of domains created from Registry-confirmed Router targets.
///
/// It has no UI selection policy: every ready target receives an independent
/// domain, while the current Controller UI may project just one of them.
final deviceControlDomainLifecycleProvider = Provider<
  DeviceControlDomainLifecycle
>((ref) {
  final connectionRegistry = ref.watch(bleConnectionRegistryProvider);
  final controlRegistry = ref.watch(deviceSignalControlRegistryProvider);
  final participantRegistry = ref.watch(
    deviceOutputParticipantRegistryProvider,
  );
  final router = ref.watch(bleDeviceOutputRouterProvider);
  final sessionLifecycle = ref.watch(sessionLifecycleProvider);
  final lifecycle = DeviceControlDomainLifecycle(
    targetLifecycle: connectionRegistry.outputTargetLifecycle,
    readyTargetsSnapshot: () => connectionRegistry.outputTargetsSnapshot,
    controlRegistry: controlRegistry,
    participantRegistry: participantRegistry,
    createDomain:
        (target) => DeviceControlDomain(target: target, router: router),
  );
  lifecycle.start();
  final activeLease = sessionLifecycle.activeLease;
  if (activeLease != null) {
    lifecycle.activateSessionOutput(sessionGeneration: activeLease.generation);
  }
  final sessionSubscription = sessionLifecycle.changes.listen((snapshot) {
    if (snapshot.isActive) {
      lifecycle.activateSessionOutput(sessionGeneration: snapshot.generation);
    } else {
      unawaited(lifecycle.terminateSessionOutput());
    }
  });
  ref.onDispose(() {
    unawaited(sessionSubscription.cancel());
    unawaited(lifecycle.dispose());
  });
  return lifecycle;
});

/// Device-owned physical shutdown boundary. Feature-level session cleanup may
/// order its own UI teardown around this participant, but it must not reach
/// into the BLE registry or arbitrator directly.
final deviceCoreBleSessionParticipantProvider = Provider<SessionParticipant>(
  (ref) => BleSessionParticipant(
    signalArbitrator: ref.read(bleSignalArbitratorProvider),
    stopDiscovery:
        () => ref.read(bleConnectionRegistryProvider).stopDiscovery(),
    disconnectAll:
        (reason) => ref
            .read(bleConnectionRegistryProvider)
            .requestDisconnectAll(reason),
  ),
);

@Riverpod(keepAlive: true)
class SignalModeNotifier extends _$SignalModeNotifier {
  SignalMode _requestedMode = SignalMode.off;
  // User-scoped output is closed until AuthNotifier activates a new session.
  bool _sessionOutputEnabled = false;
  SessionLease? _sessionLease;
  DeviceSignalControlTarget? _controlTarget;
  StreamSubscription<DeviceControlState>? _controlStateSubscription;
  bool _usesLegacyControlTarget = false;

  /// The mode last chosen by the user. During a story, [state] becomes
  /// [SignalMode.story] while this value preserves the mode whose controls the
  /// user should return to once the exclusive story session ends.
  SignalMode get requestedMode => _requestedMode;

  bool get isSessionOutputEnabled => _hasActiveSessionLease;

  bool get _hasActiveSessionLease {
    final lease = _sessionLease;
    return _sessionOutputEnabled && lease != null && lease.isCurrent;
  }

  /// Clears every Flutter-side BLE producer for a terminating account session.
  /// The lower BLE participant closes the sender/arbitrator gate afterwards.
  Future<void> terminateSessionOutput() async {
    if (_hasActiveSessionLease) {
      await _coordinate(
        const SelectSignalMode(SignalMode.off),
        currentMode: state,
      );
    }
    _sessionOutputEnabled = false;
    _sessionLease = null;
    final target = _controlTarget;
    _controlTarget = null;
    unawaited(_controlStateSubscription?.cancel());
    _controlStateSubscription = null;
    if (target != null && _usesLegacyControlTarget) {
      unawaited(
        ref.read(deviceSignalControlRegistryProvider).removeTarget(target),
      );
    }
    _usesLegacyControlTarget = false;
    _requestedMode = SignalMode.off;
    ref.read(devicePresetIntensityIntentProvider.notifier).state = (
      swing: 0,
      vibration: 0,
    );
    ref.read(deviceResonanceIntensityIntentProvider.notifier).state = (
      swing: 0,
      vibration: 0,
    );
    state = SignalMode.off;
  }

  /// Prepares Flutter-side BLE controls for a freshly initialized account.
  /// No previous intensity or mode is resumed automatically.
  void activateSessionOutput() {
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null) {
      _sessionOutputEnabled = false;
      _sessionLease = null;
      return;
    }
    _sessionLease = lease;
    _sessionOutputEnabled = true;
    _requestedMode = SignalMode.off;
    state = SignalMode.off;
    _registerDeviceControlTarget();
    if (_usesLegacyControlTarget) {
      ref
          .read(bleSignalArbitratorProvider)
          .activateSessionOutput(sessionGeneration: lease.generation);
    }
  }

  @override
  SignalMode build() {
    // Keep the coordinator alive with the notifier. Mode transitions are
    // migrated to this dependency incrementally as producers gain lease
    // binding support.
    ref.watch(signalControlCoordinatorProvider);
    final controlRegistry = ref.watch(deviceSignalControlRegistryProvider);
    ref.watch(deviceControlDomainLifecycleProvider);
    _authorizeMode(SignalMode.off);

    // Shared Device Connection Store is the only connection fact consumed by
    // signal control. Controller Flow owns scan UI, not BLE lifecycle truth.
    ref.listen<DeviceConnectionStoreState>(deviceConnectionStoreProvider, (
      prev,
      next,
    ) {
      final isSelectedTargetReady = next.currentTarget.isAvailable;
      if (isSelectedTargetReady) {
        // Use the Store publication directly. Derived providers may be
        // invalidated later in the same Riverpod flush; reading one here can
        // otherwise retain the previous connectionSessionId during a
        // reconnect and leave its stale control slot registered.
        _registerDeviceControlTarget(next.currentTarget);
      } else {
        _invalidateCurrentDeviceControlTarget();
      }
      if (!isSelectedTargetReady && state != SignalMode.off) {
        _requestedMode = SignalMode.off;
        state = SignalMode.off;
      }
    });
    // `ref.listen` does not replay the Store's current value. The Store can
    // legitimately be constructed before this notifier (notably after app
    // restoration), so adopt an already-ready selected target as well.
    final initialTarget = ref.read(deviceConnectionStoreProvider).currentTarget;
    if (initialTarget.isAvailable) {
      _registerDeviceControlTarget(initialTarget);
    }
    final domainSubscription = controlRegistry.domainRegistered.listen((
      domain,
    ) {
      final currentTarget = _controlTarget;
      if (currentTarget?.key == domain.target.key) {
        _adoptDomainIfAvailable(controlRegistry, currentTarget!);
      }
    });

    ref.onDispose(() {
      unawaited(_controlStateSubscription?.cancel());
      _controlStateSubscription = null;
      unawaited(domainSubscription.cancel());
    });

    return SignalMode.off;
  }

  Future<void> setMode(SignalMode mode) async {
    if (!_hasActiveSessionLease) return;
    if (mode == SignalMode.story) {
      throw ArgumentError.value(
        mode,
        'mode',
        'Story control must be entered through enterStoryControl',
      );
    }
    if (state == SignalMode.story) {
      AppLogger().info(
        '[Signal] ignored user mode switch to ${mode.name} while story controls Bluetooth',
      );
      return;
    }
    if (state == mode) {
      final intent = SelectSignalMode(mode);
      if (mode == SignalMode.resonance) {
        unawaited(_coordinateAllReadyTargets(intent));
      } else {
        unawaited(_coordinate(intent, currentMode: state));
      }
      return;
    }

    _requestedMode = mode;
    if (mode != SignalMode.preset) {
      // This is Device-owned compatibility intent, not Controller state.
      // Clear it at every hand-off so a later Controller composition cannot
      // replay a stale preset strength after Resonance, Story, or off takes
      // ownership.
      ref.read(devicePresetIntensityIntentProvider.notifier).state = (
        swing: 0,
        vibration: 0,
      );
    }
    if (mode != SignalMode.resonance) {
      ref.read(deviceResonanceIntensityIntentProvider.notifier).state = (
        swing: 0,
        vibration: 0,
      );
    }
    // [SignalControlCoordinator.handle] performs its business handoff before
    // its first await. Starting it unawaited preserves the synchronous UI-mode
    // contract while withholding all producer output until a lease is issued.
    // Resonance is one audio timeline and may intentionally drive every
    // ready Device at once.  Each target still receives an independent
    // Device lease; no target is inferred from the UI selection.
    final intent = SelectSignalMode(mode);
    if (mode == SignalMode.resonance || state == SignalMode.resonance) {
      unawaited(_coordinateAllReadyTargets(intent));
    } else {
      unawaited(_coordinate(intent, currentMode: state));
    }
    state = mode;
  }

  /// Called by either preset control surface before it changes a strength.
  /// The synchronous part of [setMode] stops resonance before the preset timer
  /// can emit its first packet.
  bool activatePresetForUserInput() {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    // A slider adjustment while preset already owns the exact target must not
    // reacquire the same lease. Reacquisition revokes the participant during
    // its own update and can discard the just-entered UI intent.
    if (state != SignalMode.preset) {
      unawaited(setMode(SignalMode.preset));
    }
    return true;
  }

  /// Called by the synchronous-resonance controls before a strength changes.
  bool activateResonanceForUserInput() {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (state == SignalMode.resonance) return true;
    unawaited(setMode(SignalMode.resonance));
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetSwingIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    final current = ref.read(devicePresetIntensityIntentProvider);
    ref.read(devicePresetIntensityIntentProvider.notifier).state = (
      swing: value.clamp(0, 100),
      vibration: current.vibration,
    );
    _stopPresetOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    final current = ref.read(devicePresetIntensityIntentProvider);
    ref.read(devicePresetIntensityIntentProvider.notifier).state = (
      swing: current.swing,
      vibration: value.clamp(0, 100),
    );
    _stopPresetOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a synchronous-resonance
  /// strength.
  bool setResonanceSwingIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activateResonanceForUserInput()) return false;
    final current = ref.read(deviceResonanceIntensityIntentProvider);
    ref.read(deviceResonanceIntensityIntentProvider.notifier).state = (
      swing: value.clamp(0, 100),
      vibration: current.vibration,
    );
    _stopResonanceOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a synchronous-resonance
  /// strength.
  bool setResonanceVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activateResonanceForUserInput()) return false;
    final current = ref.read(deviceResonanceIntensityIntentProvider);
    ref.read(deviceResonanceIntensityIntentProvider.notifier).state = (
      swing: current.swing,
      vibration: value.clamp(0, 100),
    );
    _stopResonanceOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// Compatibility safety boundary for callers that still submit resonance
  /// strengths through [SignalModeNotifier]. The concrete Resonance producer
  /// owns playback/synchronization; Device only revokes the active output mode
  /// once its neutral scalar intent is fully off.
  void _stopResonanceOutputWhenAllStrengthsAreZero() {
    if (state != SignalMode.resonance) return;
    final intensity = ref.read(deviceResonanceIntensityIntentProvider);
    if (intensity.swing != 0 || intensity.vibration != 0) return;
    unawaited(setMode(SignalMode.off));
  }

  /// The last channel being turned off is an output-mode transition, rather
  /// than only a local slider update. Route it through the coordinator so the
  /// active [BleOutputLease] is revoked and the arbitrator writes its standard
  /// zero-strength safety frame.
  void _stopPresetOutputWhenAllStrengthsAreZero() {
    if (state != SignalMode.preset) return;
    final intensity = ref.read(devicePresetIntensityIntentProvider);
    if (intensity.swing != 0 || intensity.vibration != 0) {
      return;
    }
    unawaited(setMode(SignalMode.off));
  }

  /// Story is an explicit exclusive hand-off, not a numerical priority win
  /// after Unity happens to send its first signal.
  Future<void> enterStoryControl() async {
    if (!_hasActiveSessionLease || state == SignalMode.story) return;

    final result = await _coordinate(
      const EnterStorySignalControl(),
      currentMode: state,
    );
    if (result is! SignalControlApplied) return;

    state = SignalMode.story;
  }

  /// Leaving a story never resumes an old non-zero signal. The selected
  /// waveforms remain available, while the user must explicitly enable output
  /// again.
  Future<void> exitStoryControl() {
    if (state != SignalMode.story) return Future<void>.value();
    final transition = _coordinate(
      const ExitStorySignalControl(),
      currentMode: state,
    );
    // Strengths were cleared when the story took control, so restoring the
    // user's selected mode only restores its UI context, never old output.
    state = _requestedMode;
    return transition.then<void>((_) {});
  }

  void _authorizeMode(SignalMode mode) {
    if (!_usesLegacyControlTarget) return;
    final source = switch (mode) {
      SignalMode.off => null,
      SignalMode.preset => SignalSource.preset,
      SignalMode.resonance => SignalSource.resonance,
      SignalMode.story => SignalSource.story,
    };
    ref.read(bleSignalArbitratorProvider).authorizeSource(source);
  }

  Future<SignalControlResult> _coordinate(
    SignalControlIntent intent, {
    required SignalMode currentMode,
  }) {
    final target = _controlTarget;
    if (target != null) {
      _adoptDomainIfAvailable(
        ref.read(deviceSignalControlRegistryProvider),
        target,
      );
      return ref
          .read(deviceSignalControlRegistryProvider)
          .handle(target, intent);
    }
    // Session activation registers the normal path above. Retain this
    // fallback for teardown ordering only; it must not become a second UI
    // ownership model.
    return ref
        .read(signalControlCoordinatorProvider)
        .handle(
          state: SignalControlState(
            mode: currentMode,
            requestedMode: _requestedMode,
            sessionOutputEnabled: _hasActiveSessionLease,
            deviceReady: ref.read(activeSignalDeviceTargetProvider).isAvailable,
          ),
          intent: intent,
        );
  }

  Future<void> _coordinateAllReadyTargets(SignalControlIntent intent) async {
    final registry = ref.read(deviceSignalControlRegistryProvider);
    final targets = ref
        .read(deviceConnectionFactsProvider)
        .readyOutputDevices
        .map(
          (device) => DeviceSignalControlTarget(
            logicalDeviceId: device.logicalDeviceId,
            connectionSessionId: device.connectionSessionId,
          ),
        )
        .toList(growable: false);
    // Focused legacy fixtures may install only the selected control slot and
    // deliberately omit a connection catalog. Keep that safe single-target
    // path while production fans out to every ready target above.
    if (targets.isEmpty) {
      await _coordinate(intent, currentMode: state);
      return;
    }
    await Future.wait<void>([
      for (final target in targets)
        registry.handle(target, intent).then<void>((_) {}),
    ]);
  }

  void _registerDeviceControlTarget([DeviceCurrentTarget? currentTarget]) {
    final target = resolveDeviceSignalControlTarget(
      currentTarget ?? ref.read(deviceConnectionStoreProvider).currentTarget,
    );
    if (target == null) {
      _invalidateCurrentDeviceControlTarget();
      return;
    }
    final registry = ref.read(deviceSignalControlRegistryProvider);
    final previousTarget = _controlTarget;
    if (previousTarget?.key == target.key) {
      _adoptDomainIfAvailable(registry, target);
      return;
    }
    // A reconnect is a new physical session. The former target must leave the
    // Registry even when it was supplied by the production domain lifecycle;
    // otherwise a stale unavailable slot remains observable beside the new
    // session and can be mistaken for a control domain.
    if (previousTarget != null) {
      unawaited(registry.removeTarget(previousTarget));
    }
    unawaited(_controlStateSubscription?.cancel());
    _controlStateSubscription = null;
    _controlTarget = target;

    // Registry lifecycle owns production domains. The notifier only selects
    // one of those domains for the current UI; it must not replace its
    // arbitrator, target set, or producers with the former global instances.
    if (registry.domainOf(target) != null) {
      _usesLegacyControlTarget = false;
      _controlStateSubscription = registry
          .watch(target)
          .listen(_onDeviceControlStateChanged);
      return;
    }

    // Compatibility for focused legacy fixtures and startup paths where the
    // Registry lifecycle has not yet supplied a ready target. Production
    // ready targets are reconciled by [DeviceControlDomainLifecycle].
    final arbitrator = ref.read(bleSignalArbitratorProvider);
    arbitrator.replaceOutputTargets(<BleDeviceOutputTarget>[
      BleDeviceOutputTarget(
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      ),
    ]);
    registry.register(
      target: target,
      coordinator: ref.read(signalControlCoordinatorProvider),
      arbitrator: arbitrator,
      isSessionOutputEnabled: () => _hasActiveSessionLease,
      isDeviceReady: () {
        final current = ref.read(activeSignalDeviceTargetProvider);
        return current.isAvailable &&
            current.logicalDeviceId == target.logicalDeviceId &&
            current.connectionSessionId == target.connectionSessionId;
      },
    );
    _usesLegacyControlTarget = true;
    _controlStateSubscription = registry
        .watch(target)
        .listen(_onDeviceControlStateChanged);
  }

  /// Ends the output authority for exactly the target that was selected while
  /// it was ready. This is deliberately target-scoped: a later reconnect must
  /// register a new connectionSessionId and acquire a new lease.
  void _invalidateCurrentDeviceControlTarget() {
    final target = _controlTarget;
    if (target == null || !_usesLegacyControlTarget) return;
    ref
        .read(bleSignalArbitratorProvider)
        .replaceOutputTargets(const <BleDeviceOutputTarget>[]);
    unawaited(
      ref
          .read(deviceSignalControlRegistryProvider)
          .invalidateTarget(
            target,
            reason: ControlRevocationReason.disconnected,
          ),
    );
  }

  void _onDeviceControlStateChanged(DeviceControlState controlState) {
    switch (controlState.status) {
      case DeviceControlStatus.granted:
        // The Device lifecycle grants the exact target/session directly to
        // the owning Feature participant before this UI-mode projection.
        // A grant from the previous asynchronous hand-off may arrive after a
        // newer user request has already updated [_requestedMode]. Do not let
        // that stale projection restore the old feature and clear the new
        // feature's UI intent. Story is the sole intentional exception: its
        // effective mode overlays the remembered requested mode.
        if (controlState.effectiveMode != SignalMode.story &&
            controlState.effectiveMode != _requestedMode) {
          return;
        }
        state = controlState.effectiveMode;
      case DeviceControlStatus.idle:
        // `watch()` first yields the slot's current idle snapshot. That
        // asynchronous initial delivery may arrive after a user has already
        // requested a non-off mode, while the coordinator is acquiring its
        // target-scoped lease. It is not a revocation fact and must not
        // overwrite the pending UI intent. A completed off transition has
        // already synchronously set [state] to off, so it remains safe to
        // project idle in that case.
        if (state != SignalMode.off) return;
        state = SignalMode.off;
      case DeviceControlStatus.revoked:
      case DeviceControlStatus.unavailable:
        _requestedMode = SignalMode.off;
        state = SignalMode.off;
      case DeviceControlStatus.transitioning:
        // The caller has already synchronously exposed the target UI mode.
        // Do not flicker to off while the BLE safety-stop barrier is pending.
        break;
    }
  }

  void _adoptDomainIfAvailable(
    DeviceSignalControlRegistry registry,
    DeviceSignalControlTarget target,
  ) {
    if (!_usesLegacyControlTarget || registry.domainOf(target) == null) return;
    // registerDomain has already replaced the compatibility slot for this
    // exact key. Removing it here would dispose the newly created domain.
    ref
        .read(bleSignalArbitratorProvider)
        .replaceOutputTargets(const <BleDeviceOutputTarget>[]);
    _usesLegacyControlTarget = false;
    unawaited(_controlStateSubscription?.cancel());
    _controlStateSubscription = registry
        .watch(target)
        .listen(_onDeviceControlStateChanged);
  }
}
