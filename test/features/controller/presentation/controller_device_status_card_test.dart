import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_device_status_card.dart';

void main() {
  testWidgets(
    'controller.connection.current-device-selector.invokes-target-picker',
    (tester) async {
      var didRequestPicker = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerDeviceStatusCard(
                deviceName: 'OMAO ONE',
                batteryLevel: 80,
                connectionStatus: DeviceConnectionStatus.connected,
                onConnectionTap: () {},
                onEditTap: () => didRequestPicker = true,
              ),
            ),
          ),
        ),
      );

      final selector = find.bySemanticsLabel('选择当前操作设备');
      expect(selector, findsOneWidget);

      await tester.tap(selector);

      expect(didRequestPicker, isTrue);
    },
  );
}
