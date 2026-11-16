import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_device_output_router.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/story_output_lease_binding.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/file_manager.dart';
import '../connection/device_connection_store.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../resonance/application/providers/audio_analysis_providers.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../../../resonance/application/providers/resonance_providers.dart';
import '../../../resonance/application/providers/signal_providers.dart'
    show
        SignalAnalysisStatus,
        resonanceIntensityNotifierProvider,
        signalAnalysisStatusProvider,
        signalSyncServiceProvider;
import '../../../resonance/application/services/signal_sync_service.dart';
import '../../../resonance/domain/models/player_state.dart';
import '../../../resonance/domain/models/signal_timeline.dart';
import 'device_signal_control_registry.dart';
import 'device_current_target_resolver.dart';
import 'device_control_domain.dart';
import 'device_control_domain_lifecycle.dart';
import 'device_output_participant_registry.dart';
import 'device_resonance_signal_output_provider.dart';
import 'device_story_output_access.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

part 'device_control_providers.g.dart';

/// The mode selected by the user, independent from a temporary story overlay.
final requestedSignalModeProvider = Provider<SignalMode>((ref) {
  ref.watch(signalModeNotifierProvider);
  return ref.read(signalModeNotifierProvider.notifier).requestedMode;
});

/// The typed current Device target consumed by signal control.
final activeSignalDeviceTargetProvider = Provider<DeviceCurrentTarget>((ref) {
  return ref.watch(deviceCurrentTargetProvider);
});

/// Compatibility Registry projection for callers that still require it.
///
/// New Device control code must consume [activeSignalDeviceTargetProvider].
final activeSignalDeviceConnectionProvider = Provider<BleManagedConnection?>((
  ref,
) {
  final target = ref.watch(activeSignalDeviceTargetProvider);
  if (resolveDeviceSignalControlTarget(target) == null ||
      target.logicalDeviceId == null) {
    return null;
  }
  return ref
      .watch(deviceConnectionStoreProvider)
      .deviceOf(target.logicalDeviceId!)
      ?.managedConnection;
});

final signalControlCoordinatorProvider = Provider<SignalControlCoordinator>((
  ref,
) {
  final arbitrator = ref.watch(bleSignalArbitratorProvider);
  return SignalControlCoordinator(
    arbitrator: arbitrator,
    policy: const SignalArbitrationPolicy(),
    capability: const DeviceOutputCapability(),
    stopPreset: () => ref.read(waveformPlayerServiceProvider).stop(),
    stopResonance: () => ref.read(signalSyncServiceProvider).stop(),
    clearPreset:
        () =>
            ref
                .read(oneControllerStateNotifierProvider.notifier)
                .resetIntensities(),
    clearResonance:
        () =>
            ref
                .read(resonanceIntensityNotifierProvider.notifier)
                .resetIntensities(),
    bindPresetLease:
        (lease) =>
            ref.read(waveformPlayerServiceProvider).bindOutputLease(lease),
    bindResonanceLease:
        (lease) =>
            ref.read(deviceResonanceSignalOutputProvider).bindLease(lease),
    bindStoryLease:
        (lease) => ref.read(storyOutputLeaseBindingProvider).update(lease),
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

/// Feature producers register target-scoped output participants here. Device
/// owns their attach/revoke/detach lifecycle but does not construct them.
final deviceOutputParticipantRegistryProvider =
    Provider<DeviceOutputParticipantRegistry>((ref) {
      final registry = DeviceOutputParticipantRegistry();
      ref.onDispose(registry.dispose);
      return registry;
    });

/// Story's target-scoped Device output port. Story must not inspect a control
/// domain or resolve a BLE arbitrator by itself.
final deviceStoryOutputAccessProvider = Provider<DeviceStoryOutputAccess>((
  ref,
) {
  return DeviceStoryOutputAccess(
    controlRegistry: ref.watch(deviceSignalControlRegistryProvider),
    fallbackArbitrator: ref.watch(bleSignalArbitratorProvider),
    fallbackLeaseBinding: ref.watch(storyOutputLeaseBindingProvider),
  );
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
  final playbackRegistry = ref.watch(waveformPlaybackRegistryProvider);
  final sessionLifecycle = ref.watch(sessionLifecycleProvider);
  final lifecycle = DeviceControlDomainLifecycle(
    targetLifecycle: connectionRegistry.outputTargetLifecycle,
    readyTargetsSnapshot: () => connectionRegistry.outputTargetsSnapshot,
    controlRegistry: controlRegistry,
    participantRegistry: participantRegistry,
    createDomain:
        (target) => DeviceControlDomain(
          target: target,
          router: router,
          playbackRegistry: playbackRegistry,
          getPlaybackPosition:
              () => ref.read(audioPlayerServiceProvider).player.position,
        ),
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

  SessionLease? get _activeSessionLease {
    final lease = _sessionLease;
    return _sessionOutputEnabled && lease != null && lease.isCurrent
        ? lease
        : null;
  }

  bool _isCurrentLease(SessionLease lease) {
    return _sessionOutputEnabled &&
        identical(_sessionLease, lease) &&
        lease.isCurrent;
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
    ref.read(signalSyncServiceProvider).stop();
    ref.read(waveformPlayerServiceProvider).stop();
    ref.read(resonanceIntensityNotifierProvider.notifier).resetIntensities();
    ref.read(oneControllerStateNotifierProvider.notifier).resetIntensities();
    state = SignalMode.off;
    ref
        .read(playerStateNotifierProvider.notifier)
        .setSignalMode(SignalMode.off);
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
    ref
        .read(playerStateNotifierProvider.notifier)
        .setSignalMode(SignalMode.off);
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
    ref.listen(playerStateNotifierProvider, (prev, next) {
      if (prev?.currentEntry?.id != next.currentEntry?.id) {
        _onEntryChanged(next);
      }
      if (prev?.isPlaying != next.isPlaying) {
        _onPlayingChanged(next);
      }
    });
    // Controller and Resonance screens may update their UI state directly
    // (for example a waveform picker). Mirror those changes only into the
    // selected production domain; other ready devices retain their own
    // producer state and lease.
    ref.listen(oneControllerStateNotifierProvider, (_, __) {
      _syncSelectedPresetProducer();
    });
    ref.listen(resonanceIntensityNotifierProvider, (_, __) {
      _syncSelectedResonanceProducer();
    });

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
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      }
    });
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
      unawaited(_coordinate(SelectSignalMode(mode), currentMode: state));
      return;
    }

    _requestedMode = mode;
    final playerState = ref.read(playerStateNotifierProvider);
    // [SignalControlCoordinator.handle] performs its business handoff before
    // its first await. Starting it unawaited preserves the synchronous UI-mode
    // contract while withholding all producer output until a lease is issued.
    unawaited(_coordinate(SelectSignalMode(mode), currentMode: state));
    state = mode;
    ref.read(playerStateNotifierProvider.notifier).setSignalMode(mode);

    if (mode == SignalMode.resonance &&
        playerState.isPlaying &&
        playerState.currentEntry != null) {
      await _startSync(playerState.currentEntry!.id);
    }
  }

  /// Called by either preset control surface before it changes a strength.
  /// The synchronous part of [setMode] stops resonance before the preset timer
  /// can emit its first packet.
  bool activatePresetForUserInput() {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    unawaited(setMode(SignalMode.preset));
    return true;
  }

  /// Called by the synchronous-resonance controls before a strength changes.
  bool activateResonanceForUserInput() {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (state == SignalMode.resonance) {
      final playerState = ref.read(playerStateNotifierProvider);
      final SignalSyncService syncService =
          _selectedDomain?.resonanceProducer ??
          ref.read(signalSyncServiceProvider)!;
      if (!syncService.isActive &&
          playerState.isPlaying &&
          playerState.currentEntry != null) {
        unawaited(_startSync(playerState.currentEntry!.id));
      }
      return true;
    }
    unawaited(setMode(SignalMode.resonance));
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetSwingIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    ref
        .read(oneControllerStateNotifierProvider.notifier)
        .setSwingIntensity(value);
    _syncSelectedPresetProducer();
    _stopPresetOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    ref
        .read(oneControllerStateNotifierProvider.notifier)
        .setVibrationIntensity(value);
    _syncSelectedPresetProducer();
    _stopPresetOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a synchronous-resonance
  /// strength.
  bool setResonanceSwingIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activateResonanceForUserInput()) return false;
    ref
        .read(resonanceIntensityNotifierProvider.notifier)
        .setSwingIntensity(value);
    _syncSelectedResonanceProducer();
    _stopResonanceOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a synchronous-resonance
  /// strength.
  bool setResonanceVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activateResonanceForUserInput()) return false;
    ref
        .read(resonanceIntensityNotifierProvider.notifier)
        .setVibrationIntensity(value);
    _syncSelectedResonanceProducer();
    _stopResonanceOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The last channel being turned off is an output-mode transition, rather
  /// than only a local slider update. Route it through the coordinator so the
  /// active [BleOutputLease] is revoked and the arbitrator writes its standard
  /// zero-strength safety frame.
  void _stopPresetOutputWhenAllStrengthsAreZero() {
    if (state != SignalMode.preset) return;
    final controllerState = ref.read(oneControllerStateNotifierProvider);
    if (controllerState.swingIntensity != 0 ||
        controllerState.vibrationIntensity != 0) {
      return;
    }
    unawaited(setMode(SignalMode.off));
  }

  void _stopResonanceOutputWhenAllStrengthsAreZero() {
    if (state != SignalMode.resonance) return;
    final intensity = ref.read(resonanceIntensityNotifierProvider);
    if (intensity.swing != 0 || intensity.vibration != 0) return;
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
    ref
        .read(playerStateNotifierProvider.notifier)
        .setSignalMode(SignalMode.story);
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
    ref.read(playerStateNotifierProvider.notifier).setSignalMode(state);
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

  void _registerDeviceControlTarget([DeviceCurrentTarget? currentTarget]) {
    final target = resolveDeviceSignalControlTarget(
      currentTarget ?? ref.read(activeSignalDeviceTargetProvider),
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
        state = controlState.effectiveMode;
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(controlState.effectiveMode);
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
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      case DeviceControlStatus.revoked:
      case DeviceControlStatus.unavailable:
        _requestedMode = SignalMode.off;
        state = SignalMode.off;
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      case DeviceControlStatus.transitioning:
        // The caller has already synchronously exposed the target UI mode.
        // Do not flicker to off while the BLE safety-stop barrier is pending.
        break;
    }
  }

  DeviceControlDomain? get _selectedDomain {
    final target = _controlTarget;
    if (target == null || _usesLegacyControlTarget) return null;
    return ref.read(deviceSignalControlRegistryProvider).domainOf(target);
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

  void _syncSelectedPresetProducer() {
    final domain = _selectedDomain;
    if (domain == null) return;
    final controllerState = ref.read(oneControllerStateNotifierProvider);
    domain.presetProducer.update(
      swingWaveform: controllerState.selectedSwingWaveform,
      vibrationWaveform: controllerState.selectedVibrationWaveform,
      swingIntensity: controllerState.swingIntensity,
      vibrationIntensity: controllerState.vibrationIntensity,
    );
  }

  void _syncSelectedResonanceProducer() {
    final domain = _selectedDomain;
    if (domain == null) return;
    final intensity = ref.read(resonanceIntensityNotifierProvider);
    domain.resonanceProducer.setIntensity(
      swingPercent: intensity.swing,
      vibrationPercent: intensity.vibration,
    );
  }

  Future<void> _startSync(int entryId) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'resonance-signal-sync');
    final repo = ref.read(resonanceRepositoryProvider);
    final SignalSyncService syncService =
        _selectedDomain?.resonanceProducer ??
        ref.read(signalSyncServiceProvider)!;

    try {
      var signalPath = await repo.getSignalFilePathForEntry(entryId);
      if (!_isCurrentLease(lease)) return;

      // Auto-generate signal file if none exists
      if (signalPath == null) {
        final entry = await repo.getEntry(entryId);
        if (!_isCurrentLease(lease) || entry == null) return;

        ref.read(signalAnalysisStatusProvider.notifier).state =
            SignalAnalysisStatus.analyzing;
        try {
          final analysisService = ref.read(audioAnalysisServiceProvider);
          final fileManager = ref.read(fileManagerProvider);
          final generatedPath = await analysisService.analyzeAndSave(
            audioFilePath: entry.filePath,
            entryId: entryId,
            importDir: fileManager.getImportDirectory(),
          );
          if (!_isCurrentLease(lease)) return;
          await repo.insertSignalFile(entryId, generatedPath);
          if (!_isCurrentLease(lease)) return;
          signalPath = generatedPath;
        } catch (e) {
          AppLogger().warning(
            '[Signal] Analysis failed for entry $entryId: $e',
          );
          return;
        } finally {
          if (_isCurrentLease(lease)) {
            ref.read(signalAnalysisStatusProvider.notifier).state =
                SignalAnalysisStatus.idle;
          }
        }
      }

      final content = await File(signalPath).readAsString();
      if (!_isCurrentLease(lease)) return;
      final data = json.decode(content) as Map<String, dynamic>;
      final timeline = SignalTimeline.fromJson(data);
      final playerState = ref.read(playerStateNotifierProvider);
      if (!_isCurrentLease(lease) ||
          state != SignalMode.resonance ||
          !playerState.isPlaying ||
          playerState.currentEntry?.id != entryId) {
        return;
      }
      syncService.start(timeline, isPlaybackActive: playerState.isPlaying);
    } catch (_) {
      // Signal file not available or invalid
    } finally {
      registration.complete();
    }
  }

  void _onEntryChanged(PlayerState playerState) {
    if (_hasActiveSessionLease &&
        state == SignalMode.resonance &&
        playerState.isPlaying &&
        playerState.currentEntry != null) {
      _startSync(playerState.currentEntry!.id);
    }
  }

  void _onPlayingChanged(PlayerState playerState) {
    final SignalSyncService syncService =
        _selectedDomain?.resonanceProducer ??
        ref.read(signalSyncServiceProvider)!;
    if (!_hasActiveSessionLease || state != SignalMode.resonance) return;

    if (playerState.isPlaying) {
      syncService.resume();
      if (!syncService.hasTimeline && playerState.currentEntry != null) {
        unawaited(_startSync(playerState.currentEntry!.id));
      }
    } else {
      syncService.pause();
    }
  }
}
