import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/device/application/control/device_control_domain.dart';
import 'package:omao_app/features/device/application/control/device_control_domain_lifecycle.dart';
import 'package:omao_app/features/device/application/control/device_output_mode.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/signal_arbitration_policy.dart';

void main() {
  test('device.output-participant.attaches-exact-session', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    final createdTargets = <DeviceSignalControlTarget>[];
    final createdContexts = <DeviceOutputParticipantContext>[];
    registry.registerFactory(
      source: DeviceOutputParticipantSource.resonance,
      factory: (context) {
        createdContexts.add(context);
        createdTargets.add(context.target);
        return _RecordingParticipant();
      },
    );
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );

    const outputPort = _FakeOutputPort(target);
    registry.attachTarget(target, outputPort: outputPort);
    registry.attachTarget(target, outputPort: const _FakeOutputPort(target));

    expect(createdTargets, [target]);
    expect(createdContexts.single.target, target);
    expect(createdContexts.single.output.target, target);
    expect(createdContexts.single.output.producer.value, 'resonance');
    expect(
      registry.participantOf(target, DeviceOutputParticipantSource.resonance),
      isA<_RecordingParticipant>(),
    );
  });

  test('device.output-participant.late-factory-attaches-active-targets', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    registry.attachTarget(target, outputPort: const _FakeOutputPort(target));
    final createdTargets = <DeviceSignalControlTarget>[];

    registry.registerFactory(
      source: DeviceOutputParticipantSource.resonance,
      factory: (context) {
        createdTargets.add(context.target);
        return _RecordingParticipant();
      },
    );

    expect(createdTargets, [target]);
  });

  test(
    'device.output-participant.late-factory-receives-active-source-grant',
    () {
      final registry = DeviceOutputParticipantRegistry();
      addTearDown(registry.dispose);
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      );
      registry
        ..attachTarget(target, outputPort: const _FakeOutputPort(target))
        ..grantTarget(target, DeviceOutputParticipantSource.preset);
      final participant = _RecordingParticipant();

      registry.registerFactory(
        source: DeviceOutputParticipantSource.preset,
        factory: (_) => participant,
      );

      expect(participant.events, ['granted']);
    },
  );

  test('device.output-participant.context-provides-exact-port', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    const outputPort = _FakeOutputPort(target);
    DeviceOutputParticipantContext? received;

    registry.registerFactory(
      source: DeviceOutputParticipantSource.story,
      factory: (context) {
        received = context;
        return _RecordingParticipant();
      },
    );
    registry.attachTarget(target, outputPort: outputPort);

    expect(received?.target, target);
    expect(received?.output.target, target);
    expect(received?.output.producer.value, 'story');
  });

  test('device.output-participant.duplicate-factory.rejects', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    registry.registerFactory(
      source: DeviceOutputParticipantSource.resonance,
      factory: (_) => _RecordingParticipant(),
    );

    expect(
      () => registry.registerFactory(
        source: DeviceOutputParticipantSource.resonance,
        factory: (_) => _RecordingParticipant(),
      ),
      throwsStateError,
    );
  });

  test('device.output-participant.invalid-target.rejects', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);

    expect(
      () => registry.attachTarget(
        const DeviceSignalControlTarget(
          logicalDeviceId: '',
          connectionSessionId: 0,
        ),
        outputPort: const _FakeOutputPort(_invalidTarget),
      ),
      throwsArgumentError,
    );
  });

  test('device.output-participant.unregister-disposes-attached', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    final participant = _RecordingParticipant();
    registry.registerFactory(
      source: DeviceOutputParticipantSource.resonance,
      factory: (_) => participant,
    );
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    registry
      ..attachTarget(target, outputPort: const _FakeOutputPort(target))
      ..unregisterFactory(DeviceOutputParticipantSource.resonance);

    expect(participant.events, ['disposed']);
    expect(
      registry.participantOf(target, DeviceOutputParticipantSource.resonance),
      isNull,
    );
  });

  test('device.output-participant.revokes-and-disposes-exact-session', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    final participants = <String, _RecordingParticipant>{};
    registry.registerFactory(
      source: DeviceOutputParticipantSource.resonance,
      factory:
          (context) =>
              participants[context.target.key] = _RecordingParticipant(),
    );
    const first = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    const replacement = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 8,
    );
    registry
      ..attachTarget(first, outputPort: const _FakeOutputPort(first))
      ..attachTarget(
        replacement,
        outputPort: const _FakeOutputPort(replacement),
      )
      ..detachTarget(first);

    final firstParticipant = participants[first.key]!;
    final replacementParticipant = participants[replacement.key]!;
    expect(firstParticipant.events, [
      'revoked',
      'stopped',
      'cleared',
      'disposed',
    ]);
    expect(replacementParticipant.events, isEmpty);
    expect(
      registry.participantOf(first, DeviceOutputParticipantSource.resonance),
      isNull,
    );
    expect(
      registry.participantOf(
        replacement,
        DeviceOutputParticipantSource.resonance,
      ),
      same(replacementParticipant),
    );
  });

  test('device.output-participant.grants-only-owning-source', () {
    final registry = DeviceOutputParticipantRegistry();
    addTearDown(registry.dispose);
    final resonance = _RecordingParticipant();
    final preset = _RecordingParticipant();
    registry
      ..registerFactory(
        source: DeviceOutputParticipantSource.resonance,
        factory: (_) => resonance,
      )
      ..registerFactory(
        source: DeviceOutputParticipantSource.preset,
        factory: (_) => preset,
      );
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    registry
      ..attachTarget(target, outputPort: const _FakeOutputPort(target))
      ..grantTarget(target, DeviceOutputParticipantSource.resonance);

    expect(resonance.events, ['granted']);
    expect(preset.events, isEmpty);
  });

  test(
    'device.output-participant.lifecycle-attaches-and-revokes-session',
    () async {
      final events =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final router = BleDeviceOutputRouter();
      final controlRegistry = DeviceSignalControlRegistry();
      final participantRegistry = DeviceOutputParticipantRegistry();
      final participants = <String, _RecordingParticipant>{};
      participantRegistry.registerFactory(
        source: DeviceOutputParticipantSource.resonance,
        factory:
            (context) =>
                participants[context.target.key] = _RecordingParticipant(),
      );
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: events.stream,
        readyTargetsSnapshot: () => const [],
        controlRegistry: controlRegistry,
        participantRegistry: participantRegistry,
        createDomain:
            (target) => DeviceControlDomain(
              target: target,
              router: router,
              getPlaybackPosition: () => Duration.zero,
            ),
      );
      addTearDown(() async {
        await lifecycle.dispose();
        participantRegistry.dispose();
        controlRegistry.dispose();
        await router.dispose();
        await events.close();
      });
      const target = BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      );
      const controlTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      );
      lifecycle.start();
      events.add(const BleOutputTargetReady(target));
      await _pumpLifecycle();

      final participant = participants[controlTarget.key]!;
      expect(
        participantRegistry.participantOf(
          controlTarget,
          DeviceOutputParticipantSource.resonance,
        ),
        same(participant),
      );

      events.add(
        const BleOutputTargetInvalidated(
          target,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _pumpLifecycle();
      await _pumpLifecycle();

      expect(participant.events, ['revoked', 'stopped', 'cleared', 'disposed']);
    },
  );

  test('device.output-participant.lifecycle-grants-owning-source', () async {
    final events = StreamController<BleOutputTargetLifecycleEvent>.broadcast();
    final router = BleDeviceOutputRouter();
    final controlRegistry = DeviceSignalControlRegistry();
    final participantRegistry = DeviceOutputParticipantRegistry();
    final resonance = _RecordingParticipant();
    final preset = _RecordingParticipant();
    participantRegistry
      ..registerFactory(
        source: DeviceOutputParticipantSource.resonance,
        factory: (_) => resonance,
      )
      ..registerFactory(
        source: DeviceOutputParticipantSource.preset,
        factory: (_) => preset,
      );
    final lifecycle = DeviceControlDomainLifecycle(
      targetLifecycle: events.stream,
      readyTargetsSnapshot: () => const [],
      controlRegistry: controlRegistry,
      participantRegistry: participantRegistry,
      createDomain:
          (target) => DeviceControlDomain(
            target: target,
            router: router,
            getPlaybackPosition: () => Duration.zero,
          ),
    );
    final transport = _RecordingTransport();
    addTearDown(() async {
      await lifecycle.dispose();
      participantRegistry.dispose();
      controlRegistry.dispose();
      await router.dispose();
      await transport.dispose();
      await events.close();
    });
    const target = BleDeviceOutputTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    const controlTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 7,
    );
    await router.registerReadySession(
      target: target,
      profile: LegacyDualMotorBleDeviceProfile(),
      transport: transport,
      sessionGeneration: 1,
    );
    lifecycle
      ..start()
      ..activateSessionOutput(sessionGeneration: 1);
    events.add(const BleOutputTargetReady(target));
    await _pumpLifecycle();

    await controlRegistry.handle(
      controlTarget,
      const SelectSignalMode(SignalMode.resonance),
    );
    await _pumpLifecycle();

    expect(resonance.events, contains('granted'));
    expect(preset.events, isNot(contains('granted')));
  });
}

Future<void> _pumpLifecycle() => Future<void>.delayed(Duration.zero);

const _invalidTarget = DeviceSignalControlTarget(
  logicalDeviceId: '',
  connectionSessionId: 0,
);

class _FakeOutputPort implements DeviceSignalOutputPort {
  const _FakeOutputPort(this.target);

  @override
  final DeviceSignalControlTarget target;

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) => null;

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) async => DeviceOutputSubmissionResult.rejected(
    DeviceOutputSubmissionStatus.notAuthorized,
  );

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) async => DeviceOutputSubmissionResult.rejected(
    DeviceOutputSubmissionStatus.notAuthorized,
  );
}

class _RecordingParticipant implements DeviceOutputParticipant {
  final events = <String>[];

  @override
  void clearIntent() => events.add('cleared');

  @override
  void dispose() => events.add('disposed');

  @override
  void onOutputGranted() => events.add('granted');

  @override
  void onOutputRevoked() => events.add('revoked');

  @override
  void stop() => events.add('stopped');
}

class _RecordingTransport extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();

  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  Future<void> dispose() async {
    await _states.close();
    await super.dispose();
  }
}
