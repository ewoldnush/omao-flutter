import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/controller_preset_output_participant.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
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
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      playbackRegistry: WaveformPlaybackRegistry(),
      periodicTimerFactory: timer.create,
    );
    addTearDown(participant.dispose);

    participant.update(
      vibrationWaveform: _waveform,
      swingIntensity: 0,
      vibrationIntensity: 80,
    );
    expect(port.frames, isEmpty);
    expect(participant.isOutputGranted, isFalse);
  });

  test('controller.output.preset.revocation.stops-and-clears-output', () {
    final port = _RecordingOutputPort(_target);
    final timer = _ManualTimerController();
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      playbackRegistry: WaveformPlaybackRegistry(),
      periodicTimerFactory: timer.create,
    );
    addTearDown(participant.dispose);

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
    final participant = ControllerPresetOutputParticipant(
      target: _target,
      output: _outputFor(port),
      playbackRegistry: playbackRegistry,
      periodicTimerFactory: timer.create,
    );
    addTearDown(playbackRegistry.dispose);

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
