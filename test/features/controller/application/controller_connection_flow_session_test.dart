import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_ui_providers.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';

void main() {
  test(
    'controller-connection.termination-rejects-late-scan-and-connect',
    () async {
      final database = TestDatabase();
      final manager = _RecordingBleConnectionManager();
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = ProviderContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(() async {
        container.dispose();
        manager.dispose();
        await database.close();
      });

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);

      await flow.startScan();
      manager.emitScanResult([device]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(controllerConnectionFlowProvider).devices, [
        device,
      ]);

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      await Future<void>.delayed(Duration.zero);
      manager.emitScanResult([device]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectDevice(device);

      expect(manager.requestConnectCalls, 0);
      expect(container.read(controllerConnectionFlowProvider).devices, isEmpty);
    },
  );

  test(
    'controller-connection.stale-connect-failure-does-not-update-ui',
    () async {
      final database = TestDatabase();
      final manager = _RecordingBleConnectionManager()..blockConnect();
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = ProviderContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(() async {
        container.dispose();
        manager.dispose();
        await database.close();
      });

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      final connect = container
          .read(controllerConnectionFlowProvider.notifier)
          .connectDevice(device);
      await manager.connectStarted.future;

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      manager.failConnect(StateError('link closed'));
      await connect;
      manager.emitConnectionState(BleConnectionState.ready);
      manager.emitDeviceInfo(<String, dynamic>{
        'deviceName': 'Old account device',
        'batteryLevel': 100,
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        isNull,
      );
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(
        container.read(controllerConnectionFlowProvider).deviceName,
        'OMAO',
      );
      expect(container.read(controllerConnectionFlowProvider).batteryLevel, 0);
    },
  );
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final _scanResults = StreamController<List<BleDevice>>.broadcast();
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfo = StreamController<Map<String, dynamic>>.broadcast();
  Completer<void>? _connectBlocker;
  final connectStarted = Completer<void>();
  var requestConnectCalls = 0;

  @override
  Stream<List<BleDevice>> scanDevices({
    Duration timeout = const Duration(seconds: 10),
  }) => _scanResults.stream;

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfo.stream;

  @override
  Future<void> requestConnect(BleDevice device) async {
    requestConnectCalls += 1;
    connectStarted.complete();
    await _connectBlocker?.future;
  }

  void emitScanResult(List<BleDevice> devices) {
    _scanResults.add(devices);
  }

  void emitConnectionState(BleConnectionState state) {
    _connectionStates.add(state);
  }

  void emitDeviceInfo(Map<String, dynamic> info) {
    _deviceInfo.add(info);
  }

  void blockConnect() {
    _connectBlocker = Completer<void>();
  }

  void failConnect(Object error) {
    _connectBlocker?.completeError(error);
  }

  @override
  void dispose() {
    _scanResults.close();
    _connectionStates.close();
    _deviceInfo.close();
  }
}
