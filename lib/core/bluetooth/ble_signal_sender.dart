import 'dart:async';
import 'dart:typed_data';

import '../logging/app_logger.dart';
import 'ble_device_protocol.dart';
import 'ble_signal_transport.dart';
import 'gatt_command_queue.dart';
import 'models/ble_signal.dart';

/// Sends BLE signals at 200ms intervals via a timed queue.
class BleSignalSender {
  static const _tag = 'BleSignalSender';

  final BleSignalTransport _connectionManager;
  final BleDeviceProtocol _protocol;

  Timer? _timer;
  BleSignal? _currentSignal;
  Uint8List? _lastPayload;
  bool _stopAfterCurrentSend = false;
  bool _hasLoggedDisconnectedSkip = false;
  bool _sendInFlight = false;
  // SessionLifecycle starts anonymous, so normal user output must start
  // closed and be explicitly enabled only after authentication completes.
  bool _sessionOutputEnabled = false;
  int? _sessionGeneration;

  static const sendInterval = Duration(milliseconds: 200);

  BleSignalSender(this._connectionManager, this._protocol);

  bool get isRunning => _timer != null;

  Uint8List? get lastPayload => _lastPayload;

  BleSignal? get currentSignal => _currentSignal;

  /// Whether normal user-scoped signal output may be produced.
  bool get isSessionOutputEnabled => _sessionOutputEnabled;

  /// Reopens normal signal output for a newly initialized account session.
  void activateSessionOutput({int? sessionGeneration}) {
    _sessionOutputEnabled = true;
    _sessionGeneration = sessionGeneration;
  }

  void start() {
    if (!_sessionOutputEnabled) return;
    if (_timer != null) return;
    _timer = Timer.periodic(sendInterval, (_) => _sendSignal());
    AppLogger().debug('$_tag: started');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _currentSignal = null;
    _lastPayload = null;
    _hasLoggedDisconnectedSkip = false;
    AppLogger().debug('$_tag: stopped');
  }

  void updateSignal(BleSignal signal) {
    if (!_sessionOutputEnabled) {
      AppLogger().info(
        '$_tag: rejected signal after session output was terminated '
        'source=${signal.source.name}',
      );
      return;
    }
    _currentSignal = signal;
    _stopAfterCurrentSend = _isIdleSignal(signal);
    _hasLoggedDisconnectedSkip = false;
    AppLogger().info(
      '$_tag: [BT-Sync] updateSignal source=${signal.source.name} '
      'swing=${signal.swing} vibration=${signal.vibration} '
      'connected=${_connectionManager.isConnected} '
      'senderRunning=$isRunning ts=${DateTime.now().toIso8601String()}',
    );
    if (_timer == null) {
      start();
    }
  }

  Future<void> _sendSignal() async {
    if (!_sessionOutputEnabled || _currentSignal == null || _sendInFlight) {
      return;
    }

    final signal = _currentSignal!;
    final isIdle = _isIdleSignal(signal);
    if (!_connectionManager.isConnected && !isIdle) {
      if (!_hasLoggedDisconnectedSkip) {
        _hasLoggedDisconnectedSkip = true;
        AppLogger().info(
          '$_tag: [BT-Sync] skip send, device not ready '
          'swing=${signal.swing} vibration=${signal.vibration}',
        );
      }
      return;
    }
    if (!_connectionManager.hasActiveLink) {
      if (isIdle) {
        AppLogger().info(
          '$_tag: [BT-Sync] idle signal skipped, not connected, stopping sender',
        );
        stop();
      }
      return;
    }

    _sendInFlight = true;
    _hasLoggedDisconnectedSkip = false;
    try {
      final payload = _protocol.encodeSignal(signal);
      _lastPayload = payload;
      AppLogger().info(
        '$_tag: [BT-Sync] writePayload source=${signal.source.name} '
        'swing=${signal.swing} vibration=${signal.vibration} '
        'payloadLen=${payload.length}',
      );
      final bool written;
      try {
        final sessionGeneration = _sessionGeneration;
        written =
            sessionGeneration != null &&
                    _connectionManager is SessionAwareBleSignalTransport
                ? await _connectionManager.writePayloadForSession(
                  payload,
                  sessionGeneration: sessionGeneration,
                  isSafetyStop: isIdle,
                )
                : await _connectionManager.writePayload(
                  payload,
                  isSafetyStop: isIdle,
                );
      } on GattCommandCancelled {
        // Disconnect can cancel a queued safety write. Treat it as an unsent
        // packet; the disconnected state will stop this sender shortly.
        return;
      }

      if (written && _stopAfterCurrentSend && isIdle) {
        AppLogger().debug('$_tag: idle signal sent once, stopping sender');
        stop();
      }
    } finally {
      _sendInFlight = false;
    }
  }

  /// Stops normal output permanently for the current account session and sends
  /// one best-effort zero-strength safety packet before the link is closed.
  ///
  /// This bypasses the normal output gate intentionally: zero output is the
  /// only packet permitted after session termination begins.
  Future<bool> terminateSessionOutput() async {
    _sessionOutputEnabled = false;
    _sessionGeneration = null;
    _timer?.cancel();
    _timer = null;
    _currentSignal = null;
    _lastPayload = null;
    _stopAfterCurrentSend = false;
    _hasLoggedDisconnectedSkip = false;

    if (!_connectionManager.hasActiveLink) return false;

    const safetySignal = BleSignal(
      swing: 0,
      vibration: 0,
      source: SignalSource.preset,
    );
    try {
      return await _connectionManager.writePayload(
        _protocol.encodeSignal(safetySignal),
        isSafetyStop: true,
      );
    } on GattCommandCancelled {
      return false;
    }
  }

  bool _isIdleSignal(BleSignal signal) {
    return signal.swing == 0 && signal.vibration == 0 && !signal.usesTimedMode;
  }
}
