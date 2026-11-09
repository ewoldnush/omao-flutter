import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_session.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';

const _serviceUuid = '0000F004-0000-1000-8000-00805F9B34FB';
const _characteristicUuid = '0000F320-0000-1000-8000-00805F9B34FB';
const _telemetryCharacteristicUuid = '00002A19-0000-1000-8000-00805F9B34FB';
const _signalProperties = BlePlatformCharacteristicProperties(
  writeWithoutResponse: true,
  read: false,
  notify: false,
);

void main() {
  test(
    'core.bluetooth.connection.candidate-session.confirms-and-writes-output',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      final profile = await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      expect(profile.id, fixture.profile.id);
      expect(await fixture.manager.writeOutput(fixture.output), isTrue);
      expect(fixture.characteristic.writes, [
        <int>[3, 4, 0, 200, 0],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.exposes-confirmed-serial-for-registry-identity',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: <List<int>>['SERIAL-42'.codeUnits],
      );
      addTearDown(fixture.manager.dispose);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );

      expect(fixture.manager.deviceSerialNumber, 'SERIAL-42');
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.decodes-utf8-and-ignores-telemetry-change',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: [utf8.encode('序列-42'), utf8.encode('different')],
      );
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      expect(fixture.manager.deviceSerialNumber, '序列-42');
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.rejects-malformed-and-cleans-link',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: const [
          [0xC3, 0x28],
        ],
      );
      addTearDown(fixture.manager.dispose);
      await expectLater(
        fixture.manager.connectDiscoveredDevice(
          fixture.discovered,
          request: const BleConnectionRequest(),
        ),
        throwsA(
          isA<BleDeviceSessionException>().having(
            (e) => e.reason,
            'reason',
            BleDeviceSessionFailureReason.identityReadFailed,
          ),
        ),
      );
      expect(fixture.device.connected, isFalse);
      expect(fixture.manager.deviceSerialNumber, isNull);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.rejects-empty-and-cleans-link',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: const [
          [0x20, 0x20],
        ],
      );
      addTearDown(fixture.manager.dispose);
      await expectLater(
        fixture.manager.connectDiscoveredDevice(
          fixture.discovered,
          request: const BleConnectionRequest(),
        ),
        throwsA(
          isA<BleDeviceSessionException>().having(
            (e) => e.reason,
            'reason',
            BleDeviceSessionFailureReason.identityMismatch,
          ),
        ),
      );
      expect(fixture.device.connected, isFalse);
      expect(fixture.manager.deviceSerialNumber, isNull);
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.read-failure-closes-link',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadErrorNumbers: const {1},
      );
      addTearDown(fixture.manager.dispose);
      await expectLater(
        fixture.manager.connectDiscoveredDevice(
          fixture.discovered,
          request: const BleConnectionRequest(),
        ),
        throwsA(
          isA<BleDeviceSessionException>().having(
            (e) => e.reason,
            'reason',
            BleDeviceSessionFailureReason.identityReadFailed,
          ),
        ),
      );
      expect(fixture.device.connected, isFalse);
      expect(fixture.manager.deviceSerialNumber, isNull);
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.timeout-rejects-late-read',
    () async {
      final blockedRead = Completer<List<int>>();
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadOverride: blockedRead.future,
        serialIdentityReadTimeout: Duration.zero,
      );
      addTearDown(fixture.manager.dispose);
      await expectLater(
        fixture.manager.connectDiscoveredDevice(
          fixture.discovered,
          request: const BleConnectionRequest(),
        ),
        throwsA(
          isA<BleDeviceSessionException>().having(
            (e) => e.reason,
            'reason',
            BleDeviceSessionFailureReason.identityReadFailed,
          ),
        ),
      );
      blockedRead.complete('SERIAL-LATE'.codeUnits);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.device.connected, isFalse);
      expect(fixture.manager.deviceSerialNumber, isNull);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.manual-retry-rejects-changed-serial',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: [
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
          'SERIAL-B'.codeUnits,
        ],
      );
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      await expectLater(
        fixture.manager.connectDiscoveredDevice(
          fixture.discovered,
          request: const BleConnectionRequest(),
        ),
        throwsA(
          isA<BleDeviceSessionException>().having(
            (e) => e.reason,
            'reason',
            BleDeviceSessionFailureReason.identityMismatch,
          ),
        ),
      );
      expect(fixture.device.connected, isFalse);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(await fixture.manager.writeOutput(fixture.output), isFalse);
    },
  );

  test(
    'core.bluetooth.connection.serial-identity.manual-retry-preserves-matching-serial',
    () async {
      final fixture = _fixture(
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: ['SERIAL-A'.codeUnits],
      );
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      final oldSessionId = fixture.manager.connectionSessionId;
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      expect(fixture.manager.deviceSerialNumber, 'SERIAL-A');
      expect(fixture.manager.connectionSessionId, greaterThan(oldSessionId));
      expect(fixture.manager.connectionState, BleConnectionState.ready);
    },
  );

  test(
    'core.bluetooth.connection.profile-output.rejects-without-confirmed-session',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      expect(await fixture.manager.writeOutput(fixture.output), isFalse);
      expect(
        await fixture.manager.writeOutput(fixture.output, isSafetyStop: true),
        isFalse,
      );
    },
  );

  test(
    'core.bluetooth.connection.profile-output.rejects-profile-endpoint-and-stale-session',
    () async {
      final fixture = _fixture(isSessionGenerationActive: (_) => false);
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      final wrongProfile = BleDeviceOutput(
        profileId: 'other',
        signalEndpoints: fixture.profile.signalEndpoints,
        payload: Uint8List.fromList(<int>[1]),
      );
      final wrongEndpoint = BleDeviceOutput(
        profileId: fixture.profile.id,
        signalEndpoints: const BleSignalEndpoints(
          serviceUuid: _serviceUuid,
          writeCharacteristicUuid: '0000F321-0000-1000-8000-00805F9B34FB',
        ),
        payload: Uint8List.fromList(<int>[1]),
      );
      expect(await fixture.manager.writeOutput(wrongProfile), isFalse);
      expect(await fixture.manager.writeOutput(wrongEndpoint), isFalse);
      expect(
        await fixture.manager.writeOutputForSession(
          fixture.output,
          sessionGeneration: 3,
        ),
        isFalse,
      );
      expect(fixture.characteristic.writes, isEmpty);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.disconnect-closes-session-and-rejects-output',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      final states = <BleConnectionState>[];
      final subscription = fixture.manager.connectionStateStream.listen(
        states.add,
      );
      addTearDown(subscription.cancel);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      expect(fixture.manager.hasConnectionIntent, isTrue);
      await fixture.manager.requestDisconnect();

      expect(fixture.manager.hasConnectionIntent, isFalse);
      expect(
        states,
        containsAllInOrder(<BleConnectionState>[
          BleConnectionState.disconnecting,
          BleConnectionState.disconnected,
        ]),
      );
      expect(fixture.manager.activeSession, isNull);
      expect(fixture.manager.isConnected, isFalse);
      expect(await fixture.manager.writeOutput(fixture.output), isFalse);
      expect(fixture.device.disconnectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.disconnect-cancels-telemetry-before-link-close-and-allows-first-reconnect',
    () async {
      final fixture = _fixture(withTelemetry: true);
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      expect(fixture.telemetryCharacteristic?.notify, <bool>[true]);

      await fixture.manager.requestDisconnect();

      expect(
        fixture.events,
        containsAllInOrder(<String>['telemetryNotify:false', 'disconnect']),
      );
      expect(fixture.manager.activeSession, isNull);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );

      expect(fixture.device.connectCalls, 2);
      expect(fixture.manager.connectionState, BleConnectionState.ready);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.optional-telemetry-notify-failure-keeps-ready',
    () async {
      final fixture = _fixture(
        withTelemetry: true,
        telemetryNotifyError: StateError('missing CCCD'),
      );
      addTearDown(fixture.manager.dispose);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      await Future<void>.delayed(Duration.zero);

      expect(fixture.manager.connectionState, BleConnectionState.ready);
      expect(fixture.telemetryCharacteristic?.notify, <bool>[true]);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.registers-and-invalidates-output-router-target',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      final target = fixture.manager.activeOutputTarget;

      expect(target, isNotNull);
      expect(
        fixture.manager.outputRouter.availabilityOf(target!),
        DeviceOutputAvailability.ready,
      );

      await fixture.manager.requestDisconnect();

      expect(
        fixture.manager.outputRouter.availabilityOf(target),
        DeviceOutputAvailability.unavailable,
      );
    },
  );

  test(
    'core.bluetooth.connection.profile-session.link-loss-invalidates-output-router-target',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      final target = fixture.manager.activeOutputTarget!;

      fixture.device.loseLink();
      await Future<void>.delayed(Duration.zero);

      expect(
        fixture.manager.outputRouter.availabilityOf(target),
        DeviceOutputAvailability.unavailable,
      );
    },
  );

  test(
    'core.bluetooth.connection.profile-session.nonrecovering-link-loss-cancels-telemetry-and-ignores-late-notifications',
    () async {
      final fixture = _fixture(withTelemetry: true);
      addTearDown(fixture.manager.dispose);
      final telemetry = <Map<String, dynamic>>[];
      final subscription = fixture.manager.deviceInfoStream.listen(
        telemetry.add,
      );
      addTearDown(subscription.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      fixture.device.loseLink();

      await _waitFor(
        () => fixture.telemetryCharacteristic!.notificationCancels == 1,
      );
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.telemetryCharacteristic!.notify, <bool>[true]);

      fixture.telemetryCharacteristic!.emit(<int>[77]);
      await Future<void>.delayed(Duration.zero);
      expect(telemetry, isEmpty);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.candidate-replacement-cancels-old-telemetry-before-subscribing-new-session',
    () async {
      final fixture = _fixture(withTelemetry: true);
      addTearDown(fixture.manager.dispose);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );

      expect(fixture.telemetryCharacteristic!.notificationCancels, 1);
      expect(
        fixture.events,
        containsAllInOrder(<String>[
          'telemetryNotify:true',
          'telemetryNotify:false',
          'disconnect',
          'telemetryNotify:true',
        ]),
      );
      expect(fixture.manager.connectionSessionId, 2);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.link-loss-cancels-old-telemetry-before-recovery-and-new-session-only-receives-new-notifications',
    () async {
      final fixture = _fixture(withTelemetry: true);
      addTearDown(fixture.manager.dispose);
      final telemetry = <Map<String, dynamic>>[];
      final telemetrySubscription = fixture.manager.deviceInfoStream.listen(
        telemetry.add,
      );
      addTearDown(telemetrySubscription.cancel);
      final recovered = Completer<void>();
      var readyCount = 0;
      final stateSubscription = fixture.manager.connectionStateStream.listen((
        state,
      ) {
        if (state == BleConnectionState.ready && ++readyCount == 2) {
          recovered.complete();
        }
      });
      addTearDown(stateSubscription.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.blockNextConnect();
      fixture.device.loseLink();

      await fixture.device.blockedConnectStarted;
      await _waitFor(
        () => fixture.telemetryCharacteristic!.notificationCancels == 1,
      );
      fixture.telemetryCharacteristic!.emit(<int>[77]);
      await Future<void>.delayed(Duration.zero);
      expect(telemetry, isEmpty);

      fixture.device.releaseBlockedConnect();
      await recovered.future.timeout(const Duration(seconds: 2));
      fixture.telemetryCharacteristic!.emit(<int>[88]);
      await _waitFor(
        () => telemetry.any((value) => value['batteryLevel'] == 88),
      );
      expect(fixture.telemetryCharacteristic!.notificationCancels, 1);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.link-loss-recovers-active-request',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      final recovered = Completer<void>();
      var readyCount = 0;
      final subscription = fixture.manager.connectionStateStream.listen((
        state,
      ) {
        if (state == BleConnectionState.ready && ++readyCount == 2) {
          recovered.complete();
        }
      });
      addTearDown(subscription.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await recovered.future.timeout(const Duration(seconds: 2));
      expect(fixture.manager.hasConnectionIntent, isTrue);
      expect(fixture.manager.connectionSessionId, 2);
      expect(fixture.manager.connectionState, BleConnectionState.ready);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.unbound-recovery-locator-never-starts-private-scan',
    () async {
      final scanSource = _RecoveryScanSource(const <BleScanAdvertisement>[]);
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
        bindRecoveryCandidateLocator: false,
      );
      addTearDown(fixture.manager.dispose);
      final disconnected = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.disconnected &&
            !disconnected.isCompleted) {
          disconnected.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await disconnected.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 0);
      expect(fixture.manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.link-loss-keeps-reconnecting-during-recovery',
    () async {
      final recoveryDelayStarted = Completer<void>();
      final releaseRecovery = Completer<void>();
      final fixture = _fixture(
        recoveryScanSource: _RecoveryScanSource(const <BleScanAdvertisement>[]),
        recoveryDelay: (_) async {
          if (!recoveryDelayStarted.isCompleted) {
            recoveryDelayStarted.complete();
          }
          await releaseRecovery.future;
        },
      );
      addTearDown(fixture.manager.dispose);
      final states = <BleConnectionState>[];
      final subscription = fixture.manager.connectionStateStream.listen(
        states.add,
      );
      addTearDown(subscription.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      states.clear();
      fixture.device.loseLink();

      await recoveryDelayStarted.future.timeout(const Duration(seconds: 2));

      expect(fixture.manager.connectionState, BleConnectionState.reconnecting);
      expect(states, contains(BleConnectionState.reconnecting));
      expect(states, isNot(contains(BleConnectionState.disconnected)));

      releaseRecovery.complete();
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-scans-and-rejects-different-platform-device',
    () async {
      final scanSource = _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: 'different-device',
          name: 'TEST-DEVICE',
          rssi: -42,
        ),
      ]);
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
      );
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 3);
      expect(fixture.device.connectCalls, 1);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-rejects-serial-identity-mismatch',
    () async {
      final scanSource = _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: 'candidate-1',
          name: 'TEST-DEVICE',
          rssi: -42,
        ),
      ]);
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: <List<int>>[
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
          'SERIAL-B'.codeUnits,
        ],
      );
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 3);
      expect(fixture.device.connectCalls, 4);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-restores-matching-serial-identity',
    () async {
      final scanSource = _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: 'candidate-1',
          name: 'TEST-DEVICE',
          rssi: -42,
        ),
      ]);
      final fixture = _fixture(
        recoveryScanSource: scanSource,
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: <List<int>>[
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
        ],
      );
      addTearDown(fixture.manager.dispose);
      final recovered = Completer<void>();
      var readyCount = 0;
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.ready && ++readyCount == 2) {
          recovered.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await recovered.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 1);
      expect(fixture.device.connectCalls, 2);
      expect(fixture.manager.connectionSessionId, 2);
      expect(fixture.manager.connectionState, BleConnectionState.ready);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-rejects-empty-serial-identity',
    () async {
      final scanSource = _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: 'candidate-1',
          name: 'TEST-DEVICE',
          rssi: -42,
        ),
      ]);
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: <List<int>>[
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
          <int>[],
        ],
      );
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));

      expect(fixture.device.connectCalls, 4);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-rejects-unreadable-serial-identity',
    () async {
      final scanSource = _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: 'candidate-1',
          name: 'TEST-DEVICE',
          rssi: -42,
        ),
      ]);
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
        recoveryIdentityStrategy: BleRecoveryIdentityStrategy.serialNumber,
        serialReadValues: <List<int>>[
          'SERIAL-A'.codeUnits,
          'SERIAL-A'.codeUnits,
        ],
        serialReadErrorNumbers: const <int>{3, 4, 5},
      );
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 3);
      expect(fixture.device.connectCalls, 4);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-scan-error-never-connects-cached-device',
    () async {
      final scanSource = _RecoveryScanSource(
        const <BleScanAdvertisement>[],
        error: StateError('scan failed'),
      );
      final fixture = _fixture(
        recoveryDelay: (_) async {},
        recoveryScanSource: scanSource,
      );
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));

      expect(scanSource.scanCalls, 3);
      expect(fixture.device.connectCalls, 1);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.manual-retry-supersedes-inflight-link-loss-recovery',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      var readyCount = 0;
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.ready) readyCount++;
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.blockNextConnect();
      fixture.device.loseLink();
      await fixture.device.blockedConnectStarted;

      final manualRetry = fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.releaseBlockedConnect();
      await manualRetry;
      await Future<void>.delayed(Duration.zero);

      expect(fixture.device.connectCalls, 3);
      expect(fixture.manager.connectionSessionId, 2);
      expect(fixture.manager.connectionState, BleConnectionState.ready);
      expect(readyCount, 2);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.none-policy-does-not-recover-link-loss',
    () async {
      final fixture = _fixture();
      addTearDown(fixture.manager.dispose);
      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );

      fixture.device.loseLink();
      await Future<void>.delayed(Duration.zero);

      expect(fixture.manager.hasConnectionIntent, isFalse);
      expect(fixture.device.connectCalls, 1);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.recovery-exhaustion-revokes-intent-and-publishes-terminal-state',
    () async {
      final fixture = _fixture(recoveryDelay: (_) async {});
      addTearDown(fixture.manager.dispose);
      final degraded = Completer<void>();
      final states = fixture.manager.connectionStateStream.listen((state) {
        if (state == BleConnectionState.degraded && !degraded.isCompleted) {
          degraded.complete();
        }
      });
      addTearDown(states.cancel);

      await fixture.manager.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      fixture.device.failNextConnects(3);
      fixture.device.loseLink();

      await degraded.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);

      expect(fixture.device.connectCalls, 4);
      expect(fixture.manager.hasConnectionIntent, isFalse);
      expect(fixture.manager.activeSession, isNull);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);
    },
  );
}

_Fixture _fixture({
  bool Function(int generation)? isSessionGenerationActive,
  bool withTelemetry = false,
  Object? telemetryNotifyError,
  Future<void> Function(int attempt)? recoveryDelay,
  BleScanSource? recoveryScanSource,
  bool bindRecoveryCandidateLocator = true,
  BleRecoveryIdentityStrategy recoveryIdentityStrategy =
      BleRecoveryIdentityStrategy.platformDeviceId,
  List<List<int>> serialReadValues = const <List<int>>[],
  Set<int> serialReadErrorNumbers = const <int>{},
  Future<List<int>>? serialReadOverride,
  Duration serialIdentityReadTimeout = const Duration(seconds: 10),
}) {
  final events = <String>[];
  final telemetry =
      withTelemetry
          ? _Characteristic(
            _telemetryCharacteristicUuid,
            properties: const BlePlatformCharacteristicProperties(
              writeWithoutResponse: false,
              read: true,
              notify: true,
            ),
            onNotify: (enabled) => events.add('telemetryNotify:$enabled'),
            notifyError: telemetryNotifyError,
          )
          : null;
  final profile = ConfiguredBleDeviceProfile(
    configuration: BleDeviceProfileConfig(
      id: 'test.output.profile',
      modelName: 'Output test profile',
      recoveryIdentityStrategy: recoveryIdentityStrategy,
      signalEndpoints: const BleSignalEndpoints(
        serviceUuid: _serviceUuid,
        writeCharacteristicUuid: _characteristicUuid,
      ),
      characteristics: <BleCharacteristicRole, BleCharacteristicDefinition>{
        if (telemetry != null)
          BleCharacteristicRole.batteryLevel: BleCharacteristicDefinition(
            serviceUuid: _serviceUuid,
            characteristicUuid: _telemetryCharacteristicUuid,
            access: const <BleGattAccess>{
              BleGattAccess.read,
              BleGattAccess.notify,
            },
          ),
        if (recoveryIdentityStrategy ==
            BleRecoveryIdentityStrategy.serialNumber)
          BleCharacteristicRole.serialNumber: BleCharacteristicDefinition(
            serviceUuid: _serviceUuid,
            characteristicUuid: '00002A25-0000-1000-8000-00805F9B34FB',
            access: const <BleGattAccess>{BleGattAccess.read},
            required: true,
          ),
      },
      matchRule: BleDeviceMatchRule(deviceNames: const <String>['TEST-DEVICE']),
    ),
    signalFrameEncoder: const _Encoder(),
  );
  final characteristic = _Characteristic(_characteristicUuid);
  final serialCharacteristic =
      recoveryIdentityStrategy == BleRecoveryIdentityStrategy.serialNumber
          ? _Characteristic(
            '00002A25-0000-1000-8000-00805F9B34FB',
            properties: const BlePlatformCharacteristicProperties(
              writeWithoutResponse: false,
              read: true,
              notify: false,
            ),
            readValues: serialReadValues,
            readErrorNumbers: serialReadErrorNumbers,
            readOverride: serialReadOverride,
          )
          : null;
  final device = _Device(<BlePlatformService>[
    _Service(_serviceUuid, <BlePlatformCharacteristic>[
      characteristic,
      if (serialCharacteristic != null) serialCharacteristic,
      if (telemetry != null) telemetry,
    ]),
  ], events: events);
  const info = BleDevice(id: 'candidate-1', name: 'TEST-DEVICE', rssi: -42);
  final scanSource =
      recoveryScanSource ??
      _RecoveryScanSource(<BleScanAdvertisement>[
        BleScanAdvertisement(
          deviceId: info.id,
          name: info.name,
          rssi: info.rssi,
        ),
      ]);
  final manager = BleConnectionManager(
    platform: _Adapter(device),
    profiles: <BleDeviceProfile>[profile],
    isSessionGenerationActive: isSessionGenerationActive,
    recoveryDelay: recoveryDelay,
    serialIdentityReadTimeout: serialIdentityReadTimeout,
    recoveryCandidateLocator:
        bindRecoveryCandidateLocator
            ? (expected) async {
              try {
                await for (final advertisement in scanSource.scan(
                  const BleScanRequest(),
                )) {
                  if (advertisement.deviceId != expected.device.id) continue;
                  return BleDiscoveredDevice(
                    device: BleDevice(
                      id: advertisement.deviceId,
                      name: advertisement.name,
                      rssi: advertisement.rssi,
                    ),
                    advertisement: advertisement,
                    candidateProfiles: <BleDeviceProfile>[profile],
                  );
                }
              } catch (_) {
                // This fixture models a Registry locator that reports no
                // candidate when its shared Discovery task fails.
              }
              return null;
            }
            : null,
  );
  return _Fixture(
    manager,
    profile,
    device,
    characteristic,
    telemetry,
    events,
    BleDiscoveredDevice(
      device: info,
      advertisement: BleScanAdvertisement(
        deviceId: 'candidate-1',
        name: 'TEST-DEVICE',
        rssi: -42,
      ),
      candidateProfiles: <BleDeviceProfile>[profile],
    ),
    BleDeviceOutput(
      profileId: profile.id,
      signalEndpoints: profile.signalEndpoints,
      payload: Uint8List.fromList(<int>[3, 4, 0, 200, 0]),
    ),
  );
}

class _Fixture {
  const _Fixture(
    this.manager,
    this.profile,
    this.device,
    this.characteristic,
    this.telemetryCharacteristic,
    this.events,
    this.discovered,
    this.output,
  );
  final BleConnectionManager manager;
  final BleDeviceProfile profile;
  final _Device device;
  final _Characteristic characteristic;
  final _Characteristic? telemetryCharacteristic;
  final List<String> events;
  final BleDiscoveredDevice discovered;
  final BleDeviceOutput output;
}

class _Encoder implements BleSignalFrameEncoder {
  const _Encoder();
  @override
  Uint8List encode(DeviceSignal signal) =>
      Uint8List.fromList(<int>[0, 0, 0, 200, 0]);
}

class _RecoveryScanSource implements BleScanSource {
  _RecoveryScanSource(this._advertisements, {this.error});

  final List<BleScanAdvertisement> _advertisements;
  final Object? error;
  var scanCalls = 0;
  var stopCalls = 0;

  @override
  Stream<BleScanAdvertisement> scan(BleScanRequest request) async* {
    scanCalls++;
    if (error != null) throw error!;
    yield* Stream<BleScanAdvertisement>.fromIterable(_advertisements);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _Adapter implements BlePlatformAdapter {
  const _Adapter(this.device);
  final _Device device;
  @override
  Future<bool> get isSupported async => true;
  @override
  Stream<BluetoothAdapterState> get adapterState => const Stream.empty();
  @override
  Stream<List<ScanResult>> get scanResults => const Stream.empty();
  @override
  Stream<bool> get isScanning => const Stream.empty();
  @override
  bool get isScanningNow => false;
  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) async {}
  @override
  Future<void> stopScan() async {}
  @override
  BlePlatformDevice deviceFromId(String id) => device;
}

class _Device implements BlePlatformDevice {
  _Device(this.services, {required this.events});
  final List<BlePlatformService> services;
  final List<String> events;
  final _states = StreamController<bool>.broadcast();
  var connected = false;
  var connectCalls = 0;
  var disconnectCalls = 0;
  var _remainingConnectFailures = 0;
  Completer<void>? _connectBlocker;
  Completer<void>? _blockedConnectStarted;
  @override
  bool get isConnected => connected;
  @override
  Stream<bool> get connectionState => _states.stream;
  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) async {
    connectCalls++;
    final blocker = _connectBlocker;
    if (blocker != null) {
      _blockedConnectStarted?.complete();
      await blocker.future;
      if (identical(_connectBlocker, blocker)) {
        _connectBlocker = null;
      }
    }
    if (_remainingConnectFailures > 0) {
      _remainingConnectFailures--;
      throw StateError('connect failed');
    }
    connected = true;
    _states.add(true);
  }

  void blockNextConnect() {
    _connectBlocker = Completer<void>();
    _blockedConnectStarted = Completer<void>();
  }

  Future<void> get blockedConnectStarted =>
      (_blockedConnectStarted ??= Completer<void>()).future;

  void releaseBlockedConnect() {
    _connectBlocker?.complete();
  }

  void failNextConnects(int count) {
    _remainingConnectFailures = count;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    events.add('disconnect');
    connected = false;
    _states.add(false);
  }

  void loseLink() {
    connected = false;
    _states.add(false);
  }

  @override
  Future<List<BlePlatformService>> discoverServices() async => services;
}

class _Service implements BlePlatformService {
  const _Service(this.uuid, this.characteristics);
  @override
  final String uuid;
  @override
  final List<BlePlatformCharacteristic> characteristics;
}

class _Characteristic implements BlePlatformCharacteristic {
  _Characteristic(
    this.uuid, {
    this.properties = _signalProperties,
    this.onNotify,
    this.notifyError,
    List<List<int>> readValues = const <List<int>>[],
    Set<int> readErrorNumbers = const <int>{},
    this.readOverride,
  }) : _readValues = readValues.map(List<int>.from).toList(),
       _readErrorNumbers = Set<int>.from(readErrorNumbers) {
    _notifications = StreamController<List<int>>.broadcast(
      onCancel: () => notificationCancels++,
    );
  }
  @override
  final String uuid;
  final writes = <List<int>>[];
  final notify = <bool>[];
  late final StreamController<List<int>> _notifications;
  final void Function(bool enabled)? onNotify;
  final Object? notifyError;
  final List<List<int>> _readValues;
  final Set<int> _readErrorNumbers;
  final Future<List<int>>? readOverride;
  var notificationCancels = 0;
  var _readIndex = 0;
  @override
  final BlePlatformCharacteristicProperties properties;
  @override
  Stream<List<int>> get lastValueStream => _notifications.stream;

  void emit(List<int> value) => _notifications.add(List<int>.from(value));
  @override
  Future<List<int>> read() async {
    final readNumber = ++_readIndex;
    if (readOverride != null) return readOverride!;
    if (_readErrorNumbers.contains(readNumber)) {
      throw StateError('characteristic read failed');
    }
    if (_readValues.isEmpty) return <int>[];
    final index =
        readNumber <= _readValues.length
            ? readNumber - 1
            : _readValues.length - 1;
    return List<int>.from(_readValues[index]);
  }

  @override
  Future<void> setNotifyValue(bool enabled) async {
    notify.add(enabled);
    onNotify?.call(enabled);
    if (enabled && notifyError != null) throw notifyError!;
  }

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(List<int>.from(value));
  }
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue, reason: 'condition did not become true');
}
