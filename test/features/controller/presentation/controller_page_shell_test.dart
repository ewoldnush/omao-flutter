import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_background.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_shell.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';

void main() {
  testWidgets('controller.page-shell.renders-shared-layout-and-content', (
    tester,
  ) async {
    await _pumpShell(tester);

    expect(find.byType(ControllerPageBackground), findsOneWidget);
    expect(find.byType(OmaoAppBar), findsOneWidget);
    expect(find.text('控制'), findsOneWidget);
    expect(find.text('ONE 产品内容'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.screen.back'),
      findsOneWidget,
    );
  });

  testWidgets('controller.page-shell.forwards-navigation-intent', (
    tester,
  ) async {
    var backTapCount = 0;
    await _pumpShell(
      tester,
      onBack: () => backTapCount++,
      title: 'OMAO-MIO 控制',
      backSemanticsIdentifier: 'controller.mio.back',
    );

    expect(find.text('OMAO-MIO 控制'), findsOneWidget);
    await tester.tap(find.bySemanticsIdentifier('controller.mio.back'));
    await tester.pump();

    expect(backTapCount, 1);
  });
}

Future<void> _pumpShell(
  WidgetTester tester, {
  VoidCallback? onBack,
  String title = '控制',
  String backSemanticsIdentifier = 'controller.screen.back',
}) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      home: ControllerPageShell(
        onBack: onBack,
        title: title,
        backSemanticsIdentifier: backSemanticsIdentifier,
        content: const Center(child: Text('ONE 产品内容')),
      ),
    ),
  ),
);
