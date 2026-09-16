import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_surface_visibility.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_connection_notice_listener.dart';

void main() {
  testWidgets('core.bluetooth.scan-empty-notice.shows-on-flutter-surfaces', (
    tester,
  ) async {
    final flow = await _pumpListener(tester, unityVisible: false);

    flow.emit(const ControllerConnectionFlowState(infoMessage: '未搜索到设备'));
    await tester.pump();

    expect(find.text('未搜索到设备'), findsOneWidget);
    expect(flow.state.infoMessage, isNull);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'core.bluetooth.scan-empty-notice.suppresses-while-unity-visible',
    (tester) async {
      final flow = await _pumpListener(tester, unityVisible: true);

      flow.emit(const ControllerConnectionFlowState(infoMessage: '未搜索到设备'));
      await tester.pump();

      expect(find.text('未搜索到设备'), findsNothing);
      expect(flow.state.infoMessage, isNull);
    },
  );
}

Future<_MutableControllerConnectionFlow> _pumpListener(
  WidgetTester tester, {
  required bool unityVisible,
}) async {
  late _MutableControllerConnectionFlow flow;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        controllerConnectionFlowProvider.overrideWith(
          () => flow = _MutableControllerConnectionFlow(),
        ),
        unitySurfaceVisibleProvider.overrideWith((ref) => unityVisible),
      ],
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        home: const ControllerConnectionNoticeListener(
          child: Scaffold(body: SizedBox()),
        ),
      ),
    ),
  );
  return flow;
}

class _MutableControllerConnectionFlow
    extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() =>
      const ControllerConnectionFlowState();

  void emit(ControllerConnectionFlowState next) => state = next;
}
