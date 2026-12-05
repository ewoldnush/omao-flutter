import 'dart:async';
import 'dart:convert';

import '../../../../core/logging/app_logger.dart';
import '../../../controller/domain/services/waveform_strength_policy.dart';
import '../../domain/models/signal_timeline.dart';

/// The logical output produced by a Resonance timeline.
///
/// This intentionally carries no Device target, grant, or transport frame.
/// The Resonance coordinator materializes it only for the grants it still
/// owns.
class ResonancePlaybackFrame {
  const ResonancePlaybackFrame({
    required this.swing,
    required this.vibration,
    required this.mioSuction,
  });

  final int swing;
  final int vibration;
  final int mioSuction;
}

/// Playback-facing boundary for Resonance output.
///
/// [SignalSyncService] can request a logical idle or submit a logical frame,
/// but it cannot inspect Device authorization or address a physical target.
abstract interface class ResonancePlaybackOutput {
  Future<void> requestIdle({
    required int lifecycleId,
    required int contentGeneration,
  });

  Future<void> submitFrame({
    required int lifecycleId,
    required int contentGeneration,
    required ResonancePlaybackFrame frame,
  });
}

/// Synchronizes signal output with audio playback position.
/// Uses 200ms timer to interpolate between keyframes and submit to BLE.
class SignalSyncService {
  static var _nextLifecycleId = 0;

  final ResonancePlaybackOutput _output;
  final Duration Function() _getPosition;

  Timer? _syncTimer;
  SignalTimeline? _timeline;
  bool _isPlaybackActive = true;
  int _swingPercent = 0;
  int _vibrationPercent = 0;
  int _mioSuctionPercent = 0;
  var _contentGeneration = 0;
  final int _lifecycleId = ++_nextLifecycleId;

  static const _syncInterval = Duration(milliseconds: 200);

  SignalSyncService({
    required ResonancePlaybackOutput output,
    required Duration Function() getPosition,
  }) : _output = output,
       _getPosition = getPosition;

  bool get isActive => _syncTimer != null;

  bool get hasTimeline => _timeline != null;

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
      _submitIdleOutput(_nextGeneration());
      return;
    }
    _startTimer(_nextGeneration());
    AppLogger().debug('SignalSyncService started');
  }

  /// Pause syncing and explicitly idle the device output.
  ///
  /// A pause preserves resonance mode and its lease so playback can resume
  /// without another control hand-off. Simply stopping the timer leaves the
  /// most recent non-zero frame active on the device; submit one idle
  /// signal through the Device output capability instead.
  void pause() {
    if (!_isPlaybackActive && _syncTimer == null) return;
    _isPlaybackActive = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _submitIdleOutput(_nextGeneration());
  }

  /// Resume syncing.
  void resume() {
    if (_timeline == null || (_isPlaybackActive && _syncTimer != null)) {
      return;
    }
    _isPlaybackActive = true;
    _startTimer(_nextGeneration());
  }

  /// Stop syncing completely.
  void stop() {
    if (_timeline == null && !_isPlaybackActive && _syncTimer == null) return;
    _isPlaybackActive = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _timeline = null;
    _submitIdleOutput(_nextGeneration());
  }

  /// 设置共鸣模式的强度百分比（0/33/66/100）。
  void setIntensity({
    required int swingPercent,
    required int vibrationPercent,
    int? mioSuctionPercent,
  }) {
    _swingPercent = swingPercent.clamp(0, 100);
    _vibrationPercent = vibrationPercent.clamp(0, 100);
    _mioSuctionPercent = (mioSuctionPercent ?? vibrationPercent).clamp(0, 100);
    // Coordinator handles the normal all-zero mode transition. Submit an idle
    // frame here as well so direct service users cannot leave stale output.
    if (_swingPercent == 0 &&
        _vibrationPercent == 0 &&
        _mioSuctionPercent == 0) {
      _submitIdleOutput(_nextGeneration());
    }
  }

  void _startTimer(int generation) {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(_syncInterval, (_) => _tick(generation));
  }

  int _nextGeneration() => ++_contentGeneration;

  void _tick(int generation) {
    final timeline = _timeline;
    if (!_isPlaybackActive || timeline == null || timeline.keyframes.isEmpty) {
      return;
    }

    // 强度均为 0 时跳过发送
    if (_swingPercent == 0 &&
        _vibrationPercent == 0 &&
        _mioSuctionPercent == 0) {
      return;
    }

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
    final mioSuction = _applyIntensity(
      rawValue: rawVibration,
      intensityPercent: _mioSuctionPercent,
    );

    if (swing == 0 && vibration == 0 && mioSuction == 0) return;

    unawaited(
      _output.submitFrame(
        lifecycleId: _lifecycleId,
        contentGeneration: generation,
        frame: ResonancePlaybackFrame(
          swing: swing,
          vibration: vibration,
          mioSuction: mioSuction,
        ),
      ),
    );
  }

  void _submitIdleOutput(int generation) {
    unawaited(
      _output.requestIdle(
        lifecycleId: _lifecycleId,
        contentGeneration: generation,
      ),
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
