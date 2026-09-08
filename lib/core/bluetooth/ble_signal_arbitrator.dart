import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logging/app_logger.dart';
import 'ble_connection_manager.dart';
import 'ble_device_protocol.dart';
import 'ble_signal_sender.dart';
import 'models/ble_signal.dart';

part 'ble_signal_arbitrator.g.dart';

/// Serializes signal writes from preset, resonance, and story sources.
///
/// Normal ownership is explicitly selected by the control coordinator. The
/// enum order is retained only as a compatibility fallback before any owner
/// has been selected, so it must not encode normal product behavior.
class BleSignalArbitrator {
  static const _tag = 'BleSignalArbitrator';

  final BleSignalSender _sender;
  final BleConnectionManager _connectionManager;

  StreamSubscription<BleConnectionState>? _connectionSub;
  SignalSource? _activeSource;
  SignalSource? _exclusiveSource;
  SignalSource? _authorizedSource;
  var _hasExplicitSourceAuthorization = false;

  BleSignalArbitrator(this._sender, this._connectionManager) {
    _connectionSub = _connectionManager.connectionStateStream.listen((state) {
      AppLogger().info(
        '$_tag: [BT-Sync] connectionState=$state '
        'isConnected=${_connectionManager.isConnected} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      if (state == BleConnectionState.disconnected ||
          state == BleConnectionState.degraded) {
        _onDisconnected();
      } else if (state == BleConnectionState.ready) {
        // Every new/recovered connection session starts from zero. This avoids
        // replaying a stale non-zero signal after a link loss.
        _activeSource = null;
        _sender.updateSignal(
          const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
        );
      }
    });
  }

  SignalSource? get activeSource => _activeSource;

  SignalSource? get exclusiveSource => _exclusiveSource;

  /// Source currently allowed by the control coordinator. `null` means no
  /// normal source is allowed once explicit authorization has been set.
  SignalSource? get authorizedSource => _authorizedSource;

  BleSignalSender get sender => _sender;

  /// Selects the only non-exclusive source allowed to write BLE signals.
  ///
  /// This is the normal ownership path used by [SignalModeNotifier]. A source
  /// that was active before the hand-off is stopped instead of being allowed to
  /// win later by enum ordering.
  void authorizeSource(SignalSource? source) {
    _hasExplicitSourceAuthorization = true;
    _authorizedSource = source;
    if (_exclusiveSource != null || _activeSource == source) return;

    _activeSource = null;
    _sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
  }

  void submitSignal(BleSignal signal) {
    if (_shouldAccept(signal.source)) {
      _activeSource = signal.source;
      _sender.updateSignal(signal);
      AppLogger().info(
        '$_tag: [BT-Sync] accepted ${signal.source.name} '
        'swing=${signal.swing} vibration=${signal.vibration} '
        'connected=${_connectionManager.isConnected} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    } else {
      AppLogger().info(
        '$_tag: [BT-Sync] rejected ${signal.source.name} '
        'active=${_activeSource?.name} '
        'swing=${signal.swing} vibration=${signal.vibration} '
        'ts=${DateTime.now().toIso8601String()}',
      );
    }
  }

  void releaseSource(SignalSource source) {
    if (_activeSource == source) {
      AppLogger().info(
        '$_tag: [BT-Sync] released ${source.name} '
        'ts=${DateTime.now().toIso8601String()}',
      );
      _activeSource = null;
      _sender.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
    }
  }

  /// Blocks every other producer until [endExclusiveControl] is called.
  ///
  /// Story enters this state before Unity sends its first packet, so an old
  /// preset or resonance timer cannot resume output during that gap.
  void beginExclusiveControl(SignalSource source) {
    _hasExplicitSourceAuthorization = true;
    _authorizedSource = source;
    _exclusiveSource = source;
    if (_activeSource != source) {
      _activeSource = null;
      _sender.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
    }
  }

  void endExclusiveControl(SignalSource source) {
    if (_exclusiveSource != source) return;
    _exclusiveSource = null;
    releaseSource(source);
  }

  /// Restarts the BLE sender after Unity show/hide cycles that call [stop].
  void prepareForStorySession() {
    if (!_connectionManager.isConnected) {
      AppLogger().info(
        '$_tag: [BT-Sync] prepareForStorySession skipped, not connected '
        'ts=${DateTime.now().toIso8601String()}',
      );
      return;
    }

    _sender.start();
    AppLogger().info(
      '$_tag: [BT-Sync] prepareForStorySession sender restarted '
      'running=${_sender.isRunning} ts=${DateTime.now().toIso8601String()}',
    );
  }

  bool _shouldAccept(SignalSource source) {
    final exclusiveSource = _exclusiveSource;
    if (exclusiveSource != null) return source == exclusiveSource;

    if (_hasExplicitSourceAuthorization) {
      return source == _authorizedSource;
    }

    // Compatibility fallback for callers that have not been migrated to the
    // coordinator yet. Product-mode transitions must never rely on this.
    if (_activeSource == null) return true;
    return source.index >= _activeSource!.index;
  }

  void _onDisconnected() {
    AppLogger().info(
      '$_tag: [BT-Sync] arbitrator onDisconnected '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _activeSource = null;
    _sender.stop();
  }

  void dispose() {
    _connectionSub?.cancel();
    _sender.stop();
  }
}

@Riverpod(keepAlive: true)
BleSignalArbitrator bleSignalArbitrator(Ref ref) {
  final connectionManager = ref.watch(bleConnectionManagerProvider);
  final protocol = BleDeviceProtocol();
  final sender = BleSignalSender(connectionManager, protocol);
  final arbitrator = BleSignalArbitrator(sender, connectionManager);
  ref.onDispose(arbitrator.dispose);
  return arbitrator;
}
