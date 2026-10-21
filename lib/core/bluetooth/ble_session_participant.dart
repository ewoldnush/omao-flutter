import 'dart:async';

import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import '../session/session_shutdown_coordinator.dart';
import 'ble_connection_manager.dart';
import 'ble_signal_arbitrator.dart';

/// Session participant responsible for the BLE output boundary.
class BleSessionParticipant implements SessionParticipant {
  static const _safetyStopTimeout = Duration(seconds: 2);

  BleSessionParticipant({
    required BleSignalArbitrator signalArbitrator,
    required BleConnectionManager connectionManager,
  }) : _signalArbitrator = signalArbitrator,
       _connectionManager = connectionManager;

  final BleSignalArbitrator _signalArbitrator;
  final BleConnectionManager _connectionManager;

  @override
  String get sessionParticipantName => 'ble';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    // Finish the best-effort safety packet before requestDisconnect cancels
    // pending GATT commands. A failed safety packet must never block disconnect.
    try {
      await _signalArbitrator.terminateSessionOutput().timeout(
        _safetyStopTimeout,
      );
    } on TimeoutException {
      // The physical link is still closed below. Waiting forever for a
      // peripheral must not prevent the rest of session termination.
    } catch (error, stackTrace) {
      // A protocol/platform failure must not leave the physical connection
      // alive. The finally block below still invalidates the link.
      AppLogger().error(
        '[SessionShutdown] BLE safety stop failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      // requestDisconnect clears the user intent synchronously. It must start
      // before awaiting scan shutdown so a link-loss callback in that window
      // cannot authorize a reconnect during session termination.
      final disconnectFuture = _connectionManager.requestDisconnect(
        reason: BleDisconnectReason.userDisconnect,
      );
      try {
        await _connectionManager.stopDiscovery();
      } catch (error, stackTrace) {
        // Scan cleanup is best effort; it must not prevent the physical link
        // from being closed below.
        AppLogger().error(
          '[SessionShutdown] BLE scan stop failed',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        await disconnectFuture;
      }
    }
  }
}
