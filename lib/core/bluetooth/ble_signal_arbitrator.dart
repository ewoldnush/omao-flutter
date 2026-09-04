import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logging/app_logger.dart';
import 'ble_connection_manager.dart';
import 'ble_device_protocol.dart';
import 'ble_signal_sender.dart';
import 'models/ble_signal.dart';

part 'ble_signal_arbitrator.g.dart';

/// Arbitrates signal conflicts between preset, resonance, and story sources.
/// Priority: story > resonance > preset
class BleSignalArbitrator {
  static const _tag = 'BleSignalArbitrator';

  final BleSignalSender _sender;
  final BleConnectionManager _connectionManager;

  StreamSubscription<BleConnectionState>? _connectionSub;
  SignalSource? _activeSource;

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

  BleSignalSender get sender => _sender;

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
