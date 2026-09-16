import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/presentation/screens/import/import_source_view.dart';

void main() {
  testWidgets('resonance.import.zip.password-entry-and-submit', (tester) async {
    final controller = TextEditingController();
    String? submittedPassword;
    var usePassword = false;

    Future<void> pump() => tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder:
              (context, setState) => Scaffold(
                body: ImportSourceView(
                  isPicking: false,
                  isImporting: false,
                  useZipPassword: usePassword,
                  passwordController: controller,
                  onPasswordToggle:
                      (value) => setState(() => usePassword = value),
                  onPickFiles: () {},
                  onPickZip: (password) => submittedPassword = password,
                ),
              ),
        ),
      ),
    );

    await pump();
    expect(find.bySemanticsLabel('压缩包密码'), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    expect(find.bySemanticsLabel('压缩包密码'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  secret  ');
    await tester.tap(find.text('压缩包导入'));
    expect(submittedPassword, 'secret');

    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.tap(find.text('压缩包导入'));
    expect(submittedPassword, isNull);
    controller.dispose();
  });
}
