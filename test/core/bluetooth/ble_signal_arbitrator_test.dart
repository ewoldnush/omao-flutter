import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import '../../support/router_signal_arbitrator_harness.dart';

void main() {
  Logger.level = Level.off;

  group('core.bluetooth.arbitrator.router', () {
    test(
      'unauthorized-source.cannot-start-output-before-authorization',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        fixture.arbitrator.activateSessionOutput();
        fixture.arbitrator.submitSignal(
          const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
        );
        await _flushOutput();
        expect(fixture.arbitrator.activeSource, isNull);
        expect(fixture.transport.outputs, isEmpty);
      },
    );

    test('authorized-source.accepts-only-the-selected-source', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      final arbitrator = fixture.arbitrator..activateSessionOutput();
      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
      );
      arbitrator.submitSignal(
        const BleSignal(swing: 30, vibration: 0, source: SignalSource.story),
      );
      await _flushOutput();
      expect(arbitrator.activeSource, SignalSource.preset);
      expect(fixture.transport.outputs.last.payload.sublist(0, 2), <int>[
        10,
        0,
      ]);
    });

    test(
      'authorization-change-stops-old-source-before-new-source-writes',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 40, vibration: 0, source: SignalSource.preset),
        );
        await _flushOutput();
        arbitrator.authorizeSource(SignalSource.resonance);
        await _flushOutput();
        expect(fixture.transport.safetyStops, isNotEmpty);
        arbitrator.submitSignal(
          const BleSignal(
            swing: 0,
            vibration: 70,
            source: SignalSource.resonance,
          ),
        );
        await _flushOutput();
        expect(arbitrator.activeSource, SignalSource.resonance);
        expect(fixture.transport.outputs.last.payload.sublist(0, 2), <int>[
          0,
          70,
        ]);
      },
    );

    test('exclusive-story-control-rejects-other-sources', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      final arbitrator = fixture.arbitrator..activateSessionOutput();
      arbitrator.beginExclusiveControl(SignalSource.story);
      arbitrator.submitSignal(
        const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
      );
      await _flushOutput();
      expect(arbitrator.exclusiveSource, SignalSource.story);
      expect(fixture.transport.safetyStops, isNotEmpty);
      expect(
        fixture.transport.outputs,
        everyElement(isIn(fixture.transport.safetyStops)),
      );
      arbitrator.submitSignal(
        const BleSignal(swing: 0, vibration: 70, source: SignalSource.story),
      );
      await _flushOutput();
      expect(fixture.transport.outputs.last.payload.sublist(0, 2), <int>[
        0,
        70,
      ]);
    });

    test(
      'session-termination-rejects-stale-producers-until-reactivated',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        await arbitrator.terminateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );
        await _flushOutput();
        expect(fixture.transport.safetyStops, isNotEmpty);
        expect(
          fixture.transport.outputs,
          everyElement(isIn(fixture.transport.safetyStops)),
        );
        arbitrator.activateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );
        await _flushOutput();
        expect(fixture.transport.outputs.last.payload.sublist(0, 2), <int>[
          70,
          0,
        ]);
      },
    );

    test('lease.handoff-stops-before-granting-next-owner', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      final arbitrator = fixture.arbitrator..activateSessionOutput();
      final first =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
                target: _deviceATarget,
              )
              as BleOutputLeaseGranted;
      expect(
        arbitrator.submit(
          first.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 40}),
          logicalDeviceId: _deviceATarget.logicalDeviceId,
        ),
        isA<BleOutputSubmitAccepted>(),
      );
      final second =
          await arbitrator.acquire(
                const BleOutputOwner('resonance'),
                exclusive: false,
                target: _deviceATarget,
              )
              as BleOutputLeaseGranted;
      expect(fixture.transport.safetyStops, isNotEmpty);
      expect(
        arbitrator.submit(
          first.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 70}),
          logicalDeviceId: _deviceATarget.logicalDeviceId,
        ),
        isA<BleOutputSubmitRejected>(),
      );
      expect(
        arbitrator.submit(
          second.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.vibration: 70}),
          logicalDeviceId: _deviceATarget.logicalDeviceId,
        ),
        isA<BleOutputSubmitAccepted>(),
      );
    });

    test(
      'lease.acquire-rejects-when-no-explicit-ready-target-exists',
      () async {
        final router = BleDeviceOutputRouter();
        final arbitrator = BleSignalArbitrator.forRouter(router)
          ..activateSessionOutput();
        addTearDown(() async {
          arbitrator.dispose();
          await router.dispose();
        });
        final result = await arbitrator.acquire(
          const BleOutputOwner('preset'),
          exclusive: false,
          target: _deviceATarget,
        );
        expect(
          result,
          isA<BleOutputLeaseRejected>().having(
            (value) => value.reason,
            'reason',
            BleOutputAcquireFailure.sessionNotReady,
          ),
        );
      },
    );

    test(
      'lease.release-sends-a-safety-stop-and-invalidates-the-lease',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                  target: _deviceATarget,
                )
                as BleOutputLeaseGranted;
        expect(
          await arbitrator.release(granted.lease),
          BleOutputReleaseResult.released,
        );
        expect(fixture.transport.safetyStops, isNotEmpty);
        expect(
          arbitrator.submit(
            granted.lease,
            DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
            logicalDeviceId: _deviceATarget.logicalDeviceId,
          ),
          isA<BleOutputSubmitRejected>(),
        );
      },
    );

    test(
      'lease.rejects-a-logical-device-id-that-does-not-own-the-lease',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                  target: _deviceATarget,
                )
                as BleOutputLeaseGranted;

        final result = arbitrator.submit(
          granted.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
          logicalDeviceId: 'device-b',
        );

        expect(
          result,
          isA<BleOutputSubmitRejected>().having(
            (value) => value.reason,
            'reason',
            BleOutputSubmitRejection.targetMismatch,
          ),
        );
        await _flushOutput();
        expect(fixture.transport.outputs, isEmpty);
      },
    );

    test(
      'lease.rejects-late-output-after-the-target-session-is-replaced',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                  target: _deviceATarget,
                )
                as BleOutputLeaseGranted;
        final replacement = _Transport();
        await fixture.harness.router.registerReadySession(
          target: const BleDeviceOutputTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 2,
          ),
          profile: LegacyDualMotorBleDeviceProfile(),
          transport: replacement,
        );

        final result = arbitrator.submit(
          granted.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
          logicalDeviceId: _deviceATarget.logicalDeviceId,
        );

        expect(
          result,
          isA<BleOutputSubmitRejected>().having(
            (value) => value.reason,
            'reason',
            BleOutputSubmitRejection.sessionNotReady,
          ),
        );
        await _flushOutput();
        expect(
          fixture.transport.outputs,
          everyElement(isIn(fixture.transport.safetyStops)),
        );
        expect(replacement.outputs, isEmpty);
      },
    );

    test(
      'lease.release-after-session-replacement-does-not-stop-the-new-session',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);
        final arbitrator = fixture.arbitrator..activateSessionOutput();
        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                  target: _deviceATarget,
                )
                as BleOutputLeaseGranted;
        final replacement = _Transport();
        const replacementTarget = BleDeviceOutputTarget(
          logicalDeviceId: 'device-a',
          connectionSessionId: 2,
        );
        await fixture.harness.router.registerReadySession(
          target: replacementTarget,
          profile: LegacyDualMotorBleDeviceProfile(),
          transport: replacement,
        );

        expect(
          await arbitrator.release(granted.lease),
          BleOutputReleaseResult.released,
        );
        final replacementLease =
            await arbitrator.acquire(
                  const BleOutputOwner('resonance'),
                  exclusive: false,
                  target: replacementTarget,
                )
                as BleOutputLeaseGranted;
        expect(
          arbitrator.submit(
            replacementLease.lease,
            DeviceSignal(levels: const {DeviceSignalOutput.vibration: 70}),
            logicalDeviceId: replacementTarget.logicalDeviceId,
          ),
          isA<BleOutputSubmitAccepted>(),
        );
        await _flushOutput();

        expect(replacement.safetyStops, isEmpty);
        expect(replacement.outputs.single.payload.sublist(0, 2), <int>[0, 70]);
      },
    );

    test('lease.events-publish-grant-revocation-and-release', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      final arbitrator = fixture.arbitrator..activateSessionOutput();
      final events = <BleOutputArbitrationEvent>[];
      final subscription = arbitrator.events.listen(events.add);
      addTearDown(subscription.cancel);
      final first =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
                target: _deviceATarget,
              )
              as BleOutputLeaseGranted;
      final second =
          await arbitrator.acquire(
                const BleOutputOwner('resonance'),
                exclusive: false,
                target: _deviceATarget,
              )
              as BleOutputLeaseGranted;
      await arbitrator.release(second.lease);
      await Future<void>.delayed(Duration.zero);
      expect(
        events.map((event) => event.type),
        containsAll(<BleOutputArbitrationEventType>[
          BleOutputArbitrationEventType.leaseGranted,
          BleOutputArbitrationEventType.leaseRevoked,
          BleOutputArbitrationEventType.leaseReleased,
        ]),
      );
      expect(
        events
            .where((event) => event.lease == first.lease)
            .single
            .revocationReason,
        BleOutputLeaseRevocationReason.replaced,
      );
    });

    test('one-authorized-signal-fans-out-to-all-explicit-targets', () async {
      final first = _Transport();
      final second = _Transport();
      final harness = await RouterSignalArbitratorHarness.create(
        targets: <RouterSignalTargetFixture>[
          _target('device-a', first),
          _target('device-b', second),
        ],
      );
      addTearDown(harness.dispose);
      final arbitrator = harness.arbitrator..activateSessionOutput();
      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 25, vibration: 10, source: SignalSource.preset),
      );
      await _flushOutput();
      expect(first.outputs.last.payload.sublist(0, 2), <int>[25, 10]);
      expect(second.outputs.last.payload.sublist(0, 2), <int>[25, 10]);
    });

    test(
      'test-target-fixture-registers-an-independent-router-target',
      () async {
        final transport = _Transport();
        final arbitrator = BleSignalArbitrator.forTestTarget(
          transport: transport,
          profile: LegacyDualMotorBleDeviceProfile(),
        );
        addTearDown(arbitrator.dispose);
        arbitrator.activateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(
            swing: 32,
            vibration: 18,
            source: SignalSource.preset,
          ),
        );
        await _flushOutput();

        expect(transport.outputs.last.payload.sublist(0, 2), <int>[32, 18]);
      },
    );
  });
}

class _Fixture {
  _Fixture(this.harness, this.transport);

  final RouterSignalArbitratorHarness harness;
  final _Transport transport;

  BleSignalArbitrator get arbitrator => harness.arbitrator;

  static Future<_Fixture> create() async {
    final transport = _Transport();
    return _Fixture(
      await RouterSignalArbitratorHarness.create(
        targets: <RouterSignalTargetFixture>[_target('device-a', transport)],
      ),
      transport,
    );
  }

  Future<void> dispose() => harness.dispose();
}

RouterSignalTargetFixture _target(
  String id,
  BleDeviceOutputTransport transport,
) => RouterSignalTargetFixture(
  target: BleDeviceOutputTarget(logicalDeviceId: id, connectionSessionId: 1),
  profile: LegacyDualMotorBleDeviceProfile(),
  transport: transport,
);

const _deviceATarget = BleDeviceOutputTarget(
  logicalDeviceId: 'device-a',
  connectionSessionId: 1,
);

Future<void> _flushOutput() =>
    Future<void>.delayed(const Duration(milliseconds: 250));

class _Transport implements BleDeviceOutputTransport {
  final List<BleDeviceOutput> outputs = <BleDeviceOutput>[];
  final List<BleDeviceOutput> safetyStops = <BleDeviceOutput>[];

  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    if (isSafetyStop) safetyStops.add(output);
    return true;
  }
}
