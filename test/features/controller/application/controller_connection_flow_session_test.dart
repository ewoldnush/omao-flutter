import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  test(
    'controller-connection.termination-rejects-late-scan-and-connect',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);

      await flow.startScan();
      manager.emitScanResult([candidate]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(controllerConnectionFlowProvider).devices, [
        candidate,
      ]);

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      await Future<void>.delayed(Duration.zero);
      manager.emitScanResult([candidate]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(candidate);

      expect(manager.connectCandidateCalls, 0);
      expect(container.read(controllerConnectionFlowProvider).devices, isEmpty);
    },
  );

  test(
    'controller-connection.stale-connect-failure-does-not-update-ui',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager()..blockConnect(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('controller-user');
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);
      final connect = container
          .read(controllerConnectionFlowProvider.notifier)
          .connectCandidate(candidate);
      await manager.connectStarted.future;

      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      manager.failConnect(candidate);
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

  test(
    'controller-connection.disconnect-revokes-intent-before-stopping-scan',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      final flow = container.read(controllerConnectionFlowProvider.notifier);

      await flow.disconnect();

      expect(manager.disconnectAndScanEvents, ['disconnect', 'stopScan']);
    },
  );

  test(
    'controller-connection.projects-profile-recovery-lifecycle-to-ui',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const candidate = BleDeviceCandidate(
        device: BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40),
      );
      final flow = container.read(controllerConnectionFlowProvider.notifier);
      // Even a failed initial attempt establishes the active UI/session lease;
      // subsequent Manager lifecycle events must then be projected to UI.
      await flow.connectCandidate(candidate);
      manager.emitConnectionState(BleConnectionState.reconnecting);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.connecting,
      );

      manager.emitConnectionState(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );

      manager.emitConnectionState(BleConnectionState.ready);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.connected,
      );
    },
  );

  test(
    'controller-connection.uses-profile-candidates-structured-failure-and-active-request-reconnect-policy',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final manager = resources.own(
        _RecordingBleConnectionManager()
          ..nextConnectionFailure =
              BleConnectionFailureReason.incompatibleDevice,
        (manager) => manager.dispose(),
      );
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final container = resources.providerContainer(
        overrides: [
          bleConnectionManagerProvider.overrideWithValue(manager),
          controllerRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(resources.dispose);

      container.read(sessionLifecycleProvider).beginSession('controller-user');
      const device = BleDevice(id: 'device-1', name: 'OMAO Test', rssi: -40);
      const candidate = BleDeviceCandidate(device: device);
      final flow = container.read(controllerConnectionFlowProvider.notifier);

      await flow.startScan();
      manager.emitScanResult([candidate]);
      await Future<void>.delayed(Duration.zero);
      await flow.connectCandidate(candidate);

      expect(manager.discoverDevicesCalls, 1);
      expect(manager.lastConnectedCandidate, same(candidate));
      expect(
        manager.lastConnectionRequest?.reconnectPolicy,
        BleReconnectPolicy.whileRequestIsActive,
      );
      expect(
        container.read(controllerConnectionFlowProvider).errorMessage,
        '设备识别失败，请重新搜索',
      );
      expect(
        container.read(controllerConnectionFlowProvider).connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
    },
  );
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final _scanResults = StreamController<List<BleDeviceCandidate>>.broadcast();
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfo = StreamController<Map<String, dynamic>>.broadcast();
  Completer<BleConnectionResult>? _connectBlocker;
  final connectStarted = Completer<void>();
  var discoverDevicesCalls = 0;
  var connectCandidateCalls = 0;
  BleDeviceCandidate? lastConnectedCandidate;
  BleConnectionRequest? lastConnectionRequest;
  BleConnectionFailureReason? nextConnectionFailure;
  final List<String> disconnectAndScanEvents = <String>[];

  @override
  Stream<List<BleDeviceCandidate>> discoverDevices(BleScanRequest request) {
    discoverDevicesCalls += 1;
    return _scanResults.stream;
  }

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfo.stream;

  @override
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) async {
    connectCandidateCalls += 1;
    lastConnectedCandidate = candidate;
    lastConnectionRequest = request;
    connectStarted.complete();
    final blocker = _connectBlocker;
    if (blocker != null) return blocker.future;
    final failure = nextConnectionFailure;
    if (failure != null) {
      return BleConnectionFailed(candidate: candidate, reason: failure);
    }
    return BleConnectionFailed(
      candidate: candidate,
      reason: BleConnectionFailureReason.operationFailed,
    );
  }

  @override
  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) async {
    disconnectAndScanEvents.add('disconnect');
  }

  @override
  Future<void> stopDiscovery() async {
    disconnectAndScanEvents.add('stopScan');
  }

  void emitScanResult(List<BleDeviceCandidate> devices) {
    _scanResults.add(devices);
  }

  void emitConnectionState(BleConnectionState state) {
    _connectionStates.add(state);
  }

  void emitDeviceInfo(Map<String, dynamic> info) {
    _deviceInfo.add(info);
  }

  void blockConnect() {
    _connectBlocker = Completer<BleConnectionResult>();
  }

  void failConnect(BleDeviceCandidate candidate) {
    _connectBlocker?.complete(
      BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.linkFailed,
      ),
    );
  }

  @override
  void dispose() {
    _scanResults.close();
    _connectionStates.close();
    _deviceInfo.close();
  }
}
