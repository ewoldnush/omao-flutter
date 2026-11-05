import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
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
import '../../../controller/application/providers/controller_connection_flow.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../domain/models/player_state.dart';
import '../../domain/models/signal_timeline.dart';
import '../services/signal_sync_service.dart';
import '../services/signal_control_coordinator.dart';
import '../services/signal_arbitration_policy.dart';
import '../services/device_signal_control_registry.dart';
import 'audio_analysis_providers.dart';
import 'player_providers.dart';
import 'resonance_providers.dart';

part 'signal_providers.g.dart';

/// 音频信号分析状态，用于 UI 显示进度反馈。
enum SignalAnalysisStatus { idle, analyzing }

/// 全局信号分析状态 provider，UI 监听此状态显示/隐藏进度弹窗。
final signalAnalysisStatusProvider = StateProvider<SignalAnalysisStatus>(
  (ref) => SignalAnalysisStatus.idle,
);

/// The mode selected by the user, independent from a temporary story overlay.
final requestedSignalModeProvider = Provider<SignalMode>((ref) {
  ref.watch(signalModeNotifierProvider);
  return ref.read(signalModeNotifierProvider.notifier).requestedMode;
});

/// The Registry Entry selected as the current Controller operation target.
///
/// Selection chooses where this control surface sends output. It remains a
/// Controller UI/business concern and never takes ownership of a Registry
/// Entry's connection or recovery lifecycle.
final activeSignalDeviceConnectionProvider = Provider<BleManagedConnection?>((
  ref,
) {
  final flow = ref.watch(controllerConnectionFlowProvider);
  final selectedLogicalDeviceId = flow.selectedLogicalDeviceId;
  if (selectedLogicalDeviceId != null) {
    final selected =
        flow.managedConnections
            .where(
              (connection) =>
                  connection.logicalDeviceId == selectedLogicalDeviceId,
            )
            .firstOrNull;
    if (selected == null ||
        selected.state != BleConnectionState.ready ||
        !selected.isOutputAvailable) {
      return null;
    }
    return selected;
  }

  // Compatibility for a surface which becomes active before the user has
  // selected a Controller target. Once selected, never silently route output
  // to another ready device.
  for (final connection in flow.managedConnections) {
    if (connection.state == BleConnectionState.ready &&
        connection.isOutputAvailable) {
      return connection;
    }
  }
  return null;
});

@Riverpod(keepAlive: true)
SignalSyncService signalSyncService(Ref ref) {
  final arbitrator = ref.watch(bleSignalArbitratorProvider);
  final audioPlayer = ref.read(audioPlayerServiceProvider);
  final service = SignalSyncService(
    arbitrator: arbitrator,
    getPosition: () => audioPlayer.player.position,
  );
  ref.onDispose(() => service.dispose());
  return service;
}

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
                .read(controllerStateNotifierProvider.notifier)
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
        (lease) => ref.read(signalSyncServiceProvider).bindOutputLease(lease),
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

@Riverpod(keepAlive: true)
class SignalModeNotifier extends _$SignalModeNotifier {
  SignalMode _requestedMode = SignalMode.off;
  // User-scoped output is closed until AuthNotifier activates a new session.
  bool _sessionOutputEnabled = false;
  SessionLease? _sessionLease;
  DeviceSignalControlTarget? _controlTarget;
  StreamSubscription<DeviceControlState>? _controlStateSubscription;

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
    if (target != null) {
      unawaited(
        ref.read(deviceSignalControlRegistryProvider).removeTarget(target),
      );
    }
    _requestedMode = SignalMode.off;
    ref.read(signalSyncServiceProvider).stop();
    ref.read(waveformPlayerServiceProvider).stop();
    ref.read(resonanceIntensityNotifierProvider.notifier).resetIntensities();
    ref.read(controllerStateNotifierProvider.notifier).resetIntensities();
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
    ref
        .read(bleSignalArbitratorProvider)
        .activateSessionOutput(sessionGeneration: lease.generation);
    _registerDeviceControlTarget();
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
    ref.watch(deviceSignalControlRegistryProvider);
    _authorizeMode(SignalMode.off);
    ref.listen(playerStateNotifierProvider, (prev, next) {
      if (prev?.currentEntry?.id != next.currentEntry?.id) {
        _onEntryChanged(next);
      }
      if (prev?.isPlaying != next.isPlaying) {
        _onPlayingChanged(next);
      }
    });

    // 连接 flow 已处理底层 degraded/disconnected 及会话租约；信号状态
    // 只响应其归一化后的断连，避免绕过连接状态边界。
    ref.listen(controllerConnectionFlowProvider, (prev, next) {
      if (next.isConnected) {
        _registerDeviceControlTarget();
      }
      if (!next.isConnected && state != SignalMode.off) {
        unawaited(
          _coordinate(
            const SelectSignalMode(SignalMode.off),
            currentMode: state,
          ),
        );
        _requestedMode = SignalMode.off;
        state = SignalMode.off;
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      }
    });

    ref.onDispose(() {
      unawaited(_controlStateSubscription?.cancel());
      _controlStateSubscription = null;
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
      final syncService = ref.read(signalSyncServiceProvider);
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
    ref.read(controllerStateNotifierProvider.notifier).setSwingIntensity(value);
    _stopPresetOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    ref
        .read(controllerStateNotifierProvider.notifier)
        .setVibrationIntensity(value);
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
    _stopResonanceOutputWhenAllStrengthsAreZero();
    return true;
  }

  /// The last channel being turned off is an output-mode transition, rather
  /// than only a local slider update. Route it through the coordinator so the
  /// active [BleOutputLease] is revoked and the arbitrator writes its standard
  /// zero-strength safety frame.
  void _stopPresetOutputWhenAllStrengthsAreZero() {
    if (state != SignalMode.preset) return;
    final controllerState = ref.read(controllerStateNotifierProvider);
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
            deviceReady: ref.read(controllerConnectionFlowProvider).isConnected,
          ),
          intent: intent,
        );
  }

  void _registerDeviceControlTarget() {
    final targetConnection = ref.read(activeSignalDeviceConnectionProvider);
    final arbitrator = ref.read(bleSignalArbitratorProvider);
    if (targetConnection == null || targetConnection.connectionSessionId <= 0) {
      arbitrator.replaceOutputTargets(const <BleDeviceOutputTarget>[]);
      return;
    }
    final target = DeviceSignalControlTarget(
      logicalDeviceId: targetConnection.logicalDeviceId,
      connectionSessionId: targetConnection.connectionSessionId,
    );
    arbitrator.replaceOutputTargets(<BleDeviceOutputTarget>[
      BleDeviceOutputTarget(
        logicalDeviceId: targetConnection.logicalDeviceId,
        connectionSessionId: targetConnection.connectionSessionId,
      ),
    ]);
    final previousTarget = _controlTarget;
    if (previousTarget?.key == target.key) return;
    final registry = ref.read(deviceSignalControlRegistryProvider);
    if (previousTarget != null) {
      unawaited(registry.removeTarget(previousTarget));
    }
    registry.register(
      target: target,
      coordinator: ref.read(signalControlCoordinatorProvider),
      arbitrator: arbitrator,
      isSessionOutputEnabled: () => _hasActiveSessionLease,
      isDeviceReady: () {
        final current = ref.read(activeSignalDeviceConnectionProvider);
        return current?.state == BleConnectionState.ready &&
            current?.isOutputAvailable == true &&
            current?.logicalDeviceId == targetConnection.logicalDeviceId;
      },
    );
    unawaited(_controlStateSubscription?.cancel());
    _controlTarget = target;
    _controlStateSubscription = registry
        .watch(target)
        .listen(_onDeviceControlStateChanged);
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

  Future<void> _startSync(int entryId) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'resonance-signal-sync');
    final repo = ref.read(resonanceRepositoryProvider);
    final syncService = ref.read(signalSyncServiceProvider);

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
    final syncService = ref.read(signalSyncServiceProvider);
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

/// 共鸣模式专用的强度状态，与控制器页面的预设强度独立。
@Riverpod(keepAlive: true)
class ResonanceIntensityNotifier extends _$ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration}) build() {
    // 连接 flow 已处理底层 degraded/disconnected 及会话租约。
    ref.listen(controllerConnectionFlowProvider, (prev, next) {
      if (!next.isConnected) {
        state = (swing: 0, vibration: 0);
      }
    });
    return (swing: 0, vibration: 0);
  }

  void setSwingIntensity(int value) {
    state = (swing: value, vibration: state.vibration);
    _applyToSyncService();
  }

  void setVibrationIntensity(int value) {
    state = (swing: state.swing, vibration: value);
    _applyToSyncService();
  }

  void resetIntensities() {
    state = (swing: 0, vibration: 0);
    _applyToSyncService();
  }

  void _applyToSyncService() {
    ref
        .read(signalSyncServiceProvider)
        .setIntensity(
          swingPercent: state.swing,
          vibrationPercent: state.vibration,
        );
  }
}
