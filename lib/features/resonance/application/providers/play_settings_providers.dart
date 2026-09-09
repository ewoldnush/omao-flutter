import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import '../services/play_settings_storage.dart';
import 'player_providers.dart';

part 'play_settings_providers.g.dart';

/// 持久化存储句柄,常驻不释放。
@Riverpod(keepAlive: true)
PlaySettingsStorage playSettingsStorage(Ref ref) => PlaySettingsStorage();

/// 读取上次保存的定时秒数,弹框头部"上次定时"显示用。
@riverpod
Future<int> lastSleepDurationSeconds(Ref ref) {
  return ref.read(playSettingsStorageProvider).getLastSleepDurationSeconds();
}

/// 定时关闭运行时状态(只活在内存)。
class SleepTimerState {
  const SleepTimerState({
    required this.enabled,
    required this.durationSeconds,
    required this.remainingSeconds,
  });

  /// 倒计时是否正在运行。
  final bool enabled;

  /// 本次倒计时启动时的总时长(秒)。
  /// 用于在 UI 上判断当前哪个 chip 应当处于联动选中态。
  final int durationSeconds;

  /// 倒计时剩余秒数,每秒 -1。
  final int remainingSeconds;

  /// 关闭/未启动态。
  static const idle = SleepTimerState(
    enabled: false,
    durationSeconds: 0,
    remainingSeconds: 0,
  );

  SleepTimerState copyWith({
    bool? enabled,
    int? durationSeconds,
    int? remainingSeconds,
  }) {
    return SleepTimerState(
      enabled: enabled ?? this.enabled,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    );
  }
}

/// 定时关闭 Notifier。
/// 倒计时仅存在于内存,App 每次重启都回到 idle(需要手动重新打开开关)。
@Riverpod(keepAlive: true)
class SleepTimerNotifier extends _$SleepTimerNotifier {
  Timer? _ticker;

  @override
  SleepTimerState build() {
    // Notifier 释放时务必停掉 Timer,避免泄漏
    ref.onDispose(() {
      _ticker?.cancel();
      _ticker = null;
    });
    return SleepTimerState.idle;
  }

  /// 启动(或重启)倒计时,总时长为 [seconds]。
  /// 重复启动会先取消旧 ticker,从头计时。
  void start(int seconds) {
    if (seconds <= 0) return;
    _ticker?.cancel();
    state = SleepTimerState(
      enabled: true,
      durationSeconds: seconds,
      remainingSeconds: seconds,
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  /// 1 秒一次的 tick,剩余为 0 时调用播放器 pause(与播放状态无关)。
  void _tick() {
    final next = state.remainingSeconds - 1;
    if (next <= 0) {
      _ticker?.cancel();
      _ticker = null;
      // 倒计时到点 → 强制暂停播放
      unawaited(ref.read(playerStateNotifierProvider.notifier).pause());
      state = SleepTimerState.idle;
      return;
    }
    state = state.copyWith(remainingSeconds: next);
  }

  /// 手动停止倒计时并复位。
  void stop() {
    _ticker?.cancel();
    _ticker = null;
    state = SleepTimerState.idle;
  }
}

/// Stops runtime playback resources for a terminating account session.
final audioSessionParticipantProvider = Provider<SessionParticipant>((ref) {
  return _AudioSessionParticipant(
    stopSleepTimer: ref.read(sleepTimerNotifierProvider.notifier).stop,
    stopPlayback:
        ref.read(playerStateNotifierProvider.notifier).terminateSessionPlayback,
  );
});

class _AudioSessionParticipant implements SessionParticipant {
  _AudioSessionParticipant({
    required void Function() stopSleepTimer,
    required Future<void> Function() stopPlayback,
  }) : _stopSleepTimer = stopSleepTimer,
       _stopPlayback = stopPlayback;

  final void Function() _stopSleepTimer;
  final Future<void> Function() _stopPlayback;

  @override
  String get sessionParticipantName => 'audio';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    _stopSleepTimer();
    await _stopPlayback();
  }
}
