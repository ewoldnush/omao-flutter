import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/domain/models/import_result.dart';
import 'package:omao_app/features/resonance/presentation/screens/import/import_result_view.dart';

void main() {
  testWidgets('resonance.import.result.displays-success-and-failure-counts', (
    tester,
  ) async {
    await _pump(
      tester,
      const ImportResult(
        succeeded: [
          ImportedItem(title: '一', filePath: '/imports/one.mp3'),
          ImportedItem(title: '二', filePath: '/imports/two.mp3'),
        ],
        failed: [ImportFailure(fileName: 'broken.mp3', reason: '无法读取媒体')],
      ),
    );

    expect(find.text('导入完成，存在部分失败'), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('失败原因'), findsOneWidget);
    expect(find.text('broken.mp3'), findsOneWidget);
    expect(find.text('无法读取媒体'), findsOneWidget);
  });

  testWidgets('resonance.import.result.zero-failure-displays', (tester) async {
    await _pump(
      tester,
      const ImportResult(
        succeeded: [ImportedItem(title: '一', filePath: '/imports/one.mp3')],
      ),
    );

    expect(find.text('导入完成！'), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('失败原因'), findsNothing);
  });
}

Future<void> _pump(WidgetTester tester, ImportResult result) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportResultView(
            result: result,
            showCoverMatchEntry: false,
            onOpenCoverMatching: () {},
            onImportAgain: () {},
            onFinish: () {},
          ),
        ),
      ),
    );
