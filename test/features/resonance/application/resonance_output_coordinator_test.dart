import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/application/services/resonance_output_coordinator.dart';
import 'package:omao_app/features/resonance/application/services/signal_sync_service.dart';
import 'package:omao_app/features/resonance/domain/models/signal_timeline.dart';

void main() {
  group('resonance.output-coordinator', () {
    test('fans-out-to-ready-runtimes-with-product-specific-frames', () async {
      final actions = _RecordingActions();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      final one = _target('one', 1);
      final mio = _target('mio', 2);

      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
        ],
      );

      expect(actions.acquisitions, [
        (one, DeviceOutputOwner.resonance),
        (mio, DeviceOutputOwner.resonance),
      ]);
      expect(
        (await router.submit(
          DeviceSignalFrame(
            levels: const {
              WaveformChannel.swing: 31,
              WaveformChannel.vibration: 73,
            },
          ),
        )).isAccepted,
        isTrue,
      );
      expect(actions.outputFor(one).frames.single.levels, {
        WaveformChannel.swing: 31,
        WaveformChannel.vibration: 73,
      });
      expect(actions.outputFor(mio).frames.single.levels, {
        WaveformChannel.vibration: 73,
      });
    });

    test('releases-removed-runtime-without-disturbing-other-grants', () async {
      final actions = _RecordingActions();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      final one = _target('one', 1);
      final mio = _target('mio', 2);
      final all = [
        ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
      ];
      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: all,
      );

      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: [all.first],
      );

      expect(actions.released.map((grant) => grant.target), [mio]);
      expect(actions.outputFor(mio).idleCount, 1);
      expect(actions.outputFor(one).idleCount, 0);
    });

    test('leaving-synchronous-mode-releases-all-runtimes', () async {
      final actions = _RecordingActions();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      final one = _target('one', 1);
      final mio = _target('mio', 2);
      final targets = [
        ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
      ];
      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: targets,
      );

      await coordinator.synchronize(owner: null, targets: const []);

      expect(actions.released.map((grant) => grant.target), [one, mio]);
    });

    test('off-mode-idles-and-releases-every-runtime', () async {
      final actions = _RecordingActions();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      final one = _target('one', 1);
      final mio = _target('mio', 2);
      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
        ],
      );

      await coordinator.synchronize(owner: null, targets: const []);

      expect(
        actions.released.map((grant) => grant.target),
        containsAll([one, mio]),
      );
      expect(actions.outputFor(one).idleCount, 1);
      expect(actions.outputFor(mio).idleCount, 1);
    });

    test('syncs-shared-timeline-to-all-ready-products', () async {
      final actions = _RecordingActions();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      addTearDown(coordinator.dispose);
      final one = _target('one', 1);
      final mio = _target('mio', 2);
      await coordinator.synchronize(
        owner: DeviceOutputOwner.resonance,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
        ],
      );
      final service = SignalSyncService(
        output: router,
        getPosition: () => Duration.zero,
      );
      addTearDown(service.dispose);

      fakeAsync((async) {
        service.setIntensity(
          swingPercent: 33,
          vibrationPercent: 66,
          mioSuctionPercent: 100,
        );
        service.start(
          const SignalTimeline(
            keyframes: [
              SignalKeyframe(timestampMs: 0, swing: 100, vibration: 100),
            ],
          ),
        );
        async.elapse(const Duration(milliseconds: 200));
      });

      expect(actions.outputFor(one).frames.single.levels, {
        WaveformChannel.swing: 33,
        WaveformChannel.vibration: 66,
      });
      expect(actions.outputFor(mio).frames.single.levels, {
        WaveformChannel.vibration: 100,
      });
    });
  });
}

DeviceSignalControlTarget _target(String id, int session) =>
    DeviceSignalControlTarget(
      logicalDeviceId: id,
      connectionSessionId: session,
    );

class _RecordingActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];
  final released = <DeviceOutputGrant>[];
  final _outputs = <String, List<_RecordingOutput>>{};

  _RecordingOutput outputFor(DeviceSignalControlTarget target) =>
      _outputs[target.key]!.last;

  List<_RecordingOutput> outputsFor(DeviceSignalControlTarget target) =>
      _outputs[target.key]!;

  @override
  Future<DeviceOutputGrantResult> acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    acquisitions.add((target, owner));
    final output = _RecordingOutput();
    _outputs.putIfAbsent(target.key, () => []).add(output);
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
    await grant.output.submitIdle();
  }
}

class _RecordingOutput implements DeviceSignalOutput {
  final frames = <DeviceSignalFrame>[];
  var idleCount = 0;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleCount += 1;
    return const DeviceOutputSubmissionResult.accepted();
  }
}
