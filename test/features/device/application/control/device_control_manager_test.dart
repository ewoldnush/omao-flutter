import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('device.control-manager.issues-grant-and-release-ends-idle', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

    final result = await manager.acquireOutput(
      target: target,
      owner: DeviceOutputOwner.resonance,
    );
    final grant = (result as DeviceOutputGranted).grant;
    expect(manager.stateOf(target).isActive(grant), isTrue);
    expect(
      (await grant.output.submit(
        DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
      )).status,
      DeviceOutputSubmissionStatus.accepted,
    );

    await manager.releaseOutput(grant);
    expect(manager.stateOf(target).status, DeviceOutputControlStatus.idle);
    expect(
      (await grant.output.submit(
        DeviceSignalFrame(levels: const {WaveformChannel.vibration: 60}),
      )).status,
      DeviceOutputSubmissionStatus.grantRevoked,
    );
  });

  test(
    'device.control-manager.story-owner-excludes-interactive-owner',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.acquireOutput(
        target: target,
        owner: DeviceOutputOwner.story,
      );

      expect(
        await manager.acquireOutput(
          target: target,
          owner: DeviceOutputOwner.preset,
        ),
        isA<DeviceOutputRejected>().having(
          (value) => value.reason,
          'reason',
          DeviceOutputRejectionReason.policyRejected,
        ),
      );
    },
  );

  test('device.control-manager.release-completes-on-stop-failure', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, reason) async {
          expect(reason, DeviceOutputStopReason.released);
          return const DeviceOutputStopAdapterFailed();
        },
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant =
        (await manager.acquireOutput(
                  target: target,
                  owner: DeviceOutputOwner.preset,
                )
                as DeviceOutputGranted)
            .grant;

    await manager.releaseOutput(grant);

    expect(manager.stateOf(target).status, DeviceOutputControlStatus.revoked);
    expect(
      manager.stateOf(target).revocationReason,
      DeviceOutputRevocationReason.safetyStopFailed,
    );
    expect(
      await manager.acquireOutput(
        target: target,
        owner: DeviceOutputOwner.preset,
      ),
      isA<DeviceOutputRejected>().having(
        (value) => value.reason,
        'reason',
        DeviceOutputRejectionReason.safetyStopFailed,
      ),
    );
  });

  test('device.control-manager.rejects-explicit-unsupported-channel', () async {
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, _) async => const DeviceOutputStopSucceeded(),
        supportedChannels: const <WaveformChannel>{WaveformChannel.vibration},
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
    final grant =
        (await manager.acquireOutput(
                  target: target,
                  owner: DeviceOutputOwner.preset,
                )
                as DeviceOutputGranted)
            .grant;

    expect(
      (await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
        ),
      )).status,
      DeviceOutputSubmissionStatus.unsupportedChannel,
    );
  });

  test(
    'device.control-manager.owns-delay-and-duration-with-injected-clock',
    () async {
      final clock = _FakeClock();
      var idleCalls = 0;
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        clock: clock,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
          onIdle: (_) async {
            idleCalls += 1;
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await manager.acquireOutput(
                    target: target,
                    owner: DeviceOutputOwner.story,
                  )
                  as DeviceOutputGranted)
              .grant;

      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.vibration: 80},
            delayMs: 20,
            durationMs: 30,
          ),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );
      expect(submitted, isEmpty);

      clock.elapse(const Duration(milliseconds: 20));
      await _flush();
      expect(submitted, hasLength(1));
      expect(submitted.single.delayMs, isNull);
      expect(submitted.single.durationMs, isNull);

      clock.elapse(const Duration(milliseconds: 30));
      await _flush();
      expect(idleCalls, 1);
      expect(manager.stateOf(target).isActive(grant), isTrue);
      expect(
        (await grant.output.submit(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.vibration: 20},
          ),
        )).status,
        DeviceOutputSubmissionStatus.accepted,
      );
    },
  );

  test(
    'device.control-manager.replacing-running-frame-stops-before-delayed-frame',
    () async {
      final clock = _FakeClock();
      var idleCalls = 0;
      final submitted = <DeviceSignalFrame>[];
      final manager = _createManager(
        clock: clock,
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
          onSubmit: (_, frame) async {
            submitted.add(frame);
            return const DeviceOutputAdapterSubmitted();
          },
          onIdle: (_) async {
            idleCalls += 1;
            return const DeviceOutputAdapterSubmitted();
          },
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      final grant =
          (await manager.acquireOutput(
                    target: target,
                    owner: DeviceOutputOwner.preset,
                  )
                  as DeviceOutputGranted)
              .grant;

      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 40},
        ),
      );
      await grant.output.submit(
        DeviceSignalFrame(
          levels: const <WaveformChannel, int>{WaveformChannel.vibration: 90},
          delayMs: 20,
        ),
      );
      await _flush();
      expect(idleCalls, 1);
      expect(submitted.single.levelOf(WaveformChannel.vibration), 40);

      clock.elapse(const Duration(milliseconds: 20));
      await _flush();
      expect(submitted, hasLength(2));
      expect(submitted.last.levelOf(WaveformChannel.vibration), 90);
    },
  );

  test('device.control-manager.terminate.closes-gate-before-stop', () async {
    final stopStarted = Completer<void>();
    final stopResult = Completer<DeviceOutputStopResult>();
    final manager = _createManager(
      adapterFactory: _RecordingAdapterFactory(
        stop: (_, reason) async {
          expect(reason, DeviceOutputStopReason.disconnectRequested);
          stopStarted.complete();
          return stopResult.future;
        },
      ),
    );
    final target = _target(session: 1);
    await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

    final termination = manager.terminateTarget(target);
    await stopStarted.future;

    expect(manager.stateOf(target).status, DeviceOutputControlStatus.revoked);
    expect(
      await manager.terminateTarget(target),
      isA<DeviceOutputAlreadyInactive>(),
    );
    stopResult.complete(const DeviceOutputStopSucceeded());
    expect(await termination, isA<DeviceOutputStopped>());
  });

  test(
    'device.control-manager.terminate.ignores-unknown-or-old-session',
    () async {
      var stopCalls = 0;
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async {
            stopCalls += 1;
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(2)));

      expect(
        await manager.terminateTarget(_target(session: 1)),
        isA<DeviceOutputAlreadyInactive>(),
      );
      expect(stopCalls, 0);
      expect(
        manager.stateOf(_target(session: 2)).status,
        DeviceOutputControlStatus.idle,
      );
    },
  );

  test(
    'device.control-manager.terminate.keeps-revoked-after-stop-failure',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopAdapterFailed(),
        ),
      );
      final target = _target(session: 1);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        await manager.terminateTarget(target),
        isA<DeviceOutputStopFailed>(),
      );
      final state = manager.stateOf(target);
      expect(state.status, DeviceOutputControlStatus.revoked);
      expect(
        state.revocationReason,
        DeviceOutputRevocationReason.safetyStopFailed,
      );
    },
  );

  test(
    'device.control-manager.lifecycle.invalidates-only-exact-session',
    () async {
      final stopped = <DeviceSignalControlTarget>[];
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (target, reason) async {
            expect(reason, DeviceOutputStopReason.sessionInvalidated);
            stopped.add(target);
            return const DeviceOutputStopSucceeded();
          },
        ),
      );
      final oldTarget = _target(session: 1);
      final replacement = _target(session: 2);
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(2)));

      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.replaced,
        ),
      );

      expect(stopped, hasLength(1));
      expect(stopped.single.logicalDeviceId, oldTarget.logicalDeviceId);
      expect(stopped.single.connectionSessionId, oldTarget.connectionSessionId);
      expect(
        manager.stateOf(oldTarget).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        manager.stateOf(replacement).status,
        DeviceOutputControlStatus.idle,
      );
    },
  );

  test(
    'device.control-manager.state.reports-unavailable-for-inactive-session',
    () async {
      final manager = _createManager(
        adapterFactory: _RecordingAdapterFactory(
          stop: (_, _) async => const DeviceOutputStopSucceeded(),
        ),
      );
      final target = _target(session: 1);

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        (await manager.watch(target).first).status,
        DeviceOutputControlStatus.unavailable,
      );

      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));
      await manager.handleTargetLifecycle(
        BleOutputTargetInvalidated(
          _bleTarget(1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        (await manager.watch(target).first).status,
        DeviceOutputControlStatus.unavailable,
      );
    },
  );

  test(
    'device.control-manager.ready-without-adapter-keeps-target-unavailable',
    () async {
      final manager = _createManager(adapterFactory: const _NoAdapterFactory());
      final target = _target(session: 1);

      await manager.handleTargetLifecycle(BleOutputTargetReady(_bleTarget(1)));

      expect(
        manager.stateOf(target).status,
        DeviceOutputControlStatus.unavailable,
      );
      expect(
        await manager.terminateTarget(target),
        isA<DeviceOutputAlreadyInactive>(),
      );
    },
  );
}

DeviceSignalControlTarget _target({required int session}) =>
    DeviceSignalControlTarget(
      logicalDeviceId: 'device',
      connectionSessionId: session,
    );

BleDeviceOutputTarget _bleTarget(int session) => BleDeviceOutputTarget(
  logicalDeviceId: 'device',
  connectionSessionId: session,
);

DeviceControlManager _createManager({
  required DeviceLogicalOutputAdapterFactory adapterFactory,
  DeviceOutputClock? clock,
}) {
  final manager = DeviceControlManager(
    adapterFactory: adapterFactory,
    clock: clock,
  );
  addTearDown(manager.dispose);
  return manager;
}

class _RecordingAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  _RecordingAdapterFactory({
    required this.stop,
    this.supportedChannels = const <WaveformChannel>{
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
    this.onSubmit,
    this.onIdle,
  });

  final Future<DeviceOutputStopResult> Function(
    DeviceSignalControlTarget target,
    DeviceOutputStopReason reason,
  )
  stop;
  final Set<WaveformChannel> supportedChannels;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
    DeviceSignalFrame frame,
  )?
  onSubmit;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
  )?
  onIdle;

  @override
  DeviceLogicalOutputAdapter? create(DeviceSignalControlTarget target) =>
      _RecordingAdapter(target, stop, supportedChannels, onSubmit, onIdle);
}

class _RecordingAdapter implements DeviceLogicalOutputAdapter {
  _RecordingAdapter(
    this._target,
    this._stop,
    this.supportedChannels,
    this._onSubmit,
    this._onIdle,
  );

  final DeviceSignalControlTarget _target;
  final Future<DeviceOutputStopResult> Function(
    DeviceSignalControlTarget target,
    DeviceOutputStopReason reason,
  )
  _stop;
  @override
  final Set<WaveformChannel> supportedChannels;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
    DeviceSignalFrame frame,
  )?
  _onSubmit;
  final Future<DeviceOutputAdapterSubmissionResult> Function(
    DeviceSignalControlTarget target,
  )?
  _onIdle;

  @override
  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceSignalFrame frame,
    required DeviceOutputOwner owner,
  }) async =>
      _onSubmit?.call(_target, frame) ?? const DeviceOutputAdapterSubmitted();

  @override
  Future<DeviceOutputAdapterSubmissionResult> submitIdle() async =>
      _onIdle?.call(_target) ?? const DeviceOutputAdapterSubmitted();

  @override
  Future<DeviceOutputStopResult> stop({
    required DeviceOutputStopReason reason,
  }) => _stop(_target, reason);
}

class _NoAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  const _NoAdapterFactory();

  @override
  DeviceLogicalOutputAdapter? create(DeviceSignalControlTarget target) => null;
}

class _FakeClock implements DeviceOutputClock {
  final List<_FakeTimer> _timers = <_FakeTimer>[];
  var _elapsed = Duration.zero;

  @override
  Duration get now => _elapsed;

  @override
  Timer schedule(Duration delay, void Function() callback) {
    final timer = _FakeTimer(_elapsed + delay, callback);
    _timers.add(timer);
    return timer;
  }

  void elapse(Duration duration) {
    _elapsed += duration;
    for (final timer in List<_FakeTimer>.from(_timers)) {
      if (timer.due <= _elapsed && timer.isActive) timer.fire();
    }
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this._callback);

  final Duration due;
  final void Function() _callback;
  var _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);
