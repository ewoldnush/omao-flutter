import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/controller_preset_output_participant.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_providers.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';

void main() {
  test('controller.output.preset.intent-waits-for-grant', () {
    final port = _RecordingOutputPort(_target);
    final timer = _ManualTimerController();
    final player = WaveformPlayerService(periodicTimerFactory: timer.create);
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      player: player,
    );
    addTearDown(() {
      participant.dispose();
      player.dispose();
    });

    participant.update(
      vibrationWaveform: _waveform,
      swingIntensity: 0,
      vibrationIntensity: 80,
    );
    expect(port.frames, isEmpty);
    expect(participant.isOutputGranted, isFalse);
  });

  test(
    'controller.output.preset.one-channel-zero-keeps-other-channel-running',
    () async {
      final port = _RecordingOutputPort(_target);
      final timer = _ManualTimerController();
      final player = WaveformPlayerService(periodicTimerFactory: timer.create);
      final participant = ControllerPresetOutputParticipant(
        target: _target,
        output: _outputFor(port),
        player: player,
      );
      addTearDown(() {
        participant.dispose();
        player.dispose();
      });

      participant
        ..update(
          swingWaveform: _swingWaveform,
          vibrationWaveform: _waveform,
          swingIntensity: 70,
          vibrationIntensity: 80,
        )
        ..onOutputGranted();
      timer.tick();
      await Future<void>.delayed(Duration.zero);

      participant.update(
        swingWaveform: _swingWaveform,
        vibrationWaveform: _waveform,
        swingIntensity: 0,
        vibrationIntensity: 80,
      );
      timer.tick();
      await Future<void>.delayed(Duration.zero);

      final frame = port.frames.last;
      expect(frame.levelOf(WaveformChannel.swing), 0);
      expect(frame.levelOf(WaveformChannel.vibration), 100);
      expect(player.isPlaying, isTrue);
      expect(port.stopCount, 0);
    },
  );

  test('controller.output.preset.revocation.stops-and-clears-output', () {
    final port = _RecordingOutputPort(_target);
    final timer = _ManualTimerController();
    final player = WaveformPlayerService(periodicTimerFactory: timer.create);
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      player: player,
    );
    addTearDown(() {
      participant.dispose();
      player.dispose();
    });

    participant.update(
      vibrationWaveform: _waveform,
      swingIntensity: 0,
      vibrationIntensity: 80,
    );
    participant.onOutputGranted();
    timer.tick();
    expect(port.frames, isNotEmpty);

    participant.onOutputRevoked();
    final frameCount = port.frames.length;
    timer.tick();

    expect(participant.isOutputGranted, isFalse);
    expect(port.stopCount, greaterThanOrEqualTo(1));
    expect(port.frames.length, frameCount);

    participant.clearIntent();
    timer.tick();
    expect(port.frames.length, frameCount);
  });

  test('controller.output.preset.lifecycle.is-idempotent', () {
    final port = _RecordingOutputPort(_target);
    final timer = _ManualTimerController();
    final playbackRegistry = WaveformPlaybackRegistry();
    final player = WaveformPlayerService(
      playbackRegistry: playbackRegistry,
      periodicTimerFactory: timer.create,
    );
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      player: player,
    );
    addTearDown(() {
      player.dispose();
      playbackRegistry.dispose();
    });

    participant.update(
      vibrationWaveform: _waveform,
      swingIntensity: 0,
      vibrationIntensity: 80,
    );
    participant.onOutputGranted();
    timer.tick();
    expect(playbackRegistry.activities, isNotEmpty);

    participant.onOutputRevoked();
    final stopCountAfterRevoke = port.stopCount;
    participant.onOutputRevoked();
    participant.stop();
    participant.stop();
    participant.clearIntent();
    participant.clearIntent();
    participant.dispose();
    participant.dispose();

    expect(stopCountAfterRevoke, greaterThan(0));
    expect(port.stopCount, stopCountAfterRevoke);
    expect(playbackRegistry.activities, isEmpty);
    expect(participant.isOutputGranted, isFalse);
  });

  test(
    'controller.output.preset.late-old-revocation-keeps-new-target-bound',
    () {
      final firstPort = _RecordingOutputPort(_target);
      const replacementTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'controller-test',
        connectionSessionId: 12,
      );
      final replacementPort = _RecordingOutputPort(replacementTarget);
      final timer = _ManualTimerController();
      final player = WaveformPlayerService(periodicTimerFactory: timer.create);
      final first = ControllerPresetOutputParticipant(
        target: _target,
        output: _outputFor(firstPort),
        player: player,
      );
      final replacement = ControllerPresetOutputParticipant(
        target: replacementTarget,
        output: _outputFor(replacementPort),
        player: player,
      );
      addTearDown(() {
        first.dispose();
        replacement.dispose();
        player.dispose();
      });

      first
        ..update(
          vibrationWaveform: _waveform,
          swingIntensity: 0,
          vibrationIntensity: 80,
        )
        ..onOutputGranted();
      timer.tick();
      expect(firstPort.frames, isNotEmpty);
      expect(player.target, _target);

      replacement
        ..update(
          vibrationWaveform: _waveform,
          swingIntensity: 0,
          vibrationIntensity: 60,
        )
        ..onOutputGranted();
      timer.tick();
      final replacementFrames = replacementPort.frames.length;
      expect(replacementFrames, greaterThan(0));
      expect(player.target, replacementTarget);

      // A delayed callback from the replaced session must not stop or unbind
      // the global scheduler after the new target has become its owner.
      first.onOutputRevoked();
      timer.tick();

      expect(player.target, replacementTarget);
      expect(replacementPort.frames.length, greaterThan(replacementFrames));
    },
  );

  test('controller.output.preset.target-players-run-concurrently', () async {
    final firstPort = _RecordingOutputPort(_target);
    const secondTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'mio-controller-test',
      connectionSessionId: 7,
    );
    final secondPort = _RecordingOutputPort(secondTarget);
    final firstTimer = _ManualTimerController();
    final secondTimer = _ManualTimerController();
    final firstPlayer = WaveformPlayerService(
      periodicTimerFactory: firstTimer.create,
    );
    final secondPlayer = WaveformPlayerService(
      periodicTimerFactory: secondTimer.create,
    );
    final first = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(firstPort),
      player: firstPlayer,
    );
    final second = ControllerPresetOutputParticipant(
      target: secondTarget,
      output: _outputFor(secondPort),
      player: secondPlayer,
    );
    addTearDown(() {
      first.dispose();
      second.dispose();
      firstPlayer.dispose();
      secondPlayer.dispose();
    });

    first
      ..update(
        vibrationWaveform: _waveform,
        swingIntensity: 0,
        vibrationIntensity: 80,
      )
      ..onOutputGranted();
    second
      ..update(
        vibrationWaveform: _waveform,
        swingIntensity: 0,
        vibrationIntensity: 60,
      )
      ..onOutputGranted();
    firstTimer.tick();
    secondTimer.tick();
    await Future<void>.delayed(Duration.zero);

    expect(firstPort.frames, isNotEmpty);
    expect(secondPort.frames, isNotEmpty);

    first.onOutputRevoked();
    final secondFrames = secondPort.frames.length;
    secondTimer.tick();
    await Future<void>.delayed(Duration.zero);

    expect(secondPort.frames.length, greaterThan(secondFrames));
    expect(secondPlayer.isPlaying, isTrue);
  });

  test('controller.output.preset.registration.unregisters-on-dispose', () {
    final registry = DeviceOutputParticipantRegistry();
    final playbackRegistry = WaveformPlaybackRegistry();
    final container = ProviderContainer(
      overrides: [
        deviceOutputParticipantRegistryProvider.overrideWithValue(registry),
        waveformPlaybackRegistryProvider.overrideWithValue(playbackRegistry),
      ],
    );
    addTearDown(() {
      container.dispose();
      playbackRegistry.dispose();
      registry.dispose();
    });

    container.read(controllerPresetOutputRegistrationProvider);
    final port = _RecordingOutputPort(_target);
    registry.attachTarget(_target, outputPort: port);
    final participant = registry.participantOf(
      _target,
      DeviceOutputParticipantSource.preset,
    );
    expect(participant, isA<ControllerPresetOutputParticipant>());
    expect((participant! as ControllerPresetOutputParticipant).target, _target);
    final replacement = DeviceSignalControlTarget(
      logicalDeviceId: _target.logicalDeviceId,
      connectionSessionId: _target.connectionSessionId + 1,
    );
    registry.attachTarget(
      replacement,
      outputPort: _RecordingOutputPort(replacement),
    );
    expect(
      registry.participantOf(replacement, DeviceOutputParticipantSource.preset),
      isNot(
        same(
          registry.participantOf(_target, DeviceOutputParticipantSource.preset),
        ),
      ),
    );

    container.dispose();
    expect(
      registry.participantOf(_target, DeviceOutputParticipantSource.preset),
      isNull,
    );
  });

  test('controller.output.preset.missing-participant.does-not-fallback', () {
    final registry = DeviceOutputParticipantRegistry();
    final container = ProviderContainer(
      overrides: [
        deviceOutputParticipantRegistryProvider.overrideWithValue(registry),
        deviceCurrentTargetProvider.overrideWithValue(
          DeviceConnectionStoreState().currentTarget,
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      registry.dispose();
    });

    expect(container.read(controllerPresetOutputParticipantProvider), isNull);
  });
}

const _target = DeviceSignalControlTarget(
  logicalDeviceId: 'controller-test',
  connectionSessionId: 11,
);

const _waveform = Waveform(
  id: 701,
  waveformKey: 'custom:controller-output-test',
  name: '输出测试波形',
  channel: WaveformChannel.vibration,
  keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
);

const _swingWaveform = Waveform(
  id: 702,
  waveformKey: 'custom:controller-output-swing-test',
  name: '摇摆输出测试波形',
  channel: WaveformChannel.swing,
  keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
);

class _RecordingOutputPort implements DeviceSignalOutputPort {
  _RecordingOutputPort(this.target);

  @override
  final DeviceSignalControlTarget target;
  final frames = <DeviceSignalFrame>[];
  var stopCount = 0;

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) =>
      DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      );

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) async {
    stopCount++;
    return const DeviceOutputSubmissionResult.accepted();
  }
}

DeviceFeatureSignalOutput _outputFor(_RecordingOutputPort port) =>
    DeviceSessionFeatureSignalOutput(
      target: port.target,
      port: port,
      producer: DeviceSessionSignalOutputPort.presetProducer,
    );

class _ManualTimerController {
  _ManualTimer? _timer;

  Timer create(Duration _, void Function(Timer timer) callback) {
    return _timer = _ManualTimer(callback);
  }

  void tick() => _timer?.fire();
}

class _ManualTimer implements Timer {
  _ManualTimer(this._callback);

  final void Function(Timer timer) _callback;
  var _active = true;
  var _tickCount = 0;

  void fire() {
    if (!_active) return;
    _tickCount++;
    _callback(this);
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _tickCount;
}
