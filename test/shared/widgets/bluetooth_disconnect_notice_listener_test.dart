import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/platform/unity_surface_visibility.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/shared/widgets/bluetooth_disconnect_notice_listener.dart';

void main() {
  testWidgets('core.bluetooth.disconnect-notice.shows-on-flutter-surfaces', (
    tester,
  ) async {
    final connections = _NoticeConnections();
    addTearDown(connections.dispose);

    await _pumpListener(tester, connections: connections, unityVisible: false);
    connections.emit(BleConnectionState.ready);
    connections.emit(BleConnectionState.disconnected);
    await tester.pump();

    expect(find.text('蓝牙已断开'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'core.bluetooth.disconnect-notice.suppresses-while-unity-visible',
    (tester) async {
      final connections = _NoticeConnections();
      addTearDown(connections.dispose);

      await _pumpListener(tester, connections: connections, unityVisible: true);
      connections.emit(BleConnectionState.ready);
      connections.emit(BleConnectionState.disconnected);
      await tester.pump();

      expect(find.text('蓝牙已断开'), findsNothing);
    },
  );
}

Future<void> _pumpListener(
  WidgetTester tester, {
  required _NoticeConnections connections,
  required bool unityVisible,
}) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        bleManagedConnectionsStreamProvider.overrideWithValue(
          connections.stream,
        ),
        unitySurfaceVisibleProvider.overrideWith((ref) => unityVisible),
      ],
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        home: const BluetoothDisconnectNoticeListener(
          child: Scaffold(body: SizedBox()),
        ),
      ),
    ),
  );
}

class _NoticeConnections {
  final _controller = StreamController<List<BleManagedConnection>>.broadcast();

  Stream<List<BleManagedConnection>> get stream => _controller.stream;

  void emit(BleConnectionState state) => _controller.add(<BleManagedConnection>[
    BleManagedConnection(
      logicalDeviceId: 'logical-device',
      platformDeviceId: 'platform-device',
      identityType: BleLogicalDeviceIdentityType.platformDeviceId,
      connectionSessionId: 1,
      state: state,
      displayName: 'Test device',
      isOutputAvailable: state == BleConnectionState.ready,
      deviceInfo: const <String, dynamic>{},
      serialNumber: null,
      connectionRecord: BleConnectionRecordContext(
        profileId: 'test-profile',
        connectionSessionId: 1,
        connectedAt: DateTime(2026),
      ),
    ),
  ]);

  Future<void> dispose() => _controller.close();
}
