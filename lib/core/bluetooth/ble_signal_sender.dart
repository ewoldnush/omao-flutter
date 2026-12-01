import 'dart:async';
import 'dart:typed_data';

import '../logging/app_logger.dart';
import 'ble_device_output_encoder.dart';
import 'ble_device_profile.dart';
import 'ble_output_dispatch.dart';
import 'ble_signal_transport.dart';
import 'gatt_command_queue.dart';
import 'models/ble_signal.dart';
import 'models/device_signal.dart';

/// Sends BLE signals at 200ms intervals via a timed queue.
class BleSignalSender {
  static const _tag = 'BleSignalSender';

  final BleDeviceOutputTransport _connectionManager;
  BleDeviceOutputEncoder? _outputEncoder;

  Timer? _timer;
  BleSignal? _currentSignal;
  DeviceSignal? _currentDeviceSignal;
  BleOutputDispatch? _currentDispatch;
  Uint8List? _lastPayload;
  bool _stopAfterCurrentSend = false;
  bool _hasLoggedDisconnectedSkip = false;
  bool _sendInFlight = false;
  // SessionLifecycle starts anonymous, so normal user output must start
  // closed and be explicitly enabled only after authentication completes.
  bool _sessionOutputEnabled = false;
  int? _sessionGeneration;

  static const sendInterval = Duration(milliseconds: 200);
  static const defaultWriteTimeout = Duration(seconds: 5);

  /// Profile-aware sender for a confirmed device session.
  ///
  /// This path accepts [DeviceSignal] and delegates both payload encoding and
  /// endpoint selection to the profile/output transport boundary.
  BleSignalSender.forProfile(
    BleDeviceOutputTransport transport,
    BleDeviceProfile profile, {
    Duration writeTimeout = defaultWriteTimeout,
  }) : _connectionManager = transport,
       _outputEncoder = BleDeviceOutputEncoder(profile),
       _writeTimeout = writeTimeout;

  final Duration _writeTimeout;

  bool get isRunning => _timer != null;

  Uint8List? get lastPayload => _lastPayload;

  BleSignal? get currentSignal => _currentSignal;

  DeviceSignal? get currentDeviceSignal => _currentDeviceSignal;

  /// Whether normal user-scoped signal output may be produced.
  bool get isSessionOutputEnabled => _sessionOutputEnabled;

  /// Whether this sender translates [DeviceSignal] through a confirmed device
  /// profile.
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
    _currentDispatch = null;
    _lastPayload = null;
    _hasLoggedDisconnectedSkip = false;
    AppLogger().debug('$_tag: stopped');
  }

  void updateSignal(BleSignal signal) {
    final outputEncoder = _outputEncoder;
    if (outputEncoder == null) {
      AppLogger().info(
        '$_tag: rejected signal without a confirmed profile binding',
      );
      return;
    }
    // Feature producers still emit BleSignal. Keep this adapter at the sender
    // boundary without leaking protocol details into controller/resonance/Story.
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
  }

  /// Updates the newest logical signal for a profile-aware sender.
  void updateDeviceSignal(DeviceSignal signal, {BleOutputDispatch? dispatch}) {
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
    _currentDispatch = dispatch;
    _stopAfterCurrentSend = _isIdleDeviceSignal(signal);
    _hasLoggedDisconnectedSkip = false;
    if (_timer == null) start();
    // Device schedules Controller waveform frames at the same 200ms cadence
    // as this sender. Waiting exclusively for this timer can starve a
    // dispatch: the next Device frame invalidates it immediately before this
    // timer observes it, then the pattern repeats forever. Send a newly
    // authorized Device dispatch once now; the periodic timer continues to
    // refresh it afterwards.
    // Queue rather than invoke inline so a caller that invalidates the
    // dispatch before yielding cannot race a stale write onto the transport.
    if (dispatch != null) unawaited(Future.microtask(_sendSignal));
  }

  Future<void> _sendSignal() async {
    if (!_sessionOutputEnabled ||
        (_currentSignal == null && _currentDeviceSignal == null) ||
        _sendInFlight) {
      return;
    }

    final deviceSignal = _currentDeviceSignal;
    final dispatch = _currentDispatch;
    if (dispatch != null && !dispatch.isStillCurrent()) {
      _clearDispatchIfCurrent(dispatch);
      return;
    }
    final isIdle = _isIdleDeviceSignal(deviceSignal!);
    if (!_connectionManager.isConnected && !isIdle) {
      if (!_hasLoggedDisconnectedSkip) {
        _hasLoggedDisconnectedSkip = true;
        AppLogger().info(
          '$_tag: [BT-Sync] skip send, device not ready '
          'levels=${deviceSignal.levels}',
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
      if (outputEncoder == null) return;
      final output = outputEncoder.encode(deviceSignal);
      final payload = output.payload;
      _lastPayload = payload;
      AppLogger().info(
        '$_tag: [BT-Sync] writeOutput '
        'profile=${output.profileId} '
        'payloadLen=${payload.length}',
      );
      final bool written;
      try {
        final sessionGeneration = _sessionGeneration;
        final transport = _connectionManager;
        final pendingWrite =
            sessionGeneration != null &&
                    transport is SessionAwareBleDeviceOutputTransport
                ? transport.writeOutputForSession(
                  output,
                  sessionGeneration: sessionGeneration,
                  isSafetyStop: isIdle,
                )
                : transport.writeOutput(output, isSafetyStop: isIdle);
        written = await pendingWrite.timeout(
          _writeTimeout,
          onTimeout: () => false,
        );
      } on GattCommandCancelled {
        // Disconnect can cancel a queued safety write. Treat it as an unsent
        // packet; the disconnected state will stop this sender shortly.
        return;
      } catch (error, stackTrace) {
        AppLogger().error(
          '$_tag: output write failed',
          error: error,
          stackTrace: stackTrace,
        );
        if (dispatch != null) _failDispatch(dispatch);
        return;
      }

      if (written && _stopAfterCurrentSend && isIdle) {
        AppLogger().debug('$_tag: idle signal sent once, stopping sender');
        stop();
      } else if (!written && dispatch != null) {
        _failDispatch(dispatch);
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
    _currentDispatch = null;
    _lastPayload = null;
    _stopAfterCurrentSend = false;
    _hasLoggedDisconnectedSkip = false;

    if (!_connectionManager.hasActiveLink) return false;

    try {
      final outputEncoder = _outputEncoder;
      if (outputEncoder == null) return false;
      return await _connectionManager.writeOutput(
        outputEncoder.encode(DeviceSignal(levels: const {})),
        isSafetyStop: true,
      );
    } on GattCommandCancelled {
      return false;
    }
  }

  bool _isIdleDeviceSignal(DeviceSignal signal) =>
      signal.levels.values.every((level) => level == 0) &&
      signal.durationMs == null &&
      signal.delayMs == null;

  void _clearDispatchIfCurrent(BleOutputDispatch dispatch) {
    if (!identical(_currentDispatch, dispatch)) return;
    _timer?.cancel();
    _timer = null;
    _currentSignal = null;
    _currentDeviceSignal = null;
    _currentDispatch = null;
  }

  void _failDispatch(BleOutputDispatch? dispatch) {
    final isCurrentDispatch =
        dispatch == null || identical(_currentDispatch, dispatch);
    if (dispatch != null && isCurrentDispatch && !dispatch.isStillCurrent()) {
      _clearDispatchIfCurrent(dispatch);
      return;
    }
    if (isCurrentDispatch) {
      _timer?.cancel();
      _timer = null;
      _currentSignal = null;
      _currentDeviceSignal = null;
      _currentDispatch = null;
    }
    // A write can fail after a newer frame has superseded it. The failure is
    // still physical evidence for the dispatch that actually started it;
    // Device decides whether that grant is still relevant.
    dispatch?.onWriteFailed();
  }
}
