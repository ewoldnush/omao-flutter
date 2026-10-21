import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  test(
    'rejects-a-normal-write-for-an-invalidated-session-generation',
    () async {
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
        isSessionGenerationActive: (_) => false,
      );
      addTearDown(manager.dispose);

      final written = await manager.writePayloadForSession(
        Uint8List.fromList([1, 2, 3]),
        sessionGeneration: 7,
      );

      expect(written, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.write-payload.rejects-without-ready-path',
    () async {
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
      );
      addTearDown(manager.dispose);

      final written = await manager.writePayload(Uint8List.fromList([1, 2, 3]));

      expect(written, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.unconfirmed-output.rejects-normal-and-safety',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic();
      final manager = await _readyManager(characteristic);
      addTearDown(manager.dispose);
      final profile = manager.activeProfile!;

      final normalWritten = await manager.writeOutput(
        BleDeviceOutput(
          profileId: profile.id,
          signalEndpoints: profile.signalEndpoints,
          payload: Uint8List.fromList(<int>[3, 4]),
        ),
      );
      final safetyWritten = await manager.writeOutput(
        BleDeviceOutput(
          profileId: profile.id,
          signalEndpoints: profile.signalEndpoints,
          payload: Uint8List.fromList(<int>[0, 0, 0, 200, 0]),
        ),
        isSafetyStop: true,
      );

      expect(manager.activeSession, isNull);
      expect(normalWritten, isFalse);
      expect(safetyWritten, isFalse);
      expect(characteristic.writes, isEmpty);
    },
  );

  test(
    'core.bluetooth.migration.arbitrator-profile-sender-manager-writes-confirmed-session',
    () async {
      final fixture = _profileConnectionFixture();
      final manager = fixture.manager;
      await manager.connectDiscoveredDevice(fixture.discovered);
      final sender = BleSignalSender.forProfile(
        manager,
        manager.activeProfile!,
      );
      final arbitrator = BleSignalArbitrator(sender, manager);
      addTearDown(arbitrator.dispose);
      addTearDown(manager.dispose);

      arbitrator.activateSessionOutput();
      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(
          swing: 31,
          vibration: 72,
          durationMs: 0x1234,
          delayMs: 42,
          source: SignalSource.preset,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(fixture.characteristic!.writes.last, <int>[
        31,
        72,
        0x12,
        0x34,
        42,
      ]);
    },
  );

  test(
    'core.bluetooth.migration.profile-output-respects-session-generation',
    () async {
      final fixture = _profileConnectionFixture(
        isSessionGenerationActive: (_) => false,
      );
      final manager = fixture.manager;
      await manager.connectDiscoveredDevice(fixture.discovered);
      final sender = BleSignalSender.forProfile(
        manager,
        manager.activeProfile!,
      );
      addTearDown(sender.stop);
      addTearDown(manager.dispose);

      sender.activateSessionOutput(sessionGeneration: 88);
      sender.updateSignal(
        const BleSignal(swing: 31, vibration: 72, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(fixture.characteristic!.writes, isEmpty);
    },
  );

  test(
    'core.bluetooth.connection.confirmed-output.safety-stop-requires-matched-endpoint',
    () async {
      final fixture = _profileConnectionFixture();
      final manager = fixture.manager;
      addTearDown(manager.dispose);
      await manager.connectDiscoveredDevice(fixture.discovered);

      final rejected = await manager.writeOutput(
        BleDeviceOutput(
          profileId: manager.activeProfile!.id,
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: '0000F004-0000-1000-8000-00805F9B34FB',
            writeCharacteristicUuid: '0000F321-0000-1000-8000-00805F9B34FB',
          ),
          payload: Uint8List.fromList(<int>[0, 0, 0, 200, 0]),
        ),
        isSafetyStop: true,
      );
      final written = await manager.writeOutput(
        BleDeviceOutput(
          profileId: manager.activeProfile!.id,
          signalEndpoints: manager.activeProfile!.signalEndpoints,
          payload: Uint8List.fromList(<int>[0, 0, 0, 200, 0]),
        ),
        isSafetyStop: true,
      );

      expect(rejected, isFalse);
      expect(written, isTrue);
      expect(fixture.characteristic!.writes, <List<int>>[
        <int>[0, 0, 0, 200, 0],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.profile-session-confirms-and-routes-output',
    () async {
      const serviceUuid = '0000F004-0000-1000-8000-00805F9B34FB';
      const characteristicUuid = '0000F320-0000-1000-8000-00805F9B34FB';
      final profile = _ConfiguredProfile(
        BleDeviceProfileConfig(
          id: 'test.profile',
          modelName: 'Test Profile',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: serviceUuid,
            writeCharacteristicUuid: characteristicUuid,
          ),
          matchRule: BleDeviceMatchRule(deviceNames: const ['TEST-DEVICE']),
        ),
      );
      final characteristic = _FakeBlePlatformCharacteristic(
        uuid: characteristicUuid,
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: true,
          read: false,
          notify: false,
        ),
      );
      final device = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(serviceUuid, <BlePlatformCharacteristic>[
            characteristic,
          ]),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
      );
      addTearDown(manager.dispose);
      final discovered = BleDiscoveredDevice(
        device: const BleDevice(
          id: 'profile-device',
          name: 'TEST-DEVICE',
          rssi: -45,
        ),
        advertisement: BleScanAdvertisement(
          deviceId: 'profile-device',
          name: 'TEST-DEVICE',
          rssi: -45,
        ),
        candidateProfiles: <BleDeviceProfile>[profile],
      );

      final premature = await manager.writeOutput(
        BleDeviceOutput(
          profileId: profile.id,
          signalEndpoints: profile.signalEndpoints,
          payload: Uint8List.fromList(<int>[0]),
        ),
      );
      final confirmed = await manager.connectDiscoveredDevice(discovered);
      final wrongProfile = await manager.writeOutput(
        BleDeviceOutput(
          profileId: 'another.profile',
          signalEndpoints: profile.signalEndpoints,
          payload: Uint8List.fromList(<int>[8]),
        ),
      );
      final rejected = await manager.writeOutput(
        BleDeviceOutput(
          profileId: profile.id,
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: serviceUuid,
            writeCharacteristicUuid: '0000F321-0000-1000-8000-00805F9B34FB',
          ),
          payload: Uint8List.fromList(<int>[9]),
        ),
      );
      final written = await manager.writeOutput(
        BleDeviceOutput(
          profileId: profile.id,
          signalEndpoints: profile.signalEndpoints,
          payload: Uint8List.fromList(<int>[1, 2, 3]),
        ),
      );

      expect(confirmed, same(profile));
      expect(manager.activeSession?.confirmedProfile, same(profile));
      expect(manager.connectionState, BleConnectionState.ready);
      expect(premature, isFalse);
      expect(wrongProfile, isFalse);
      expect(rejected, isFalse);
      expect(written, isTrue);
      expect(characteristic.writes, <List<int>>[
        <int>[1, 2, 3],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.link-loss-clears-ready-output-path',
    () async {
      final fixture = _profileConnectionFixture();
      final manager = fixture.manager;
      addTearDown(manager.dispose);

      await manager.connectDiscoveredDevice(fixture.discovered);
      fixture.device.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      final written = await manager.writeOutput(fixture.output);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.activeProfile, isNull);
      expect(written, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.disconnect-closes-session-and-rejects-output',
    () async {
      final fixture = _profileConnectionFixture();
      final manager = fixture.manager;
      addTearDown(manager.dispose);

      await manager.connectDiscoveredDevice(fixture.discovered);
      await manager.requestDisconnect();

      expect(manager.activeSession, isNull);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.device.disconnectCalls, 1);
      expect(await manager.writeOutput(fixture.output), isFalse);
    },
  );

  test(
    'core.bluetooth.connection.profile-session.incompatible-device-cleans-manager-state',
    () async {
      final fixture = _incompatibleProfileConnectionFixture();
      final manager = fixture.manager;
      addTearDown(manager.dispose);

      await expectLater(
        manager.connectDiscoveredDevice(fixture.discovered),
        throwsA(isA<Object>()),
      );

      expect(manager.activeSession, isNull);
      expect(manager.activeProfile, isNull);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(fixture.device.disconnectCalls, 1);
      expect(await manager.writeOutput(fixture.output), isFalse);
    },
  );

  test(
    'core.bluetooth.connection.signal-recovery.requires-user-intent',
    () async {
      final device = _readyDevice(_FakeBlePlatformCharacteristic());
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
      );
      addTearDown(manager.dispose);

      expect(await manager.ensureReadyForSignals(), isFalse);
      expect(manager.hasConnectionIntent, isFalse);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(device.connectCalls, 0);
    },
  );

  test('core.bluetooth.connection.coalesces-same-device-requests', () async {
    final device = _readyDevice(_FakeBlePlatformCharacteristic());
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(device),
    );
    addTearDown(manager.dispose);
    const target = BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42);

    final first = manager.requestConnect(target);
    final second = manager.requestConnect(target);

    expect(identical(first, second), isTrue);
    await Future.wait([first, second]);
    expect(device.connectCalls, 1);
    expect(manager.connectionState, BleConnectionState.ready);
  });

  test(
    'core.bluetooth.connection.platform-options.preserve-connect-scan-write',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic(
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: true,
          read: false,
          notify: false,
        ),
      );
      final device = _readyDevice(characteristic);
      final adapter = _FakeBlePlatformAdapter(device);
      final manager = BleConnectionManager(platform: adapter);
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );
      expect(device.lastAutoConnect, isFalse);
      expect(device.lastConnectTimeout, const Duration(seconds: 15));

      expect(await manager.writePayload(Uint8List.fromList([10])), isTrue);
      expect(characteristic.lastWithoutResponse, isTrue);
    },
  );

  test(
    'core.bluetooth.connection.normal-write.drops-while-busy-safety-queues',
    () async {
      final firstWriteGate = Completer<void>();
      final characteristic = _FakeBlePlatformCharacteristic(
        writeGates: Queue<Completer<void>>()..add(firstWriteGate),
      );
      final manager = await _readyManager(characteristic);
      addTearDown(manager.dispose);

      final first = manager.writePayload(Uint8List.fromList([10]));
      await Future<void>.delayed(Duration.zero);
      expect(characteristic.writes, [
        <int>[10],
      ]);

      final busyNormal = await manager.writePayload(Uint8List.fromList([20]));
      final safetyStop = manager.writePayload(
        Uint8List.fromList([0]),
        isSafetyStop: true,
      );
      expect(busyNormal, isFalse);
      expect(characteristic.writes, [
        <int>[10],
      ]);

      firstWriteGate.complete();
      expect(await first, isTrue);
      expect(await safetyStop, isTrue);
      expect(characteristic.writes, [
        <int>[10],
        <int>[0],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.disconnect.cancels-queued-safety-stop',
    () async {
      final firstWriteGate = Completer<void>();
      final characteristic = _FakeBlePlatformCharacteristic(
        writeGates: Queue<Completer<void>>()..add(firstWriteGate),
      );
      final manager = await _readyManager(characteristic);
      addTearDown(manager.dispose);

      final activeWrite = manager.writePayload(Uint8List.fromList([10]));
      await Future<void>.delayed(Duration.zero);
      final queuedSafetyStop = manager.writePayload(
        Uint8List.fromList([0]),
        isSafetyStop: true,
      );

      await manager.requestDisconnect();
      expect(await queuedSafetyStop, isFalse);
      expect(characteristic.writes, [
        <int>[10],
      ]);

      firstWriteGate.complete();
      expect(await activeWrite, isFalse);
    },
  );

  test('core.bluetooth.connection.discovery-failure.cleans-session', () async {
    final device = _FakeBlePlatformDevice();
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(device),
    );
    addTearDown(manager.dispose);

    await expectLater(
      manager.requestConnect(
        const BleDevice(id: 'missing-write', name: 'OMAO fake', rssi: -42),
      ),
      throwsA(isA<StateError>()),
    );

    expect(device.disconnectCalls, 1);
    expect(manager.connectionState, BleConnectionState.disconnected);
    expect(manager.connectedDevice, isNull);
    expect(manager.isConnected, isFalse);
  });

  test(
    'core.bluetooth.connection.stale-disconnect.preserves-new-ready-session',
    () async {
      final firstCharacteristic = _FakeBlePlatformCharacteristic();
      final firstDevice = _readyDevice(firstCharacteristic);
      final secondCharacteristic = _FakeBlePlatformCharacteristic();
      final secondDevice = _readyDevice(secondCharacteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(
          firstDevice,
          devices: <String, _FakeBlePlatformDevice>{
            'first': firstDevice,
            'second': secondDevice,
          },
        ),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'first', name: 'OMAO first', rssi: -42),
      );
      await manager.requestConnect(
        const BleDevice(id: 'second', name: 'OMAO second', rssi: -43),
      );
      firstDevice.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.connectedDevice?.id, 'second');
      expect(await manager.writePayload(Uint8List.fromList([99])), isTrue);
      expect(firstCharacteristic.writes, isEmpty);
      expect(secondCharacteristic.writes, [
        <int>[99],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.user-disconnect.blocks-stale-reconnect',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic();
      final device = _readyDevice(characteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );
      await manager.requestDisconnect();
      device.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      expect(manager.hasConnectionIntent, isFalse);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(device.connectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.user-disconnect-cancels-inflight-recovery',
    () async {
      final device = _readyDevice(_FakeBlePlatformCharacteristic());
      final recoveryStarted = Completer<void>();
      final releaseRecovery = Completer<void>();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) {
          recoveryStarted.complete();
          return releaseRecovery.future;
        },
      );
      addTearDown(manager.dispose);
      const target = BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42);
      await manager.requestConnect(target);

      // Simulate the platform link-loss path: it starts authorized recovery,
      // then the user explicitly cancels their connection intent before the
      // recovery may invoke native connect again.
      device.emitConnectionState(false);
      await recoveryStarted.future;
      final recovery = manager.ensureReadyForSignals();
      final disconnect = manager.requestDisconnect();
      releaseRecovery.complete();

      expect(await recovery, isFalse);
      await disconnect;
      expect(manager.hasConnectionIntent, isFalse);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(device.connectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.write-failure.rediscovers-signal-path',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic(
        writeErrors:
            Queue<Object>()..addAll(<Object>[
              StateError('one'),
              StateError('two'),
              StateError('three'),
            ]),
      );
      final device = _readyDevice(characteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) async {},
      );
      addTearDown(manager.dispose);
      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );

      for (var index = 0; index < 3; index++) {
        expect(
          await manager.writePayload(Uint8List.fromList([index + 1])),
          isFalse,
        );
      }
      await Future<void>.delayed(Duration.zero);

      expect(device.discoverServicesCalls, 2);
      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.isConnected, isTrue);
    },
  );

  test(
    'core.bluetooth.connection.recovery.respects-user-intent-limit',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic(
        writeErrors:
            Queue<Object>()..addAll(
              List<Object>.generate(
                12,
                (index) => StateError('failure $index'),
              ),
            ),
      );
      final device = _readyDevice(characteristic);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) async {},
      );
      addTearDown(manager.dispose);
      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );

      for (var cycle = 0; cycle < 4; cycle++) {
        for (var write = 0; write < 3; write++) {
          expect(
            await manager.writePayload(Uint8List.fromList([cycle, write])),
            isFalse,
          );
        }
        await Future<void>.delayed(Duration.zero);
      }

      expect(manager.hasConnectionIntent, isFalse);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(device.disconnectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.discovery.projects-feature-candidates',
    () async {
      final source = _FakeDiscoveryScanSource();
      final profile = _ConfiguredProfile(
        BleDeviceProfileConfig(
          id: 'test.discovery.profile',
          modelName: 'Discovery profile',
          signalEndpoints: const BleSignalEndpoints(
            serviceUuid: 'service',
            writeCharacteristicUuid: 'write',
          ),
          matchRule: BleDeviceMatchRule(deviceNames: const ['TEST-DEVICE']),
        ),
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);

      final snapshots =
          manager.discoverDevices(const BleScanRequest()).take(1).toList();
      await Future<void>.delayed(Duration.zero);
      source.add(
        BleScanAdvertisement(
          deviceId: 'candidate-device',
          name: 'TEST-DEVICE',
          rssi: -32,
        ),
      );

      final candidate = (await snapshots).single.single;

      expect(candidate.device.id, 'candidate-device');
      expect(candidate.device.name, 'TEST-DEVICE');
      expect(candidate.device.rssi, -32);
      // One stop clears a possible previous scan; a second one runs when the
      // consumer completes after receiving its first snapshot.
      expect(source.stopCalls, 2);
    },
  );

  test('core.bluetooth.connection.discovery.clears-prior-candidates', () async {
    final source = _FakeDiscoveryScanSource();
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
      profiles: <BleDeviceProfile>[_discoveryProfile],
      scanSource: source,
    );
    addTearDown(manager.dispose);
    addTearDown(source.close);

    final firstScan =
        manager.discoverDevices(const BleScanRequest()).take(1).toList();
    await Future<void>.delayed(Duration.zero);
    source.add(
      BleScanAdvertisement(
        deviceId: 'first-device',
        name: 'TEST-DEVICE',
        rssi: -40,
      ),
    );
    expect((await firstScan).single.single.device.id, 'first-device');

    final secondScan =
        manager.discoverDevices(const BleScanRequest()).take(1).toList();
    await Future<void>.delayed(Duration.zero);
    source.add(
      BleScanAdvertisement(
        deviceId: 'second-device',
        name: 'TEST-DEVICE',
        rssi: -24,
      ),
    );

    final candidates = (await secondScan).single;
    expect(candidates.map((candidate) => candidate.device.id), <String>[
      'second-device',
    ]);
  });

  test('core.bluetooth.connection.discovery.stop-delegates', () async {
    final source = _FakeDiscoveryScanSource(stopClosesActiveScan: true);
    final manager = BleConnectionManager(
      platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
      profiles: <BleDeviceProfile>[_discoveryProfile],
      scanSource: source,
    );
    addTearDown(manager.dispose);
    addTearDown(source.close);

    final completed = manager.discoverDevices(const BleScanRequest()).drain();
    await Future<void>.delayed(Duration.zero);

    expect(source.scanCalls, 1);
    expect(source.stopCalls, 1);

    await manager.stopDiscovery();
    await completed;

    // The explicit stop delegates once; the discovery generator then runs
    // its own finalizer after the source closes.
    expect(source.stopCalls, 3);
  });

  test(
    'core.bluetooth.connection.discovery.propagates-errors-and-cleans',
    () async {
      final source = _FakeDiscoveryScanSource();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
        profiles: <BleDeviceProfile>[_discoveryProfile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);

      final completed =
          manager.discoverDevices(const BleScanRequest()).toList();
      await Future<void>.delayed(Duration.zero);
      final error = StateError('scan failed');
      source.addError(error);

      await expectLater(completed, throwsA(same(error)));
      expect(source.stopCalls, 2);
    },
  );

  test(
    'core.bluetooth.connection.discovery.dispose-releases-active-scan',
    () async {
      final source = _FakeDiscoveryScanSource(stopClosesActiveScan: true);
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(_FakeBlePlatformDevice()),
        profiles: <BleDeviceProfile>[_discoveryProfile],
        scanSource: source,
      );
      addTearDown(source.close);

      final completed = manager.discoverDevices(const BleScanRequest()).drain();
      await Future<void>.delayed(Duration.zero);

      manager.dispose();
      await completed;

      // One stop clears a possible previous scan; dispose stops the active
      // source and the discovery finalizer completes its resource cleanup.
      expect(source.stopCalls, 3);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.rejects-unavailable-candidate',
    () async {
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
      );
      addTearDown(manager.dispose);
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'missing', name: 'TEST-CANDIDATE', rssi: -1),
      );

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.candidateUnavailable,
      );
      expect(device.connectCalls, 0);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.confirms-profile-and-returns-session',
    () async {
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile();
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionSucceeded>());
      final success = result as BleConnectionSucceeded;
      expect(success.candidate, same(candidate));
      expect(success.device.id, candidate.device.id);
      expect(success.sessionId, greaterThan(0));
      expect(manager.connectionSessionId, success.sessionId);
      expect(manager.activeProfile, same(profile));
      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.hasConnectionIntent, isTrue);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.none-policy-does-not-recover-link-loss',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[],
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(candidate, const BleConnectionRequest()),
        isA<BleConnectionSucceeded>(),
      );
      device.emitConnectionState(false);
      await Future<void>.delayed(Duration.zero);

      expect(device.connectCalls, 1);
      expect(manager.connectionState, BleConnectionState.disconnected);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.while-active-recovers-link-loss-with-confirmed-session',
    () async {
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile();
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[],
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        ),
        isA<BleConnectionSucceeded>(),
      );
      final firstSessionId = manager.connectionSessionId;
      device.emitConnectionState(false);
      await _waitFor(
        () =>
            manager.connectionState == BleConnectionState.ready &&
            manager.connectionSessionId > firstSessionId,
      );

      expect(device.connectCalls, 2);
      expect(manager.activeProfile, same(profile));
      expect(manager.connectionSessionId, greaterThan(firstSessionId));
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.user-disconnect-cancels-profile-recovery',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice();
      final retryWaitStarted = Completer<void>();
      final releaseRetryWait = Completer<void>();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) {
          retryWaitStarted.complete();
          return releaseRetryWait.future;
        },
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        ),
        isA<BleConnectionSucceeded>(),
      );
      device.connectError = StateError('recovery link failed');
      device.emitConnectionState(false);
      await retryWaitStarted.future;

      await manager.requestDisconnect();
      releaseRetryWait.complete();
      await Future<void>.delayed(Duration.zero);

      expect(device.connectCalls, 2);
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.recovery-exhaustion-keeps-output-unavailable',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[],
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        ),
        isA<BleConnectionSucceeded>(),
      );
      device.connectError = StateError('recovery link failed');
      device.emitConnectionState(false);
      await _waitFor(() => device.connectCalls == 2);

      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.activeSession, isNull);
      expect(manager.activeProfile, isNull);
      expect(manager.isConnected, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.replacement-cancels-stale-profile-recovery',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice();
      final retryWaitStarted = Completer<void>();
      final releaseRetryWait = Completer<void>();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) {
          retryWaitStarted.complete();
          return releaseRetryWait.future;
        },
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        ),
        isA<BleConnectionSucceeded>(),
      );
      device.connectError = StateError('first recovery attempt fails');
      device.emitConnectionState(false);
      await retryWaitStarted.future;

      device.connectError = null;
      expect(
        await manager.connectCandidate(candidate, const BleConnectionRequest()),
        isA<BleConnectionSucceeded>(),
      );
      releaseRetryWait.complete();
      await Future<void>.delayed(Duration.zero);

      expect(device.connectCalls, 3);
      expect(manager.connectionState, BleConnectionState.ready);
      expect(manager.hasConnectionIntent, isTrue);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.dispose-cancels-profile-recovery',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice();
      final retryWaitStarted = Completer<void>();
      final releaseRetryWait = Completer<void>();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) {
          retryWaitStarted.complete();
          return releaseRetryWait.future;
        },
      );
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      expect(
        await manager.connectCandidate(
          candidate,
          const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        ),
        isA<BleConnectionSucceeded>(),
      );
      device.connectError = StateError('first recovery attempt fails');
      device.emitConnectionState(false);
      await retryWaitStarted.future;

      manager.dispose();
      releaseRetryWait.complete();
      await Future<void>.delayed(Duration.zero);

      expect(device.connectCalls, 2);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.cancellation-returns-cancelled',
    () async {
      final source = _FakeDiscoveryScanSource();
      final discoveryGate = Completer<List<BlePlatformService>>();
      final device = _FakeBlePlatformDevice(
        discoverServicesFuture: discoveryGate.future,
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final connection = manager.connectCandidate(
        candidate,
        const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      await _waitFor(() => device.connectCalls == 1);
      final disconnect = manager.requestDisconnect();
      discoveryGate.complete(<BlePlatformService>[
        _FakeBlePlatformService('signal-service', <BlePlatformCharacteristic>[
          _FakeBlePlatformCharacteristic(
            uuid: 'signal-write',
            properties: const BlePlatformCharacteristicProperties(
              read: false,
              writeWithoutResponse: true,
              notify: false,
            ),
          ),
        ]),
      ]);

      final result = await connection;
      await disconnect;

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.cancelled,
      );
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.activeSession, isNull);
      expect(manager.hasConnectionIntent, isFalse);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-operation-failure',
    () async {
      final source = _FakeDiscoveryScanSource();
      final device = _candidateDevice(
        connectionStateError: StateError('connection stream failed'),
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[_candidateProfile()],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.operationFailed,
      );
      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.activeSession, isNull);
      expect(manager.activeProfile, isNull);
      expect(device.disconnectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-structural-rejection',
    () async {
      const serviceUuid = 'required-service';
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile(
        requiredServiceUuids: const <String>[serviceUuid],
      );
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.incompatibleDevice,
      );
      expect(device.disconnectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-identity-rejection',
    () async {
      const serviceUuid = 'identity-service';
      const characteristicUuid = 'identity-characteristic';
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile(
        characteristics: {
          BleCharacteristicRole.modelIdentity: BleCharacteristicDefinition(
            serviceUuid: serviceUuid,
            characteristicUuid: characteristicUuid,
            access: const {BleGattAccess.read},
            required: true,
          ),
        },
        readExpectations: <BleCharacteristicReadExpectation>[
          BleCharacteristicReadExpectation(
            role: BleCharacteristicRole.modelIdentity,
            expectedValue: const <int>[1],
          ),
        ],
      );
      final device = _candidateDevice(
        extraServices: <BlePlatformService>[
          _FakeBlePlatformService(serviceUuid, <BlePlatformCharacteristic>[
            _FakeBlePlatformCharacteristic(
              uuid: characteristicUuid,
              properties: const BlePlatformCharacteristicProperties(
                read: true,
                writeWithoutResponse: false,
                notify: false,
              ),
              readValue: const <int>[9],
            ),
          ]),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.identityVerificationFailed,
      );
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-gatt-discovery-failure',
    () async {
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile();
      final device = _FakeBlePlatformDevice(
        discoverError: StateError('discover failed'),
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.gattDiscoveryFailed,
      );
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-ambiguous-profile',
    () async {
      final source = _FakeDiscoveryScanSource();
      final first = _candidateProfile(id: 'first');
      final second = _candidateProfile(id: 'second');
      final device = _candidateDevice();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[first, second],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.ambiguousProfile,
      );
    },
  );

  test(
    'core.bluetooth.connection.candidate-connect.maps-link-failure',
    () async {
      final source = _FakeDiscoveryScanSource();
      final profile = _candidateProfile();
      final device = _FakeBlePlatformDevice(
        connectError: StateError('link failed'),
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
        scanSource: source,
      );
      addTearDown(manager.dispose);
      addTearDown(source.close);
      final candidate = await _discoverCandidate(manager, source);

      final result = await manager.connectCandidate(
        candidate,
        const BleConnectionRequest(),
      );

      expect(result, isA<BleConnectionFailed>());
      expect(
        (result as BleConnectionFailed).reason,
        BleConnectionFailureReason.linkFailed,
      );
    },
  );

  test(
    'core.bluetooth.connection.device-info.reads-notifies-and-merges',
    () async {
      final battery = _FakeBlePlatformCharacteristic(
        uuid: BleDeviceProtocol.batteryCharacteristicUuid,
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: false,
          read: true,
          notify: true,
        ),
        readValue: <int>[75],
      );
      final deviceName = _FakeBlePlatformCharacteristic(
        uuid: BleDeviceProtocol.deviceNameCharacteristicUuid,
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: false,
          read: true,
          notify: false,
        ),
        readValue: 'Device name'.codeUnits,
      );
      final currentGear = _infoCharacteristic(
        '0000F220-0000-1000-8000-00805F9B34FB',
        <int>[3],
      );
      final vibrationType = _infoCharacteristic(
        BleDeviceProtocol.vibrationTypeCharacteristicUuid,
        <int>[4],
      );
      final remainingTime = _infoCharacteristic(
        BleDeviceProtocol.remainingTimeCharacteristicUuid,
        <int>[5],
      );
      final controlSource = _infoCharacteristic(
        BleDeviceProtocol.controlSourceCharacteristicUuid,
        <int>[6],
      );
      final write = _FakeBlePlatformCharacteristic();
      final device = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(
            BleDeviceProtocol.serviceUuid,
            <BlePlatformCharacteristic>[write],
          ),
          _FakeBlePlatformService(
            '0000180F-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[battery],
          ),
          _FakeBlePlatformService(
            '00001800-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[deviceName],
          ),
          _FakeBlePlatformService(
            '0000F001-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[currentGear, vibrationType],
          ),
          _FakeBlePlatformService(
            '0000F005-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[remainingTime],
          ),
          _FakeBlePlatformService(
            '0000F006-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[controlSource],
          ),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );
      expect(manager.lastDeviceInfo, <String, dynamic>{
        'deviceName': 'Device name',
        'batteryLevel': 75,
        'currentGear': <int>[3],
        'vibrationType': 4,
        'remainingTime': 5,
        'controlSource': 6,
      });

      battery.emitValue(<int>[88]);
      await Future<void>.delayed(Duration.zero);
      expect(manager.lastDeviceInfo['batteryLevel'], 88);
      expect(manager.lastDeviceInfo['currentGear'], <int>[3]);
    },
  );

  test(
    'core.bluetooth.connection.reconnect.cancels-stale-subscriptions',
    () async {
      _FakeBlePlatformCharacteristic battery(String value) =>
          _FakeBlePlatformCharacteristic(
            uuid: BleDeviceProtocol.batteryCharacteristicUuid,
            properties: const BlePlatformCharacteristicProperties(
              writeWithoutResponse: false,
              read: true,
              notify: true,
            ),
            readValue: <int>[int.parse(value)],
          );

      final firstBattery = battery('20');
      final secondBattery = battery('40');
      final firstDevice = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(
            BleDeviceProtocol.serviceUuid,
            <BlePlatformCharacteristic>[_FakeBlePlatformCharacteristic()],
          ),
          _FakeBlePlatformService(
            '0000180F-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[firstBattery],
          ),
        ],
      );
      final secondDevice = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(
            BleDeviceProtocol.serviceUuid,
            <BlePlatformCharacteristic>[_FakeBlePlatformCharacteristic()],
          ),
          _FakeBlePlatformService(
            '0000180F-0000-1000-8000-00805F9B34FB',
            <BlePlatformCharacteristic>[secondBattery],
          ),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(
          firstDevice,
          devices: <String, _FakeBlePlatformDevice>{
            'first': firstDevice,
            'second': secondDevice,
          },
        ),
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'first', name: 'OMAO first', rssi: -42),
      );
      await manager.requestConnect(
        const BleDevice(id: 'second', name: 'OMAO second', rssi: -42),
      );
      expect(manager.lastDeviceInfo['batteryLevel'], 40);

      firstBattery.emitValue(<int>[99]);
      await Future<void>.delayed(Duration.zero);
      expect(manager.lastDeviceInfo['batteryLevel'], 40);
    },
  );

  test(
    'core.bluetooth.connection.profile-resolves-gatt-roles-and-model-read',
    () async {
      const modelService = 'model-service';
      const signalService = 'signal-service';
      const statusService = 'status-service';
      const modelCharacteristic = 'model-characteristic';
      const writeCharacteristic = 'signal-write';
      const vibrationCharacteristic = 'vibration-status';
      final profile = _ConfiguredProfile(
        BleDeviceProfileConfig(
          id: 'test.single-motor.v1',
          modelName: 'Test single motor',
          characteristics: <BleCharacteristicRole, BleCharacteristicDefinition>{
            BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
              serviceUuid: signalService,
              characteristicUuid: writeCharacteristic,
              access: const <BleGattAccess>{BleGattAccess.write},
              required: true,
            ),
            BleCharacteristicRole.vibrationType: BleCharacteristicDefinition(
              serviceUuid: statusService,
              characteristicUuid: vibrationCharacteristic,
              access: const <BleGattAccess>{BleGattAccess.read},
            ),
          },
          matchRule: BleDeviceMatchRule(
            requiredServiceUuids: const <String>[
              modelService,
              signalService,
              statusService,
            ],
            readExpectations: <BleCharacteristicReadExpectation>[
              BleCharacteristicReadExpectation(
                characteristicUuid: modelCharacteristic,
                expectedValue: const <int>[0xA5],
              ),
            ],
          ),
        ),
      );
      final write = _FakeBlePlatformCharacteristic(uuid: writeCharacteristic);
      final device = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(modelService, <BlePlatformCharacteristic>[
            _infoCharacteristic(modelCharacteristic, <int>[0xA5]),
          ]),
          _FakeBlePlatformService(signalService, <BlePlatformCharacteristic>[
            write,
          ]),
          _FakeBlePlatformService(statusService, <BlePlatformCharacteristic>[
            _infoCharacteristic(vibrationCharacteristic, <int>[7]),
          ]),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(
          id: 'profile-device',
          name: 'Profile device',
          rssi: -42,
        ),
      );

      expect(manager.activeProfile, same(profile));
      expect(manager.lastDeviceInfo['vibrationType'], 7);
      expect(
        await manager.writePayload(Uint8List.fromList(<int>[1, 2])),
        isTrue,
      );
      expect(write.writes, <List<int>>[
        <int>[1, 2],
      ]);
    },
  );

  test(
    'core.bluetooth.connection.profile-rejects-mismatched-model-and-cleans-session',
    () async {
      final profile = _ConfiguredProfile(
        BleDeviceProfileConfig(
          id: 'test.model-validated.v1',
          modelName: 'Model validated',
          characteristics: <BleCharacteristicRole, BleCharacteristicDefinition>{
            BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
              serviceUuid: 'signal-service',
              characteristicUuid: 'signal-write',
              access: const <BleGattAccess>{BleGattAccess.write},
            ),
          },
          matchRule: BleDeviceMatchRule(
            requiredServiceUuids: const <String>[
              'model-service',
              'signal-service',
            ],
            readExpectations: <BleCharacteristicReadExpectation>[
              BleCharacteristicReadExpectation(
                characteristicUuid: 'model-characteristic',
                expectedValue: const <int>[0xA5],
              ),
            ],
          ),
        ),
      );
      final device = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService('model-service', <BlePlatformCharacteristic>[
            _infoCharacteristic('model-characteristic', <int>[0x00]),
          ]),
          _FakeBlePlatformService('signal-service', <BlePlatformCharacteristic>[
            _FakeBlePlatformCharacteristic(uuid: 'signal-write'),
          ]),
        ],
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        profiles: <BleDeviceProfile>[profile],
      );
      addTearDown(manager.dispose);

      await expectLater(
        manager.requestConnect(
          const BleDevice(id: 'wrong-model', name: 'Unknown', rssi: -42),
        ),
        throwsA(isA<StateError>()),
      );

      expect(manager.connectionState, BleConnectionState.disconnected);
      expect(manager.activeProfile, isNull);
      expect(device.disconnectCalls, 1);
    },
  );

  test(
    'core.bluetooth.connection.profile-prefers-explicit-signal-notify-and-clears-selection',
    () async {
      final profile = _ConfiguredProfile(
        BleDeviceProfileConfig(
          id: 'test.explicit-notify.v1',
          modelName: 'Explicit notify',
          characteristics: <BleCharacteristicRole, BleCharacteristicDefinition>{
            BleCharacteristicRole.signalWrite: BleCharacteristicDefinition(
              serviceUuid: 'signal-service',
              characteristicUuid: 'signal-write',
              access: const <BleGattAccess>{BleGattAccess.write},
            ),
            BleCharacteristicRole.signalNotify: BleCharacteristicDefinition(
              serviceUuid: 'status-service',
              characteristicUuid: 'signal-notify',
              access: const <BleGattAccess>{BleGattAccess.notify},
            ),
          },
        ),
      );
      final write = _FakeBlePlatformCharacteristic(uuid: 'signal-write');
      final notify = _FakeBlePlatformCharacteristic(
        uuid: 'signal-notify',
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: false,
          read: false,
          notify: true,
        ),
      );
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(
          _FakeBlePlatformDevice(
            services: <BlePlatformService>[
              _FakeBlePlatformService(
                'signal-service',
                <BlePlatformCharacteristic>[write],
              ),
              _FakeBlePlatformService(
                'status-service',
                <BlePlatformCharacteristic>[notify],
              ),
            ],
          ),
        ),
        profiles: <BleDeviceProfile>[profile],
      );
      addTearDown(manager.dispose);

      await manager.requestConnect(
        const BleDevice(id: 'explicit-notify', name: 'Profile', rssi: -42),
      );

      expect(write.setNotifyCalls, 0);
      expect(notify.setNotifyCalls, 1);
      expect(manager.activeProfile, same(profile));

      await manager.requestDisconnect();
      expect(manager.activeProfile, isNull);
    },
  );

  test(
    'core.bluetooth.connection.operation-timeout.releases-queue-and-degrades',
    () async {
      final neverDiscover = Completer<List<BlePlatformService>>();
      final discoveryDevice = _FakeBlePlatformDevice(
        discoverServicesFuture: neverDiscover.future,
      );
      final discoveryManager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(discoveryDevice),
        serviceDiscoveryTimeout: const Duration(milliseconds: 1),
      );
      addTearDown(discoveryManager.dispose);
      await expectLater(
        discoveryManager.requestConnect(
          const BleDevice(id: 'timeout', name: 'OMAO fake', rssi: -42),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(discoveryManager.connectionState, BleConnectionState.disconnected);
      expect(discoveryDevice.disconnectCalls, 1);

      final neverRead = Completer<List<int>>();
      final optionalInfo = _FakeBlePlatformCharacteristic(
        uuid: BleDeviceProtocol.batteryCharacteristicUuid,
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: false,
          read: true,
          notify: false,
        ),
        readFuture: neverRead.future,
      );
      final writable = _FakeBlePlatformCharacteristic();
      final optionalInfoDevice = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(
            BleDeviceProtocol.serviceUuid,
            <BlePlatformCharacteristic>[writable, optionalInfo],
          ),
        ],
      );
      final optionalInfoManager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(optionalInfoDevice),
        gattOperationTimeout: const Duration(milliseconds: 1),
      );
      addTearDown(optionalInfoManager.dispose);
      await optionalInfoManager.requestConnect(
        const BleDevice(id: 'info-timeout', name: 'OMAO fake', rssi: -42),
      );
      expect(optionalInfoManager.isConnected, isTrue);
      expect(
        await optionalInfoManager.writePayload(Uint8List.fromList([7])),
        isTrue,
      );

      final neverNotify = Completer<void>();
      final notifyCharacteristic = _FakeBlePlatformCharacteristic(
        uuid: BleDeviceProtocol.notifyCharacteristicUuid,
        properties: const BlePlatformCharacteristicProperties(
          writeWithoutResponse: false,
          read: false,
          notify: true,
        ),
        setNotifyFuture: neverNotify.future,
      );
      final optionalNotifyDevice = _FakeBlePlatformDevice(
        services: <BlePlatformService>[
          _FakeBlePlatformService(
            BleDeviceProtocol.serviceUuid,
            <BlePlatformCharacteristic>[
              _FakeBlePlatformCharacteristic(),
              notifyCharacteristic,
            ],
          ),
        ],
      );
      final optionalNotifyManager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(optionalNotifyDevice),
        gattOperationTimeout: const Duration(milliseconds: 1),
      );
      addTearDown(optionalNotifyManager.dispose);
      await optionalNotifyManager.requestConnect(
        const BleDevice(id: 'notify-timeout', name: 'OMAO fake', rssi: -42),
      );
      expect(optionalNotifyManager.isConnected, isTrue);
      expect(
        await optionalNotifyManager.writePayload(Uint8List.fromList([8])),
        isTrue,
      );

      final blockedWrite = Completer<void>();
      final timeoutWrite = _FakeBlePlatformCharacteristic(
        writeGates: Queue<Completer<void>>()..add(blockedWrite),
      );
      final timeoutWriteManager = await _readyManager(
        timeoutWrite,
        gattOperationTimeout: const Duration(milliseconds: 1),
      );
      addTearDown(timeoutWriteManager.dispose);
      expect(
        await timeoutWriteManager.writePayload(Uint8List.fromList([1])),
        isFalse,
      );
      expect(
        await timeoutWriteManager.writePayload(Uint8List.fromList([2])),
        isTrue,
      );
    },
  );

  test(
    'core.bluetooth.connection.recovery.shares-inflight-operation',
    () async {
      final characteristic = _FakeBlePlatformCharacteristic(
        writeErrors:
            Queue<Object>()..addAll(<Object>[
              StateError('one'),
              StateError('two'),
              StateError('three'),
            ]),
      );
      final device = _readyDevice(characteristic);
      final recoveryStarted = Completer<void>();
      final releaseRecovery = Completer<void>();
      final manager = BleConnectionManager(
        platform: _FakeBlePlatformAdapter(device),
        signalPathRecoveryDelays: const <Duration>[Duration.zero],
        recoveryDelay: (_) {
          recoveryStarted.complete();
          return releaseRecovery.future;
        },
      );
      addTearDown(manager.dispose);
      await manager.requestConnect(
        const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
      );
      for (var index = 0; index < 3; index++) {
        expect(
          await manager.writePayload(Uint8List.fromList([index])),
          isFalse,
        );
      }
      await recoveryStarted.future;

      final first = manager.ensureReadyForSignals();
      final second = manager.ensureReadyForSignals();
      releaseRecovery.complete();
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(device.discoverServicesCalls, 2);
    },
  );
}

_FakeBlePlatformCharacteristic _infoCharacteristic(
  String uuid,
  List<int> value,
) => _FakeBlePlatformCharacteristic(
  uuid: uuid,
  properties: const BlePlatformCharacteristicProperties(
    writeWithoutResponse: false,
    read: true,
    notify: false,
  ),
  readValue: value,
);

Future<BleConnectionManager> _readyManager(
  _FakeBlePlatformCharacteristic characteristic, {
  Duration? gattOperationTimeout,
  bool Function(int sessionGeneration)? isSessionGenerationActive,
}) async {
  final device = _FakeBlePlatformDevice(
    services: <BlePlatformService>[
      _FakeBlePlatformService(
        BleDeviceProtocol.serviceUuid,
        <BlePlatformCharacteristic>[characteristic],
      ),
    ],
  );
  final manager = BleConnectionManager(
    platform: _FakeBlePlatformAdapter(device),
    gattOperationTimeout: gattOperationTimeout,
    isSessionGenerationActive: isSessionGenerationActive,
  );
  await manager.requestConnect(
    const BleDevice(id: 'fake-device', name: 'OMAO fake', rssi: -42),
  );
  return manager;
}

_FakeBlePlatformDevice _readyDevice(
  _FakeBlePlatformCharacteristic characteristic,
) => _FakeBlePlatformDevice(
  services: <BlePlatformService>[
    _FakeBlePlatformService(
      BleDeviceProtocol.serviceUuid,
      <BlePlatformCharacteristic>[characteristic],
    ),
  ],
);

_ProfileConnectionFixture _profileConnectionFixture({
  bool Function(int sessionGeneration)? isSessionGenerationActive,
}) {
  const serviceUuid = '0000F004-0000-1000-8000-00805F9B34FB';
  const characteristicUuid = '0000F320-0000-1000-8000-00805F9B34FB';
  final profile = _ConfiguredProfile(
    BleDeviceProfileConfig(
      id: 'test.profile.fixture',
      modelName: 'Test Profile Fixture',
      signalEndpoints: const BleSignalEndpoints(
        serviceUuid: serviceUuid,
        writeCharacteristicUuid: characteristicUuid,
      ),
      matchRule: BleDeviceMatchRule(deviceNames: const ['TEST-DEVICE']),
    ),
    signalFrameEncoder: LegacyDualMotorSignalFrameEncoder(),
  );
  final characteristic = _FakeBlePlatformCharacteristic(
    uuid: characteristicUuid,
    properties: const BlePlatformCharacteristicProperties(
      writeWithoutResponse: true,
      read: false,
      notify: false,
    ),
  );
  final device = _FakeBlePlatformDevice(
    services: <BlePlatformService>[
      _FakeBlePlatformService(serviceUuid, <BlePlatformCharacteristic>[
        characteristic,
      ]),
    ],
  );
  final manager = BleConnectionManager(
    platform: _FakeBlePlatformAdapter(device),
    profiles: <BleDeviceProfile>[profile],
    isSessionGenerationActive: isSessionGenerationActive,
  );
  return _ProfileConnectionFixture(
    manager: manager,
    device: device,
    characteristic: characteristic,
    discovered: BleDiscoveredDevice(
      device: const BleDevice(
        id: 'profile-device-fixture',
        name: 'TEST-DEVICE',
        rssi: -45,
      ),
      advertisement: BleScanAdvertisement(
        deviceId: 'profile-device-fixture',
        name: 'TEST-DEVICE',
        rssi: -45,
      ),
      candidateProfiles: <BleDeviceProfile>[profile],
    ),
    output: BleDeviceOutput(
      profileId: profile.id,
      signalEndpoints: profile.signalEndpoints,
      payload: Uint8List.fromList(<int>[1, 2, 3]),
    ),
  );
}

_ProfileConnectionFixture _incompatibleProfileConnectionFixture() {
  const serviceUuid = '0000F004-0000-1000-8000-00805F9B34FB';
  const characteristicUuid = '0000F320-0000-1000-8000-00805F9B34FB';
  final profile = _ConfiguredProfile(
    BleDeviceProfileConfig(
      id: 'test.incompatible-profile.fixture',
      modelName: 'Incompatible Test Profile Fixture',
      signalEndpoints: const BleSignalEndpoints(
        serviceUuid: serviceUuid,
        writeCharacteristicUuid: characteristicUuid,
      ),
      matchRule: BleDeviceMatchRule(deviceNames: const ['TEST-DEVICE']),
    ),
  );
  final device = _FakeBlePlatformDevice();
  final manager = BleConnectionManager(
    platform: _FakeBlePlatformAdapter(device),
    profiles: <BleDeviceProfile>[profile],
  );
  return _ProfileConnectionFixture(
    manager: manager,
    device: device,
    discovered: BleDiscoveredDevice(
      device: const BleDevice(
        id: 'incompatible-profile-device',
        name: 'TEST-DEVICE',
        rssi: -45,
      ),
      advertisement: BleScanAdvertisement(
        deviceId: 'incompatible-profile-device',
        name: 'TEST-DEVICE',
        rssi: -45,
      ),
      candidateProfiles: <BleDeviceProfile>[profile],
    ),
    output: BleDeviceOutput(
      profileId: profile.id,
      signalEndpoints: profile.signalEndpoints,
      payload: Uint8List.fromList(<int>[1]),
    ),
  );
}

class _ProfileConnectionFixture {
  const _ProfileConnectionFixture({
    required this.manager,
    required this.device,
    required this.discovered,
    required this.output,
    this.characteristic,
  });

  final BleConnectionManager manager;
  final _FakeBlePlatformDevice device;
  final BleDiscoveredDevice discovered;
  final BleDeviceOutput output;
  final _FakeBlePlatformCharacteristic? characteristic;
}

class _FakeDiscoveryScanSource implements BleScanSource {
  _FakeDiscoveryScanSource({this.stopClosesActiveScan = false});

  final StreamController<BleScanAdvertisement> _controller =
      StreamController<BleScanAdvertisement>.broadcast();
  final bool stopClosesActiveScan;
  var stopCalls = 0;
  var scanCalls = 0;

  @override
  Stream<BleScanAdvertisement> scan(BleScanRequest request) {
    scanCalls++;
    return _controller.stream;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (stopClosesActiveScan && scanCalls > 0 && !_controller.isClosed) {
      await close();
    }
  }

  void add(BleScanAdvertisement advertisement) =>
      _controller.add(advertisement);

  void addError(Object error) => _controller.addError(error);

  Future<void> close() =>
      _controller.isClosed ? Future<void>.value() : _controller.close();
}

Future<BleDeviceCandidate> _discoverCandidate(
  BleConnectionManager manager,
  _FakeDiscoveryScanSource source,
) async {
  final snapshots =
      manager.discoverDevices(const BleScanRequest()).take(1).toList();
  await Future<void>.delayed(Duration.zero);
  source.add(
    BleScanAdvertisement(
      deviceId: 'candidate-device',
      name: 'TEST-CANDIDATE',
      rssi: -32,
    ),
  );
  return (await snapshots).single.single;
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition was not met');
}

_ConfiguredProfile _candidateProfile({
  String id = 'test.candidate.profile',
  Map<BleCharacteristicRole, BleCharacteristicDefinition> characteristics =
      const <BleCharacteristicRole, BleCharacteristicDefinition>{},
  List<String> requiredServiceUuids = const <String>[],
  List<BleCharacteristicReadExpectation> readExpectations =
      const <BleCharacteristicReadExpectation>[],
}) => _ConfiguredProfile(
  BleDeviceProfileConfig(
    id: id,
    modelName: 'Candidate profile',
    signalEndpoints: const BleSignalEndpoints(
      serviceUuid: 'signal-service',
      writeCharacteristicUuid: 'signal-write',
    ),
    characteristics: characteristics,
    matchRule: BleDeviceMatchRule(
      deviceNames: const <String>['TEST-CANDIDATE'],
      requiredServiceUuids: requiredServiceUuids,
      readExpectations: readExpectations,
    ),
  ),
);

_FakeBlePlatformDevice _candidateDevice({
  List<BlePlatformService> extraServices = const <BlePlatformService>[],
  Object? connectionStateError,
}) => _FakeBlePlatformDevice(
  connectionStateError: connectionStateError,
  services: <BlePlatformService>[
    _FakeBlePlatformService('signal-service', <BlePlatformCharacteristic>[
      _FakeBlePlatformCharacteristic(
        uuid: 'signal-write',
        properties: const BlePlatformCharacteristicProperties(
          read: false,
          writeWithoutResponse: true,
          notify: false,
        ),
      ),
    ]),
    ...extraServices,
  ],
);

class _FakeBlePlatformAdapter implements BlePlatformAdapter {
  _FakeBlePlatformAdapter(
    this.device, {
    Map<String, _FakeBlePlatformDevice>? devices,
  }) : _devices = devices ?? <String, _FakeBlePlatformDevice>{};

  final _FakeBlePlatformDevice device;
  final Map<String, _FakeBlePlatformDevice> _devices;
  final StreamController<List<ScanResult>> _scanResults =
      StreamController<List<ScanResult>>.broadcast();
  final StreamController<bool> _scanning = StreamController<bool>.broadcast();
  final Completer<void> startScanStarted = Completer<void>();
  var _isScanningNow = false;
  var stopScanCalls = 0;
  Duration? startScanTimeout;
  bool? lastAndroidUsesFineLocation;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      Stream<BluetoothAdapterState>.value(BluetoothAdapterState.on);

  @override
  BlePlatformDevice deviceFromId(String id) => _devices[id] ?? device;

  @override
  Future<bool> get isSupported async => true;

  @override
  Stream<bool> get isScanning => _scanning.stream;

  @override
  bool get isScanningNow => _isScanningNow;

  @override
  Stream<List<ScanResult>> get scanResults => _scanResults.stream;

  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) async {
    startScanTimeout = timeout;
    lastAndroidUsesFineLocation = androidUsesFineLocation;
    _isScanningNow = true;
    _scanning.add(true);
    startScanStarted.complete();
  }

  @override
  Future<void> stopScan() async {
    stopScanCalls++;
    _isScanningNow = false;
    _scanning.add(false);
  }

  void emitScanResults(List<ScanResult> results) => _scanResults.add(results);

  void emitScanError(Object error) => _scanResults.addError(error);

  void emitScanning(bool scanning) {
    _isScanningNow = scanning;
    _scanning.add(scanning);
  }
}

class _FakeBlePlatformDevice implements BlePlatformDevice {
  _FakeBlePlatformDevice({
    List<BlePlatformService>? services,
    Future<List<BlePlatformService>>? discoverServicesFuture,
    this.connectError,
    this.discoverError,
    this.connectionStateError,
  }) : _services = services ?? const <BlePlatformService>[],
       _discoverServicesFuture = discoverServicesFuture;

  final List<BlePlatformService> _services;
  final Future<List<BlePlatformService>>? _discoverServicesFuture;
  Object? connectError;
  final Object? discoverError;
  Object? connectionStateError;
  final StreamController<bool> _connectionStates =
      StreamController<bool>.broadcast();
  var _isConnected = false;
  var connectCalls = 0;
  var disconnectCalls = 0;
  var discoverServicesCalls = 0;
  bool? lastAutoConnect;
  Duration? lastConnectTimeout;

  @override
  Stream<bool> get connectionState {
    if (connectionStateError case final Object error) throw error;
    return _connectionStates.stream;
  }

  @override
  bool get isConnected => _isConnected;

  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) async {
    connectCalls++;
    lastAutoConnect = autoConnect;
    lastConnectTimeout = timeout;
    if (connectError case final Object error) throw error;
    _isConnected = true;
  }

  @override
  Future<List<BlePlatformService>> discoverServices() async {
    discoverServicesCalls++;
    if (discoverError case final Object error) throw error;
    final future = _discoverServicesFuture;
    if (future != null) return future;
    return _services;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    _isConnected = false;
    _connectionStates.add(false);
  }

  void emitConnectionState(bool connected) {
    _isConnected = connected;
    _connectionStates.add(connected);
  }
}

class _FakeBlePlatformService implements BlePlatformService {
  const _FakeBlePlatformService(this.uuid, this.characteristics);

  @override
  final String uuid;

  @override
  final List<BlePlatformCharacteristic> characteristics;
}

class _FakeBlePlatformCharacteristic implements BlePlatformCharacteristic {
  _FakeBlePlatformCharacteristic({
    String? uuid,
    BlePlatformCharacteristicProperties? properties,
    List<int>? readValue,
    Future<List<int>>? readFuture,
    Future<void>? setNotifyFuture,
    Queue<Completer<void>>? writeGates,
    Queue<Object>? writeErrors,
  }) : _uuid = uuid ?? BleDeviceProtocol.writeCharacteristicUuid,
       _properties =
           properties ??
           const BlePlatformCharacteristicProperties(
             writeWithoutResponse: false,
             read: false,
             notify: false,
           ),
       _readValue = readValue ?? <int>[],
       _readFuture = readFuture,
       _setNotifyFuture = setNotifyFuture,
       _writeGates = writeGates ?? Queue<Completer<void>>(),
       _writeErrors = writeErrors ?? Queue<Object>();

  final String _uuid;
  final BlePlatformCharacteristicProperties _properties;
  final List<int> _readValue;
  final Future<List<int>>? _readFuture;
  final Future<void>? _setNotifyFuture;
  final Queue<Completer<void>> _writeGates;
  final Queue<Object> _writeErrors;
  final List<List<int>> writes = <List<int>>[];
  final StreamController<List<int>> _values =
      StreamController<List<int>>.broadcast();
  bool? lastWithoutResponse;
  var setNotifyCalls = 0;

  @override
  Stream<List<int>> get lastValueStream => _values.stream;

  @override
  BlePlatformCharacteristicProperties get properties => _properties;

  @override
  String get uuid => _uuid;

  @override
  Future<List<int>> read() async {
    final future = _readFuture;
    if (future != null) return future;
    return List<int>.from(_readValue);
  }

  @override
  Future<void> setNotifyValue(bool enabled) async {
    setNotifyCalls++;
    final future = _setNotifyFuture;
    if (future != null) await future;
  }

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(List<int>.from(value));
    lastWithoutResponse = withoutResponse;
    if (_writeErrors.isNotEmpty) {
      throw _writeErrors.removeFirst();
    }
    if (_writeGates.isNotEmpty) {
      await _writeGates.removeFirst().future;
    }
  }

  void emitValue(List<int> value) => _values.add(value);
}

class _ConfiguredProfile implements BleDeviceProfile {
  const _ConfiguredProfile(
    this.configuration, {
    this.signalFrameEncoder = const _NoopFrameEncoder(),
  });

  @override
  final BleDeviceProfileConfig configuration;

  @override
  String get id => configuration.id;

  @override
  BleSignalEndpoints get signalEndpoints => configuration.signalEndpoints;

  @override
  @override
  final BleSignalFrameEncoder signalFrameEncoder;
}

final _discoveryProfile = _ConfiguredProfile(
  BleDeviceProfileConfig(
    id: 'test.discovery.profile',
    modelName: 'Discovery profile',
    signalEndpoints: const BleSignalEndpoints(
      serviceUuid: 'service',
      writeCharacteristicUuid: 'write',
    ),
    matchRule: BleDeviceMatchRule(deviceNames: const ['TEST-DEVICE']),
  ),
);

class _NoopFrameEncoder implements BleSignalFrameEncoder {
  const _NoopFrameEncoder();

  @override
  Uint8List encode(DeviceSignal signal) => Uint8List(0);
}
