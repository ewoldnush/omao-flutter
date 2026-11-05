import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/resonance/application/services/device_signal_control_registry.dart';
import 'package:omao_app/features/resonance/application/services/signal_arbitration_policy.dart';
import 'package:omao_app/features/resonance/application/services/signal_control_coordinator.dart';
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

  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async => true;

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

Future<void> _flushOutput() =>
    Future<void>.delayed(const Duration(milliseconds: 250));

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
