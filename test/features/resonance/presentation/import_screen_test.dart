import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/presentation/screens/import_screen.dart';
import 'package:omao_app/shared/widgets/omao_dialog.dart';

void main() {
  testWidgets('resonance.import.cancel-confirmation.actions', (tester) async {
    Future<bool>? response;

    Future<void> pumpDialog() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => ElevatedButton(
                  onPressed: () {
                    response = showImportCancelConfirmation(context);
                  },
                  child: const Text('打开确认'),
                ),
          ),
        ),
      );
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
    }

    await pumpDialog();
    expect(find.text('取消导入？'), findsOneWidget);
    expect(find.text('取消导入'), findsOneWidget);
    expect(find.text('继续导入'), findsOneWidget);
    await tester.tap(find.byType(OmaoDialogActionButton).last);
    await tester.pumpAndSettle();
    expect(await response, isFalse);

    await pumpDialog();
    await tester.tap(find.byType(OmaoDialogActionButton).first);
    await tester.pumpAndSettle();
    expect(await response, isTrue);

    await pumpDialog();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await response, isFalse);
  });
}
