import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_session_participant.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';

void main() {
  test('BLE-participant-closes-output-before-disconnecting', () async {
    final manager = _RecordingBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
      manager,
    );
    addTearDown(() {
      arbitrator.dispose();
      manager.dispose();
    });
    final participant = BleSessionParticipant(
      signalArbitrator: arbitrator,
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

    expect(arbitrator.isSessionOutputEnabled, isFalse);
    expect(manager.events, ['disconnected', 'scanStopped']);
    expect(manager.disconnectReasons, [BleDisconnectReason.userDisconnect]);
  });

  test('BLE-participant-disconnects-when-safety-stop-throws', () async {
    final manager = _RecordingBleConnectionManager();
    final arbitrator = _ThrowingBleSignalArbitrator(manager);
    addTearDown(() {
      arbitrator.dispose();
      manager.dispose();
    });
    final participant = BleSessionParticipant(
      signalArbitrator: arbitrator,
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
  });

  test('BLE-participant-disconnects-when-stop-discovery-throws', () async {
    final manager = _RecordingBleConnectionManager()..stopDiscoveryError = true;
    final arbitrator = BleSignalArbitrator(
      BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
      manager,
    );
    addTearDown(() {
      arbitrator.dispose();
      manager.dispose();
    });
    final participant = BleSessionParticipant(
      signalArbitrator: arbitrator,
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
  });
}

class _ThrowingBleSignalArbitrator extends BleSignalArbitrator {
  _ThrowingBleSignalArbitrator(BleConnectionManager manager)
    : super(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      );

  @override
  Future<bool> terminateSessionOutput() async {
    throw StateError('safety stop failed');
  }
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
