import 'dart:async';
import 'dart:convert';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/device_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../controller/domain/services/waveform_strength_policy.dart';
import '../../domain/models/signal_timeline.dart';

/// Synchronizes signal output with audio playback position.
/// Uses 200ms timer to interpolate between keyframes and submit to BLE.
class SignalSyncService {
  final BleSignalArbitrator _arbitrator;
  BleOutputLease? _outputLease;
  final Duration Function() _getPosition;

  Timer? _syncTimer;
  SignalTimeline? _timeline;
  bool _isPlaybackActive = true;
  int _swingPercent = 0;
  int _vibrationPercent = 0;

  static const _syncInterval = Duration(milliseconds: 200);

  SignalSyncService({
    required BleSignalArbitrator arbitrator,
    required Duration Function() getPosition,
  }) : _arbitrator = arbitrator,
       _getPosition = getPosition;

  bool get isActive => _syncTimer != null;

  bool get hasTimeline => _timeline != null;

  void bindOutputLease(BleOutputLease? lease) {
    _outputLease = lease;
  }

  /// Parse a signal timeline from JSON content.
  SignalTimeline parseTimeline(String jsonContent) {
    final data = json.decode(jsonContent) as Map<String, dynamic>;
    return SignalTimeline.fromJson(data);
  }

  /// Start syncing with the given timeline.
  void start(SignalTimeline timeline, {bool isPlaybackActive = true}) {
    _timeline = timeline;
    _isPlaybackActive = isPlaybackActive;
    _syncTimer?.cancel();
    if (!_isPlaybackActive) {
      _syncTimer = null;
      _submitIdleOutput();
      return;
    }
    _syncTimer = Timer.periodic(_syncInterval, (_) => _tick());
    AppLogger().debug('SignalSyncService started');
  }

  /// Pause syncing and explicitly idle the device output.
  ///
  /// A pause preserves resonance mode and its lease so playback can resume
  /// without another control hand-off. Simply stopping the timer leaves the
  /// most recent non-zero frame active on the device; submit one idle
  /// [DeviceSignal] through the lease instead.
  void pause() {
    _isPlaybackActive = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _submitIdleOutput();
  }

  /// Resume syncing.
  void resume() {
    if (_timeline == null) return;
    _isPlaybackActive = true;
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(_syncInterval, (_) => _tick());
  }

  /// Stop syncing completely.
  void stop() {
    _isPlaybackActive = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _timeline = null;
    _submitIdleOutput();
  }

  /// 设置共鸣模式的强度百分比（0/33/66/100）。
  void setIntensity({
    required int swingPercent,
    required int vibrationPercent,
  }) {
    _swingPercent = swingPercent.clamp(0, 100);
    _vibrationPercent = vibrationPercent.clamp(0, 100);
    // Coordinator handles the normal all-zero mode transition. Submit an idle
    // frame here as well so direct service users cannot leave stale output.
    if (_swingPercent == 0 && _vibrationPercent == 0) {
      _submitIdleOutput();
    }
  }

  void _tick() {
    final timeline = _timeline;
    if (!_isPlaybackActive || timeline == null || timeline.keyframes.isEmpty) {
      return;
    }

    // 强度均为 0 时跳过发送
    if (_swingPercent == 0 && _vibrationPercent == 0) return;

    final positionMs = _getPosition().inMilliseconds;
    final (rawSwing, rawVibration) = _interpolate(
      timeline.keyframes,
      positionMs,
    );

    // 共鸣模式继续保留按档位百分比缩放的语义，但非零输出要补足最小起转阈值，
    // 避免低能量音频在弱档位被再次压低后无法启动电机。
    final swing = _applyIntensity(
      rawValue: rawSwing,
      intensityPercent: _swingPercent,
    );
    final vibration = _applyIntensity(
      rawValue: rawVibration,
      intensityPercent: _vibrationPercent,
    );

    if (swing == 0 && vibration == 0) return;

    final lease = _outputLease;
    if (lease == null) return;
    _arbitrator.submit(
      lease,
      DeviceSignal(
        levels: {
          DeviceSignalOutput.swing: swing,
          DeviceSignalOutput.vibration: vibration,
        },
      ),
      logicalDeviceId: lease.logicalDeviceId,
    );
  }

  void _submitIdleOutput() {
    final lease = _outputLease;
    if (lease == null) return;
    _arbitrator.submit(
      lease,
      DeviceSignal(levels: const {}),
      logicalDeviceId: lease.logicalDeviceId,
    );
  }

  int _applyIntensity({required int rawValue, required int intensityPercent}) {
    if (rawValue <= 0 || intensityPercent <= 0) {
      return 0;
    }

    final scaled = (rawValue * intensityPercent / 100).round();
    final clamped = scaled.clamp(0, 100);
    if (clamped == 0) {
      return 0;
    }

    if (clamped < WaveformStrengthPolicy.minimumRunningIntensity) {
      return WaveformStrengthPolicy.minimumRunningIntensity;
    }

    return clamped;
  }

  /// Binary search + linear interpolation between adjacent keyframes.
  (int swing, int vibration) _interpolate(
    List<SignalKeyframe> keyframes,
    int positionMs,
  ) {
    if (keyframes.isEmpty) return (0, 0);

    // Before first keyframe
    if (positionMs <= keyframes.first.timestampMs) {
      return (keyframes.first.swing, keyframes.first.vibration);
    }

    // After last keyframe
    if (positionMs >= keyframes.last.timestampMs) {
      return (keyframes.last.swing, keyframes.last.vibration);
    }

    // Binary search for the interval
    int low = 0;
    int high = keyframes.length - 1;

    while (low < high - 1) {
      final mid = (low + high) ~/ 2;
      if (keyframes[mid].timestampMs <= positionMs) {
        low = mid;
      } else {
        high = mid;
      }
    }

    final a = keyframes[low];
    final b = keyframes[high];
    final range = b.timestampMs - a.timestampMs;

    if (range == 0) return (a.swing, a.vibration);

    final t = (positionMs - a.timestampMs) / range;

    return (
      (a.swing + (b.swing - a.swing) * t).round(),
      (a.vibration + (b.vibration - a.vibration) * t).round(),
    );
  }

  void dispose() {
    stop();
  }
}
