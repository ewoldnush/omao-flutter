import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';

void main() {
  test(
    'core.bluetooth.platform-adapter.transient-state.ignores-disconnect',
    () async {
      final states = StreamController<BluetoothConnectionState>();
      addTearDown(states.close);

      final values = mapPlatformConnectionState(states.stream).toList();
      states
        ..add(BluetoothConnectionState.connecting)
        ..add(BluetoothConnectionState.connected)
        ..add(BluetoothConnectionState.disconnecting)
        ..add(BluetoothConnectionState.disconnected)
        ..close();

      expect(await values, [true, false]);
    },
  );
}
