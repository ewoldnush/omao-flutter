import 'dart:async';
import 'dart:typed_data';

import '../logging/app_logger.dart';
import 'ble_device_protocol.dart';
import 'ble_device_output_encoder.dart';
import 'ble_device_profile.dart';
import 'ble_signal_transport.dart';
import 'gatt_command_queue.dart';
import 'models/ble_signal.dart';
import 'models/device_signal.dart';

/// Sends BLE signals at 200ms intervals via a timed queue.
class BleSignalSender {
  static const _tag = 'BleSignalSender';

  final BleSignalTransport _connectionManager;
  final BleDeviceProtocol? _protocol;
  BleDeviceOutputEncoder? _outputEncoder;

  Timer? _timer;
  BleSignal? _currentSignal;
  DeviceSignal? _currentDeviceSignal;
  Uint8List? _lastPayload;
  bool _stopAfterCurrentSend = false;
  bool _hasLoggedDisconnectedSkip = false;
  bool _sendInFlight = false;
  // SessionLifecycle starts anonymous, so normal user output must start
  // closed and be explicitly enabled only after authentication completes.
  bool _sessionOutputEnabled = false;
  int? _sessionGeneration;

  static const sendInterval = Duration(milliseconds: 200);

  /// Legacy sender for the existing OMAO-ONE business chain.
  BleSignalSender(this._connectionManager, BleDeviceProtocol protocol)
    : _protocol = protocol,
      _outputEncoder = null;

  /// Profile-aware sender for a confirmed device session.
  ///
  /// This path accepts [DeviceSignal] and delegates both payload encoding and
  /// endpoint selection to the profile/output transport boundary.
  BleSignalSender.forProfile(
    BleDeviceOutputTransport transport,
    BleDeviceProfile profile,
  ) : _connectionManager = transport,
      _protocol = null,
      _outputEncoder = BleDeviceOutputEncoder(profile);

  /// Profile-aware sender that remains inert until a confirmed device session
  /// binds its Profile after GATT verification.
  BleSignalSender.unbound(BleDeviceOutputTransport transport)
    : _connectionManager = transport,
      _protocol = null,
      _outputEncoder = null;

  bool get isRunning => _timer != null;

  Uint8List? get lastPayload => _lastPayload;

  BleSignal? get currentSignal => _currentSignal;

  DeviceSignal? get currentDeviceSignal => _currentDeviceSignal;

  /// Whether normal user-scoped signal output may be produced.
  bool get isSessionOutputEnabled => _sessionOutputEnabled;

  /// Whether this sender translates [DeviceSignal] through a confirmed device
  /// profile instead of using the legacy OMAO-ONE protocol directly.
  bool get isProfileAware => _outputEncoder != null;

  /// Whether this sender currently has a confirmed Profile output binding.
  bool get isProfileBound => _outputEncoder != null;

  /// Binds the encoder for a newly confirmed device session.
  ///
  /// Buffered values are intentionally discarded: no output from a previous
  /// device/session may be emitted through a newly confirmed Profile.
  void bindProfile(BleDeviceProfile profile) {
    stop();
    _outputEncoder = BleDeviceOutputEncoder(profile);
  }

  /// Removes the current Session's Profile and clears pending output.
  void unbindProfile() {
    stop();
    _outputEncoder = null;
  }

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
    _currentDeviceSignal = null;
    _lastPayload = null;
    _hasLoggedDisconnectedSkip = false;
    AppLogger().debug('$_tag: stopped');
  }

  void updateSignal(BleSignal signal) {
    final outputEncoder = _outputEncoder;
    if (_protocol == null) {
      if (outputEncoder == null) {
        AppLogger().info(
          '$_tag: rejected signal without a confirmed profile binding',
        );
        return;
      }
      // Feature producers still emit BleSignal. Keep this adapter at the
      // sender boundary during migration, without leaking protocol details
      // back into controller/resonance/Story code.
      updateDeviceSignal(
        DeviceSignal(
          levels: {
            DeviceSignalOutput.swing: signal.swing,
            DeviceSignalOutput.vibration: signal.vibration,
          },
          durationMs: signal.durationMs,
          delayMs: signal.delayMs,
        ),
      );
      return;
    }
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

  /// Updates the newest logical signal for a profile-aware sender.
  void updateDeviceSignal(DeviceSignal signal) {
    if (_protocol != null) {
      throw StateError('Legacy sender requires updateSignal');
    }
    if (_outputEncoder == null) {
      AppLogger().info(
        '$_tag: rejected device signal without a confirmed profile binding',
      );
      return;
    }
    if (!_sessionOutputEnabled) {
      AppLogger().info(
        '$_tag: rejected device signal after session output was terminated',
      );
      return;
    }
    _currentDeviceSignal = signal;
    _stopAfterCurrentSend = _isIdleDeviceSignal(signal);
    _hasLoggedDisconnectedSkip = false;
    if (_timer == null) start();
  }

  Future<void> _sendSignal() async {
    if (!_sessionOutputEnabled ||
        (_currentSignal == null && _currentDeviceSignal == null) ||
        _sendInFlight) {
      return;
    }

    final signal = _currentSignal;
    final deviceSignal = _currentDeviceSignal;
    final isIdle =
        signal != null
            ? _isIdleSignal(signal)
            : _isIdleDeviceSignal(deviceSignal!);
    if (!_connectionManager.isConnected && !isIdle) {
      if (!_hasLoggedDisconnectedSkip) {
        _hasLoggedDisconnectedSkip = true;
        AppLogger().info(
          '$_tag: [BT-Sync] skip send, device not ready '
          'swing=${signal?.swing ?? deviceSignal?.levelOf(DeviceSignalOutput.swing)} '
          'vibration=${signal?.vibration ?? deviceSignal?.levelOf(DeviceSignalOutput.vibration)}',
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
      final outputEncoder = _outputEncoder;
      if (outputEncoder == null && _protocol == null) return;
      final payload =
          outputEncoder == null
              ? _protocol!.encodeSignal(signal!)
              : outputEncoder.encode(deviceSignal!).payload;
      _lastPayload = payload;
      AppLogger().info(
        '$_tag: [BT-Sync] writePayload '
        'profile=${outputEncoder == null ? 'legacy' : outputEncoder.encode(deviceSignal!).profileId} '
        'payloadLen=${payload.length}',
      );
      final bool written;
      try {
        if (outputEncoder != null) {
          final transport = _connectionManager;
          if (transport is! BleDeviceOutputTransport) {
            throw StateError(
              'Profile-aware sender requires BleDeviceOutputTransport',
            );
          }
          final output = outputEncoder.encode(deviceSignal!);
          final sessionGeneration = _sessionGeneration;
          written =
              sessionGeneration != null &&
                      transport is SessionAwareBleDeviceOutputTransport
                  ? await transport.writeOutputForSession(
                    output,
                    sessionGeneration: sessionGeneration,
                    isSafetyStop: isIdle,
                  )
                  : await transport.writeOutput(output, isSafetyStop: isIdle);
        } else {
          final sessionGeneration = _sessionGeneration;
          final transport = _connectionManager;
          written =
              sessionGeneration != null &&
                      transport is SessionAwareBleSignalTransport
                  ? await transport.writePayloadForSession(
                    payload,
                    sessionGeneration: sessionGeneration,
                    isSafetyStop: isIdle,
                  )
                  : await _connectionManager.writePayload(
                    payload,
                    isSafetyStop: isIdle,
                  );
        }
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
    return _stopAndSendSafetyStop();
  }

  /// Stops scheduled normal output and queues one zero-strength packet.
  ///
  /// Unlike [terminateSessionOutput], this keeps the account output gate open
  /// so a newly granted output lease can start after the safety write. The
  /// caller is responsible for not submitting normal output until this future
  /// completes successfully.
  Future<bool> stopAndSendSafetyStop() => _stopAndSendSafetyStop();

  Future<bool> _stopAndSendSafetyStop() async {
    _timer?.cancel();
    _timer = null;
    _currentSignal = null;
    _currentDeviceSignal = null;
    _lastPayload = null;
    _stopAfterCurrentSend = false;
    _hasLoggedDisconnectedSkip = false;

    if (!_connectionManager.hasActiveLink) return false;

    try {
      final outputEncoder = _outputEncoder;
      if (outputEncoder == null && _protocol == null) return false;
      if (outputEncoder != null) {
        final transport = _connectionManager;
        if (transport is! BleDeviceOutputTransport) return false;
        return await transport.writeOutput(
          outputEncoder.encode(DeviceSignal(levels: const {})),
          isSafetyStop: true,
        );
      }
      const safetySignal = BleSignal(
        swing: 0,
        vibration: 0,
        source: SignalSource.preset,
      );
      return await _connectionManager.writePayload(
        _protocol!.encodeSignal(safetySignal),
        isSafetyStop: true,
      );
    } on GattCommandCancelled {
      return false;
    }
  }

  bool _isIdleSignal(BleSignal signal) {
    return signal.swing == 0 && signal.vibration == 0 && !signal.usesTimedMode;
  }

  bool _isIdleDeviceSignal(DeviceSignal signal) =>
      signal.levels.values.every((level) => level == 0) &&
      signal.durationMs == null &&
      signal.delayMs == null;
}
