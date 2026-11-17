import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_scheduler.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('controller.waveform-scheduler.interpolates-logical-frame', () {
    final timer = _ManualTimerController();
    final frames = <DeviceSignalFrame>[];
    final registry = WaveformPlaybackRegistry();
    addTearDown(registry.dispose);
    final scheduler = WaveformPlaybackScheduler(
      playbackRegistry: registry,
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'scheduler-test',
        connectionSessionId: 4,
      ),
      timerFactory: timer.create,
      onFrame: frames.add,
    );

    scheduler.update(
      vibrationWaveform: const Waveform(
        id: 901,
        name: '调度测试',
        channel: WaveformChannel.vibration,
        durationMs: 400,
        keyframes: [
          WaveformKeyframe(timeMs: 0, value: 0),
          WaveformKeyframe(timeMs: 200, value: 100),
        ],
      ),
      swingIntensity: 0,
      vibrationIntensity: 100,
    );
    timer.tick();

    expect(frames, hasLength(1));
    expect(frames.single.levelOf(WaveformChannel.vibration), 0);
    expect(registry.activities.single.identity?.connectionSessionId, 4);
    scheduler.stop();
    expect(registry.activities, isEmpty);
  });

  test('controller.waveform-scheduler.anonymous-waveform-stays-idle', () {
    final timer = _ManualTimerController();
    final frames = <DeviceSignalFrame>[];
    final registry = WaveformPlaybackRegistry();
    addTearDown(registry.dispose);
    final scheduler = WaveformPlaybackScheduler(
      playbackRegistry: registry,
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'scheduler-test',
        connectionSessionId: 4,
      ),
      timerFactory: timer.create,
      onFrame: frames.add,
    );

    scheduler.update(
      vibrationWaveform: const Waveform(
        id: 0,
        name: '',
        channel: WaveformChannel.vibration,
      ),
      swingIntensity: 0,
      vibrationIntensity: 100,
    );
    timer.tick();

    expect(frames, isEmpty);
    expect(registry.activities, isEmpty);
    expect(scheduler.isPlaying, isFalse);
  });
}

class _ManualTimerController {
  _ManualTimer? _timer;

  Timer create(Duration _, void Function(Timer timer) callback) =>
      _timer = _ManualTimer(callback);

  void tick() => _timer?.fire();
}

class _ManualTimer implements Timer {
  _ManualTimer(this._callback);

  final void Function(Timer timer) _callback;
  var _active = true;
  var _ticks = 0;

  void fire() {
    if (!_active) return;
    _ticks++;
    _callback(this);
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _ticks;
}
