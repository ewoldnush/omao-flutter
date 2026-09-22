import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/shared/widgets/omao_task_progress_dialog.dart';

void main() {
  testWidgets('shared.task-progress-dialog.non-cancellable', (tester) async {
    final context = await _pumpHost(tester);

    final handle = showOmaoTaskProgressDialog(
      context,
      title: '正在导入字幕…',
      statusLabel: '正在保存并加载字幕',
      canCancel: false,
    );
    await _pumpDialog(tester);

    expect(find.text('正在导入字幕…'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('common.task-progress.cancel'),
      findsNothing,
    );

    handle.close();
    await _pumpDialog(tester);
  });

  testWidgets('shared.task-progress-dialog.cancellable', (tester) async {
    final context = await _pumpHost(tester);
    var cancelled = false;

    showOmaoTaskProgressDialog(
      context,
      title: '正在检查更新…',
      onCancel: () => cancelled = true,
    );
    await _pumpDialog(tester);
    await tester.tap(find.text('取消'));
    await _pumpDialog(tester);

    expect(cancelled, isTrue);
  });

  testWidgets('shared.task-progress-dialog.blocks-system-back-when-requested', (
    tester,
  ) async {
    final context = await _pumpHost(tester);

    final handle = showOmaoTaskProgressDialog(
      context,
      title: '正在同步配置',
      canCancel: false,
      blockBackNavigation: true,
    );
    await _pumpDialog(tester);

    await tester.binding.handlePopRoute();
    await _pumpDialog(tester);
    expect(find.text('正在同步配置'), findsOneWidget);

    handle.close();
    await _pumpDialog(tester);
    expect(find.text('正在同步配置'), findsNothing);
  });
}

Future<BuildContext> _pumpHost(WidgetTester tester) async {
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (buildContext) {
          context = buildContext;
          return const SizedBox();
        },
      ),
    ),
  );
  return context;
}

Future<void> _pumpDialog(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}
