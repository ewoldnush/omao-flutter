import 'dart:async';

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

    test('paused-strength-keeps-grant-idle-until-playback-resumes', () async {
      final actions = _RecordingActions();
      final coordinator = ResonanceOutputCoordinator(
        actions: actions,
        router: ResonanceSignalOutputRouter(),
      );
      final one = _target('one', 1);
      final service = SignalSyncService(
        output: coordinator,
        getPosition: () => Duration.zero,
      );
      addTearDown(() async {
        service.dispose();
        await coordinator.dispose();
      });
      await coordinator.synchronize(
        outputRequested: true,
        targets: [
          ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
        ],
      );

      service.setIntensity(
        swingPercent: 100,
        vibrationPercent: 100,
        mioSuctionPercent: 100,
      );
      service.start(
        const SignalTimeline(
          keyframes: [
            SignalKeyframe(timestampMs: 0, swing: 100, vibration: 100),
          ],
        ),
        isPlaybackActive: false,
      );
      await Future<void>.delayed(Duration.zero);

      final output = actions.outputFor(one);
      expect(output.frames, hasLength(1));
      expect(output.frames.single.isIdle, isTrue);

      service.resume();
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(output.frames, hasLength(2));
      expect(output.frames.last.levelOf(WaveformChannel.swing), 100);
      expect(output.frames.last.levelOf(WaveformChannel.vibration), 100);
    });

    test('coalesces-repeated-idle-while-the-same-idle-is-in-flight', () async {
      final router = _PendingIdleRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: _RecordingActions(),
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

      final first = coordinator.requestIdle(contentGeneration: 1);
      final second = coordinator.requestIdle(contentGeneration: 1);

      await Future<void>.delayed(Duration.zero);
      expect(router.idleSubmissionCount, 1);
      router.completeIdle();
      await Future.wait([first, second]);
    });

    test('idle-fence-drops-new-frames-until-idle-is-accepted', () async {
      final router = _GateRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: _RecordingActions(),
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

      await coordinator.submitFrame(
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 50,
          vibration: 50,
          mioSuction: 0,
        ),
      );
      expect(router.positiveFrames, 1);

      final idle = coordinator.requestIdle(contentGeneration: 2);
      await Future<void>.delayed(Duration.zero);
      await coordinator.submitFrame(
        contentGeneration: 3,
        frame: const ResonancePlaybackFrame(
          swing: 60,
          vibration: 60,
          mioSuction: 0,
        ),
      );
      expect(router.positiveFrames, 1);

      router.completeIdle();
      await idle;
      await coordinator.submitFrame(
        contentGeneration: 3,
        frame: const ResonancePlaybackFrame(
          swing: 60,
          vibration: 60,
          mioSuction: 0,
        ),
      );
      expect(router.positiveFrames, 2);
    });

    test('idle-discards-old-frame-that-has-not-started-yet', () async {
      final router = _PendingFrameRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: _RecordingActions(),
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

      final started = coordinator.submitFrame(
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 10,
          vibration: 10,
          mioSuction: 0,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(router.positiveFrames, 1);
      final queued = coordinator.submitFrame(
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 20,
          vibration: 20,
          mioSuction: 0,
        ),
      );
      final idle = coordinator.requestIdle(contentGeneration: 2);

      router.completeFirstFrame();
      await Future.wait([started, queued, idle]);
      expect(router.positiveFrames, 1);
      expect(router.idleSubmissionCount, 1);
    });

    test('new-service-lifecycle-is-not-blocked-by-old-generation', () async {
      final router = _GateRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: _RecordingActions(),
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

      final oldIdle = coordinator.requestIdle(
        lifecycleId: 1,
        contentGeneration: 5,
      );
      await Future<void>.delayed(Duration.zero);
      await coordinator.submitFrame(
        lifecycleId: 2,
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 60,
          vibration: 60,
          mioSuction: 0,
        ),
      );
      expect(router.positiveFrames, 0);

      router.completeIdle();
      await oldIdle;
      await coordinator.submitFrame(
        lifecycleId: 2,
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 60,
          vibration: 60,
          mioSuction: 0,
        ),
      );
      expect(router.positiveFrames, 1);
    });

    test('one-target-idle-failure-does-not-block-another-target', () async {
      final router = _PerTargetGateRouter();
      final coordinator = ResonanceOutputCoordinator(
        actions: _RecordingActions(),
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

      final stopping = coordinator.requestIdle(contentGeneration: 1);
      await Future<void>.delayed(Duration.zero);
      await coordinator.submitFrame(
        contentGeneration: 2,
        frame: const ResonancePlaybackFrame(
          swing: 60,
          vibration: 60,
          mioSuction: 60,
        ),
      );
      expect(router.positiveFramesFor(one), 1);
      expect(router.positiveFramesFor(mio), 0);

      router.completeIdle(
        mio,
        DeviceOutputSubmissionResult.rejected(
          DeviceOutputSubmissionStatus.safetyStopFailed,
        ),
      );
      await stopping;

      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
        ResonanceTargetSyncStatus.granted,
      );
      expect(
        coordinator.state.targetsByProduct[OmaoProductId.omaoMio]?.status,
        ResonanceTargetSyncStatus.rejected,
      );
    });

    test(
      'idle-failure-closes-route-and-projects-safety-stop-failure',
      () async {
        final coordinator = ResonanceOutputCoordinator(
          actions: _RecordingActions(),
          router: _ThrowingIdleRouter(),
        );
        addTearDown(coordinator.dispose);
        final one = _target('one', 1);
        await coordinator.synchronize(
          outputRequested: true,
          targets: [
            ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ],
        );

        await coordinator.requestIdle(contentGeneration: 1);

        final target =
            coordinator.state.targetsByProduct[OmaoProductId.omaoOne];
        expect(target?.status, ResonanceTargetSyncStatus.rejected);
        expect(
          target?.rejectionReason,
          DeviceOutputRejectionReason.safetyStopFailed,
        );
      },
    );

    test(
      'idle-timeout-keeps-route-closed-and-projects-safety-stop-failure',
      () async {
        final coordinator = ResonanceOutputCoordinator(
          actions: _RecordingActions(),
          router: _PendingIdleRouter(),
          idleTimeout: Duration.zero,
        );
        addTearDown(coordinator.dispose);
        final one = _target('one', 1);
        await coordinator.synchronize(
          outputRequested: true,
          targets: [
            ResonanceOutputTarget(product: OmaoProductId.omaoOne, target: one),
          ],
        );

        await coordinator.requestIdle(contentGeneration: 1);

        final target =
            coordinator.state.targetsByProduct[OmaoProductId.omaoOne];
        expect(target?.status, ResonanceTargetSyncStatus.rejected);
        expect(
          target?.rejectionReason,
          DeviceOutputRejectionReason.safetyStopFailed,
        );
      },
    );

    test(
      'late-idle-result-from-released-grant-cannot-affect-new-grant',
      () async {
        final actions = _RecordingActions();
        final router = _PendingIdleRouter();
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

        final oldIdle = coordinator.requestIdle(contentGeneration: 1);
        await Future<void>.delayed(Duration.zero);
        await coordinator.synchronize(
          outputRequested: false,
          targets: const <ResonanceOutputTarget>[],
        );
        await coordinator.synchronize(outputRequested: true, targets: targets);
        expect(actions.acquisitions, hasLength(2));

        router.completeIdle(
          DeviceOutputSubmissionResult.rejected(
            DeviceOutputSubmissionStatus.grantRevoked,
          ),
        );
        await oldIdle;

        expect(
          coordinator.state.targetsByProduct[OmaoProductId.omaoOne]?.status,
          ResonanceTargetSyncStatus.granted,
        );
      },
    );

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
      await coordinator.submitFrame(
        contentGeneration: 1,
        frame: const ResonancePlaybackFrame(
          swing: 33,
          vibration: 66,
          mioSuction: 100,
        ),
      );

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

class _PendingIdleRouter extends ResonanceSignalOutputRouter {
  final _idle = Completer<DeviceOutputSubmissionResult>();
  var idleSubmissionCount = 0;

  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) {
    idleSubmissionCount++;
    return _idle.future;
  }

  void completeIdle([DeviceOutputSubmissionResult? result]) =>
      _idle.complete(result ?? const DeviceOutputSubmissionResult.accepted());
}

class _ThrowingIdleRouter extends ResonanceSignalOutputRouter {
  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) => Future<DeviceOutputSubmissionResult>.error(StateError('write failed'));
}

class _PendingFrameRouter extends ResonanceSignalOutputRouter {
  final _firstFrame = Completer<DeviceOutputSubmissionResult>();
  var positiveFrames = 0;
  var idleSubmissionCount = 0;

  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) {
    if (frame.isIdle) {
      idleSubmissionCount++;
      return Future.value(const DeviceOutputSubmissionResult.accepted());
    }
    positiveFrames++;
    if (positiveFrames == 1) return _firstFrame.future;
    return Future.value(const DeviceOutputSubmissionResult.accepted());
  }

  void completeFirstFrame() =>
      _firstFrame.complete(const DeviceOutputSubmissionResult.accepted());
}

class _PerTargetGateRouter extends ResonanceSignalOutputRouter {
  final _pendingIdle = <String, Completer<DeviceOutputSubmissionResult>>{};
  final _positiveFrames = <String, int>{};

  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) {
    final key = routed.grant.target.key;
    if (!frame.isIdle) {
      _positiveFrames[key] = (_positiveFrames[key] ?? 0) + 1;
      return Future.value(const DeviceOutputSubmissionResult.accepted());
    }
    if (routed.product == OmaoProductId.omaoOne) {
      return Future.value(const DeviceOutputSubmissionResult.accepted());
    }
    return _pendingIdle
        .putIfAbsent(key, () => Completer<DeviceOutputSubmissionResult>())
        .future;
  }

  int positiveFramesFor(DeviceSignalControlTarget target) =>
      _positiveFrames[target.key] ?? 0;

  void completeIdle(
    DeviceSignalControlTarget target,
    DeviceOutputSubmissionResult result,
  ) => _pendingIdle[target.key]!.complete(result);
}

class _GateRouter extends ResonanceSignalOutputRouter {
  final _idle = Completer<DeviceOutputSubmissionResult>();
  var positiveFrames = 0;

  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) {
    if (frame.isIdle) return _idle.future;
    positiveFrames++;
    return Future.value(const DeviceOutputSubmissionResult.accepted());
  }

  void completeIdle() =>
      _idle.complete(const DeviceOutputSubmissionResult.accepted());
}
