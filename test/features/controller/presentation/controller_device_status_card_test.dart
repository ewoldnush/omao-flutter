import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_device_status_card.dart';

void main() {
  testWidgets(
    'controller.connection.status-card.omits-global-device-selector',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerDeviceStatusCard(
                deviceName: 'OMAO ONE',
                batteryLevel: 80,
                connectionStatus: DeviceConnectionStatus.connected,
                onConnectionTap: () {},
              ),
            ),
          ),
        ),
      );

      final selector = find.bySemanticsLabel('选择当前操作设备');
      expect(selector, findsNothing);
    },
  );

  testWidgets('controller.connection.status-card.transitions.disable-toggle', (
    tester,
  ) async {
    var taps = 0;
    for (final transition in <
      (DeviceConnectionStatus status, String statusLabel, String buttonLabel)
    >[
      (DeviceConnectionStatus.connecting, '设备连接中', '连接中'),
      (DeviceConnectionStatus.disconnecting, '设备正在断开', '断开中'),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerDeviceStatusCard(
                deviceName: 'OMAO MIO',
                batteryLevel: 80,
                connectionStatus: transition.$1,
                onConnectionTap: () => taps++,
              ),
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel(transition.$2), findsOneWidget);
      final toggle = find.bySemanticsLabel(transition.$3);
      expect(
        tester.getSemantics(toggle).flagsCollection.isEnabled,
        Tristate.isFalse,
      );

      await tester.tap(toggle);
      await tester.pump();
    }

    expect(taps, 0);
  });
}
