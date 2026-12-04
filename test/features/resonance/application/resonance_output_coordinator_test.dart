import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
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
        outputRequested: true,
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
      await coordinator.synchronize(outputRequested: true, targets: all);

      await coordinator.synchronize(
        outputRequested: true,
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
      await coordinator.synchronize(outputRequested: true, targets: targets);

      await coordinator.synchronize(outputRequested: false, targets: const []);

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
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
        ],
      );

      await coordinator.synchronize(outputRequested: false, targets: const []);

      expect(
        actions.released.map((grant) => grant.target),
        containsAll([one, mio]),
      );
      expect(actions.outputFor(one).idleCount, 1);
      expect(actions.outputFor(mio).idleCount, 1);
    });

    test('does-not-reacquire-a-rejected-grant-until-mode-leaves', () async {
      final actions = _RecordingActions();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      addTearDown(coordinator.dispose);
      final one = _target('one', 1);
      final targets = [
        ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
      ];

      await coordinator.synchronize(outputRequested: true, targets: targets);
      actions.outputFor(one).rejectSubmissions = true;

      expect(
        (await router.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 50}),
        )).isAccepted,
        isFalse,
      );
      await coordinator.synchronize(outputRequested: true, targets: targets);
      expect(actions.acquisitions, [(one, DeviceOutputOwner.resonance)]);

      await coordinator.synchronize(outputRequested: false, targets: const []);
      await coordinator.synchronize(outputRequested: true, targets: targets);
      expect(actions.acquisitions, [
        (one, DeviceOutputOwner.resonance),
        (one, DeviceOutputOwner.resonance),
      ]);
    });

    test('device-revocation-removes-route-before-next-frame', () async {
      final actions = _RecordingActions();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      addTearDown(coordinator.dispose);
      final one = _target('one', 1);
      await coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );

      actions.emitState(
        one,
        DeviceOutputControlState.revoked(
          one,
          DeviceOutputRevocationReason.connectionLost,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.state.isGrantedFor(OmaoProductId.omaoOne), isFalse);
      expect(
        (await router.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 50}),
        )).isAccepted,
        isFalse,
      );
    });

    test('same-owner-new-grant-removes-old-route', () async {
      final actions = _RecordingActions();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      addTearDown(coordinator.dispose);
      final one = _target('one', 1);
      await coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );
      final replacement = DeviceOutputGrant.internal(
        id: DeviceOutputGrantId(),
        target: one,
        owner: DeviceOutputOwner.resonance,
        output: _RecordingOutput(),
      );

      actions.emitState(one, DeviceOutputControlState.granted(replacement));
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.state.isGrantedFor(OmaoProductId.omaoOne), isFalse);
      expect(
        (await router.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 50}),
        )).isAccepted,
        isFalse,
      );
    });

    test('output-state.grant-id-gates-product-ui', () async {
      final actions = _RecordingActions();
      final container = ProviderContainer(
        overrides: [deviceControlActionsProvider.overrideWithValue(actions)],
      );
      addTearDown(container.dispose);
      final grantedProducts = <Set<OmaoProductId>>[];
      final listener = container.listen<AsyncValue<Set<OmaoProductId>>>(
        resonanceGrantedProductsProvider,
        (_, next) {
          final value = next.valueOrNull;
          if (value != null) grantedProducts.add(value);
        },
        fireImmediately: true,
      );
      addTearDown(listener.close);
      final coordinator = container.read(resonanceOutputCoordinatorProvider);
      final one = _target('one', 1);
      await coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );
      actions.emitState(
        one,
        DeviceOutputControlState.granted(actions.grants.last),
      );
      await Future<void>.delayed(Duration.zero);

      expect(grantedProducts.last, {OmaoProductId.omaoOne});

      actions.emitState(
        one,
        DeviceOutputControlState.granted(
          DeviceOutputGrant.internal(
            id: DeviceOutputGrantId(),
            target: one,
            owner: DeviceOutputOwner.resonance,
            output: _RecordingOutput(),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(grantedProducts.last, isEmpty);
    });

    test('sync-state.projects-partial-grant-and-target-unavailable', () async {
      final actions = _RecordingActions();
      final one = _target('one', 1);
      final mio = _target('mio', 2);
      actions.rejections[mio.key] =
          DeviceOutputRejectionReason.targetUnavailable;
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      addTearDown(coordinator.dispose);

      await coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ResonanceOutputTarget(product: OmaoProductId.omaoMio, target: mio),
        ],
      );

      expect(coordinator.state.outputRequested, isTrue);
      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
        ResonanceTargetSyncStatus.granted,
      );
      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoMio]?.status,
        ResonanceTargetSyncStatus.unavailable,
      );
    });

    test('sync-state.projects-requesting-before-device-grants', () async {
      final actions = _RecordingActions()..pendingResult = Completer();
      final one = _target('one', 1);
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      addTearDown(coordinator.dispose);

      final synchronize = coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
        ResonanceTargetSyncStatus.requesting,
      );

      actions.completePendingGrant(one, DeviceOutputOwner.resonance);
      await synchronize;

      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
        ResonanceTargetSyncStatus.granted,
      );
    });

    test('output-request.cancelled-on-mode-exit-before-grant', () async {
      final actions = _RecordingActions()..pendingResult = Completer();
      final router = ResonanceSignalOutputRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: router,
      );
      addTearDown(coordinator.dispose);
      final one = _target('one', 1);

      final requesting = coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
        ResonanceTargetSyncStatus.requesting,
      );

      await coordinator.synchronize(
        outputRequested: false,
        targets: const <ResonanceOutputTarget>[],
      );
      await requesting;

      expect(actions.cancelledRequests, 1);
      expect(actions.released, isEmpty);
      expect(
        (await router.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 50}),
        )).isAccepted,
        isFalse,
      );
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
        outputRequested: true,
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
  final grants = <DeviceOutputGrant>[];
  final rejections = <String, DeviceOutputRejectionReason>{};
  Completer<DeviceOutputGrantResult>? pendingResult;
  var cancelledRequests = 0;
  final _outputs = <String, List<_RecordingOutput>>{};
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

  void emitState(
    DeviceSignalControlTarget target,
    DeviceOutputControlState state,
  ) => _states[target.key]?.add(state);

  @override
  DeviceOutputRequest requestOutput({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputOwner owner,
    required String requestId,
  }) {
    final target = DeviceSignalControlTarget(
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    final pending = pendingResult;
    return _TestOutputRequest(
      _acquireOutput(target: target, owner: owner),
      onCancel:
          pending == null
              ? null
              : () {
                if (pending.isCompleted) {
                  return DeviceOutputCancelResult.alreadyCompleted;
                }
                cancelledRequests += 1;
                pending.complete(const DeviceOutputCancelled());
                pendingResult = null;
                return DeviceOutputCancelResult.cancelled;
              },
    );
  }

  _RecordingOutput outputFor(DeviceSignalControlTarget target) =>
      _outputs[target.key]!.last;

  List<_RecordingOutput> outputsFor(DeviceSignalControlTarget target) =>
      _outputs[target.key]!;

  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    acquisitions.add((target, owner));
    final pending = pendingResult;
    if (pending != null) return pending.future;
    final rejection = rejections[target.key];
    if (rejection != null) return DeviceOutputRejected(rejection);
    final output = _RecordingOutput();
    _outputs.putIfAbsent(target.key, () => []).add(output);
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: owner,
      output: output,
    );
    grants.add(grant);
    return DeviceOutputGranted(grant);
  }

  void completePendingGrant(
    DeviceSignalControlTarget target,
    DeviceOutputOwner owner,
  ) {
    final pending = pendingResult;
    if (pending == null || pending.isCompleted) return;
    final output = _RecordingOutput();
    _outputs.putIfAbsent(target.key, () => []).add(output);
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: owner,
      output: output,
    );
    grants.add(grant);
    pending.complete(DeviceOutputGranted(grant));
    pendingResult = null;
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    released.add(grant);
    await grant.output.submitIdle();
  }
}

final class _TestOutputRequest implements DeviceOutputRequest {
  _TestOutputRequest(this._result, {this.onCancel});

  final Future<DeviceOutputGrantResult> _result;
  final DeviceOutputCancelResult Function()? onCancel;
  var _completed = false;
  var _cancelled = false;

  @override
  Future<DeviceOutputGrantResult> get result => _result.whenComplete(() {
    _completed = true;
  });

  @override
  Future<DeviceOutputCancelResult> cancel() async {
    if (_completed) return DeviceOutputCancelResult.alreadyCompleted;
    if (_cancelled) return DeviceOutputCancelResult.alreadyCancelled;
    final cancel = onCancel;
    if (cancel == null) return DeviceOutputCancelResult.alreadyCompleted;
    _cancelled = true;
    return cancel();
  }
}

class _RecordingOutput implements DeviceSignalOutput {
  final frames = <DeviceSignalFrame>[];
  var idleCount = 0;
  var rejectSubmissions = false;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    frames.add(frame);
    if (rejectSubmissions) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.grantRevoked,
      );
    }
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleCount += 1;
    return const DeviceOutputSubmissionResult.accepted();
  }
}
