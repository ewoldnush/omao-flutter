import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../device/application/connection/device_connection_store.dart';
import '../services/signal_sync_service.dart';
import 'player_providers.dart';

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

/// 共鸣模式专用的强度状态，与控制器页面的预设强度独立。
@Riverpod(keepAlive: true)
class ResonanceIntensityNotifier extends _$ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration}) build() {
    ref.listen<DeviceConnectionStoreState>(deviceConnectionStoreProvider, (
      prev,
      next,
    ) {
      if (next.selectedDevice?.isOutputAvailable != true) {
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
