import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/file_manager.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../domain/models/player_state.dart';
import '../../domain/models/signal_timeline.dart';
import '../services/signal_sync_service.dart';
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

@Riverpod(keepAlive: true)
class SignalModeNotifier extends _$SignalModeNotifier {
  SignalMode _requestedMode = SignalMode.off;
  // User-scoped output is closed until AuthNotifier activates a new session.
  bool _sessionOutputEnabled = false;
  SessionLease? _sessionLease;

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
    _sessionOutputEnabled = false;
    _sessionLease = null;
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
    ref
        .read(playerStateNotifierProvider.notifier)
        .setSignalMode(SignalMode.off);
  }

  @override
  SignalMode build() {
    _authorizeMode(SignalMode.off);
    ref.listen(playerStateNotifierProvider, (prev, next) {
      if (prev?.currentEntry?.id != next.currentEntry?.id) {
        _onEntryChanged(next);
      }
      if (prev?.isPlaying != next.isPlaying) {
        _onPlayingChanged(next);
      }
    });

    // 蓝牙断开时重置信号模式为 off，停止同步服务。
    ref.listen(connectionStateProvider, (prev, next) {
      final connState = next.valueOrNull;
      if ((connState == BleConnectionState.disconnected ||
              connState == BleConnectionState.degraded) &&
          state != SignalMode.off) {
        final syncService = ref.read(signalSyncServiceProvider);
        syncService.stop();
        _requestedMode = SignalMode.off;
        _authorizeMode(SignalMode.off);
        state = SignalMode.off;
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      }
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
      _authorizeMode(mode);
      return;
    }

    _requestedMode = mode;

    final syncService = ref.read(signalSyncServiceProvider);
    final playerState = ref.read(playerStateNotifierProvider);
    final waveformPlayer = ref.read(waveformPlayerServiceProvider);

    // Stop the old engine before exposing the target mode. This makes every
    // mode switch a hand-off instead of two timers competing for BLE output.
    if (state == SignalMode.resonance && mode != SignalMode.resonance) {
      syncService.stop();
    }
    if (state == SignalMode.preset && mode != SignalMode.preset) {
      waveformPlayer.stop();
    }

    // A destination always starts from zero. We retain waveform selection, but
    // never resume a previously running strength implicitly after a hand-off.
    if (mode != SignalMode.resonance) {
      ref.read(resonanceIntensityNotifierProvider.notifier).resetIntensities();
    }
    if (mode != SignalMode.preset) {
      ref.read(controllerStateNotifierProvider.notifier).resetIntensities();
    }

    _authorizeMode(mode);
    state = mode;
    ref.read(playerStateNotifierProvider.notifier).setSignalMode(mode);

    if (mode == SignalMode.resonance && playerState.currentEntry != null) {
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
      if (!syncService.isActive && playerState.currentEntry != null) {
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
    return true;
  }

  /// The only production entry point for changing a preset strength.
  bool setPresetVibrationIntensity(int value) {
    if (!_hasActiveSessionLease || state == SignalMode.story) return false;
    if (value > 0 && !activatePresetForUserInput()) return false;
    ref
        .read(controllerStateNotifierProvider.notifier)
        .setVibrationIntensity(value);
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
    return true;
  }

  /// Story is an explicit exclusive hand-off, not a numerical priority win
  /// after Unity happens to send its first signal.
  Future<void> enterStoryControl() async {
    if (!_hasActiveSessionLease || state == SignalMode.story) return;

    final syncService = ref.read(signalSyncServiceProvider);
    final waveformPlayer = ref.read(waveformPlayerServiceProvider);
    syncService.stop();
    waveformPlayer.stop();
    ref.read(resonanceIntensityNotifierProvider.notifier).resetIntensities();
    ref.read(controllerStateNotifierProvider.notifier).resetIntensities();
    ref
        .read(bleSignalArbitratorProvider)
        .beginExclusiveControl(SignalSource.story);

    state = SignalMode.story;
    ref
        .read(playerStateNotifierProvider.notifier)
        .setSignalMode(SignalMode.story);
  }

  /// Leaving a story never resumes an old non-zero signal. The selected
  /// waveforms remain available, while the user must explicitly enable output
  /// again.
  void exitStoryControl() {
    if (state != SignalMode.story) return;
    ref
        .read(bleSignalArbitratorProvider)
        .endExclusiveControl(SignalSource.story);
    // Strengths were cleared when the story took control, so restoring the
    // user's selected mode only restores its UI context, never old output.
    _authorizeMode(_requestedMode);
    state = _requestedMode;
    ref.read(playerStateNotifierProvider.notifier).setSignalMode(state);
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
      if (!_isCurrentLease(lease) ||
          state != SignalMode.resonance ||
          ref.read(playerStateNotifierProvider).currentEntry?.id != entryId) {
        return;
      }
      syncService.start(timeline);
    } catch (_) {
      // Signal file not available or invalid
    } finally {
      registration.complete();
    }
  }

  void _onEntryChanged(PlayerState playerState) {
    if (_hasActiveSessionLease &&
        state == SignalMode.resonance &&
        playerState.currentEntry != null) {
      _startSync(playerState.currentEntry!.id);
    }
  }

  void _onPlayingChanged(PlayerState playerState) {
    final syncService = ref.read(signalSyncServiceProvider);
    if (!_hasActiveSessionLease || state != SignalMode.resonance) return;

    if (playerState.isPlaying) {
      syncService.resume();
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
    // 蓝牙断开时两个电机强度归零。
    ref.listen(connectionStateProvider, (prev, next) {
      final connState = next.valueOrNull;
      if (connState == BleConnectionState.disconnected ||
          connState == BleConnectionState.degraded) {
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
