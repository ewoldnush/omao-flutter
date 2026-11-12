import 'dart:async';

import 'ble_device_profile.dart';
import 'ble_device_read_decoder.dart';
import 'ble_device_session.dart';
import 'ble_gatt_session.dart';

/// Session-bound telemetry reader. Optional/missing endpoints are ignored;
/// malformed registered values become [BleTelemetryDecodeFailure] events.
class BleDeviceTelemetryMonitor {
  BleDeviceTelemetryMonitor({
    BleDeviceReadDecoder decoder = const BleDeviceReadDecoder(),
  }) : _decoder = decoder;

  final BleDeviceReadDecoder _decoder;
  final _events = StreamController<BleTelemetryDecodeResult>.broadcast();
  final _subscriptions = <StreamSubscription<List<int>>>[];
  BleDeviceSession? _session;

  Stream<BleTelemetryDecodeResult> get events => _events.stream;

  Future<void> start(BleDeviceSession session) async {
    await closeSubscriptions();
    final profile = session.confirmedProfile;
    final gatt = session.gattSession;
    if (session.state != BleDeviceSessionState.ready ||
        profile == null ||
        gatt == null) {
      throw StateError('Telemetry monitor requires a ready confirmed session');
    }
    _session = session;
    for (final role in BleDeviceReadDecoder.supportedRoles) {
      final definition = profile.configuration.characteristicFor(role);
      final serviceUuid = definition?.serviceUuid;
      if (definition == null || serviceUuid == null) continue;
      final ref = BleGattCharacteristicRef(
        serviceUuid: serviceUuid,
        characteristicUuid: definition.characteristicUuid,
      );
      if (definition.supports(BleGattAccess.read)) {
        try {
          _emit(role, await gatt.read(ref));
        } catch (_) {
          _emitTransportFailure(
            role,
            BleTelemetryTransportFailureReason.readFailed,
          );
        }
      }
      if (definition.supports(BleGattAccess.notify)) {
        try {
          final notifications = await gatt.subscribe(ref);
          _subscriptions.add(
            notifications.listen((bytes) {
              if (identical(_session, session)) _emit(role, bytes);
            }),
          );
        } catch (_) {
          _emitTransportFailure(
            role,
            BleTelemetryTransportFailureReason.subscribeFailed,
          );
        }
      }
    }
  }

  void _emit(BleCharacteristicRole role, List<int> bytes) {
    final event = _decoder.decode(role, bytes);
    if (event != null && !_events.isClosed) _events.add(event);
  }

  void _emitTransportFailure(
    BleCharacteristicRole role,
    BleTelemetryTransportFailureReason reason,
  ) {
    if (!_events.isClosed) {
      _events.add(BleTelemetryTransportFailure(role: role, reason: reason));
    }
  }

  Future<void> closeSubscriptions() async {
    _session = null;
    final subscriptions = List<StreamSubscription<List<int>>>.from(
      _subscriptions,
    );
    _subscriptions.clear();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  }

  Future<void> close() async {
    await closeSubscriptions();
    await _events.close();
  }
}
