import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';

void main() {
  const remoteId = 'AA:BB:CC:DD:EE:FF';
  final serviceUuid = Guid('0000F004-0000-1000-8000-00805F9B34FB');
  final characteristicUuid = Guid('0000F320-0000-1000-8000-00805F9B34FB');
  late _RecordingFlutterBluePlusPlatform platform;
  late FlutterBluePlusPlatformAdapter adapter;

  setUpAll(() async {
    platform = _RecordingFlutterBluePlusPlatform(
      remoteId: DeviceIdentifier(remoteId),
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
    );
    FlutterBluePlusPlatform.instance = platform;
    adapter = const FlutterBluePlusPlatformAdapter();
    expect(await adapter.isSupported, isTrue);
  });

  tearDownAll(() async {
    await platform.dispose();
  });

  test(
    'core.bluetooth.platform-adapter.scan.forwards-plugin-options',
    () async {
      await adapter.startScan(
        timeout: const Duration(seconds: 7),
        androidUsesFineLocation: true,
      );

      expect(platform.scanSettings, isNotNull);
      expect(platform.scanSettings!.androidUsesFineLocation, isTrue);
      expect(platform.scanSettings!.withServices, isEmpty);

      await adapter.stopScan();
      expect(platform.stopScanCalls, 1);
    },
  );

  test(
    'core.bluetooth.platform-adapter.gatt.forwards-device-characteristic-requests',
    () async {
      platform.emitConnected();
      final device = adapter.deviceFromId(remoteId);

      await device.connect(
        autoConnect: false,
        timeout: const Duration(seconds: 9),
      );
      expect(platform.connectRequest!.remoteId.str, remoteId);
      expect(platform.connectRequest!.autoConnect, isFalse);

      final services = await device.discoverServices();
      final characteristic = services.single.characteristics.single;
      await characteristic.write(const [1, 2, 3], withoutResponse: true);
      await characteristic.setNotifyValue(true);
      expect(await characteristic.read(), [9, 8]);

      final write = platform.writeRequest!;
      expect(write.remoteId.str, remoteId);
      expect(write.serviceUuid, serviceUuid);
      expect(write.characteristicUuid, characteristicUuid);
      expect(write.value, [1, 2, 3]);
      expect(write.writeType, BmWriteType.withoutResponse);

      final notify = platform.notifyRequest!;
      expect(notify.remoteId.str, remoteId);
      expect(notify.serviceUuid, serviceUuid);
      expect(notify.characteristicUuid, characteristicUuid);
      expect(notify.enable, isTrue);

      final read = platform.readRequest!;
      expect(read.remoteId.str, remoteId);
      expect(read.serviceUuid, serviceUuid);
      expect(read.characteristicUuid, characteristicUuid);
    },
  );

  test(
    'core.bluetooth.platform-adapter.failure.propagates-plugin-error',
    () async {
      final error = StateError('platform scan failure');
      platform.startScanError = error;
      addTearDown(() => platform.startScanError = null);

      await expectLater(
        adapter.startScan(
          timeout: const Duration(seconds: 1),
          androidUsesFineLocation: false,
        ),
        throwsA(same(error)),
      );
    },
  );
}

base class _RecordingFlutterBluePlusPlatform extends FlutterBluePlusPlatform {
  _RecordingFlutterBluePlusPlatform({
    required this.remoteId,
    required this.serviceUuid,
    required this.characteristicUuid,
  });

  final DeviceIdentifier remoteId;
  final Guid serviceUuid;
  final Guid characteristicUuid;
  final _connectionStates =
      StreamController<BmConnectionStateResponse>.broadcast();
  final _services = StreamController<BmDiscoverServicesResult>.broadcast();
  final _characteristicReads =
      StreamController<BmCharacteristicData>.broadcast();
  final _characteristicWrites =
      StreamController<BmCharacteristicData>.broadcast();
  final _descriptorWrites = StreamController<BmDescriptorData>.broadcast();

  BmScanSettings? scanSettings;
  BmConnectRequest? connectRequest;
  BmWriteCharacteristicRequest? writeRequest;
  BmSetNotifyValueRequest? notifyRequest;
  BmReadCharacteristicRequest? readRequest;
  Object? startScanError;
  var stopScanCalls = 0;

  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged =>
      _connectionStates.stream;

  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _services.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived =>
      _characteristicReads.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten =>
      _characteristicWrites.stream;

  @override
  Stream<BmDescriptorData> get onDescriptorWritten => _descriptorWrites.stream;

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;

  @override
  Future<bool> startScan(BmScanSettings request) async {
    scanSettings = request;
    final error = startScanError;
    if (error != null) throw error;
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    stopScanCalls++;
    return true;
  }

  @override
  Future<bool> connect(BmConnectRequest request) async {
    connectRequest = request;
    emitConnected();
    return true;
  }

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    _services.add(
      BmDiscoverServicesResult(
        remoteId: request.remoteId,
        services: [
          BmBluetoothService(
            remoteId: request.remoteId,
            primaryServiceUuid: null,
            serviceUuid: serviceUuid,
            characteristics: [
              BmBluetoothCharacteristic(
                remoteId: request.remoteId,
                primaryServiceUuid: null,
                serviceUuid: serviceUuid,
                characteristicUuid: characteristicUuid,
                instanceId: 0,
                descriptors: [],
                properties: BmCharacteristicProperties(
                  broadcast: false,
                  read: true,
                  writeWithoutResponse: true,
                  write: true,
                  notify: true,
                  indicate: false,
                  authenticatedSignedWrites: false,
                  extendedProperties: false,
                  notifyEncryptionRequired: false,
                  indicateEncryptionRequired: false,
                ),
              ),
            ],
          ),
        ],
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
    return true;
  }

  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) async {
    writeRequest = request;
    _characteristicWrites.add(_characteristicData(request, [1, 2, 3]));
    return true;
  }

  @override
  Future<bool> setNotifyValue(BmSetNotifyValueRequest request) async {
    notifyRequest = request;
    _descriptorWrites.add(
      BmDescriptorData(
        remoteId: request.remoteId,
        primaryServiceUuid: request.primaryServiceUuid,
        serviceUuid: request.serviceUuid,
        characteristicUuid: request.characteristicUuid,
        instanceId: request.instanceId,
        descriptorUuid: Guid('00002902-0000-1000-8000-00805F9B34FB'),
        value: [1, 0],
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
    return true;
  }

  @override
  Future<bool> readCharacteristic(BmReadCharacteristicRequest request) async {
    readRequest = request;
    _characteristicReads.add(_characteristicData(request, [9, 8]));
    return true;
  }

  void emitConnected() {
    _connectionStates.add(
      BmConnectionStateResponse(
        remoteId: remoteId,
        connectionState: BmConnectionStateEnum.connected,
        disconnectReasonCode: null,
        disconnectReasonString: null,
      ),
    );
  }

  BmCharacteristicData _characteristicData(dynamic request, List<int> value) =>
      BmCharacteristicData(
        remoteId: request.remoteId,
        primaryServiceUuid: request.primaryServiceUuid,
        serviceUuid: request.serviceUuid,
        characteristicUuid: request.characteristicUuid,
        instanceId: request.instanceId,
        value: value,
        success: true,
        errorCode: 0,
        errorString: '',
      );

  Future<void> dispose() async {
    await _connectionStates.close();
    await _services.close();
    await _characteristicReads.close();
    await _characteristicWrites.close();
    await _descriptorWrites.close();
  }
}
