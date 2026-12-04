import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';

void main() {
  test('controller.output-grant.preset-acquires-exact-target', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 7,
    );
    final actions = _RecordingActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoOne,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    expect(await control.setEnabled(true), isTrue);
    expect(actions.acquisitions, [(target, DeviceOutputOwner.preset)]);
    expect(player.target, target);

    await control.setEnabled(false);
    expect(actions.released.single.target, target);
  });

  test('controller.output-grant.unavailable-target-does-not-acquire', () async {
    final actions = _RecordingActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetUnavailable(
            DeviceTargetUnavailableReason.deviceMissing,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    expect(await control.setEnabled(true), isFalse);
    expect(actions.acquisitions, isEmpty);
    expect(player.target, isNull);
  });

  test('controller.output-grant.revocation-detaches-and-reacquires', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 7,
    );
    final actions = _RecordingActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoOne,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    expect(await control.setEnabled(true), isTrue);
    actions.emitState(
      const DeviceOutputControlState.revoked(
        target,
        DeviceOutputRevocationReason.connectionLost,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(player.target, isNull);
    expect(await control.setEnabled(true), isTrue);
    expect(actions.acquisitions, [
      (target, DeviceOutputOwner.preset),
      (target, DeviceOutputOwner.preset),
    ]);
  });

  test(
    'controller.output-grant.same-owner-new-grant-detaches-old-output',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
      );
      final actions = _RecordingActions();
      final player = WaveformPlayerService();
      final control = ControllerPresetOutputControl(
        actions: actions,
        targetAvailability:
            () => const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoOne,
            ),
        player: player,
      );
      addTearDown(player.dispose);

      await control.setEnabled(true);
      final replacement = DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(),
        target: target,
        owner: DeviceOutputOwner.preset,
        output: actions.output,
      );
      control.handleOutputState(DeviceOutputControlState.granted(replacement));

      expect(player.target, isNull);
    },
  );

  test(
    'controller.preset-state.separates-granted-from-preempted-intent',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
      );
      final actions = _RecordingActions();
      final states = <PresetControlState>[];
      final player = WaveformPlayerService();
      final control = ControllerPresetOutputControl(
        actions: actions,
        targetAvailability:
            () => const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoOne,
            ),
        player: player,
        onStateChanged: states.add,
      );
      addTearDown(player.dispose);

      await control.setEnabled(true);
      expect(states.last.isAuthorized, isTrue);
      expect(states.last.status, PresetControlStatus.granted);

      actions.emitState(
        const DeviceOutputControlState.revoked(
          target,
          DeviceOutputRevocationReason.replaced,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(states.last.isAuthorized, isFalse);
      expect(states.last.status, PresetControlStatus.preempted);
    },
  );

  test('controller.preset-state.projects-requesting-and-rejected', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 7,
    );
    final actions =
        _RecordingActions()
          ..rejection = DeviceOutputRejectionReason.targetUnavailable;
    final states = <PresetControlState>[];
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoOne,
          ),
      player: player,
      onStateChanged: states.add,
    );
    addTearDown(player.dispose);

    final enabled = control.setEnabled(true);
    expect(states.last.status, PresetControlStatus.requesting);

    expect(await enabled, isFalse);
    expect(states.last.status, PresetControlStatus.unavailable);
    expect(
      states.last.rejectionReason,
      DeviceOutputRejectionReason.targetUnavailable,
    );
  });

  test(
    'controller.output-grant.temporary-null-state-keeps-held-grant',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
      );
      final actions = _RecordingActions();
      final player = WaveformPlayerService();
      final control = ControllerPresetOutputControl(
        actions: actions,
        targetAvailability:
            () => const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoOne,
            ),
        player: player,
      );
      addTearDown(player.dispose);

      await control.setEnabled(true);
      control.handleOutputState(null);

      expect(player.target, target);
      expect(await control.setEnabled(true), isTrue);
      expect(actions.acquisitions, [(target, DeviceOutputOwner.preset)]);
    },
  );

  test(
    'controller.output-grant.release-uses-device-safety-stop-as-the-only-idle-path',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
      );
      final actions = _RecordingActions();
      final player = WaveformPlayerService();
      final control = ControllerPresetOutputControl(
        actions: actions,
        targetAvailability:
            () => const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoOne,
            ),
        player: player,
      );
      addTearDown(player.dispose);

      await control.setEnabled(true);
      await control.setEnabled(false);
      await Future<void>.delayed(Duration.zero);

      expect(actions.released.single.target, target);
      expect(actions.output.idleRequests, 0);
      expect(player.target, isNull);
    },
  );

  test('controller.output-grant.deduplicates-inflight-same-target', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'mio',
      connectionSessionId: 8,
    );
    final actions = _DelayedActions();
    final player = WaveformPlayerService();
    final control = ControllerPresetOutputControl(
      actions: actions,
      targetAvailability:
          () => const DeviceTargetAvailable(
            target: target,
            product: OmaoProductId.omaoMio,
          ),
      player: player,
    );
    addTearDown(player.dispose);

    final first = control.setEnabled(true);
    final second = control.setEnabled(true);

    expect(actions.acquisitions, [(target, DeviceOutputOwner.preset)]);

    actions.completeGrant(target, DeviceOutputOwner.preset);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(actions.acquisitions, [(target, DeviceOutputOwner.preset)]);
    expect(player.target, target);
  });

  test(
    'controller.output-grant.mio-player-emits-vibration-with-zero-swing-placeholder',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'mio',
        connectionSessionId: 8,
      );
      final actions = _RecordingActions();
      late final _ManualPeriodicTimer timer;
      final player = WaveformPlayerService(
        periodicTimerFactory: (_, callback) {
          return timer = _ManualPeriodicTimer(callback);
        },
      );
      final control = ControllerPresetOutputControl(
        actions: actions,
        targetAvailability:
            () => const DeviceTargetAvailable(
              target: target,
              product: OmaoProductId.omaoMio,
            ),
        player: player,
      );
      addTearDown(player.dispose);
      await control.setEnabled(true);

      control.update(
        vibrationWaveform: const Waveform(
          id: 1,
          name: 'MIO vibration',
          channel: WaveformChannel.vibration,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
        ),
        swingIntensity: 0,
        vibrationIntensity: 66,
      );
      timer.fire();
      await Future<void>.delayed(Duration.zero);

      expect(actions.output.submissions, hasLength(1));
      expect(
        actions.output.submissions.single.levelOf(WaveformChannel.swing),
        0,
      );
      expect(
        actions.output.submissions.single.levelOf(WaveformChannel.vibration),
        80,
      );
    },
  );

  test(
    'controller.player.stops-after-current-session-output-is-rejected',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
      );
      final output = _RejectedOutput();
      late final _ManualPeriodicTimer timer;
      final player = WaveformPlayerService(
        output: output,
        outputTarget: target,
        periodicTimerFactory:
            (_, callback) => timer = _ManualPeriodicTimer(callback),
      );
      addTearDown(player.dispose);

      player.update(
        vibrationWaveform: const Waveform(
          id: 1,
          name: 'Vibration',
          channel: WaveformChannel.vibration,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
        ),
        swingIntensity: 0,
        vibrationIntensity: 50,
      );
      timer.fire();
      await Future<void>.delayed(Duration.zero);

      expect(output.submissions, hasLength(1));
      expect(player.isPlaying, isFalse);
      expect(player.target, isNull);

      timer.fire();
      await Future<void>.delayed(Duration.zero);
      expect(output.submissions, hasLength(1));
    },
  );
}

class _RecordingActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];
  final released = <DeviceOutputGrant>[];
  final output = _RecordingOutput();
  DeviceOutputRejectionReason? rejection;
  final _states = <String, StreamController<DeviceOutputControlState>>{};

  @override
  Stream<DeviceOutputControlState> watchOutputState({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) =>
      _states
          .putIfAbsent(
            '$logicalDeviceId#$connectionSessionId',
            () => StreamController<DeviceOutputControlState>.broadcast(),
          )
          .stream;

  void emitState(DeviceOutputControlState state) =>
      _states[state.target.key]?.add(state);

  @override
  DeviceOutputRequest requestOutput({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputOwner owner,
    required String requestId,
  }) => _TestOutputRequest(
    _acquireOutput(
      target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      ),
      owner: owner,
    ),
  );

  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    acquisitions.add((target, owner));
    final rejected = rejection;
    if (rejected != null) return DeviceOutputRejected(rejected);
    return DeviceOutputGranted(
      DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(),
        target: target,
        owner: owner,
        output: output,
      ),
    );
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    released.add(grant);
  }
}

final class _TestOutputRequest implements DeviceOutputRequest {
  const _TestOutputRequest(this._result);

  final Future<DeviceOutputGrantResult> _result;

  @override
  Future<DeviceOutputGrantResult> get result => _result;

  @override
  Future<DeviceOutputCancelResult> cancel() =>
      Future<DeviceOutputCancelResult>.value(
        DeviceOutputCancelResult.alreadyCompleted,
      );
}

class _RecordingOutput implements DeviceSignalOutput {
  final submissions = <DeviceSignalFrame>[];
  var idleRequests = 0;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    submissions.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleRequests++;
    return const DeviceOutputSubmissionResult.accepted();
  }
}

class _RejectedOutput implements DeviceSignalOutput {
  final submissions = <DeviceSignalFrame>[];

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    submissions.add(frame);
    return DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.grantRevoked,
    );
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _DelayedActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];
  final _result = Completer<DeviceOutputGrantResult>();
  final output = _RecordingOutput();

  @override
  Stream<DeviceOutputControlState> watchOutputState({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) => const Stream.empty();

  @override
  DeviceOutputRequest requestOutput({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputOwner owner,
    required String requestId,
  }) => _TestOutputRequest(
    _acquireOutput(
      target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      ),
      owner: owner,
    ),
  );

  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) {
    acquisitions.add((target, owner));
    return _result.future;
  }

  void completeGrant(
    DeviceSignalControlTarget target,
    DeviceOutputOwner owner,
  ) {
    _result.complete(
      DeviceOutputGranted(
        DeviceOutputGrant.internal(
          id: DeviceOutputGrantId(),
          target: target,
          owner: owner,
          output: output,
        ),
      ),
    );
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {}
}

class _ManualPeriodicTimer implements Timer {
  _ManualPeriodicTimer(this._callback);

  final void Function(Timer) _callback;
  var _isActive = true;
  var _tick = 0;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => _tick;

  void fire() {
    if (!_isActive) return;
    _tick++;
    _callback(this);
  }

  @override
  void cancel() => _isActive = false;
}
