import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/story_output_lease_binding.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_control_domain.dart';
import 'package:omao_app/features/device/application/control/device_control_domain_lifecycle.dart';
import 'package:omao_app/features/device/application/control/signal_arbitration_policy.dart';
import 'package:omao_app/features/device/application/control/signal_control_coordinator.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';

void main() {
  group('resonance.device-signal-control-registry', () {
    test(
      'handoff.publishes-granted-target-state-after-replacing-old-owner',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);
        final states = <DeviceControlState>[];
        final subscription = harness.registry
            .watch(harness.target)
            .listen(states.add);
        addTearDown(subscription.cancel);

        final firstResult = await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final firstLease = (firstResult as SignalControlApplied).lease!;
        expect(firstLease.logicalDeviceId, harness.target.logicalDeviceId);
        expect(
          firstLease.connectionSessionId,
          harness.target.connectionSessionId,
        );
        final result = await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.resonance),
        );

        expect(result, isA<SignalControlApplied>());
        expect(harness.state.effectiveMode, SignalMode.resonance);
        expect(harness.state.status, DeviceControlStatus.granted);
        expect(harness.state.revocationReason, isNull);
        expect(
          harness.calls,
          containsAll(<String>['stopResonance', 'clearResonance']),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          states.map((value) => value.status),
          containsAll(<DeviceControlStatus>[
            DeviceControlStatus.transitioning,
            DeviceControlStatus.granted,
          ]),
        );
      },
    );

    test(
      'lease-revocation.stops-old-producer-and-publishes-unavailable',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);

        await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.preset),
        );
        await harness.arbitrator.invalidateSession(
          BleSessionInvalidation.disconnected,
        );
        await Future<void>.delayed(Duration.zero);

        expect(harness.state.effectiveMode, SignalMode.off);
        expect(harness.state.status, DeviceControlStatus.unavailable);
        expect(
          harness.state.revocationReason,
          ControlRevocationReason.disconnected,
        );
        expect(
          harness.calls,
          containsAll(<String>[
            'stopPreset',
            'stopResonance',
            'clearPreset',
            'clearResonance',
          ]),
        );
        expect(harness.presetBindings.last, isNull);
        expect(harness.resonanceBindings.last, isNull);
        expect(harness.storyBindings.last, isNull);
      },
    );

    test(
      'target.rejects-session-mismatch-instead-of-routing-to-old-context',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);

        expect(
          () => harness.registry.handle(
            const DeviceSignalControlTarget(
              logicalDeviceId: 'device-1',
              connectionSessionId: 2,
            ),
            const SelectSignalMode(SignalMode.preset),
          ),
          throwsStateError,
        );
      },
    );

    test(
      'target.keeps-different-logical-devices-in-independent-slots',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-1',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-2',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final firstCallsBeforeSecondControl = List<String>.from(first.calls);
        await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );

        expect(
          registry.stateOf(first.target)!.effectiveMode,
          SignalMode.preset,
        );
        expect(
          registry.stateOf(second.target)!.effectiveMode,
          SignalMode.resonance,
        );
        expect(first.calls, firstCallsBeforeSecondControl);
        expect(
          second.calls,
          containsAll(<String>['stopPreset', 'clearPreset']),
        );
      },
    );

    test(
      'domain.owns-independent-arbitrator-coordinator-and-producers-per-target',
      () async {
        final registry = DeviceSignalControlRegistry();
        final router = BleDeviceOutputRouter();
        final first = DeviceControlDomain(
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 1,
          ),
          router: router,
          getPlaybackPosition: () => Duration.zero,
        );
        final second = DeviceControlDomain(
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 1,
          ),
          router: router,
          getPlaybackPosition: () => Duration.zero,
        );
        addTearDown(() async {
          registry.dispose();
          await router.dispose();
        });

        registry.registerDomain(
          domain: first,
          isSessionOutputEnabled: () => true,
          isDeviceReady: () => true,
        );
        registry.registerDomain(
          domain: second,
          isSessionOutputEnabled: () => true,
          isDeviceReady: () => true,
        );

        expect(registry.domainOf(first.target), same(first));
        expect(registry.domainOf(second.target), same(second));
        expect(identical(first.arbitrator, second.arbitrator), isFalse);
        expect(identical(first.coordinator, second.coordinator), isFalse);
        expect(identical(first.outputPort, second.outputPort), isFalse);
        expect(
          identical(first.resonanceProducer, second.resonanceProducer),
          isFalse,
        );

        await registry.removeTarget(first.target);
        expect(registry.domainOf(first.target), isNull);
        expect(registry.domainOf(second.target), same(second));
      },
    );

    test(
      'domain.dispatches-to-own-target-and-invalidation-stops-only-that-domain',
      () async {
        final harness = await _DomainHarness.create();
        addTearDown(harness.dispose);

        final firstResult = await harness.registry.handle(
          harness.first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final secondResult = await harness.registry.handle(
          harness.second.target,
          const SelectSignalMode(SignalMode.resonance),
        );
        final firstLease = (firstResult as SignalControlApplied).lease!;
        final secondLease = (secondResult as SignalControlApplied).lease!;

        await _submitPreset(harness.first, swing: 60);
        expect(
          harness.second.arbitrator.submit(
            secondLease,
            DeviceSignal(levels: const {DeviceSignalOutput.vibration: 70}),
            logicalDeviceId: harness.second.target.logicalDeviceId,
          ),
          anyOf(isA<BleOutputSubmitAccepted>(), isA<BleOutputSubmitBuffered>()),
        );
        await _flushOutput();

        expect(harness.firstManager.outputs, isNotEmpty);
        expect(harness.secondManager.outputs, isNotEmpty);
        expect(harness.first.arbitrator.activeLease, same(firstLease));
        expect(harness.second.arbitrator.activeLease, same(secondLease));

        harness.secondManager.outputs.clear();
        await harness.registry.invalidateTarget(
          harness.first.target,
          reason: ControlRevocationReason.disconnected,
        );

        expect(harness.first.arbitrator.activeLease, isNull);
        expect(
          harness.first.outputPort.handleFor(
            DeviceSessionSignalOutputPort.presetProducer,
          ),
          isNull,
        );
        expect(harness.firstManager.safetyStops, isNotEmpty);
        expect(
          harness.registry.stateOf(harness.first.target)!.status,
          DeviceControlStatus.unavailable,
        );
        expect(harness.second.arbitrator.activeLease, same(secondLease));
        expect(harness.second.resonanceProducer.isActive, isFalse);
        expect(
          harness.second.arbitrator.submit(
            secondLease,
            DeviceSignal(levels: const {DeviceSignalOutput.vibration: 55}),
            logicalDeviceId: harness.second.target.logicalDeviceId,
          ),
          anyOf(isA<BleOutputSubmitAccepted>(), isA<BleOutputSubmitBuffered>()),
        );
        await _flushOutput();
        expect(harness.secondManager.outputs, isNotEmpty);
      },
    );

    test(
      'domain.lifecycle-registers-ready-target-and-invalidates-exact-session',
      () async {
        final events = StreamController<BleOutputTargetLifecycleEvent>();
        final router = BleDeviceOutputRouter();
        final registry = DeviceSignalControlRegistry();
        final registered = <DeviceControlDomain>[];
        final registeredSubscription = registry.domainRegistered.listen(
          registered.add,
        );
        final lifecycle = DeviceControlDomainLifecycle(
          targetLifecycle: events.stream,
          readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[],
          controlRegistry: registry,
          createDomain:
              (target) => DeviceControlDomain(
                target: target,
                router: router,
                getPlaybackPosition: () => Duration.zero,
              ),
        );
        addTearDown(() async {
          await lifecycle.dispose();
          await registeredSubscription.cancel();
          registry.dispose();
          await router.dispose();
          await events.close();
        });
        lifecycle.start();
        lifecycle.activateSessionOutput(sessionGeneration: 9);
        const target = BleDeviceOutputTarget(
          logicalDeviceId: 'device-a',
          connectionSessionId: 3,
        );
        events.add(const BleOutputTargetReady(target));
        await Future<void>.delayed(Duration.zero);
        const controlTarget = DeviceSignalControlTarget(
          logicalDeviceId: 'device-a',
          connectionSessionId: 3,
        );

        expect(lifecycle.domainOf(controlTarget), isNotNull);
        expect(registry.stateOf(controlTarget), isNotNull);
        expect(registered, [same(lifecycle.domainOf(controlTarget))]);
        expect(
          lifecycle.domainOf(controlTarget)!.arbitrator.isSessionOutputEnabled,
          isTrue,
        );

        events.add(
          const BleOutputTargetInvalidated(
            target,
            BleOutputTargetInvalidationReason.disconnected,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          registry.stateOf(controlTarget)!.status,
          DeviceControlStatus.unavailable,
        );
      },
    );

    test('lifecycle.invalidated-unbinds-all-producers', () async {
      final events =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      final manager = _FakeManager();
      final storyBinding = StoryOutputLeaseBinding();
      final storyBindings = <BleOutputLease?>[];
      storyBinding.attach(storyBindings.add);
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const controlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[],
        controlRegistry: registry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
              storyLeaseBinding: storyBinding,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await manager.dispose();
        await events.close();
      });
      lifecycle
        ..start()
        ..activateSessionOutput(sessionGeneration: 1);
      await router.registerReadySession(
        target: target,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: manager,
      );
      events.add(const BleOutputTargetReady(target));
      await _pumpLifecycle();
      final applied =
          await registry.handle(
                controlTarget,
                const SelectSignalMode(SignalMode.preset),
              )
              as SignalControlApplied;
      // Story playback is an external producer. Model its currently bound
      // lease here so invalidation verifies it is detached with the built-in
      // preset and resonance producers.
      storyBinding.update(applied.lease);
      expect(applied.lease, isNotNull);
      expect(storyBindings.last, same(applied.lease));

      await router.invalidate(target);
      events.add(
        const BleOutputTargetInvalidated(
          target,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();

      final domain = lifecycle.domainOf(controlTarget)!;
      expect(domain.arbitrator.activeLease, isNull);
      expect(
        domain.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(domain.resonanceProducer.isActive, isFalse);
      expect(storyBindings.last, isNull);
      expect(
        registry.stateOf(controlTarget)!.status,
        DeviceControlStatus.unavailable,
      );
    });

    test('lifecycle.link-loss-preserves-other-device-output', () async {
      final events =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      final firstManager = _FakeManager();
      final secondManager = _FakeManager();
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[],
        controlRegistry: registry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await firstManager.dispose();
        await secondManager.dispose();
        await events.close();
      });
      const firstTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const secondTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-b',
        connectionSessionId: 1,
      );
      const firstControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const secondControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-b',
        connectionSessionId: 1,
      );
      lifecycle
        ..start()
        ..activateSessionOutput(sessionGeneration: 1);
      final profile = LegacyDualMotorBleDeviceProfile();
      await router.registerReadySession(
        target: firstTarget,
        profile: profile,
        transport: firstManager,
      );
      await router.registerReadySession(
        target: secondTarget,
        profile: profile,
        transport: secondManager,
      );
      events
        ..add(const BleOutputTargetReady(firstTarget))
        ..add(const BleOutputTargetReady(secondTarget));
      await _pumpLifecycle();
      await registry.handle(
        firstControlTarget,
        const SelectSignalMode(SignalMode.preset),
      );
      final secondLease =
          (await registry.handle(
                    secondControlTarget,
                    const SelectSignalMode(SignalMode.resonance),
                  )
                  as SignalControlApplied)
              .lease!;

      await router.invalidate(firstTarget);
      events.add(
        const BleOutputTargetInvalidated(
          firstTarget,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();
      secondManager.outputs.clear();
      expect(
        lifecycle
            .domainOf(secondControlTarget)!
            .arbitrator
            .submit(
              secondLease,
              DeviceSignal(levels: const {DeviceSignalOutput.vibration: 55}),
              logicalDeviceId: secondControlTarget.logicalDeviceId,
            ),
        anyOf(isA<BleOutputSubmitAccepted>(), isA<BleOutputSubmitBuffered>()),
      );
      await _flushOutput();

      expect(secondManager.outputs, isNotEmpty);
      expect(
        registry.stateOf(firstControlTarget)!.status,
        DeviceControlStatus.unavailable,
      );
      expect(
        lifecycle.domainOf(secondControlTarget)!.arbitrator.activeLease,
        same(secondLease),
      );
    });

    test('lifecycle.reconnect-rejects-legacy-output', () async {
      final events =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      final oldManager = _FakeManager();
      final newManager = _FakeManager();
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[],
        controlRegistry: registry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await oldManager.dispose();
        await newManager.dispose();
        await events.close();
      });
      const oldTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const newTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      const oldControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const newControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      lifecycle
        ..start()
        ..activateSessionOutput(sessionGeneration: 1);
      final profile = LegacyDualMotorBleDeviceProfile();
      await router.registerReadySession(
        target: oldTarget,
        profile: profile,
        transport: oldManager,
      );
      events.add(const BleOutputTargetReady(oldTarget));
      await _pumpLifecycle();
      final oldLease =
          (await registry.handle(
                    oldControlTarget,
                    const SelectSignalMode(SignalMode.preset),
                  )
                  as SignalControlApplied)
              .lease!;
      await _submitPreset(lifecycle.domainOf(oldControlTarget)!, swing: 70);
      await _flushOutput();
      expect(oldManager.outputs, isNotEmpty);

      await router.invalidate(oldTarget);
      events.add(
        const BleOutputTargetInvalidated(
          oldTarget,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();
      await router.registerReadySession(
        target: newTarget,
        profile: profile,
        transport: newManager,
      );
      events.add(const BleOutputTargetReady(newTarget));
      await _pumpLifecycle();
      await _flushOutput();

      expect(newManager.outputs, isEmpty);
      expect(
        lifecycle
            .domainOf(oldControlTarget)!
            .arbitrator
            .submit(
              oldLease,
              DeviceSignal(levels: const {DeviceSignalOutput.swing: 70}),
              logicalDeviceId: oldControlTarget.logicalDeviceId,
            ),
        isA<BleOutputSubmitRejected>(),
      );
      final replacement = lifecycle.domainOf(newControlTarget)!;
      expect(replacement.arbitrator.activeLease, isNull);
      expect(
        replacement.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(replacement.resonanceProducer.isActive, isFalse);
      expect(
        registry.stateOf(newControlTarget)!.status,
        DeviceControlStatus.idle,
      );
    });

    test('lifecycle.termination-releases-device-resources', () async {
      final events = StreamController<BleOutputTargetLifecycleEvent>();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      final manager = _FakeManager();
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'device-session-end',
        connectionSessionId: 5,
      );
      const controlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-session-end',
        connectionSessionId: 5,
      );
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[target],
        controlRegistry: registry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await manager.dispose();
        await events.close();
      });
      lifecycle
        ..start()
        ..activateSessionOutput(sessionGeneration: 4);
      await router.registerReadySession(
        target: target,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: manager,
      );
      final domain = lifecycle.domainOf(controlTarget)!;
      final lease =
          (await registry.handle(
                    controlTarget,
                    const SelectSignalMode(SignalMode.preset),
                  )
                  as SignalControlApplied)
              .lease!;

      await lifecycle.terminateSessionOutput();

      expect(domain.arbitrator.isSessionOutputEnabled, isFalse);
      expect(domain.arbitrator.activeLease, isNull);
      expect(
        domain.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(domain.resonanceProducer.isActive, isFalse);
      expect(lifecycle.domainOf(controlTarget), isNull);
      expect(registry.domainOf(controlTarget), isNull);
      expect(registry.stateOf(controlTarget), isNull);
      expect(
        domain.arbitrator.submit(
          lease,
          DeviceSignal(levels: const {DeviceSignalOutput.vibration: 50}),
          logicalDeviceId: controlTarget.logicalDeviceId,
        ),
        isA<BleOutputSubmitRejected>(),
      );
    });

    test('lifecycle.link-loss-isolates-sessions', () async {
      final events =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      final firstManager = _FakeManager();
      final secondManager = _FakeManager();
      final replacementManager = _FakeManager();
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[],
        controlRegistry: registry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await firstManager.dispose();
        await secondManager.dispose();
        await replacementManager.dispose();
        await events.close();
      });
      const firstTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const secondTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-b',
        connectionSessionId: 1,
      );
      const replacementTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      const firstControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      const secondControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-b',
        connectionSessionId: 1,
      );
      const replacementControlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );

      lifecycle.start();
      lifecycle.activateSessionOutput(sessionGeneration: 9);
      final profile = LegacyDualMotorBleDeviceProfile();
      await router.registerReadySession(
        target: firstTarget,
        profile: profile,
        transport: firstManager,
      );
      await router.registerReadySession(
        target: secondTarget,
        profile: profile,
        transport: secondManager,
      );
      events
        ..add(const BleOutputTargetReady(firstTarget))
        ..add(const BleOutputTargetReady(secondTarget));
      await _pumpLifecycle();

      final firstResult = await registry.handle(
        firstControlTarget,
        const SelectSignalMode(SignalMode.preset),
      );
      final oldLease = (firstResult as SignalControlApplied).lease!;
      final secondResult = await registry.handle(
        secondControlTarget,
        const SelectSignalMode(SignalMode.resonance),
      );
      final secondLease = (secondResult as SignalControlApplied).lease!;

      await router.invalidate(firstTarget);
      expect(
        router.availabilityOf(firstTarget),
        DeviceOutputAvailability.unavailable,
      );
      events.add(
        const BleOutputTargetInvalidated(
          firstTarget,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();

      final firstDomain = lifecycle.domainOf(firstControlTarget)!;
      expect(
        registry.stateOf(firstControlTarget)!.status,
        DeviceControlStatus.unavailable,
      );
      expect(firstDomain.arbitrator.activeLease, isNull);
      expect(
        firstDomain.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(firstDomain.resonanceProducer.isActive, isFalse);
      expect(
        firstDomain.arbitrator.submit(
          oldLease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 70}),
          logicalDeviceId: firstControlTarget.logicalDeviceId,
        ),
        isA<BleOutputSubmitRejected>(),
      );
      expect(
        registry.stateOf(secondControlTarget)!.status,
        DeviceControlStatus.granted,
      );
      expect(
        lifecycle.domainOf(secondControlTarget)!.arbitrator.activeLease,
        same(secondLease),
      );

      await router.registerReadySession(
        target: replacementTarget,
        profile: profile,
        transport: replacementManager,
      );
      events.add(const BleOutputTargetReady(replacementTarget));
      await _pumpLifecycle();

      final replacementDomain = lifecycle.domainOf(replacementControlTarget)!;
      expect(replacementDomain.arbitrator.activeLease, isNull);
      expect(
        replacementDomain.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(replacementDomain.resonanceProducer.isActive, isFalse);
      expect(
        registry.stateOf(replacementControlTarget)!.status,
        DeviceControlStatus.idle,
      );

      events.add(
        const BleOutputTargetInvalidated(
          firstTarget,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();

      expect(
        router.availabilityOf(replacementTarget),
        DeviceOutputAvailability.ready,
      );
      expect(
        registry.stateOf(replacementControlTarget)!.status,
        DeviceControlStatus.idle,
      );
      expect(
        registry.stateOf(secondControlTarget)!.status,
        DeviceControlStatus.granted,
      );
      expect(
        lifecycle.domainOf(secondControlTarget)!.arbitrator.activeLease,
        same(secondLease),
      );
    });

    test(
      'domain.lifecycle-reconciles-ready-target-present-before-listening',
      () {
        final events = StreamController<BleOutputTargetLifecycleEvent>();
        final router = BleDeviceOutputRouter();
        final registry = DeviceSignalControlRegistry();
        const target = BleDeviceOutputTarget(
          logicalDeviceId: 'device-ready-before-provider',
          connectionSessionId: 7,
        );
        final lifecycle = DeviceControlDomainLifecycle(
          targetLifecycle: events.stream,
          readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[target],
          controlRegistry: registry,
          createDomain:
              (controlTarget) => DeviceControlDomain(
                target: controlTarget,
                router: router,
                getPlaybackPosition: () => Duration.zero,
              ),
        );
        addTearDown(() async {
          await lifecycle.dispose();
          registry.dispose();
          await router.dispose();
          await events.close();
        });

        lifecycle.start();
        const controlTarget = DeviceSignalControlTarget(
          logicalDeviceId: 'device-ready-before-provider',
          connectionSessionId: 7,
        );

        expect(lifecycle.domainOf(controlTarget), isNotNull);
        expect(
          registry.stateOf(controlTarget)?.status,
          DeviceControlStatus.idle,
        );
      },
    );

    test('domain.lifecycle-termination-removes-all-session-domains', () async {
      final events = StreamController<BleOutputTargetLifecycleEvent>();
      final router = BleDeviceOutputRouter();
      final registry = DeviceSignalControlRegistry();
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'device-session-end',
        connectionSessionId: 5,
      );
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const <BleDeviceOutputTarget>[target],
        controlRegistry: registry,
        createDomain:
            (controlTarget) => DeviceControlDomain(
              target: controlTarget,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        registry.dispose();
        await router.dispose();
        await events.close();
      });
      lifecycle.start();
      lifecycle.activateSessionOutput(sessionGeneration: 4);
      const controlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'device-session-end',
        connectionSessionId: 5,
      );
      final domain = lifecycle.domainOf(controlTarget)!;

      await lifecycle.terminateSessionOutput();

      expect(domain.arbitrator.isSessionOutputEnabled, isFalse);
      expect(lifecycle.domainOf(controlTarget), isNull);
      expect(registry.domainOf(controlTarget), isNull);
      expect(registry.stateOf(controlTarget), isNull);
    });

    test('domain.termination-revokes-lease-and-stops-all-producers', () async {
      final harness = await _DomainHarness.create();
      addTearDown(harness.dispose);
      final result = await harness.registry.handle(
        harness.first.target,
        const SelectSignalMode(SignalMode.preset),
      );
      expect(result, isA<SignalControlApplied>());
      await _submitPreset(harness.first, swing: 50);

      await harness.first.terminateSessionOutput();

      expect(harness.first.arbitrator.activeLease, isNull);
      expect(
        harness.first.outputPort.handleFor(
          DeviceSessionSignalOutputPort.presetProducer,
        ),
        isNull,
      );
      expect(harness.first.resonanceProducer.isActive, isFalse);
      expect(harness.firstManager.safetyStops, isNotEmpty);
    });

    test(
      'domain.replacement-revokes-old-lease-before-publishing-new-domain',
      () async {
        final harness = await _DomainHarness.create();
        addTearDown(harness.dispose);
        final result = await harness.registry.handle(
          harness.first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final oldLease = (result as SignalControlApplied).lease!;
        final replacement = DeviceControlDomain(
          target: harness.first.target,
          router: harness.router,
          getPlaybackPosition: () => Duration.zero,
        )..activateSessionOutput(sessionGeneration: 2);

        harness.registry.registerDomain(
          domain: replacement,
          isSessionOutputEnabled: () => true,
          isDeviceReady: () => true,
        );

        expect(
          harness.registry.domainOf(harness.first.target),
          same(replacement),
        );
        expect(harness.first.arbitrator.activeLease, isNull);
        expect(
          harness.first.outputPort.handleFor(
            DeviceSessionSignalOutputPort.presetProducer,
          ),
          isNull,
        );
        expect(
          harness.first.arbitrator.submit(
            oldLease,
            DeviceSignal(levels: const {DeviceSignalOutput.swing: 80}),
            logicalDeviceId: harness.first.target.logicalDeviceId,
          ),
          isA<BleOutputSubmitRejected>().having(
            (result) => result.reason,
            'reason',
            BleOutputSubmitRejection.sessionOutputInactive,
          ),
        );
      },
    );

    test(
      'target.rejects-reusing-an-arbitrator-or-coordinator-across-domains',
      () {
        final harness = _Harness();
        addTearDown(harness.dispose);

        expect(
          () => harness.registry.register(
            target: const DeviceSignalControlTarget(
              logicalDeviceId: 'device-2',
              connectionSessionId: 1,
            ),
            coordinator: harness.coordinator,
            arbitrator: harness.arbitrator,
            isSessionOutputEnabled: () => true,
            isDeviceReady: () => true,
          ),
          throwsStateError,
        );
        expect(harness.registry.stateOf(harness.target), isNotNull);
      },
    );

    test(
      'target.invalidation-does-not-cross-logical-devices-with-equal-session-id',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );
        final secondCallsBeforeInvalidation = List<String>.from(second.calls);

        await registry.invalidateTarget(
          first.target,
          reason: ControlRevocationReason.disconnected,
        );

        expect(
          registry.stateOf(first.target)!.status,
          DeviceControlStatus.unavailable,
        );
        expect(
          registry.stateOf(second.target)!.effectiveMode,
          SignalMode.resonance,
        );
        expect(
          registry.stateOf(second.target)!.status,
          DeviceControlStatus.granted,
        );
        expect(second.calls, secondCallsBeforeInvalidation);
      },
    );

    test(
      'target.safety-stop-and-revocation-preserve-other-device-strength-lease-and-output',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final secondResult = await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );
        final secondLease = (secondResult as SignalControlApplied).lease!;
        second.presetStrength = 35;
        second.resonanceStrength = 65;
        second.manager.outputs.clear();
        second.manager.safetyStops.clear();

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.off),
        );

        expect(first.manager.safetyStops, isNotEmpty);
        _expectSecondDomainUnchanged(second, secondLease);
        expect(
          second.arbitrator.submit(
            secondLease,
            DeviceSignal(levels: const {DeviceSignalOutput.vibration: 70}),
            logicalDeviceId: second.target.logicalDeviceId,
          ),
          anyOf(isA<BleOutputSubmitAccepted>(), isA<BleOutputSubmitBuffered>()),
        );
        await _flushOutput();
        expect(second.manager.outputs, isNotEmpty);

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        await first.arbitrator.invalidateSession(
          BleSessionInvalidation.disconnected,
        );
        await Future<void>.delayed(Duration.zero);

        expect(first.state.status, DeviceControlStatus.unavailable);
        _expectSecondDomainUnchanged(second, secondLease);
      },
    );

    test(
      'target.disconnect-and-reconnect-preserve-other-device-domain',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final secondResult = await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );
        final secondLease = (secondResult as SignalControlApplied).lease!;
        second.presetStrength = 20;
        second.resonanceStrength = 80;
        second.manager.safetyStops.clear();
        second.manager.outputs.clear();

        await registry.disconnectTarget(first.target);

        expect(registry.stateOf(first.target), isNull);
        _expectSecondDomainUnchanged(second, secondLease);
        await _expectSecondCanStillOutput(second, secondLease);

        final reconnected = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 2,
          ),
        );
        addTearDown(reconnected.dispose);
        final reconnectResult = await registry.handle(
          reconnected.target,
          const SelectSignalMode(SignalMode.preset),
        );

        expect(reconnectResult, isA<SignalControlApplied>());
        _expectSecondDomainUnchanged(second, secondLease);
        await _expectSecondCanStillOutput(second, secondLease);
      },
    );

    test(
      'target.safety-stop-failure-does-not-revoke-or-stop-other-device-domain',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            logicalDeviceId: 'device-b',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final secondResult = await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );
        final secondLease = (secondResult as SignalControlApplied).lease!;
        second.presetStrength = 40;
        second.resonanceStrength = 60;
        second.manager.safetyStops.clear();
        first.manager.writeSucceeds = false;

        final result = await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.off),
        );

        expect(
          result,
          isA<SignalControlRejected>().having(
            (value) => value.failure,
            'failure',
            SignalControlFailure.safetyStopFailed,
          ),
        );
        _expectSecondDomainUnchanged(second, secondLease);
        await _expectSecondCanStillOutput(second, secondLease);
      },
    );

    test('target.removal-releases-domain-for-a-later-session', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      await harness.registry.removeTarget(harness.target);
      const replacement = DeviceSignalControlTarget(
        logicalDeviceId: 'device-2',
        connectionSessionId: 1,
      );

      expect(
        () => harness.registry.register(
          target: replacement,
          coordinator: harness.coordinator,
          arbitrator: harness.arbitrator,
          isSessionOutputEnabled: () => true,
          isDeviceReady: () => true,
        ),
        returnsNormally,
      );
      expect(harness.registry.stateOf(replacement), isNotNull);
    });

    test(
      'target.rejects-retargeting-a-live-coordinator-outside-the-registry',
      () {
        final harness = _Harness();
        addTearDown(harness.dispose);

        expect(
          () => harness.coordinator.bindOutputTarget(
            const BleDeviceOutputTarget(
              logicalDeviceId: 'device-2',
              connectionSessionId: 1,
            ),
          ),
          throwsStateError,
        );
      },
    );

    test('target.rejects-empty-logical-id-or-nonpositive-session-id', () {
      final harness = _Harness();
      addTearDown(harness.dispose);

      for (final target in const <DeviceSignalControlTarget>[
        DeviceSignalControlTarget(logicalDeviceId: ' ', connectionSessionId: 1),
        DeviceSignalControlTarget(
          logicalDeviceId: 'device-2',
          connectionSessionId: 0,
        ),
      ]) {
        expect(
          () => harness.registry.register(
            target: target,
            coordinator: harness.coordinator,
            arbitrator: harness.arbitrator,
            isSessionOutputEnabled: () => true,
            isDeviceReady: () => true,
          ),
          throwsArgumentError,
        );
      }
    });
  });
}

class _DomainHarness {
  _DomainHarness._({
    required this.registry,
    required this.router,
    required this.first,
    required this.second,
  });

  final DeviceSignalControlRegistry registry;
  final BleDeviceOutputRouter router;
  final DeviceControlDomain first;
  final DeviceControlDomain second;
  final firstManager = _FakeManager();
  final secondManager = _FakeManager();

  static Future<_DomainHarness> create() async {
    final registry = DeviceSignalControlRegistry();
    final router = BleDeviceOutputRouter();
    const firstTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'device-a',
      connectionSessionId: 1,
    );
    const secondTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'device-b',
      connectionSessionId: 1,
    );
    final first = DeviceControlDomain(
      target: firstTarget,
      router: router,
      getPlaybackPosition: () => Duration.zero,
    )..activateSessionOutput(sessionGeneration: 1);
    final second = DeviceControlDomain(
      target: secondTarget,
      router: router,
      getPlaybackPosition: () => Duration.zero,
    )..activateSessionOutput(sessionGeneration: 1);
    final harness = _DomainHarness._(
      registry: registry,
      router: router,
      first: first,
      second: second,
    );
    final profile = LegacyDualMotorBleDeviceProfile();
    await router.registerReadySession(
      target: BleDeviceOutputTarget(
        logicalDeviceId: firstTarget.logicalDeviceId,
        connectionSessionId: firstTarget.connectionSessionId,
      ),
      profile: profile,
      transport: harness.firstManager,
    );
    await router.registerReadySession(
      target: BleDeviceOutputTarget(
        logicalDeviceId: secondTarget.logicalDeviceId,
        connectionSessionId: secondTarget.connectionSessionId,
      ),
      profile: profile,
      transport: harness.secondManager,
    );
    registry.registerDomain(
      domain: first,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => true,
    );
    registry.registerDomain(
      domain: second,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => true,
    );
    return harness;
  }

  Future<void> dispose() async {
    registry.dispose();
    await router.dispose();
    await firstManager.dispose();
    await secondManager.dispose();
  }
}

class _Harness {
  _Harness({
    DeviceSignalControlRegistry? registry,
    DeviceSignalControlTarget? target,
  }) : _ownsRegistry = registry == null,
       registry = registry ?? DeviceSignalControlRegistry(),
       target =
           target ??
           const DeviceSignalControlTarget(
             logicalDeviceId: 'device-1',
             connectionSessionId: 1,
           ) {
    arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: this.target.logicalDeviceId,
      connectionSessionId: this.target.connectionSessionId,
    )..activateSessionOutput();
    coordinator = SignalControlCoordinator(
      arbitrator: arbitrator,
      policy: const SignalArbitrationPolicy(),
      capability: const DeviceOutputCapability(),
      stopPreset: () => calls.add('stopPreset'),
      stopResonance: () => calls.add('stopResonance'),
      clearPreset: () {
        presetStrength = 0;
        calls.add('clearPreset');
      },
      clearResonance: () {
        resonanceStrength = 0;
        calls.add('clearResonance');
      },
      bindPresetLease: presetBindings.add,
      bindResonanceLease: resonanceBindings.add,
      bindStoryLease: storyBindings.add,
    );
    this.registry.register(
      target: this.target,
      coordinator: coordinator,
      arbitrator: arbitrator,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => manager.connected,
    );
  }

  final manager = _FakeManager();
  final DeviceSignalControlRegistry registry;
  final DeviceSignalControlTarget target;
  final bool _ownsRegistry;
  late final BleSignalArbitrator arbitrator;
  late final SignalControlCoordinator coordinator;
  final calls = <String>[];
  final presetBindings = <BleOutputLease?>[];
  final resonanceBindings = <BleOutputLease?>[];
  final storyBindings = <BleOutputLease?>[];
  int presetStrength = 0;
  int resonanceStrength = 0;

  DeviceControlState get state => registry.stateOf(target)!;

  void dispose() {
    if (_ownsRegistry) registry.dispose();
    arbitrator.dispose();
    manager.dispose();
  }
}

class _FakeManager extends BleConnectionManager {
  final StreamController<BleConnectionState> _states =
      StreamController<BleConnectionState>.broadcast();

  var connected = true;
  var activeLink = true;
  var writeSucceeds = true;
  final outputs = <BleDeviceOutput>[];
  final safetyStops = <BleDeviceOutput>[];

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  bool get isConnected => connected;

  @override
  bool get hasActiveLink => activeLink;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    if (isSafetyStop) safetyStops.add(output);
    return writeSucceeds;
  }

  @override
  Future<void> dispose() async {
    await _states.close();
    await super.dispose();
  }
}

void _expectSecondDomainUnchanged(_Harness second, BleOutputLease lease) {
  expect(second.presetStrength, greaterThan(0));
  expect(second.resonanceStrength, greaterThan(0));
  expect(second.arbitrator.activeLease, same(lease));
  expect(second.presetBindings.last, isNull);
  expect(second.resonanceBindings.last, same(lease));
  expect(second.manager.safetyStops, isEmpty);
}

Future<void> _submitPreset(
  DeviceControlDomain domain, {
  required int swing,
}) async {
  final handle = domain.outputPort.handleFor(
    DeviceSessionSignalOutputPort.presetProducer,
  );
  expect(handle, isNotNull);
  final result = await domain.outputPort.submit(
    handle: handle!,
    frame: DeviceSignalFrame(levels: {WaveformChannel.swing: swing}),
  );
  expect(result.isAccepted, isTrue);
}

Future<void> _flushOutput() =>
    Future<void>.delayed(const Duration(milliseconds: 500));

Future<void> _pumpLifecycle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _expectSecondCanStillOutput(
  _Harness second,
  BleOutputLease lease,
) async {
  second.manager.outputs.clear();
  expect(
    second.arbitrator.submit(
      lease,
      DeviceSignal(levels: const {DeviceSignalOutput.vibration: 55}),
      logicalDeviceId: second.target.logicalDeviceId,
    ),
    anyOf(isA<BleOutputSubmitAccepted>(), isA<BleOutputSubmitBuffered>()),
  );
  await _flushOutput();
  expect(second.manager.outputs, isNotEmpty);
}
