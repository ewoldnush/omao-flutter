import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_recovery_coordinator.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_session.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

import '../../support/test_resources.dart';

void main() {
  group('core.bluetooth.connection-registry', () {
    test('discovery-complete-without-candidates-emits-completed', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final events = <BleDiscoveryEvent>[];
      final done = Completer<void>();
      final subscription = fixture.registry
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 30)))
          .listen(events.add, onDone: done.complete);
      addTearDown(subscription.cancel);

      await fixture.discovery.waitUntilStarted();
      await fixture.discovery.close();
      await done.future;

      expect(events.first, isA<BleDiscoveryCandidates>());
      expect(
        events.last,
        isA<BleDiscoveryCompleted>().having(
          (event) => event.reason,
          'reason',
          BleDiscoveryCompletionReason.completed,
        ),
      );
    });

    test('discovery-deadline-emits-timed-out', () async {
      final deadlines = <_ManualTimer>[];
      final fixture = _Fixture(
        discoveryDeadlineTimer: (_, callback) {
          final timer = _ManualTimer(callback);
          deadlines.add(timer);
          return timer;
        },
      );
      addTearDown(fixture.dispose);
      final events = <BleDiscoveryEvent>[];
      final done = Completer<void>();
      final subscription = fixture.registry
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 5)))
          .listen(events.add, onDone: done.complete);
      addTearDown(subscription.cancel);

      await fixture.discovery.waitUntilStarted();
      deadlines.single.fire();
      await done.future;

      expect(
        events.last,
        isA<BleDiscoveryCompleted>().having(
          (event) => event.reason,
          'reason',
          BleDiscoveryCompletionReason.timedOut,
        ),
      );
    });

    test('discovery-candidates-then-deadline-emits-timed-out', () async {
      final deadlines = <_ManualTimer>[];
      final fixture = _Fixture(
        discoveryDeadlineTimer: (_, callback) {
          final timer = _ManualTimer(callback);
          deadlines.add(timer);
          return timer;
        },
      );
      addTearDown(fixture.dispose);
      final events = <BleDiscoveryEvent>[];
      fixture.registry
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 5)))
          .listen(events.add);
      await fixture.discovery.waitUntilStarted();
      fixture.discovery.addDevices(<String, String>{
        'device-a': 'A',
      }, fixture.profiles);
      await _flush();

      deadlines.single.fire();
      await _flush();

      expect(
        events.whereType<BleDiscoveryCandidates>().last.candidates,
        isNotEmpty,
      );
      expect(
        events.last,
        isA<BleDiscoveryCompleted>().having(
          (event) => event.reason,
          'reason',
          BleDiscoveryCompletionReason.timedOut,
        ),
      );
    });

    test('discovery-start-failure-emits-start-failed', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.discovery.discoverError = StateError('adapter unavailable');
      final events =
          await fixture.registry
              .discoverDevices(const BleScanRequest())
              .toList();

      expect(events, <BleDiscoveryEvent>[
        const BleDiscoveryFailed(BleDiscoveryFailure.startFailed),
      ]);
    });

    test(
      'discovery-stream-error-emits-scan-failed-without-dart-error',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final events = <BleDiscoveryEvent>[];
        final errors = <Object>[];
        final done = Completer<void>();
        final subscription = fixture.registry
            .discoverDevices(
              const BleScanRequest(timeout: Duration(seconds: 30)),
            )
            .listen(events.add, onError: errors.add, onDone: done.complete);
        addTearDown(subscription.cancel);

        await fixture.discovery.waitUntilStarted();
        fixture.discovery.addError(StateError('platform scan failed'));
        await done.future;

        expect(errors, isEmpty);
        expect(events.first, isA<BleDiscoveryCandidates>());
        expect(
          events.last,
          const BleDiscoveryFailed(BleDiscoveryFailure.scanFailed),
        );
      },
    );

    test('discovery-stop-closes-without-terminal-event', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final events = <BleDiscoveryEvent>[];
      final done = Completer<void>();
      final subscription = fixture.registry
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 30)))
          .listen(events.add, onDone: done.complete);
      addTearDown(subscription.cancel);

      await fixture.discovery.waitUntilStarted();
      await fixture.registry.stopDiscovery();
      await done.future;

      expect(events, everyElement(isA<BleDiscoveryCandidates>()));
      expect(fixture.discovery.stopCalls, 1);
    });

    test(
      'discovery-completed-session-does-not-receive-next-session-events',
      () async {
        final deadlines = <_ManualTimer>[];
        final fixture = _Fixture(
          discoveryDeadlineTimer: (_, callback) {
            final timer = _ManualTimer(callback);
            deadlines.add(timer);
            return timer;
          },
        );
        addTearDown(fixture.dispose);
        final firstEvents = <BleDiscoveryEvent>[];
        fixture.registry
            .discoverDevices(
              const BleScanRequest(timeout: Duration(seconds: 5)),
            )
            .listen(firstEvents.add);
        await fixture.discovery.waitUntilStarted();
        deadlines.single.fire();
        await _flush();
        final firstEventCount = firstEvents.length;

        final secondEvents = <BleDiscoveryEvent>[];
        fixture.registry
            .discoverDevices(
              const BleScanRequest(timeout: Duration(seconds: 5)),
            )
            .listen(secondEvents.add);
        await _flush();
        fixture.discovery.addDevices(<String, String>{
          'device-a': 'A',
        }, fixture.profiles);
        await _flush();

        expect(fixture.discovery.discoverCalls, 2);
        expect(firstEvents, hasLength(firstEventCount));
        expect(
          secondEvents.whereType<BleDiscoveryCandidates>().last.candidates,
          hasLength(1),
        );
      },
    );

    test('shares-discovery-and-routes-confirmed-device', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);

      final first = Completer<List<BleDeviceCandidate>>();
      final second = Completer<List<BleDeviceCandidate>>();
      final firstSub = fixture.registry
          .discoverDevices(const BleScanRequest())
          .listen((event) {
            if (event is! BleDiscoveryCandidates) return;
            final candidates = event.candidates;
            if (candidates.isNotEmpty && !first.isCompleted) {
              first.complete(candidates);
            }
          });
      final secondSub = fixture.registry
          .discoverDevices(const BleScanRequest())
          .listen((event) {
            if (event is! BleDiscoveryCandidates) return;
            final candidates = event.candidates;
            if (candidates.isNotEmpty && !second.isCompleted) {
              second.complete(candidates);
            }
          });
      await fixture.discovery.waitUntilStarted();
      await _flush();
      await _flush();
      fixture.discovery.addDevices(<String, String>{
        'device-a': 'A',
      }, fixture.profiles);

      final candidates = await first.future.timeout(const Duration(seconds: 2));
      expect(
        (await second.future.timeout(
          const Duration(seconds: 2),
        )).single.device.id,
        'device-a',
      );
      await firstSub.cancel();
      expect(fixture.discovery.stopCalls, 0);
      await secondSub.cancel();
      expect(fixture.discovery.discoverCalls, 1);
      expect(fixture.discovery.stopCalls, 1);

      final result = await fixture.registry.connectCandidate(
        candidates.single,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionSucceeded>());
      final success = result as BleConnectionSucceeded;
      expect(success.logicalDeviceId, 'logical-a');
      expect(fixture.managers.single.connectCalls, 1);
      final connection = fixture.registry.connectionOf('logical-a');
      expect(connection?.state, BleConnectionState.ready);
      expect(connection?.platformDeviceId, 'device-a');
      expect(
        connection?.identityType,
        BleLogicalDeviceIdentityType.platformDeviceId,
      );
      expect(connection?.serialNumber, isNull);
      expect(connection?.deviceInfo, isEmpty);
      expect(connection?.connectionRecord.profileId, 'profile-a');
      expect(
        fixture.router.availabilityOf(
          BleDeviceOutputTarget(
            logicalDeviceId: 'logical-a',
            connectionSessionId: success.sessionId,
          ),
        ),
        DeviceOutputAvailability.ready,
      );
    });

    test('joining-discovery-replays-latest-candidates', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final first = Completer<void>();
      final owner = fixture.registry
          .discoverDevices(const BleScanRequest())
          .listen((event) {
            if (event is BleDiscoveryCandidates &&
                event.candidates.isNotEmpty &&
                !first.isCompleted) {
              first.complete();
            }
          });
      addTearDown(owner.cancel);
      await fixture.discovery.waitUntilStarted();
      fixture.discovery.addDevices({'device-a': 'A'}, fixture.profiles);
      await first.future;

      final replay = Completer<List<BleDeviceCandidate>>();
      final joined = fixture.registry
          .discoverDevices(const BleScanRequest())
          .listen((event) {
            if (event is BleDiscoveryCandidates && !replay.isCompleted) {
              replay.complete(event.candidates);
            }
          });
      addTearDown(joined.cancel);
      expect((await replay.future).single.device.id, 'device-a');
      expect(fixture.discovery.discoverCalls, 1);
    });

    test('publishes-entry-scoped-immutable-telemetry-snapshots', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      await fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      final update = fixture.registry.watchConnections().skip(1).first;
      await _flush();
      fixture.managers.single.emitDeviceInfo(<String, dynamic>{
        'batteryLevel': 82,
        'deviceName': 'Telemetry A',
      });
      final connection = (await update).single;

      expect(connection.logicalDeviceId, 'logical-a');
      expect(connection.deviceInfo, <String, dynamic>{
        'batteryLevel': 82,
        'deviceName': 'Telemetry A',
      });
      expect(
        () => connection.deviceInfo['batteryLevel'] = 1,
        throwsUnsupportedError,
      );
    });

    test(
      'device.telemetry.delivery-journal-replays-unacknowledged-revisions',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final scope = Object();
        fixture.registry.bindTelemetryScope(scope);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final result = await fixture.registry.connectCandidate(
          candidate,
          const BleConnectionRequest(),
        );
        final connected = result as BleConnectionSucceeded;
        fixture.managers.single.emitDeviceInfo(<String, dynamic>{
          'batteryLevel': 82,
        });
        await _flush();

        final activation = fixture.registry.activateTelemetryDelivery(
          scope: scope,
          logicalDeviceId: 'logical-a',
          connectionSessionId: connected.sessionId,
        );
        expect(activation, isA<BleTelemetryActivated>());
        final lease = (activation as BleTelemetryActivated).lease;
        final delta =
            await fixture.registry
                .openTelemetrySubscription(scope: scope, lease: lease)
                .first;

        expect(delta.scope, same(scope));
        expect(delta.delta.logicalDeviceId, 'logical-a');
        expect(delta.delta.connectionSessionId, connected.sessionId);
        expect(delta.delta.sourceRevision, 1);
        expect(delta.delta.deviceInfoDelta, <String, Object?>{
          'batteryLevel': 82,
        });
        expect(
          () => delta.delta.deviceInfoDelta['batteryLevel'] = 1,
          throwsUnsupportedError,
        );

        final transfer = fixture.registry.transferTelemetryDelivery(
          scope: scope,
          from: lease,
        );
        expect(transfer, isA<BleTelemetryActivated>());
        final replacementLease = (transfer as BleTelemetryActivated).lease;
        expect(
          fixture.registry.isCurrentTelemetryDeliveryLease(
            scope: scope,
            lease: lease,
          ),
          isFalse,
        );
        final replay =
            await fixture.registry
                .openTelemetrySubscription(
                  scope: scope,
                  lease: replacementLease,
                )
                .first;
        expect(replay.delta.sourceRevision, delta.delta.sourceRevision);

        fixture.registry.acknowledgeTelemetryDelivery(
          scope: scope,
          lease: replacementLease,
          sourceRevision: delta.delta.sourceRevision,
        );
      },
    );

    test(
      'device.telemetry.catalog-removal-revokes-old-lease-and-journal',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final scope = Object();
        fixture.registry.bindTelemetryScope(scope);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final connected =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;
        final activation =
            fixture.registry.activateTelemetryDelivery(
                  scope: scope,
                  logicalDeviceId: 'logical-a',
                  connectionSessionId: connected.sessionId,
                )
                as BleTelemetryActivated;
        final lease = activation.lease;
        final received = <BleScopedTelemetryDelta>[];
        final subscription = fixture.registry
            .openTelemetrySubscription(scope: scope, lease: lease)
            .listen(received.add);
        addTearDown(subscription.cancel);

        expect(
          fixture.registry.revokeTelemetryDelivery(scope: scope, lease: lease),
          isTrue,
        );
        fixture.managers.single.emitDeviceInfo(<String, dynamic>{
          'batteryLevel': 71,
        });
        await _flush();

        expect(received, isEmpty);
        expect(
          fixture.registry.activateTelemetryDelivery(
            scope: scope,
            logicalDeviceId: 'logical-a',
            connectionSessionId: connected.sessionId,
          ),
          isA<BleTelemetryActivationRejected>().having(
            (result) => result.reason,
            'reason',
            BleTelemetryActivationRejection.deliveryRevoked,
          ),
        );
        expect(
          fixture.registry.isCurrentTelemetryDeliveryLease(
            scope: scope,
            lease: lease,
          ),
          isFalse,
        );
      },
    );

    test('reconnect.replays-current-telemetry', () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final allocator = BleRegistryConnectionSessionAllocator()
        ..issue('logical-a');
      final fixture = resources.own(
        _Fixture(connectionSessionAllocator: allocator),
        (fixture) => fixture.dispose(),
      );
      final scope = Object();
      fixture.registry.bindTelemetryScope(scope);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      final connected =
          await fixture.registry.connectCandidate(
                candidate,
                const BleConnectionRequest(
                  reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                ),
              )
              as BleConnectionSucceeded;
      final logicalDeviceId = connected.logicalDeviceId!;
      final original =
          fixture.registry.activateTelemetryDelivery(
            scope: scope,
            logicalDeviceId: logicalDeviceId,
            connectionSessionId: connected.sessionId,
          ) as BleTelemetryActivated;
      final originalDeltas = <BleScopedTelemetryDelta>[];
      final originalSubscription = fixture.registry
          .openTelemetrySubscription(scope: scope, lease: original.lease)
          .listen(originalDeltas.add);
      resources.addCleanup(originalSubscription.cancel);
      final manager = fixture.managers.single;
      expect(manager.connectionSessionId, isNot(connected.sessionId));
      manager.emitDeviceInfo({'batteryLevel': 82});
      await _flush();

      manager.emit(BleConnectionState.reconnecting);
      manager.emitDeviceInfo({'batteryLevel': 67});
      await _flush();
      final nextSessionId = connected.sessionId + 1;
      manager.recover(sessionId: manager.connectionSessionId + 1);
      await _flush();

      expect(
        fixture.registry.isCurrentTelemetryDeliveryLease(
          scope: scope,
          lease: original.lease,
        ),
        isFalse,
      );
      final replacement =
          fixture.registry.activateTelemetryDelivery(
            scope: scope,
            logicalDeviceId: logicalDeviceId,
            connectionSessionId: nextSessionId,
          ) as BleTelemetryActivated;
      final replacementDeltas = <BleScopedTelemetryDelta>[];
      final replacementSubscription = fixture.registry
          .openTelemetrySubscription(scope: scope, lease: replacement.lease)
          .listen(replacementDeltas.add);
      resources.addCleanup(replacementSubscription.cancel);
      await _flush();

      expect(originalDeltas, hasLength(1));
      final originalDelta = originalDeltas.single.delta;
      expect(originalDelta.connectionSessionId, connected.sessionId);
      expect(originalDelta.deviceInfoDelta, {'batteryLevel': 82});
      expect(replacementDeltas, hasLength(1));
      final delta = replacementDeltas.single;
      expect(delta.delta.connectionSessionId, nextSessionId);
      expect(delta.delta.sourceRevision, 1);
      expect(delta.delta.deviceInfoDelta, {'batteryLevel': 67});
    });

    test('device.telemetry.scope-tombstone-is-bounded', () async {
      final fixture = _Fixture(blockManagerConnect: true);
      addTearDown(fixture.dispose);
      final oldScope = Object();
      fixture.registry.bindTelemetryScope(oldScope);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;

      final connecting = fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );
      await _flush();
      await fixture.managers.single.connectStarted;
      fixture.registry.terminateTelemetryDeliveryScope(oldScope);
      fixture.managers.single.completeConnect();

      expect(
        await connecting,
        isA<BleConnectionFailed>().having(
          (result) => result.reason,
          'reason',
          BleConnectionFailureReason.cancelled,
        ),
      );
      expect(fixture.registry.connectionOf('logical-a'), isNull);

      // Completion removes the only pending operation, releasing the
      // terminated-scope tombstone so the next runtime can bind normally.
      final nextScope = Object();
      fixture.registry.bindTelemetryScope(nextScope);
      expect(fixture.registry.currentTelemetryScope, same(nextScope));
    });

    test(
      'profile-identity-resolver-uses-confirmed-platform-or-serial-facts',
      () async {
        const resolver = BleProfileConfirmedDeviceIdentityResolver();
        final androidConnection = _confirmedConnection(
          profile: LegacyDualMotorBleDeviceProfile(),
          platformDeviceId: 'AA:BB:CC:DD:EE:FF',
        );
        final androidIdentity = await resolver.resolve(androidConnection);

        expect(
          androidIdentity.logicalDeviceId,
          'ldid:v1:platform:QUE6QkI6Q0M6REQ6RUU6RkY',
        );
        expect(androidIdentity.platformDeviceId, 'AA:BB:CC:DD:EE:FF');
        expect(
          androidIdentity.type,
          BleLogicalDeviceIdentityType.platformDeviceId,
        );

        final iosIdentity = await resolver.resolve(
          _confirmedConnection(
            profile: LegacyDualMotorBleDeviceProfile(),
            platformDeviceId: 'e006b3a7-ef7b-4980-a668-1f8005f84383',
          ),
        );
        expect(
          iosIdentity.logicalDeviceId,
          'ldid:v1:platform:ZTAwNmIzYTctZWY3Yi00OTgwLWE2NjgtMWY4MDA1Zjg0Mzgz',
        );

        final serialConnection = _confirmedConnection(
          profile: _serialProfile(),
          platformDeviceId: 'rotating-platform-id',
          serialNumber: '  SERIAL-42  ',
        );
        final serialIdentity = await resolver.resolve(serialConnection);

        expect(
          serialIdentity.logicalDeviceId,
          'ldid:v1:serial:cHJvZmlsZS1zZXJpYWw:U0VSSUFMLTQy',
        );
        expect(serialIdentity.platformDeviceId, 'rotating-platform-id');
        expect(serialIdentity.type, BleLogicalDeviceIdentityType.serialNumber);
        await expectLater(
          resolver.resolve(
            _confirmedConnection(
              profile: _serialProfile(),
              platformDeviceId: 'platform-id',
            ),
          ),
          throwsStateError,
        );
      },
    );

    test('concurrent-same-platform-candidate-reuses-pending-manager', () async {
      final fixture = _Fixture(blockManagerConnect: true);
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;

      final first = fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      await _flush();
      final manager = fixture.managers.single;
      await manager.connectStarted;

      final second = fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(identical(first, second), isTrue);
      expect(fixture.managers, hasLength(1));
      expect(manager.connectCalls, 1);
      expect(manager.hasConnectionIntent, isTrue);

      manager.completeConnect();
      final results = await Future.wait<BleConnectionResult>(
        <Future<BleConnectionResult>>[first, second],
      );
      expect(results, everyElement(isA<BleConnectionSucceeded>()));
      expect(
        (results.first as BleConnectionSucceeded).logicalDeviceId,
        (results.last as BleConnectionSucceeded).logicalDeviceId,
      );
      expect(fixture.managers, hasLength(1));
      expect(manager.connectCalls, 1);
    });

    test('pending-platform-lock-releases-after-failed-connection', () async {
      final fixture = _Fixture(
        connectFailures: const <BleDeviceSessionFailureReason>[
          BleDeviceSessionFailureReason.missingRequiredService,
        ],
      );
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;

      final failed = await fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );
      final retried = await fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(failed, isA<BleConnectionFailed>());
      expect(retried, isA<BleConnectionSucceeded>());
      expect(fixture.managers, hasLength(2));
      expect(fixture.managers.first.disconnectCalls, 1);
      expect(fixture.managers.first.disposeCalls, 1);
      expect(fixture.managers.last.connectCalls, 1);
    });

    test(
      'registry-uses-confirmed-manager-serial-for-logical-identity',
      () async {
        final fixture = _Fixture(
          profiles: <BleDeviceProfile>[_serialProfile()],
          managerSerialNumber: 'SERIAL-42',
          identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
        );
        addTearDown(fixture.dispose);
        final candidate =
            (await fixture.discover(<String, String>{
              'device-a': 'Serial',
            })).single;

        final result = await fixture.registry.connectCandidate(
          candidate,
          const BleConnectionRequest(),
        );

        expect(result, isA<BleConnectionSucceeded>());
        final success = result as BleConnectionSucceeded;
        expect(
          success.logicalDeviceId,
          'ldid:v1:serial:cHJvZmlsZS1zZXJpYWw:U0VSSUFMLTQy',
        );
        final connection = fixture.registry.connectionOf(
          success.logicalDeviceId!,
        );
        expect(connection?.platformDeviceId, 'device-a');
        expect(
          connection?.identityType,
          BleLogicalDeviceIdentityType.serialNumber,
        );
      },
    );

    test('recovery-discovery-is-shared-with-ui-rescan', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      await fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      final manager = fixture.managers.single;

      final recovery = manager.locateRecoveryCandidate();
      await _flush();
      final uiCandidates = Completer<List<BleDeviceCandidate>>();
      final uiSubscription = fixture.registry
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 30)))
          .listen((event) {
            if (event is! BleDiscoveryCandidates) return;
            final candidates = event.candidates;
            if (candidates.isNotEmpty && !uiCandidates.isCompleted) {
              uiCandidates.complete(candidates);
            }
          });
      addTearDown(uiSubscription.cancel);

      fixture.discovery.addDevices(<String, String>{
        'device-a': 'A',
      }, fixture.profiles);

      expect((await recovery).device.id, 'device-a');
      expect((await uiCandidates.future).single.device.id, 'device-a');
      // First discovery populated the initial candidate; recovery + UI rescan
      // must share one additional underlying discovery task.
      expect(fixture.discovery.discoverCalls, 2);
    });

    test('rejects-second-device-for-occupied-profile', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'A',
      });

      expect(
        await fixture.registry.connectCandidate(
          candidates.first,
          const BleConnectionRequest(),
        ),
        isA<BleConnectionSucceeded>(),
      );
      final rejected = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(rejected, isA<BleConnectionFailed>());
      expect(
        (rejected as BleConnectionFailed).reason,
        BleConnectionFailureReason.profileConnectionLimitReached,
      );
      expect(fixture.managers, hasLength(1));
    });

    test('disconnect-releases-profile-slot', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'A',
      });
      final first =
          await fixture.registry.connectCandidate(
                candidates.first,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;

      await fixture.registry.requestDisconnect(first.logicalDeviceId!);
      final second = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(second, isA<BleConnectionSucceeded>());
      expect(fixture.managers, hasLength(2));
      expect(fixture.managers.first.disconnectCalls, 1);
    });

    test(
      'manual-reconnect-with-new-manager-issues-new-public-session',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;

        final first =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;
        await fixture.registry.requestDisconnect(first.logicalDeviceId!);
        final second =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;

        // Each fake Manager starts its private transport session at one. The
        // Registry's public session must nevertheless identify a new physical
        // connection so stale target invalidation cannot block the replacement.
        expect(fixture.managers, hasLength(2));
        expect(fixture.managers[0].connectionSessionId, 1);
        expect(fixture.managers[1].connectionSessionId, 1);
        expect(second.sessionId, greaterThan(first.sessionId));
        expect(
          fixture.registry
              .connectionOf(second.logicalDeviceId!)
              ?.connectionSessionId,
          second.sessionId,
        );
        expect(
          fixture.router.availabilityOf(
            BleDeviceOutputTarget(
              logicalDeviceId: second.logicalDeviceId!,
              connectionSessionId: second.sessionId,
            ),
          ),
          DeviceOutputAvailability.ready,
        );
      },
    );

    test(
      'registry-replacement-with-shared-allocator-does-not-reuse-public-session',
      () async {
        final allocator = BleRegistryConnectionSessionAllocator();
        final router = BleDeviceOutputRouter();
        final firstFixture = _Fixture(
          outputRouter: router,
          connectionSessionAllocator: allocator,
        );
        final secondFixture = _Fixture(
          outputRouter: router,
          connectionSessionAllocator: allocator,
        );
        addTearDown(() async {
          await firstFixture.dispose();
          await secondFixture.dispose();
          await router.dispose();
        });

        final firstCandidate =
            (await firstFixture.discover(<String, String>{
              'device-a': 'A',
            })).single;
        final first =
            await firstFixture.registry.connectCandidate(
                  firstCandidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;

        await firstFixture.dispose();

        final secondCandidate =
            (await secondFixture.discover(<String, String>{
              'device-a': 'A',
            })).single;
        final second =
            await secondFixture.registry.connectCandidate(
                  secondCandidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;

        expect(second.sessionId, greaterThan(first.sessionId));
        expect(
          router.availabilityOf(
            BleDeviceOutputTarget(
              logicalDeviceId: second.logicalDeviceId!,
              connectionSessionId: second.sessionId,
            ),
          ),
          DeviceOutputAvailability.ready,
        );
      },
    );

    test('disconnect-publishes-exact-user-terminal-before-removal', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      final connected =
          await fixture.registry.connectCandidate(
                candidate,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final terminals = <BleConnectionTerminated>[];
      final subscription = fixture.registry.connectionTerminations.listen(
        terminals.add,
      );
      addTearDown(subscription.cancel);

      await fixture.registry.requestDisconnect(connected.logicalDeviceId!);
      await _flush();

      expect(
        terminals,
        contains(
          isA<BleConnectionTerminated>()
              .having(
                (event) => event.logicalDeviceId,
                'id',
                connected.logicalDeviceId,
              )
              .having(
                (event) => event.connectionSessionId,
                'session',
                connected.sessionId,
              )
              .having(
                (event) => event.reason,
                'reason',
                BleConnectionTerminationReason.userDisconnected,
              ),
        ),
      );
    });

    test(
      'user-disconnect-publishes-disconnecting-before-entry-is-removed',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final connected =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(),
                )
                as BleConnectionSucceeded;
        final manager = fixture.managers.single..blockDisconnect();
        final target = BleDeviceOutputTarget(
          logicalDeviceId: connected.logicalDeviceId!,
          connectionSessionId: connected.sessionId,
        );

        final disconnect = fixture.registry.requestDisconnect(
          connected.logicalDeviceId!,
        );
        await manager.disconnectStarted.timeout(const Duration(seconds: 2));

        expect(
          fixture.registry.connectionOf(connected.logicalDeviceId!)?.state,
          BleConnectionState.disconnecting,
        );
        expect(
          fixture.router.availabilityOf(target),
          DeviceOutputAvailability.unavailable,
        );

        manager.completeDisconnect();
        await disconnect;
        expect(
          fixture.registry.connectionOf(connected.logicalDeviceId!),
          isNull,
        );
      },
    );

    test('disconnect-stale-session-preserves-replacement', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      final connected =
          await fixture.registry.connectCandidate(
                candidate,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;

      await fixture.registry.requestDisconnect(
        connected.logicalDeviceId!,
        expectedConnectionSessionId: connected.sessionId + 1,
      );

      expect(fixture.managers.single.disconnectCalls, 0);
      expect(
        fixture.registry
            .connectionOf(connected.logicalDeviceId!)
            ?.connectionSessionId,
        connected.sessionId,
      );
    });

    test('disconnect-failure-keeps-entry-for-runtime-projection', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      final connected =
          await fixture.registry.connectCandidate(
                candidate,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final manager =
          fixture.managers.single
            ..disconnectError = StateError('disconnect rejected');

      await expectLater(
        fixture.registry.requestDisconnect(connected.logicalDeviceId!),
        throwsA(isA<StateError>()),
      );

      expect(manager.disposeCalls, 0);
      expect(
        fixture.registry.connectionOf(connected.logicalDeviceId!)?.state,
        BleConnectionState.disconnecting,
      );
      manager.disconnectError = null;
    });

    test('disconnect-waits-for-manager-cleanup-before-completing', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;
      final connected =
          await fixture.registry.connectCandidate(
                candidate,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final manager =
          fixture.managers.single
            ..blockDisconnect()
            ..blockDispose();
      var completed = false;

      final disconnect = fixture.registry
          .requestDisconnect(connected.logicalDeviceId!)
          .whenComplete(() => completed = true);
      await manager.disconnectStarted.timeout(const Duration(seconds: 2));
      manager.completeDisconnect();
      await manager.disposeStarted.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      expect(manager.disconnectCalls, 1);
      expect(manager.disposeCalls, 1);

      manager.completeDispose();
      await disconnect;

      expect(completed, isTrue);
      expect(fixture.registry.connectionOf(connected.logicalDeviceId!), isNull);
    });

    test('isolates-different-profiles', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });

      final first = await fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      final second = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(first, isA<BleConnectionSucceeded>());
      expect(second, isA<BleConnectionSucceeded>());
      expect(fixture.registry.connectionOf('logical-a'), isNotNull);
      expect(fixture.registry.connectionOf('logical-b'), isNotNull);
      expect(fixture.managers, hasLength(2));
    });

    test('different-profiles-connect-concurrently', () async {
      final fixture = _Fixture(blockManagerConnect: true);
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });

      final first = fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      final second = fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );
      await _flush();

      expect(fixture.managers, hasLength(2));
      await Future.wait<void>(
        fixture.managers.map((manager) => manager.connectStarted),
      );
      expect(fixture.managers[0].connectCalls, 1);
      expect(fixture.managers[1].connectCalls, 1);

      for (final manager in fixture.managers) {
        manager.completeConnect();
      }
      final results = await Future.wait<BleConnectionResult>(
        <Future<BleConnectionResult>>[first, second],
      );
      expect(results, everyElement(isA<BleConnectionSucceeded>()));
      expect(
        fixture.registry.connectionOf('logical-a')?.state,
        BleConnectionState.ready,
      );
      expect(
        fixture.registry.connectionOf('logical-b')?.state,
        BleConnectionState.ready,
      );
    });

    test('profile-policy-can-raise-a-profile-connection-limit', () async {
      final fixture = _Fixture(
        profileConnectionPolicy: FixedBleProfileConnectionPolicy(
          limits: const <String, int>{'profile-a': 2},
        ),
      );
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'A',
      });

      final first = await fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      final second = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(first, isA<BleConnectionSucceeded>());
      expect(second, isA<BleConnectionSucceeded>());
      expect(fixture.managers, hasLength(2));
    });

    test('product-group.rejects-concurrent-profiles', () async {
      final fixture = _Fixture(
        blockManagerConnect: true,
        connectionGroupForProfile: (_) => 'same-product',
      );
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });
      final first = fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      await _flush();
      final second = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );
      expect(second, isA<BleConnectionFailed>());
      expect(fixture.managers, hasLength(1));
      fixture.managers.single.completeConnect();
      expect(await first, isA<BleConnectionSucceeded>());
    });

    test('product-group.disconnect-releases-other-profile', () async {
      final fixture = _Fixture(
        connectionGroupForProfile: (_) => 'same-product',
      );
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });
      final first =
          await fixture.registry.connectCandidate(
                candidates.first,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final rejected = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );
      expect(rejected, isA<BleConnectionFailed>());
      await fixture.registry.requestDisconnect(first.logicalDeviceId!);
      expect(
        await fixture.registry.connectCandidate(
          candidates.last,
          const BleConnectionRequest(),
        ),
        isA<BleConnectionSucceeded>(),
      );
    });

    test('link-loss-keeps-profile-slot-and-replaces-target', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'A',
      });
      final result =
          await fixture.registry.connectCandidate(
                candidates.first,
                const BleConnectionRequest(
                  reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                ),
              )
              as BleConnectionSucceeded;
      final manager = fixture.managers.single;
      final oldTarget = BleDeviceOutputTarget(
        logicalDeviceId: result.logicalDeviceId!,
        connectionSessionId: result.sessionId,
      );

      expect(manager.hasIntent, isTrue);
      manager.emit(BleConnectionState.disconnected);
      await _flush();
      expect(
        fixture.router.availabilityOf(oldTarget),
        DeviceOutputAvailability.unavailable,
      );
      final blocked = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );
      expect(
        (blocked as BleConnectionFailed).reason,
        BleConnectionFailureReason.profileConnectionLimitReached,
      );

      manager.recover(sessionId: 2);
      await _flush();
      const newTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'logical-a',
        connectionSessionId: 2,
      );
      expect(
        fixture.router.availabilityOf(newTarget),
        DeviceOutputAvailability.ready,
      );
      expect(
        fixture.registry.connectionOf('logical-a')?.connectionSessionId,
        2,
      );
    });

    test(
      'output-target-lifecycle.publishes-router-ordered-link-loss-and-recovery-facts',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final events = <BleOutputTargetLifecycleEvent>[];
        final subscription = fixture.registry.outputTargetLifecycle.listen((
          event,
        ) {
          if (event is BleOutputTargetInvalidated) {
            expect(
              fixture.router.availabilityOf(event.target),
              DeviceOutputAvailability.unavailable,
            );
          }
          events.add(event);
        });
        addTearDown(subscription.cancel);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;

        final connected =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        final oldTarget = BleDeviceOutputTarget(
          logicalDeviceId: connected.logicalDeviceId!,
          connectionSessionId: connected.sessionId,
        );
        final manager = fixture.managers.single;
        await _flush();
        manager.emit(BleConnectionState.reconnecting);
        await _flush();
        manager.recover(sessionId: connected.sessionId + 1);
        await _flush();

        expect(events, <Matcher>[
          isA<BleOutputTargetReady>(),
          isA<BleOutputTargetInvalidated>(),
          isA<BleOutputTargetReady>(),
        ]);
        final invalidated = events[1] as BleOutputTargetInvalidated;
        expect(invalidated.target, oldTarget);
        expect(
          invalidated.reason,
          BleOutputTargetInvalidationReason.disconnected,
        );
        expect(
          (events[2] as BleOutputTargetReady).target,
          BleDeviceOutputTarget(
            logicalDeviceId: connected.logicalDeviceId!,
            connectionSessionId: connected.sessionId + 1,
          ),
        );
      },
    );

    test(
      'output-target-lifecycle.reports-snapshot-and-every-invalidation-reason',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final events = <BleOutputTargetLifecycleEvent>[];
        final subscription = fixture.registry.outputTargetLifecycle.listen(
          events.add,
        );
        addTearDown(subscription.cancel);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final connected =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        final manager = fixture.managers.single;
        final initialTarget = BleDeviceOutputTarget(
          logicalDeviceId: connected.logicalDeviceId!,
          connectionSessionId: connected.sessionId,
        );
        expect(fixture.registry.outputTargetsSnapshot, [initialTarget]);

        manager.emit(BleConnectionState.degraded);
        await _flush();
        expect(fixture.registry.outputTargetsSnapshot, isEmpty);
        expect(
          (events.last as BleOutputTargetInvalidated).reason,
          BleOutputTargetInvalidationReason.degraded,
        );

        manager.recover(sessionId: connected.sessionId + 1);
        await _flush();
        final recoveredTarget = BleDeviceOutputTarget(
          logicalDeviceId: connected.logicalDeviceId!,
          connectionSessionId: connected.sessionId + 1,
        );
        expect(fixture.registry.outputTargetsSnapshot, [recoveredTarget]);

        manager.recover(sessionId: connected.sessionId + 2);
        await _flush();
        expect(
          (events[events.length - 2] as BleOutputTargetInvalidated).reason,
          BleOutputTargetInvalidationReason.replaced,
        );

        await fixture.registry.requestDisconnect(connected.logicalDeviceId!);
        await _flush();
        expect(fixture.registry.outputTargetsSnapshot, isEmpty);
        expect(
          (events.last as BleOutputTargetInvalidated).reason,
          BleOutputTargetInvalidationReason.terminated,
        );
      },
    );

    test('logout.invalidates-each-target', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final events = <BleOutputTargetLifecycleEvent>[];
      final subscription = fixture.registry.outputTargetLifecycle.listen(
        events.add,
      );
      addTearDown(subscription.cancel);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });
      final first =
          await fixture.registry.connectCandidate(
                candidates.first,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final second =
          await fixture.registry.connectCandidate(
                candidates.last,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final targets = <BleDeviceOutputTarget>{
        BleDeviceOutputTarget(
          logicalDeviceId: first.logicalDeviceId!,
          connectionSessionId: first.sessionId,
        ),
        BleDeviceOutputTarget(
          logicalDeviceId: second.logicalDeviceId!,
          connectionSessionId: second.sessionId,
        ),
      };

      await fixture.registry.requestDisconnectAll(
        BleDisconnectReason.userDisconnect,
      );
      await _flush();

      final invalidated =
          events.whereType<BleOutputTargetInvalidated>().toList();
      expect(invalidated.map((event) => event.target).toSet(), targets);
      expect(
        invalidated.map((event) => event.reason),
        everyElement(BleOutputTargetInvalidationReason.terminated),
      );
      for (final target in targets) {
        expect(
          fixture.router.availabilityOf(target),
          DeviceOutputAvailability.unavailable,
        );
      }
    });

    test('dispose.invalidates-targets-before-closing-lifecycle', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final events = <BleOutputTargetLifecycleEvent>[];
      final closed = Completer<void>();
      final subscription = fixture.registry.outputTargetLifecycle.listen(
        events.add,
        onDone: closed.complete,
      );
      addTearDown(subscription.cancel);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });
      final first =
          await fixture.registry.connectCandidate(
                candidates.first,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final second =
          await fixture.registry.connectCandidate(
                candidates.last,
                const BleConnectionRequest(),
              )
              as BleConnectionSucceeded;
      final targets = <BleDeviceOutputTarget>{
        BleDeviceOutputTarget(
          logicalDeviceId: first.logicalDeviceId!,
          connectionSessionId: first.sessionId,
        ),
        BleDeviceOutputTarget(
          logicalDeviceId: second.logicalDeviceId!,
          connectionSessionId: second.sessionId,
        ),
      };

      await fixture.registry.dispose();
      await closed.future.timeout(const Duration(seconds: 2));

      final invalidated =
          events.whereType<BleOutputTargetInvalidated>().toList();
      expect(invalidated.map((event) => event.target).toSet(), targets);
      expect(
        invalidated.map((event) => event.reason),
        everyElement(BleOutputTargetInvalidationReason.terminated),
      );
      for (final target in targets) {
        expect(
          fixture.router.availabilityOf(target),
          DeviceOutputAvailability.unavailable,
        );
      }
    });

    test(
      'link-loss-manual-retry-for-same-platform-device-reuses-manager',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final first =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        final manager = fixture.managers.single;

        manager.emit(BleConnectionState.disconnected);
        await _flush();

        final retry = await fixture.registry.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(retry, isA<BleConnectionSucceeded>());
        expect(
          (retry as BleConnectionSucceeded).logicalDeviceId,
          first.logicalDeviceId,
        );
        expect(fixture.managers, hasLength(1));
        expect(manager.connectCalls, 2);
        expect(
          fixture.registry.connectionOf(first.logicalDeviceId!)?.state,
          BleConnectionState.ready,
        );
      },
    );

    test(
      'recovery-scan-manual-same-platform-device-cancels-stale-recovery-ready',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidate =
            (await fixture.discover(<String, String>{'device-a': 'A'})).single;
        final first =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        final manager = fixture.managers.single;

        manager.emit(BleConnectionState.disconnected);
        await _flush();
        final staleRecovery = manager.recoverAfterLocatingCandidate();
        await _flush();
        expect(fixture.discovery.discoverCalls, 2);

        fixture.discovery.addDevices(<String, String>{
          'device-a': 'A',
        }, fixture.profiles);
        await manager.recoveryCandidateLocated.timeout(
          const Duration(seconds: 2),
        );

        final retry =
            await fixture.registry.connectCandidate(
                  candidate,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        manager.releaseRecoveryCommit();
        await staleRecovery;

        expect(retry.logicalDeviceId, first.logicalDeviceId);
        expect(fixture.managers, hasLength(1));
        expect(manager.connectCalls, 2);
        expect(manager.connectionSessionId, retry.sessionId);
        expect(manager.connectionSessionId, isNot(first.sessionId));
        expect(manager.staleRecoveryReadyCommits, 0);
        expect(
          fixture.registry.connectionOf(first.logicalDeviceId!)?.state,
          BleConnectionState.ready,
        );
      },
    );

    test(
      'recovery-scan-rejects-different-platform-device-for-occupied-profile',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidates = await fixture.discover(<String, String>{
          'device-a': 'A',
          'device-b': 'A',
        });
        await fixture.registry.connectCandidate(
          candidates.first,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );
        final manager = fixture.managers.single;

        manager.emit(BleConnectionState.disconnected);
        await _flush();
        final recovery = manager.recoverAfterLocatingCandidate();
        final discoveryErrors = <Object>[];
        final uiSubscription = fixture.registry
            .discoverDevices(
              const BleScanRequest(timeout: Duration(seconds: 30)),
            )
            .listen((_) {}, onError: discoveryErrors.add);
        addTearDown(uiSubscription.cancel);
        await _flush();
        expect(fixture.discovery.discoverCalls, 2);

        fixture.discovery.addDevices(<String, String>{
          'device-a': 'A',
          'device-b': 'A',
        }, fixture.profiles);
        await manager.recoveryCandidateLocated.timeout(
          const Duration(seconds: 2),
        );

        final rejected = await fixture.registry.connectCandidate(
          candidates.last,
          const BleConnectionRequest(),
        );

        expect(
          (rejected as BleConnectionFailed).reason,
          BleConnectionFailureReason.profileConnectionLimitReached,
        );
        expect(discoveryErrors, isEmpty);
        expect(fixture.discovery.discoverCalls, 2);
        expect(fixture.managers, hasLength(1));
        expect(manager.connectCalls, 1);

        manager.releaseRecoveryCommit();
        await recovery;
      },
    );

    test(
      'user-disconnect-and-logout-during-recovery-scan-cancel-late-candidates',
      () async {
        for (final terminateAll in <bool>[false, true]) {
          final fixture = _Fixture();
          try {
            final candidate =
                (await fixture.discover(<String, String>{
                  'device-a': 'A',
                })).single;
            final connected =
                await fixture.registry.connectCandidate(
                      candidate,
                      const BleConnectionRequest(
                        reconnectPolicy:
                            BleReconnectPolicy.whileRequestIsActive,
                      ),
                    )
                    as BleConnectionSucceeded;
            final manager = fixture.managers.single;

            manager.emit(BleConnectionState.disconnected);
            await _flush();
            final staleRecovery = manager.recoverAfterLocatingCandidate();
            await _flush();
            expect(fixture.discovery.discoverCalls, 2);

            final disconnect =
                terminateAll
                    ? fixture.registry.requestDisconnectAll(
                      BleDisconnectReason.userDisconnect,
                    )
                    : fixture.registry.requestDisconnect(
                      connected.logicalDeviceId!,
                    );
            await fixture.registry.stopDiscovery();
            await disconnect;

            // A plugin callback may still emit after stop. With the shared
            // discovery subscription released and recovery authorization
            // revoked, it must not recreate a Session or publish ready.
            fixture.discovery.addDevices(<String, String>{
              'device-a': 'A',
            }, fixture.profiles);
            await staleRecovery;
            await _flush();

            expect(fixture.discovery.stopCalls, greaterThanOrEqualTo(2));
            expect(
              fixture.registry.connectionOf(connected.logicalDeviceId!),
              isNull,
            );
            expect(manager.hasIntent, isFalse);
            expect(manager.connectCalls, 1);
            expect(manager.staleRecoveryReadyCommits, 0);
          } finally {
            await fixture.dispose();
          }
        }
      },
    );

    test(
      'recovery-scan-error-fails-recovery-and-only-reaches-active-ui-scan',
      () async {
        for (final hasActiveUiScan in <bool>[false, true]) {
          final fixture = _Fixture();
          StreamSubscription<BleDiscoveryEvent>? uiSubscription;
          try {
            final candidate =
                (await fixture.discover(<String, String>{
                  'device-a': 'A',
                })).single;
            final connected =
                await fixture.registry.connectCandidate(
                      candidate,
                      const BleConnectionRequest(
                        reconnectPolicy:
                            BleReconnectPolicy.whileRequestIsActive,
                      ),
                    )
                    as BleConnectionSucceeded;
            final manager = fixture.managers.single;
            final uiFailures = <BleDiscoveryFailure>[];

            manager.emit(BleConnectionState.disconnected);
            await _flush();
            final recovery = manager.recoverAfterLocatingCandidate();
            if (hasActiveUiScan) {
              uiSubscription = fixture.registry
                  .discoverDevices(
                    const BleScanRequest(timeout: Duration(seconds: 30)),
                  )
                  .listen((event) {
                    if (event case BleDiscoveryFailed(:final failure)) {
                      uiFailures.add(failure);
                    }
                  });
            }
            await _flush();
            expect(fixture.discovery.discoverCalls, 2);

            final scanError = StateError('platform scan failed');
            fixture.discovery.addError(scanError);
            await recovery;
            await _flush();

            expect(manager.connectCalls, 1);
            expect(manager.staleRecoveryReadyCommits, 0);
            expect(
              fixture.registry.connectionOf(connected.logicalDeviceId!)?.state,
              BleConnectionState.disconnected,
            );
            expect(
              uiFailures,
              hasActiveUiScan
                  ? <BleDiscoveryFailure>[BleDiscoveryFailure.scanFailed]
                  : isEmpty,
            );
          } finally {
            await uiSubscription?.cancel();
            await fixture.dispose();
          }
        }
      },
    );

    test(
      'recovery-exhaustion-releases-profile-slot-for-different-device',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        final candidates = await fixture.discover(<String, String>{
          'device-a': 'A',
          'device-b': 'A',
        });
        final first =
            await fixture.registry.connectCandidate(
                  candidates.first,
                  const BleConnectionRequest(
                    reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
                  ),
                )
                as BleConnectionSucceeded;
        final manager = fixture.managers.single;

        manager.hasIntent = false;
        manager.emit(BleConnectionState.degraded);
        await _flush();

        expect(fixture.registry.connectionOf(first.logicalDeviceId!), isNull);
        final replacement = await fixture.registry.connectCandidate(
          candidates.last,
          const BleConnectionRequest(),
        );

        expect(replacement, isA<BleConnectionSucceeded>());
        expect(fixture.managers, hasLength(2));
      },
    );

    test('identity-resolution-failure-cleans-pending-manager', () async {
      final fixture = _Fixture(identityResolver: _FailingIdentityResolver());
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
      });

      final result = await fixture.registry.connectCandidate(
        candidates.single,
        const BleConnectionRequest(),
      );

      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.identityResolutionFailed,
      );
      expect(fixture.managers.single.disconnectCalls, 1);
      expect(fixture.managers.single.disposeCalls, 1);
      expect(fixture.registry.connectionOf('logical-a'), isNull);
    });

    test('connects-candidate-after-discovery-cache-clears', () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final candidate =
          (await fixture.discover(<String, String>{'device-a': 'A'})).single;

      await fixture.registry.stopDiscovery();
      final result = await fixture.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionSucceeded>());
      expect(fixture.managers.single.connectCalls, 1);
    });

    test('rejects-candidate-from-another-registry', () async {
      final first = _Fixture();
      final second = _Fixture();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final candidate =
          (await first.discover(<String, String>{'device-a': 'A'})).single;
      await second.discover(<String, String>{'device-a': 'A'});

      final result = await second.registry.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );
      expect(
        result,
        isA<BleConnectionFailed>().having(
          (value) => value.reason,
          'reason',
          BleConnectionFailureReason.candidateUnavailable,
        ),
      );
      expect(second.managers, isEmpty);
    });

    test('rejects-incompatible-session-and-releases-profile-slot', () async {
      final fixture = _Fixture(
        connectFailures: <BleDeviceSessionFailureReason>[
          BleDeviceSessionFailureReason.missingRequiredService,
        ],
      );
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'A',
      });

      final failed = await fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      final recovered = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(
        (failed as BleConnectionFailed).reason,
        BleConnectionFailureReason.incompatibleDevice,
      );
      expect(recovered, isA<BleConnectionSucceeded>());
      expect(fixture.managers, hasLength(2));
      expect(fixture.managers.first.disconnectCalls, 1);
      expect(fixture.managers.first.disposeCalls, 1);
    });

    test('rejects-duplicate-logical-device-and-cleans-new-manager', () async {
      final fixture = _Fixture(identityResolver: _SharedIdentityResolver());
      addTearDown(fixture.dispose);
      final candidates = await fixture.discover(<String, String>{
        'device-a': 'A',
        'device-b': 'B',
      });

      final first = await fixture.registry.connectCandidate(
        candidates.first,
        const BleConnectionRequest(),
      );
      expect(first, isA<BleConnectionSucceeded>());
      final firstSuccess = first as BleConnectionSucceeded;
      final duplicate = await fixture.registry.connectCandidate(
        candidates.last,
        const BleConnectionRequest(),
      );

      expect(
        (duplicate as BleConnectionFailed).reason,
        BleConnectionFailureReason.logicalDeviceAlreadyManaged,
      );
      expect(fixture.managers, hasLength(2));
      expect(fixture.managers.first.disconnectCalls, 0);
      expect(fixture.managers.first.disposeCalls, 0);
      expect(fixture.managers.last.disconnectCalls, 1);
      expect(fixture.managers.last.disposeCalls, 1);
      final retained = fixture.registry.connectionOf('logical-shared');
      expect(retained?.connectionSessionId, firstSuccess.sessionId);
      expect(retained?.state, BleConnectionState.ready);
      expect(
        fixture.router.availabilityOf(
          BleDeviceOutputTarget(
            logicalDeviceId: 'logical-shared',
            connectionSessionId: firstSuccess.sessionId,
          ),
        ),
        DeviceOutputAvailability.ready,
      );
    });
  });
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

BleScanAdvertisement _advertisement(String id, String name) =>
    BleScanAdvertisement(deviceId: id, name: name, rssi: -40);

class _Fixture {
  _Fixture({
    BleLogicalDeviceIdentityResolver? identityResolver,
    List<BleDeviceSessionFailureReason> connectFailures =
        const <BleDeviceSessionFailureReason>[],
    this.blockManagerConnect = false,
    this.profileConnectionPolicy,
    this.connectionGroupForProfile,
    List<BleDeviceProfile>? profiles,
    this.managerSerialNumber,
    this.discoveryDeadlineTimer,
    BleDeviceOutputRouter? outputRouter,
    this.connectionSessionAllocator,
  }) : _connectFailures = List<BleDeviceSessionFailureReason>.of(
         connectFailures,
       ),
       discovery = _Discovery(),
       router = outputRouter ?? BleDeviceOutputRouter(),
       profiles =
           profiles ??
           <BleDeviceProfile>[_profile('a', 'A'), _profile('b', 'B')] {
    registry = BleConnectionRegistry(
      discoveryService: discovery,
      managerFactory: () {
        final manager = _Manager(
          connectFailure:
              _connectFailures.isEmpty ? null : _connectFailures.removeAt(0),
          serialNumber: managerSerialNumber,
        );
        if (blockManagerConnect) manager.blockConnect();
        managers.add(manager);
        return manager;
      },
      identityResolver: identityResolver ?? _IdentityResolver(),
      outputRouter: router,
      profileConnectionPolicy: profileConnectionPolicy,
      connectionGroupForProfile: connectionGroupForProfile,
      discoveryDeadlineTimer: discoveryDeadlineTimer,
      connectionSessionAllocator: connectionSessionAllocator,
    );
  }

  final _Discovery discovery;
  final List<BleDeviceSessionFailureReason> _connectFailures;
  final bool blockManagerConnect;
  final BleProfileConnectionPolicy? profileConnectionPolicy;
  final String? Function(String)? connectionGroupForProfile;
  final String? managerSerialNumber;
  final BleDiscoveryDeadlineTimer? discoveryDeadlineTimer;
  final BleRegistryConnectionSessionAllocator? connectionSessionAllocator;
  final BleDeviceOutputRouter router;
  final List<BleDeviceProfile> profiles;
  final List<_Manager> managers = <_Manager>[];
  late final BleConnectionRegistry registry;

  Future<List<BleDeviceCandidate>> discover(Map<String, String> devices) async {
    final result = Completer<List<BleDeviceCandidate>>();
    final subscription = registry
        .discoverDevices(const BleScanRequest())
        .listen((event) {
          if (event is! BleDiscoveryCandidates) return;
          final candidates = event.candidates;
          if (candidates.length == devices.length && !result.isCompleted) {
            result.complete(candidates);
          }
        });
    await discovery.waitUntilStarted();
    await _flush();
    discovery.addDevices(devices, profiles);
    final candidates = await result.future;
    await subscription.cancel();
    return candidates;
  }

  Future<void> dispose() => registry.dispose();
}

ConfiguredBleDeviceProfile _profile(String id, String deviceName) =>
    ConfiguredBleDeviceProfile(
      configuration: BleDeviceProfileConfig(
        id: 'profile-$id',
        modelName: 'Profile $id',
        signalEndpoints: BleSignalEndpoints(
          serviceUuid: 'service-$id',
          writeCharacteristicUuid: 'characteristic-$id',
        ),
        matchRule: BleDeviceMatchRule(deviceNames: <String>[deviceName]),
      ),
      signalFrameEncoder: const _Encoder(),
    );

ConfiguredBleDeviceProfile _serialProfile() => ConfiguredBleDeviceProfile(
  configuration: BleDeviceProfileConfig(
    id: 'profile-serial',
    modelName: 'Serial Profile',
    recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
    characteristics: <BleCharacteristicRole, BleCharacteristicDefinition>{
      BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
        serviceUuid: 'serial-service',
        characteristicUuid: 'serial-write',
        access: const <BleGattAccess>{BleGattAccess.write},
        required: true,
      ),
      BleCharacteristicRole.serialNumber: BleCharacteristicDefinition(
        serviceUuid: 'device-information',
        characteristicUuid: '2A25',
        access: const <BleGattAccess>{BleGattAccess.read},
        required: true,
      ),
    },
    matchRule: BleDeviceMatchRule(deviceNames: <String>['Serial']),
  ),
  signalFrameEncoder: const _Encoder(),
);

BleConfirmedDeviceConnection _confirmedConnection({
  required BleDeviceProfile profile,
  required String platformDeviceId,
  String? serialNumber,
}) {
  final device = BleDevice(id: platformDeviceId, name: 'Device', rssi: -40);
  return BleConfirmedDeviceConnection(
    candidate: BleDeviceCandidate(device: device),
    device: device,
    profile: profile,
    connectionSessionId: 1,
    serialNumber: serialNumber,
  );
}

class _Encoder implements BleSignalFrameEncoder {
  const _Encoder();

  @override
  Uint8List encode(DeviceSignal signal) => Uint8List(0);
}

class _Discovery implements BleDeviceDiscovery {
  final _started = Completer<void>();
  late final _devices = StreamController<List<BleDiscoveredDevice>>.broadcast(
    onListen: () {
      if (!_started.isCompleted) _started.complete();
    },
  );
  var discoverCalls = 0;
  var stopCalls = 0;
  Object? discoverError;

  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) {
    discoverCalls++;
    final error = discoverError;
    if (error != null) throw error;
    return _devices.stream;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  Future<void> waitUntilStarted() => _started.future;

  void addDevices(
    Map<String, String> devices,
    List<BleDeviceProfile> profiles,
  ) {
    _devices.add(
      devices.entries
          .map((entry) {
            final profile = profiles.singleWhere(
              (profile) => profile.configuration.matchRule.deviceNames.contains(
                entry.value,
              ),
            );
            return BleDiscoveredDevice(
              device: BleDevice(id: entry.key, name: entry.value, rssi: -40),
              advertisement: _advertisement(entry.key, entry.value),
              candidateProfiles: <BleDeviceProfile>[profile],
            );
          })
          .toList(growable: false),
    );
  }

  void addError(Object error) => _devices.addError(error);

  Future<void> close() => _devices.close();
}

class _ManualTimer implements Timer {
  _ManualTimer(this._callback);

  final void Function() _callback;
  var _isActive = true;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => 0;

  @override
  void cancel() => _isActive = false;

  void fire() {
    if (!_isActive) return;
    _isActive = false;
    _callback();
  }
}

class _IdentityResolver implements BleLogicalDeviceIdentityResolver {
  @override
  Future<BleLogicalDeviceIdentity> resolve(
    BleConfirmedDeviceConnection connection,
  ) async => BleLogicalDeviceIdentity(
    logicalDeviceId:
        'logical-${connection.device.id.substring(connection.device.id.length - 1)}',
    platformDeviceId: connection.platformDeviceId,
    type: BleLogicalDeviceIdentityType.platformDeviceId,
  );
}

class _FailingIdentityResolver implements BleLogicalDeviceIdentityResolver {
  @override
  Future<BleLogicalDeviceIdentity> resolve(
    BleConfirmedDeviceConnection connection,
  ) => Future<BleLogicalDeviceIdentity>.error(
    StateError('identity unavailable'),
  );
}

class _SharedIdentityResolver implements BleLogicalDeviceIdentityResolver {
  @override
  Future<BleLogicalDeviceIdentity> resolve(
    BleConfirmedDeviceConnection connection,
  ) async => BleLogicalDeviceIdentity(
    logicalDeviceId: 'logical-shared',
    platformDeviceId: connection.platformDeviceId,
    type: BleLogicalDeviceIdentityType.platformDeviceId,
  );
}

class _Manager
    implements
        BleRegistryDeviceConnectionManager,
        BleRecoveryCandidateLocatorBindable {
  _Manager({this.connectFailure, this.serialNumber});

  final _states = StreamController<BleConnectionState>.broadcast();
  final _deviceInfo = StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic> _deviceInfoSnapshot = const {};
  final _transport = _Transport();
  BleDeviceProfile? _activeProfile;
  BleConnectionState _state = BleConnectionState.disconnected;
  var _sessionId = 0;
  var hasIntent = false;
  var connectCalls = 0;
  var disconnectCalls = 0;
  var disposeCalls = 0;
  var _requestGeneration = 0;
  var staleRecoveryReadyCommits = 0;
  Completer<void>? _disconnectBlocker;
  Completer<void>? _disconnectStarted;
  Completer<void>? _disposeBlocker;
  Completer<void>? _disposeStarted;
  Completer<void>? _recoveryCandidateLocated;
  Completer<void>? _recoveryCommitGate;
  Completer<void>? _connectBlocker;
  Completer<void>? _connectStarted;
  final BleDeviceSessionFailureReason? connectFailure;
  final String? serialNumber;
  Object? disconnectError;
  BleRecoveryCandidateLocator? _recoveryCandidateLocator;
  BleDiscoveredDevice? _lastDiscovered;

  @override
  BleDeviceProfile? get activeProfile => _activeProfile;
  @override
  BleConnectionState get connectionState => _state;
  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;
  @override
  int get connectionSessionId => _sessionId;
  @override
  String? get deviceSerialNumber => serialNumber;
  @override
  Map<String, dynamic> get deviceInfoSnapshot => _deviceInfoSnapshot;
  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfo.stream;
  @override
  bool get hasConnectionIntent => hasIntent;
  @override
  BleDeviceOutputTransport get outputTransport => _transport;

  @override
  Future<BleDeviceProfile> connectDiscoveredDevice(
    BleDiscoveredDevice discoveredDevice, {
    required BleConnectionRequest request,
  }) async {
    connectCalls++;
    _requestGeneration++;
    _lastDiscovered = discoveredDevice;
    hasIntent =
        request.reconnectPolicy == BleReconnectPolicy.whileRequestIsActive;
    _connectStarted?.complete();
    final blocker = _connectBlocker;
    if (blocker != null) await blocker.future;
    final failure = connectFailure;
    if (failure != null) {
      throw BleDeviceSessionException('connect failed', reason: failure);
    }
    _activeProfile = discoveredDevice.candidateProfiles.single;
    _sessionId++;
    _state = BleConnectionState.ready;
    return _activeProfile!;
  }

  Future<void> get connectStarted =>
      (_connectStarted ??= Completer<void>()).future;

  void blockConnect() {
    _connectBlocker = Completer<void>();
    _connectStarted = Completer<void>();
  }

  void completeConnect() {
    _connectBlocker?.complete();
    _connectBlocker = null;
  }

  @override
  void bindRecoveryCandidateLocator(BleRecoveryCandidateLocator locator) {
    _recoveryCandidateLocator = locator;
  }

  Future<BleDiscoveredDevice> locateRecoveryCandidate() async {
    final candidate = await _tryLocateRecoveryCandidate();
    if (candidate == null) throw StateError('Expected recovery candidate');
    return candidate;
  }

  Future<BleDiscoveredDevice?> _tryLocateRecoveryCandidate() async {
    final locator = _recoveryCandidateLocator;
    final expected = _lastDiscovered;
    if (locator == null || expected == null) {
      throw StateError('Recovery locator was not bound');
    }
    return locator(expected);
  }

  Future<void> recoverAfterLocatingCandidate() async {
    final recoveryGeneration = _requestGeneration;
    final candidate = await _tryLocateRecoveryCandidate();
    if (candidate == null) return;
    (_recoveryCandidateLocated ??= Completer<void>()).complete();
    final gate = _recoveryCommitGate ??= Completer<void>();
    await gate.future;
    if (recoveryGeneration != _requestGeneration) return;
    staleRecoveryReadyCommits++;
    _sessionId++;
    _state = BleConnectionState.ready;
    _states.add(_state);
  }

  Future<void> get recoveryCandidateLocated =>
      (_recoveryCandidateLocated ??= Completer<void>()).future;

  void releaseRecoveryCommit() {
    (_recoveryCommitGate ??= Completer<void>()).complete();
  }

  void emit(BleConnectionState state) {
    _state = state;
    _states.add(state);
  }

  void emitDeviceInfo(Map<String, dynamic> deviceInfo) {
    _deviceInfoSnapshot = deviceInfo;
    _deviceInfo.add(deviceInfo);
  }

  void recover({required int sessionId}) {
    _sessionId = sessionId;
    _state = BleConnectionState.ready;
    _states.add(BleConnectionState.ready);
  }

  @override
  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) async {
    disconnectCalls++;
    _requestGeneration++;
    hasIntent = false;
    _disconnectStarted?.complete();
    if (disconnectError case final error?) throw error;
    final blocker = _disconnectBlocker;
    if (blocker != null) await blocker.future;
    _state = BleConnectionState.disconnected;
    _states.add(_state);
  }

  Future<void> get disconnectStarted =>
      (_disconnectStarted ??= Completer<void>()).future;

  void blockDisconnect() {
    _disconnectBlocker = Completer<void>();
    _disconnectStarted = Completer<void>();
  }

  void completeDisconnect() {
    _disconnectBlocker?.complete();
    _disconnectBlocker = null;
  }

  Future<void> get disposeStarted =>
      (_disposeStarted ??= Completer<void>()).future;

  void blockDispose() {
    _disposeBlocker = Completer<void>();
    _disposeStarted = Completer<void>();
  }

  void completeDispose() {
    _disposeBlocker?.complete();
    _disposeBlocker = null;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _disposeStarted?.complete();
    final blocker = _disposeBlocker;
    if (blocker != null) await blocker.future;
    await _states.close();
    await _deviceInfo.close();
  }
}

class _Transport implements BleDeviceOutputTransport {
  @override
  bool get hasActiveLink => true;
  @override
  bool get isConnected => true;
  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async => true;
}
