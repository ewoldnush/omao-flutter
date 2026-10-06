import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/presentation/screens/import_screen.dart';
import 'package:omao_app/shared/widgets/omao_dialog.dart';

void main() {
  testWidgets('resonance.import.internal-app-bar-keeps-content-below-toolbar', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importProgressNotifierProvider.overrideWith(_SlowImportNotifier.new),
        ],
        child: const MaterialApp(home: ImportScreen()),
      ),
    );
    await tester.pump();

    expect(
      find.bySemanticsIdentifier('resonance.import.top-bar'),
      findsOneWidget,
    );
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(find.text('取消导入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resonance.import.top-bar.renders-white-title-and-help-action', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importProgressNotifierProvider.overrideWith(_IdleImportNotifier.new),
        ],
        child: const MaterialApp(home: ImportScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('资源导入'), findsOneWidget);
    expect(find.bySemanticsIdentifier('resonance.import.help'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
  });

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
    await tester.pump(const Duration(milliseconds: 250));
    expect(await response, isFalse);

    await pumpDialog();
    await tester.tap(find.byType(OmaoDialogActionButton).first);
    await tester.pump(const Duration(milliseconds: 250));
    expect(await response, isTrue);

    await pumpDialog();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(await response, isFalse);
  });

  testWidgets('resonance.import.cancel-confirmation.drives-import-state', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importProgressNotifierProvider.overrideWith(_SlowImportNotifier.new),
        ],
        child: const MaterialApp(home: ImportScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.text('取消导入'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byType(OmaoDialogActionButton).first);
    await tester.pump();
    expect(find.text('正在取消导入并清理文件...'), findsOneWidget);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('开始导入'), findsOneWidget);
  });
}

class _IdleImportNotifier extends ImportProgressNotifier {
  @override
  ImportState build() => const ImportState(status: ImportStatus.idle);
}

class _SlowImportNotifier extends ImportProgressNotifier {
  @override
  ImportState build() => const ImportState(
    status: ImportStatus.importing,
    current: 0,
    total: 1,
    preview: ImportPreview(
      sourceType: ImportSourceType.files,
      items: [
        ImportPreviewItem(
          path: '/tmp/slow.mp3',
          name: 'slow.mp3',
          type: ImportPreviewItemType.audio,
          selected: true,
          selectable: true,
        ),
      ],
    ),
  );

  @override
  Future<void> cancelImport() async {
    state = state.copyWith(status: ImportStatus.cancelling);
    await Future<void>.delayed(Duration.zero);
    state = state.copyWith(status: ImportStatus.preview);
  }
}
