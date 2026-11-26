import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_output_dispatch.dart';
import 'package:omao_app/core/bluetooth/ble_output_stop_registry.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart'
    hide DeviceSignalOutput;
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('device.logical-output-adapter.factory-rejects-unready-target', () {
    final router = _RecordingRouter();

    expect(
      RouterDeviceLogicalOutputAdapterFactory(router).create(_routerTarget),
      isNull,
    );
    expect(router.availabilityTarget, _routerTarget);
  });

  test(
    'device.logical-output-adapter.maps-frame-and-owner-to-router',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      final result = await adapter.submit(
        owner: DeviceOutputOwner.resonance,
        dispatch: _dispatch(
          DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.vibration: 64},
            durationMs: 500,
          ),
        ),
      );

      expect(result, isA<DeviceOutputAdapterSubmitted>());
      expect(router.target, _routerTarget);
      expect(router.source, SignalSource.resonance);
      expect(router.signal!.levelOf(DeviceSignalOutput.swing), 0);
      expect(router.signal!.levelOf(DeviceSignalOutput.vibration), 64);
      expect(router.signal!.durationMs, 500);
      expect(router.signal!.delayMs, 0);
    },
  );

  test(
    'device.logical-output-adapter.derives-capability-from-confirmed-profile',
    () {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
        profileId: OmaoMioBleProfileConfiguration.profileId,
      );

      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      expect(adapter.supportedChannels, <WaveformChannel>{
        WaveformChannel.vibration,
      });
    },
  );

  test(
    'device.logical-output-adapter.rejects-unrecognized-confirmed-profile',
    () {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
        profileId: 'unknown.confirmed-profile',
      );

      expect(
        RouterDeviceLogicalOutputAdapterFactory(router).create(_routerTarget),
        isNull,
      );
    },
  );

  test(
    'device.logical-output-adapter.maps-all-owners-to-router-source',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;
      const expected = <DeviceOutputOwner, SignalSource>{
        DeviceOutputOwner.preset: SignalSource.preset,
        DeviceOutputOwner.resonance: SignalSource.resonance,
        DeviceOutputOwner.story: SignalSource.story,
      };

      for (final entry in expected.entries) {
        await adapter.submit(
          owner: entry.key,
          dispatch: _dispatch(
            DeviceSignalFrame(
              levels: const <WaveformChannel, int>{WaveformChannel.swing: 1},
            ),
          ),
        );
        expect(router.source, entry.value);
      }
    },
  );

  test(
    'device.logical-output-adapter.idle-and-stop-use-exact-router-target',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      expect(await adapter.submitIdle(), isA<DeviceOutputAdapterSubmitted>());
      expect(
        await _stop(adapter, DeviceOutputStopReason.released),
        BleOutputStopOutcome.stopped,
      );
      expect(router.stopTargets, <BleDeviceOutputTarget>[
        _routerTarget,
        _routerTarget,
      ]);
    },
  );

  test(
    'device.logical-output-adapter.maps-router-rejection-to-target-unavailable',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
        acceptsSubmission: false,
        acceptsStop: false,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      expect(
        await adapter.submit(
          owner: DeviceOutputOwner.story,
          dispatch: _dispatch(
            DeviceSignalFrame(
              levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
            ),
          ),
        ),
        isA<DeviceOutputAdapterTargetUnavailable>(),
      );
      expect(
        await adapter.submitIdle(),
        isA<DeviceOutputAdapterTargetUnavailable>(),
      );
      expect(
        await _stop(adapter, DeviceOutputStopReason.disconnectRequested),
        BleOutputStopOutcome.targetUnavailable,
      );
    },
  );

  test(
    'device.logical-output-adapter.skips-stale-dispatch-before-router-write',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      final result = await adapter.submit(
        owner: DeviceOutputOwner.story,
        dispatch: DeviceOutputDispatch(
          frame: DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
            delayMs: 0,
          ),
          deadline: const Duration(milliseconds: 20),
          frameGeneration: 7,
          isStillCurrent: () => false,
          onOutputWriteFailed: () {},
        ),
      );

      expect(result, isA<DeviceOutputAdapterTargetUnavailable>());
      expect(router.target, isNull);
    },
  );

  test(
    'device.logical-output-adapter.converts-router-exceptions-to-target-unavailable',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
        throwOnSubmit: true,
        throwOnStop: true,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;

      expect(
        await adapter.submit(
          owner: DeviceOutputOwner.preset,
          dispatch: _dispatch(
            DeviceSignalFrame(
              levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
            ),
          ),
        ),
        isA<DeviceOutputAdapterSubmitted>(),
      );
      expect(
        await adapter.submitIdle(),
        isA<DeviceOutputAdapterTargetUnavailable>(),
      );
      expect(
        await _stop(adapter, DeviceOutputStopReason.sessionInvalidated),
        BleOutputStopOutcome.targetUnavailable,
      );
    },
  );

  test(
    'device.logical-output-adapter.reports-physical-write-failure-once',
    () async {
      final router = _RecordingRouter(
        availability: DeviceOutputAvailability.ready,
        throwOnSubmit: true,
      );
      final adapter =
          RouterDeviceLogicalOutputAdapterFactory(
            router,
          ).create(_routerTarget)!;
      var failures = 0;

      await adapter.submit(
        owner: DeviceOutputOwner.preset,
        dispatch: DeviceOutputDispatch(
          frame: DeviceSignalFrame(
            levels: const <WaveformChannel, int>{WaveformChannel.swing: 30},
            delayMs: 0,
          ),
          deadline: null,
          frameGeneration: 1,
          isStillCurrent: () => true,
          onOutputWriteFailed: () => failures += 1,
        ),
      );

      expect(failures, 1);
    },
  );
}

Future<BleOutputStopOutcome> _stop(
  DeviceLogicalOutputAdapter adapter,
  DeviceOutputStopReason reason,
) {
  final registry = BleOutputStopRegistry();
  final begun =
      registry.beginStop(
            _routerTarget,
            reason: BleOutputStopReason.idleRequested,
          )
          as BleOutputStopStarted;
  adapter.stop(
    DeviceOutputStopRequest(
      reason: reason,
      ticket: begun.ticket,
      reportCompletion: (result) => registry.completeStop(begun.ticket, result),
    ),
  );
  return registry.awaitOutcome(begun.operation);
}

const _routerTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'device',
  connectionSessionId: 7,
);

DeviceOutputDispatch _dispatch(DeviceSignalFrame frame) => DeviceOutputDispatch(
  frame: frame,
  deadline: null,
  frameGeneration: 1,
  isStillCurrent: () => true,
  onOutputWriteFailed: () {},
);

class _RecordingRouter extends BleDeviceOutputRouter {
  _RecordingRouter({
    this.availability = DeviceOutputAvailability.unavailable,
    this.profileId = OmaoOneBleProfileConfiguration.profileId,
    this.acceptsSubmission = true,
    this.acceptsStop = true,
    this.throwOnSubmit = false,
    this.throwOnStop = false,
  });

  final DeviceOutputAvailability availability;
  final String profileId;
  final bool acceptsSubmission;
  final bool acceptsStop;
  final bool throwOnSubmit;
  final bool throwOnStop;
  BleDeviceOutputTarget? availabilityTarget;
  BleDeviceOutputTarget? target;
  SignalSource? source;
  DeviceSignal? signal;
  final List<BleDeviceOutputTarget> stopTargets = <BleDeviceOutputTarget>[];

  @override
  String? confirmedProfileIdOf(BleDeviceOutputTarget target) =>
      availability == DeviceOutputAvailability.ready ? profileId : null;

  @override
  DeviceOutputAvailability availabilityOf(BleDeviceOutputTarget target) {
    availabilityTarget = target;
    return availability;
  }

  @override
  bool submit(
    BleDeviceOutputTarget target, {
    required SignalSource source,
    required DeviceSignal signal,
    BleOutputDispatch? dispatch,
  }) {
    if (throwOnSubmit) throw StateError('router submit failed');
    this.target = target;
    this.source = source;
    this.signal = signal;
    return acceptsSubmission;
  }

  @override
  Future<bool> stop(BleDeviceOutputTarget target) async {
    if (throwOnStop) throw StateError('router stop failed');
    stopTargets.add(target);
    return acceptsStop;
  }
}
