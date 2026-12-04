import 'dart:async';

import 'package:riverpod/riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import 'device_control_manager.dart' show deviceControlManagerProvider;

/// Session shutdown enters Device's one output authority before the Registry
/// tears down physical links.  It deliberately does not use the retired BLE
/// lease/arbitrator path.
final deviceOutputSessionParticipantProvider = Provider<SessionParticipant>(
  (ref) => DeviceOutputSessionParticipant(
    terminateAllSessions:
        ref.read(deviceControlManagerProvider).terminateAllSessions,
    stopDiscovery:
        () => ref.read(bleConnectionRegistryProvider).stopDiscovery(),
    disconnectAll:
        (reason) => ref
            .read(bleConnectionRegistryProvider)
            .requestDisconnectAll(reason),
  ),
);

class DeviceOutputSessionParticipant implements SessionParticipant {
  DeviceOutputSessionParticipant({
    required Future<void> Function() terminateAllSessions,
    required Future<void> Function() stopDiscovery,
    required Future<void> Function(BleDisconnectReason reason) disconnectAll,
  }) : _terminateAllSessions = terminateAllSessions,
       _stopDiscovery = stopDiscovery,
       _disconnectAll = disconnectAll;

  final Future<void> Function() _terminateAllSessions;
  final Future<void> Function() _stopDiscovery;
  final Future<void> Function(BleDisconnectReason reason) _disconnectAll;

  @override
  String get sessionParticipantName => 'device-output';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    try {
      await _terminateAllSessions();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[SessionShutdown] Device output safety stop failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      final disconnect = _disconnectAll(BleDisconnectReason.userDisconnect);
      try {
        await _stopDiscovery();
      } catch (error, stackTrace) {
        AppLogger().error(
          '[SessionShutdown] BLE scan stop failed',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        await disconnect;
      }
    }
  }
}
