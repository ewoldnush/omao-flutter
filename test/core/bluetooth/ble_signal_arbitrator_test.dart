import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  Logger.level = Level.off;

  group('core.bluetooth.arbitrator', () {
    test('unauthorized-source.cannot-start-output-before-authorization', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
      );
      expect(arbitrator.activeSource, isNull);
      expect(sender.currentDeviceSignal, isNull);
    });

    test('authorized-source.rejects-unexpected-higher-source', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
      );
      arbitrator.submitSignal(
        const BleSignal(
          swing: 20,
          vibration: 0,
          source: SignalSource.resonance,
        ),
      );
      arbitrator.submitSignal(
        const BleSignal(swing: 30, vibration: 0, source: SignalSource.story),
      );

      expect(arbitrator.authorizedSource, SignalSource.preset);
      expect(arbitrator.activeSource, SignalSource.preset);
      expect(sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing), 10);

      arbitrator.authorizeSource(SignalSource.resonance);
      expect(arbitrator.activeSource, isNull);
      expect(sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing), 0);
      arbitrator.submitSignal(
        const BleSignal(
          swing: 40,
          vibration: 0,
          source: SignalSource.resonance,
        ),
      );
      expect(arbitrator.activeSource, SignalSource.resonance);
      expect(sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing), 40);
    });

    test('connection.disconnected.releases-source', () async {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 20, source: SignalSource.preset),
      );
      expect(sender.isRunning, isTrue);

      manager.emit(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);

      expect(arbitrator.activeSource, isNull);
      expect(sender.isRunning, isFalse);
      expect(sender.currentDeviceSignal, isNull);
    });

    test(
      'connection.ready-binds-confirmed-profile-and-disconnect-unbinds',
      () async {
        final manager =
            _FakeBleConnectionManager()
              ..profile = LegacyDualMotorBleDeviceProfile();
        final sender = BleSignalSender.unbound(manager);
        final arbitrator = BleSignalArbitrator(sender, manager);
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        arbitrator.activateSessionOutput();
        manager.emit(BleConnectionState.ready);
        await Future<void>.delayed(Duration.zero);

        expect(sender.isProfileBound, isTrue);
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(
            swing: 10,
            vibration: 20,
            source: SignalSource.preset,
          ),
        );
        expect(
          sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing),
          10,
        );

        manager.emit(BleConnectionState.disconnected);
        await Future<void>.delayed(Duration.zero);

        expect(sender.isProfileBound, isFalse);
        expect(sender.currentDeviceSignal, isNull);
      },
    );

    test('connection.initial-ready-binds-confirmed-profile', () {
      final manager =
          _FakeBleConnectionManager()
            ..profile = LegacyDualMotorBleDeviceProfile()
            ..state = BleConnectionState.ready;
      final sender = BleSignalSender.unbound(manager);
      final arbitrator = BleSignalArbitrator(sender, manager);
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      expect(sender.isProfileBound, isTrue);
    });

    test(
      'story-exclusive-control.rejects-other-sources-before-first-story-packet',
      () {
        final manager = _FakeBleConnectionManager();
        final sender = BleSignalSender.forProfile(
          manager,
          LegacyDualMotorBleDeviceProfile(),
        );
        final arbitrator = BleSignalArbitrator(sender, manager);
        arbitrator.activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        arbitrator.beginExclusiveControl(SignalSource.story);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );

        expect(arbitrator.exclusiveSource, SignalSource.story);
        expect(arbitrator.activeSource, isNull);
        expect(
          sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing),
          0,
        );

        arbitrator.submitSignal(
          const BleSignal(swing: 0, vibration: 70, source: SignalSource.story),
        );
        expect(arbitrator.activeSource, SignalSource.story);

        arbitrator.endExclusiveControl(SignalSource.story);
        expect(arbitrator.exclusiveSource, isNull);
        expect(arbitrator.activeSource, isNull);
      },
    );

    test('anonymous-session-rejects-all-producers', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 60, vibration: 0, source: SignalSource.preset),
      );
      arbitrator.beginExclusiveControl(SignalSource.story);

      expect(arbitrator.isSessionOutputEnabled, isFalse);
      expect(arbitrator.authorizedSource, isNull);
      expect(sender.currentDeviceSignal, isNull);
    });

    test(
      'terminated-session-rejects-stale-producers-until-reactivated',
      () async {
        final manager = _FakeBleConnectionManager();
        final sender = BleSignalSender.forProfile(
          manager,
          LegacyDualMotorBleDeviceProfile(),
        );
        final arbitrator = BleSignalArbitrator(sender, manager);
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        await arbitrator.terminateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );
        arbitrator.beginExclusiveControl(SignalSource.story);
        arbitrator.prepareForStorySession();

        expect(arbitrator.isSessionOutputEnabled, isFalse);
        expect(arbitrator.authorizedSource, isNull);
        expect(arbitrator.exclusiveSource, isNull);
        expect(sender.currentDeviceSignal, isNull);

        arbitrator.activateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );

        expect(arbitrator.activeSource, SignalSource.preset);
        expect(
          sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing),
          70,
        );
      },
    );

    test('lease.handoff-stops-before-granting-the-next-owner', () async {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final first = await arbitrator.acquire(
        const BleOutputOwner('preset'),
        exclusive: false,
      );
      final firstLease = (first as BleOutputLeaseGranted).lease;
      expect(
        arbitrator.submit(
          firstLease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 40}),
        ),
        isA<BleOutputSubmitAccepted>(),
      );

      final second = await arbitrator.acquire(
        const BleOutputOwner('resonance'),
        exclusive: false,
      );
      final secondLease = (second as BleOutputLeaseGranted).lease;

      expect(manager.safetyWrites, 1);
      expect(
        arbitrator.submit(
          firstLease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 70}),
        ),
        isA<BleOutputSubmitRejected>(),
      );
      expect(
        arbitrator.submit(
          secondLease,
          DeviceSignal(levels: const {DeviceSignalOutput.vibration: 70}),
        ),
        isA<BleOutputSubmitAccepted>(),
      );
    });

    test('lease.connection-loss-invalidates-previous-owner', () async {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final acquired = await arbitrator.acquire(
        const BleOutputOwner('preset'),
        exclusive: false,
      );
      final lease = (acquired as BleOutputLeaseGranted).lease;
      manager.emit(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);

      expect(arbitrator.activeLease, isNull);
      expect(
        arbitrator.submit(
          lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
        ),
        isA<BleOutputSubmitRejected>(),
      );
    });

    test('lease.rejects-legacy-source-that-does-not-match-owner', () async {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender.forProfile(
        manager,
        LegacyDualMotorBleDeviceProfile(),
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      await arbitrator.acquire(const BleOutputOwner('story'), exclusive: true);
      arbitrator.submitSignal(
        const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
      );
      expect(sender.currentDeviceSignal, isNull);

      arbitrator.submitSignal(
        const BleSignal(swing: 0, vibration: 70, source: SignalSource.story),
      );
      expect(arbitrator.activeSource, SignalSource.story);
    });

    test('lease.acquire.rejects-when-session-output-is-inactive', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      );
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final result = await arbitrator.acquire(
        const BleOutputOwner('preset'),
        exclusive: false,
      );

      expect(
        result,
        isA<BleOutputLeaseRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputAcquireFailure.sessionOutputInactive,
        ),
      );
      expect(arbitrator.activeLease, isNull);
    });

    test('lease.acquire.rejects-when-link-is-not-ready', () async {
      final manager = _FakeBleConnectionManager()..connected = false;
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final result = await arbitrator.acquire(
        const BleOutputOwner('preset'),
        exclusive: false,
      );

      expect(
        result,
        isA<BleOutputLeaseRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputAcquireFailure.sessionNotReady,
        ),
      );
    });

    test('lease.handoff.rejects-new-owner-when-safety-stop-fails', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      await arbitrator.acquire(
        const BleOutputOwner('preset'),
        exclusive: false,
      );
      manager.writeSucceeds = false;
      final result = await arbitrator.acquire(
        const BleOutputOwner('resonance'),
        exclusive: false,
      );

      expect(
        result,
        isA<BleOutputLeaseRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputAcquireFailure.safetyStopFailed,
        ),
      );
      expect(arbitrator.activeLease, isNull);
      expect(arbitrator.authorizedSource, isNull);
    });

    test('lease.submit.rejects-invalid-and-not-ready-states', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final first =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
              )
              as BleOutputLeaseGranted;
      await arbitrator.acquire(
        const BleOutputOwner('resonance'),
        exclusive: false,
      );
      expect(
        arbitrator.submit(
          first.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 10}),
        ),
        isA<BleOutputSubmitRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputSubmitRejection.leaseInvalid,
        ),
      );

      final activeLease = arbitrator.activeLease!;
      manager.connected = false;
      expect(
        arbitrator.submit(
          activeLease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 10}),
        ),
        isA<BleOutputSubmitRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputSubmitRejection.sessionNotReady,
        ),
      );
    });

    test('lease.release.is-idempotent-after-another-handoff', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final first =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
              )
              as BleOutputLeaseGranted;
      await arbitrator.acquire(
        const BleOutputOwner('resonance'),
        exclusive: false,
      );

      expect(
        await arbitrator.release(first.lease),
        BleOutputReleaseResult.alreadyInvalid,
      );
    });

    test(
      'lease.release.reports-safety-stop-failure-and-keeps-lease-invalid',
      () async {
        final manager = _FakeBleConnectionManager();
        final arbitrator = BleSignalArbitrator(
          BleSignalSender.forProfile(
            manager,
            LegacyDualMotorBleDeviceProfile(),
          ),
          manager,
        )..activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                )
                as BleOutputLeaseGranted;
        manager.writeSucceeds = false;

        expect(
          await arbitrator.release(granted.lease),
          BleOutputReleaseResult.safetyStopFailed,
        );
        expect(arbitrator.activeLease, isNull);
        expect(
          arbitrator.submit(
            granted.lease,
            DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
          ),
          isA<BleOutputSubmitRejected>(),
        );
      },
    );

    test(
      'lease.stop-all-without-link-clears-ownership-without-write',
      () async {
        final manager = _FakeBleConnectionManager();
        final arbitrator = BleSignalArbitrator(
          BleSignalSender.forProfile(
            manager,
            LegacyDualMotorBleDeviceProfile(),
          ),
          manager,
        )..activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        await arbitrator.acquire(
          const BleOutputOwner('preset'),
          exclusive: false,
        );
        manager.activeLink = false;

        expect(await arbitrator.stopAllOutput(), isTrue);
        expect(arbitrator.activeLease, isNull);
        expect(manager.safetyWrites, 0);
      },
    );

    test(
      'lease.submit.buffers-latest-signal-while-sender-is-running',
      () async {
        final manager = _FakeBleConnectionManager();
        final sender = BleSignalSender.forProfile(
          manager,
          LegacyDualMotorBleDeviceProfile(),
        );
        final arbitrator = BleSignalArbitrator(sender, manager)
          ..activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        final granted =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                )
                as BleOutputLeaseGranted;
        expect(
          arbitrator.submit(
            granted.lease,
            DeviceSignal(levels: const {DeviceSignalOutput.swing: 10}),
          ),
          isA<BleOutputSubmitAccepted>(),
        );
        expect(
          arbitrator.submit(
            granted.lease,
            DeviceSignal(levels: const {DeviceSignalOutput.swing: 80}),
          ),
          isA<BleOutputSubmitBuffered>(),
        );
        expect(
          sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing),
          80,
        );
      },
    );

    test(
      'lease.acquire.reuses-same-owner-without-an-extra-safety-stop',
      () async {
        final manager = _FakeBleConnectionManager();
        final arbitrator = BleSignalArbitrator(
          BleSignalSender.forProfile(
            manager,
            LegacyDualMotorBleDeviceProfile(),
          ),
          manager,
        )..activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        final first =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                )
                as BleOutputLeaseGranted;
        final second =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                )
                as BleOutputLeaseGranted;

        expect(second.lease, same(first.lease));
        expect(manager.safetyWrites, 0);
      },
    );

    test('lease.submit.rejects-after-session-termination', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      final granted =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
              )
              as BleOutputLeaseGranted;
      await arbitrator.terminateSessionOutput();

      expect(
        arbitrator.submit(
          granted.lease,
          DeviceSignal(levels: const {DeviceSignalOutput.swing: 50}),
        ),
        isA<BleOutputSubmitRejected>().having(
          (value) => value.reason,
          'reason',
          BleOutputSubmitRejection.sessionOutputInactive,
        ),
      );
    });

    test('lease.events.publish-grant-and-release-lifecycle', () async {
      final manager = _FakeBleConnectionManager();
      final arbitrator = BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      )..activateSessionOutput();
      final events = <BleOutputArbitrationEvent>[];
      final subscription = arbitrator.events.listen(events.add);
      addTearDown(() async {
        await subscription.cancel();
        arbitrator.dispose();
        manager.dispose();
      });

      final granted =
          await arbitrator.acquire(
                const BleOutputOwner('preset'),
                exclusive: false,
              )
              as BleOutputLeaseGranted;
      await arbitrator.release(granted.lease);
      await Future<void>.delayed(Duration.zero);

      expect(
        events.map((event) => event.type),
        containsAll(<BleOutputArbitrationEventType>[
          BleOutputArbitrationEventType.leaseGranted,
          BleOutputArbitrationEventType.leaseReleased,
        ]),
      );
    });

    test(
      'lease.events.identify-revoked-lease-and-reason-during-handoff',
      () async {
        final manager = _FakeBleConnectionManager();
        final arbitrator = BleSignalArbitrator(
          BleSignalSender.forProfile(
            manager,
            LegacyDualMotorBleDeviceProfile(),
          ),
          manager,
        )..activateSessionOutput();
        final events = <BleOutputArbitrationEvent>[];
        final subscription = arbitrator.events.listen(events.add);
        addTearDown(() async {
          await subscription.cancel();
          arbitrator.dispose();
          manager.dispose();
        });

        final first =
            await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                )
                as BleOutputLeaseGranted;
        await arbitrator.acquire(
          const BleOutputOwner('resonance'),
          exclusive: false,
        );
        await Future<void>.delayed(Duration.zero);

        final revoked = events.singleWhere(
          (event) => event.type == BleOutputArbitrationEventType.leaseRevoked,
        );
        expect(revoked.lease, same(first.lease));
        expect(revoked.owner, const BleOutputOwner('preset'));
        expect(
          revoked.revocationReason,
          BleOutputLeaseRevocationReason.replaced,
        );
      },
    );
  });
}

class _FakeBleConnectionManager extends BleConnectionManager {
  final StreamController<BleConnectionState> _states =
      StreamController.broadcast();

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  var connected = true;
  var activeLink = true;
  var writeSucceeds = true;
  BleDeviceProfile? profile;
  var state = BleConnectionState.disconnected;

  @override
  BleDeviceProfile? get activeProfile => profile;

  @override
  BleConnectionState get connectionState => state;

  @override
  bool get isConnected => connected;

  @override
  bool get hasActiveLink => activeLink;

  var safetyWrites = 0;

  @override
  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    if (isSafetyStop) safetyWrites += 1;
    return writeSucceeds;
  }

  void emit(BleConnectionState state) {
    this.state = state;
    _states.add(state);
  }

  @override
  Future<void> dispose() async {
    await _states.close();
    await super.dispose();
  }
}
