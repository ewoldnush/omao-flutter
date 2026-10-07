import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/theme/app_icons.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';
import 'package:omao_app/shared/widgets/omao_back_button.dart';

void main() {
  test('shared.app-bar.preferred-size-includes-top-padding', () {
    const appBar = OmaoAppBar(toolbarHeight: 44, topPadding: 12);

    expect(appBar.preferredSize.height, 56);
  });

  testWidgets('shared.app-bar.renders-default-back-button-and-title', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(appBar: OmaoAppBar(title: '页面标题'))),
    );

    expect(find.text('页面标题'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
  });

  testWidgets('shared.app-bar.back-button.size-is-40', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(appBar: OmaoAppBar(title: '页面标题'))),
    );

    expect(tester.getSize(find.byType(OmaoBackButton)), const Size(40, 40));
  });

  testWidgets('shared.app-bar.back-button.left-inset-is-20', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(appBar: OmaoAppBar(title: '页面标题'))),
    );

    expect(tester.getTopLeft(find.byType(OmaoBackButton)).dx, 20);
  });

  testWidgets('shared.app-bar.can-hide-back-button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(appBar: OmaoAppBar(title: '首页', showBackButton: false)),
      ),
    );

    expect(find.text('首页'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsNothing);
  });

  testWidgets('shared.app-bar.prefers-custom-leading-and-title-widget', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          appBar: OmaoAppBar(
            leading: Icon(Icons.close, key: Key('custom-leading')),
            titleWidget: Text('自定义标题', key: Key('custom-title')),
            semanticsIdentifier: 'unused.default.back',
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('custom-leading')), findsOneWidget);
    expect(find.byKey(const Key('custom-title')), findsOneWidget);
    expect(find.bySemanticsIdentifier('unused.default.back'), findsNothing);
  });

  testWidgets('shared.app-bar.back-button.preserves-action-and-semantics', (
    tester,
  ) async {
    var backCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: OmaoAppBar(
            title: '页面标题',
            onBack: () => backCalls++,
            semanticLabel: '返回上一页',
            semanticsIdentifier: 'test.app-bar.back',
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('返回上一页'), findsOneWidget);
    await tester.tap(find.bySemanticsIdentifier('test.app-bar.back'));
    expect(backCalls, 1);
  });

  testWidgets('shared.app-bar.actions.render-by-state', (tester) async {
    var showAction = true;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          return MaterialApp(
            home: Scaffold(
              appBar: OmaoAppBar(
                showBackButton: false,
                actions:
                    showAction
                        ? [
                          const SizedBox(
                            key: Key('test.app-bar.action'),
                            width: 40,
                            height: 40,
                          ),
                        ]
                        : const [],
              ),
              body: Builder(
                builder:
                    (context) => ElevatedButton(
                      onPressed: () => setState(() => showAction = false),
                      child: const Text('切换操作'),
                    ),
              ),
            ),
          );
        },
      ),
    );

    expect(find.byKey(const Key('test.app-bar.action')), findsOneWidget);
    await tester.tap(find.text('切换操作'));
    await tester.pump();
    expect(find.byKey(const Key('test.app-bar.action')), findsNothing);
    expect(find.bySemanticsIdentifier('common.back'), findsNothing);
  });

  testWidgets('shared.app-bar.primary-false.renders-internal-toolbar', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                OmaoAppBar(primary: false, title: '内部标题'),
                Expanded(child: Text('业务内容')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('内部标题'), findsOneWidget);
    expect(find.text('业务内容'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(tester.getSize(find.byType(AppBar)).height, 56);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared.app-bar.primary-true.keeps-scaffold-app-bar-contract', (
    tester,
  ) async {
    const appBar = OmaoAppBar(primary: true, title: 'Scaffold 标题');

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(appBar: appBar, body: Text('正文'))),
    );

    expect(find.text('Scaffold 标题'), findsOneWidget);
    expect(find.text('正文'), findsOneWidget);
    expect(appBar.preferredSize.height, 56);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('shared.app-bar.back-style.white-resolves-white-asset', () {
    expect(
      AppIcons.backButtonWhite,
      'assets/figma/icons/button_back_white.svg',
    );
    expect(AppIcons.backButtonDark, 'assets/figma/icons/button_back_dark.svg');
  });
}
