import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/screens/first_connection_screen.dart';
import 'package:omao_app/shared/widgets/omao_back_button.dart';

void main() {
  testWidgets(
    'controller.first-connection.internal-app-bar-keeps-content-below-toolbar',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerConnectionFlowProvider.overrideWith(
              () => _FirstConnectionFlow(),
            ),
          ],
          child: const MaterialApp(home: FirstConnectionScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('控制'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('controller.first-connection.back'),
        findsOneWidget,
      );
      expect(tester.getSize(find.byType(AppBar)).height, 56);
      expect(tester.getSize(find.byType(OmaoBackButton)), const Size(40, 40));
      expect(tester.getTopLeft(find.byType(OmaoBackButton)).dx, 20);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        Colors.transparent,
      );
      expect(find.text('暂无已配对设备，快快添加吧～'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FirstConnectionFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => const ControllerConnectionFlowState(
    connectionStatus: DeviceConnectionStatus.disconnected,
  );
}
