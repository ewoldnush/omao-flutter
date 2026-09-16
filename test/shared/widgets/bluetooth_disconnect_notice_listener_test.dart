import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/platform/unity_surface_visibility.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/shared/widgets/bluetooth_disconnect_notice_listener.dart';

void main() {
  testWidgets('core.bluetooth.disconnect-notice.shows-on-flutter-surfaces', (
    tester,
  ) async {
    final manager = _NoticeBleConnectionManager();
    addTearDown(manager.dispose);

    await _pumpListener(tester, manager: manager, unityVisible: false);
    manager.emit(BleConnectionState.ready);
    manager.emit(BleConnectionState.disconnected);
    await tester.pump();

    expect(find.text('蓝牙已断开'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'core.bluetooth.disconnect-notice.suppresses-while-unity-visible',
    (tester) async {
      final manager = _NoticeBleConnectionManager();
      addTearDown(manager.dispose);

      await _pumpListener(tester, manager: manager, unityVisible: true);
      manager.emit(BleConnectionState.ready);
      manager.emit(BleConnectionState.disconnected);
      await tester.pump();

      expect(find.text('蓝牙已断开'), findsNothing);
    },
  );
}

Future<void> _pumpListener(
  WidgetTester tester, {
  required _NoticeBleConnectionManager manager,
  required bool unityVisible,
}) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        bleConnectionManagerProvider.overrideWithValue(manager),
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

class _NoticeBleConnectionManager extends BleConnectionManager {
  _NoticeBleConnectionManager();

  final _states = StreamController<BleConnectionState>.broadcast();
  BleConnectionState _state = BleConnectionState.disconnected;

  @override
  BleConnectionState get connectionState => _state;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  void emit(BleConnectionState state) {
    _state = state;
    _states.add(state);
  }

  @override
  Future<void> dispose() async {
    await _states.close();
  }
}
