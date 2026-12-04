import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';

void main() {
  test(
    'device-output-participant-stops-sessions-before-disconnecting',
    () async {
      final manager = _RecordingBleConnectionManager();
      final events = <String>[];
      addTearDown(manager.dispose);
      final participant = DeviceOutputSessionParticipant(
        terminateAllSessions: () async => events.add('outputsStopped'),
        stopDiscovery: manager.stopDiscovery,
        disconnectAll: (reason) => manager.requestDisconnect(reason: reason),
      );
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      await participant.terminateSession(termination);

      expect(events, ['outputsStopped']);
      expect(manager.events, ['disconnected', 'scanStopped']);
      expect(manager.disconnectReasons, [BleDisconnectReason.userDisconnect]);
    },
  );

  test(
    'device-output-participant-disconnects-when-safety-stop-throws',
    () async {
      final manager = _RecordingBleConnectionManager();
      addTearDown(manager.dispose);
      final participant = DeviceOutputSessionParticipant(
        terminateAllSessions:
            () async => throw StateError('safety stop failed'),
        stopDiscovery: manager.stopDiscovery,
        disconnectAll: (reason) => manager.requestDisconnect(reason: reason),
      );
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      await participant.terminateSession(termination);

      expect(manager.events, ['disconnected', 'scanStopped']);
      expect(manager.disconnectReasons, [BleDisconnectReason.userDisconnect]);
    },
  );

  test(
    'device-output-participant-disconnects-when-stop-discovery-throws',
    () async {
      final manager =
          _RecordingBleConnectionManager()..stopDiscoveryError = true;
      addTearDown(manager.dispose);
      final participant = DeviceOutputSessionParticipant(
        terminateAllSessions: () async {},
        stopDiscovery: manager.stopDiscovery,
        disconnectAll: (reason) => manager.requestDisconnect(reason: reason),
      );
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      await participant.terminateSession(termination);

      expect(manager.events, ['disconnected', 'scanStopped']);
      expect(manager.disconnectReasons, [BleDisconnectReason.userDisconnect]);
    },
  );
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final List<BleDisconnectReason> disconnectReasons = [];
  final List<String> events = [];
  bool stopDiscoveryError = false;

  Future<void> stopDiscovery() async {
    events.add('scanStopped');
    if (stopDiscoveryError) throw StateError('scan stop failed');
  }

  @override
  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) async {
    events.add('disconnected');
    disconnectReasons.add(reason);
  }
}
