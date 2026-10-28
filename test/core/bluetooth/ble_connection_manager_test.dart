import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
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
      final adapter = BleConnectionManagerRegistryAdapter(fixture.manager);

      await adapter.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );
      expect(fixture.telemetryCharacteristic?.notify, <bool>[true]);

      await adapter.requestDisconnect();

      expect(
        fixture.events,
        containsAllInOrder(<String>['telemetryNotify:false', 'disconnect']),
      );
      expect(fixture.manager.activeSession, isNull);
      expect(fixture.manager.connectionState, BleConnectionState.disconnected);

      await adapter.connectDiscoveredDevice(
        fixture.discovered,
        request: const BleConnectionRequest(),
      );

      expect(fixture.device.connectCalls, 2);
      expect(fixture.manager.connectionState, BleConnectionState.ready);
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
  Future<void> Function(int attempt)? recoveryDelay,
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
          )
          : null;
  final profile = ConfiguredBleDeviceProfile(
    configuration: BleDeviceProfileConfig(
      id: 'test.output.profile',
      modelName: 'Output test profile',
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
      },
      matchRule: BleDeviceMatchRule(deviceNames: const <String>['TEST-DEVICE']),
    ),
    signalFrameEncoder: const _Encoder(),
  );
  final characteristic = _Characteristic(_characteristicUuid);
  final device = _Device(<BlePlatformService>[
    _Service(_serviceUuid, <BlePlatformCharacteristic>[
      characteristic,
      if (telemetry != null) telemetry,
    ]),
  ], events: events);
  final manager = BleConnectionManager(
    platform: _Adapter(device),
    profiles: <BleDeviceProfile>[profile],
    isSessionGenerationActive: isSessionGenerationActive,
    recoveryDelay: recoveryDelay,
  );
  const info = BleDevice(id: 'candidate-1', name: 'TEST-DEVICE', rssi: -42);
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
  });
  @override
  final String uuid;
  final writes = <List<int>>[];
  final notify = <bool>[];
  final _notifications = StreamController<List<int>>.broadcast();
  final void Function(bool enabled)? onNotify;
  @override
  final BlePlatformCharacteristicProperties properties;
  @override
  Stream<List<int>> get lastValueStream => _notifications.stream;
  @override
  Future<List<int>> read() async => <int>[];
  @override
  Future<void> setNotifyValue(bool enabled) async {
    notify.add(enabled);
    onNotify?.call(enabled);
  }

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(List<int>.from(value));
  }
}
