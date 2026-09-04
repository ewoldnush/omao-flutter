import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/logging/app_logger.dart';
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
  @override
  SignalMode build() {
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
        state = SignalMode.off;
        ref
            .read(playerStateNotifierProvider.notifier)
            .setSignalMode(SignalMode.off);
      }
    });

    return SignalMode.off;
  }

  Future<void> setMode(SignalMode mode) async {
    final syncService = ref.read(signalSyncServiceProvider);
    final playerState = ref.read(playerStateNotifierProvider);
    final arbitrator = ref.read(bleSignalArbitratorProvider);
    final waveformPlayer = ref.read(waveformPlayerServiceProvider);
    final isSwitchingBetweenControlModes =
        (state == SignalMode.resonance && mode == SignalMode.preset) ||
        (state == SignalMode.preset && mode == SignalMode.resonance);

    // 离开共鸣模式时停止共鸣信号
    if (state == SignalMode.resonance && mode != SignalMode.resonance) {
      syncService.stop();
    }

    // 切到非预设模式时，真正关闭预设波形，避免后台定时器继续发包。
    if (mode != SignalMode.preset) {
      if (waveformPlayer.isPlaying) {
        waveformPlayer.stop();
      }
      arbitrator.releaseSource(SignalSource.preset);
    }

    if (isSwitchingBetweenControlModes) {
      // 两种控制模式互切时，目标模式必须从“关”开始，避免沿用上一次档位。
      if (mode == SignalMode.resonance) {
        ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .resetIntensities();
      } else if (mode == SignalMode.preset) {
        ref.read(controllerStateNotifierProvider.notifier).resetIntensities();
      }
    }

    if (mode == SignalMode.resonance && playerState.currentEntry != null) {
      // 进入共鸣模式前释放预设信号源，避免两者同时竞争
      arbitrator.releaseSource(SignalSource.preset);
      await _startSync(playerState.currentEntry!.id);
    }

    state = mode;
    ref.read(playerStateNotifierProvider.notifier).setSignalMode(mode);
  }

  Future<void> _startSync(int entryId) async {
    final repo = ref.read(resonanceRepositoryProvider);
    final syncService = ref.read(signalSyncServiceProvider);

    var signalPath = await repo.getSignalFilePathForEntry(entryId);

    // Auto-generate signal file if none exists
    if (signalPath == null) {
      final entry = await repo.getEntry(entryId);
      if (entry == null) return;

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
        await repo.insertSignalFile(entryId, generatedPath);
        signalPath = generatedPath;
      } catch (e) {
        AppLogger().warning('[Signal] Analysis failed for entry $entryId: $e');
        return;
      } finally {
        ref.read(signalAnalysisStatusProvider.notifier).state =
            SignalAnalysisStatus.idle;
      }
    }

    try {
      final content = await File(signalPath).readAsString();
      final data = json.decode(content) as Map<String, dynamic>;
      final timeline = SignalTimeline.fromJson(data);
      syncService.start(timeline);
    } catch (_) {
      // Signal file not available or invalid
    }
  }

  void _onEntryChanged(PlayerState playerState) {
    if (state == SignalMode.resonance && playerState.currentEntry != null) {
      _startSync(playerState.currentEntry!.id);
    }
  }

  void _onPlayingChanged(PlayerState playerState) {
    final syncService = ref.read(signalSyncServiceProvider);
    if (state != SignalMode.resonance) return;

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
