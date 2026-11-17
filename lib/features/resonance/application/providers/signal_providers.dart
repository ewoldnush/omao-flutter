import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../device/application/connection/device_connection_store.dart';
import '../../../device/application/control/device_output_participant_registry.dart';
import '../../../device/application/control/device_control_providers.dart'
    show deviceSignalControlRegistryProvider;
import '../../../device/application/control/device_output_participant_providers.dart';
import '../../../device/application/control/device_current_target_resolver.dart';
import '../../../device/application/control/device_resonance_signal_output.dart';
import '../../../device/application/control/device_session_signal_output_port.dart';
import '../../../device/application/control/device_signal_output_port.dart';
import '../../../../core/devices/models/device_channel.dart';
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
  final audioPlayer = ref.read(audioPlayerServiceProvider);
  final output = _SelectedResonanceOutput(ref);
  final service = SignalSyncService(
    output: output,
    getPosition: () => audioPlayer.player.position,
  );
  final participants = ref.read(deviceOutputParticipantRegistryProvider);
  participants.registerFactory(
    source: DeviceOutputParticipantSource.resonance,
    factory: (target, output) => _ResonanceOutputParticipant(service),
  );
  ref.onDispose(() {
    // A ProviderContainer disposes its elements in an implementation-defined
    // order. Do not resolve another provider while this output is shutting
    // down: the Device providers may already be gone. Device lifecycle owns
    // the corresponding safety stop for the target/session.
    output.deactivate();
    participants.unregisterFactory(DeviceOutputParticipantSource.resonance);
    service.dispose();
  });
  return service;
}

class _ResonanceOutputParticipant implements DeviceOutputParticipant {
  _ResonanceOutputParticipant(this._service);

  final SignalSyncService _service;

  @override
  void clearIntent() => _service.stop();

  @override
  void dispose() => _service.stop();

  @override
  void onOutputGranted() {}

  @override
  void onOutputRevoked() => _service.stop();

  @override
  void stop() => _service.stop();
}

class _SelectedResonanceOutput implements DeviceResonanceSignalOutput {
  _SelectedResonanceOutput(this._ref);

  final Ref _ref;
  var _active = true;

  void deactivate() => _active = false;

  DeviceSignalOutputPort? get _port {
    if (!_active) return null;
    final target = resolveDeviceSignalControlTarget(
      _ref.read(deviceCurrentTargetProvider),
    );
    return target == null
        ? null
        : _ref
            .read(deviceSignalControlRegistryProvider)
            .domainOf(target)
            ?.outputPort;
  }

  @override
  bool submit(DeviceResonanceSignal signal) => _submit(
    DeviceSignalFrame(
      levels: <WaveformChannel, int>{
        WaveformChannel.swing: signal.swing,
        WaveformChannel.vibration: signal.vibration,
      },
    ),
  );

  @override
  bool submitIdle() => _submit(DeviceSignalFrame(levels: const {}));

  bool _submit(DeviceSignalFrame frame) {
    final port = _port;
    final handle = port?.handleFor(
      DeviceSessionSignalOutputPort.resonanceProducer,
    );
    if (port == null || handle == null) return false;
    unawaited(port.submit(handle: handle, frame: frame));
    return true;
  }
}

/// 共鸣模式专用的强度状态，与控制器页面的预设强度独立。
@Riverpod(keepAlive: true)
class ResonanceIntensityNotifier extends _$ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration}) build() {
    ref.listen<DeviceCurrentTarget>(deviceCurrentTargetProvider, (prev, next) {
      if (!next.isAvailable && (state.swing != 0 || state.vibration != 0)) {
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
