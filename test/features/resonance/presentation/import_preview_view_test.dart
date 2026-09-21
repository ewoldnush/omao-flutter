import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/services/zip_password_verifier.dart';
import 'package:omao_app/features/resonance/presentation/screens/import/import_preview_view.dart';

void main() {
  testWidgets('resonance.import.preview.selection-count-displays', (
    tester,
  ) async {
    var preview = _preview();
    final passwordController = TextEditingController();
    addTearDown(passwordController.dispose);

    Future<void> pump() => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportPreviewView(
            state: ImportState(status: ImportStatus.preview, preview: preview),
            onReselect: () {},
            onImport: () {},
            onToggle: (path) {
              preview = preview.copyWith(
                items:
                    preview.items
                        .map(
                          (item) =>
                              item.path == path
                                  ? item.copyWith(selected: !item.selected)
                                  : item,
                        )
                        .toList(),
              );
            },
            onSelectAll: () {
              preview = preview.copyWith(
                items:
                    preview.items
                        .map(
                          (item) =>
                              item.selectable
                                  ? item.copyWith(selected: true)
                                  : item,
                        )
                        .toList(),
              );
            },
            onInvertSelection: () {
              preview = preview.copyWith(
                items:
                    preview.items
                        .map(
                          (item) =>
                              item.selectable
                                  ? item.copyWith(selected: !item.selected)
                                  : item,
                        )
                        .toList(),
              );
            },
            passwordController: passwordController,
            onZipPasswordChanged: (_) {},
          ),
        ),
      ),
    );

    await pump();
    expect(find.text('已选 1/3'), findsOneWidget);

    await tester.tap(find.text('全选'));
    await pump();
    expect(find.text('已选 3/3'), findsOneWidget);

    await tester.tap(find.text('反选'));
    await pump();
    expect(find.text('已选 0/3'), findsOneWidget);

    await tester.tap(find.text('audio.mp3'));
    await pump();
    expect(find.text('已选 1/3'), findsOneWidget);
  });

  testWidgets('resonance.import.zip.preview.password-required-guides-entry', (
    tester,
  ) async {
    final passwordController = TextEditingController();
    addTearDown(passwordController.dispose);
    var importCount = 0;
    Future<void> pump(String? password, ZipPasswordCheckStatus checkStatus) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImportPreviewView(
                state: ImportState(
                  status: ImportStatus.preview,
                  zipPassword: password,
                  zipPasswordCheckStatus: checkStatus,
                  preview: _preview().copyWith(
                    sourceType: ImportSourceType.zip,
                    archivePath: '/tmp/protected.zip',
                    requiresZipPassword: true,
                  ),
                ),
                onReselect: () {},
                onImport: () => importCount++,
                onToggle: (_) {},
                onSelectAll: () {},
                onInvertSelection: () {},
                passwordController: passwordController,
                onZipPasswordChanged: (_) {},
              ),
            ),
          ),
        );

    await pump(null, ZipPasswordCheckStatus.unchecked);
    expect(find.text('该压缩包受密码保护'), findsOneWidget);
    expect(find.bySemanticsLabel('压缩包密码'), findsOneWidget);
    expect(find.byType(ElevatedButton), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );

    await pump('secret', ZipPasswordCheckStatus.unchecked);
    expect(find.text('验证密码'), findsNothing);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );

    await pump('wrong', ZipPasswordCheckStatus.rejected);
    expect(find.text('密码错误，请重新输入'), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );

    await pump('secret', ZipPasswordCheckStatus.accepted);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );
    await tester.tap(find.text('开始导入'));
    expect(importCount, 1);

    await pump('unknown', ZipPasswordCheckStatus.unsupported);
    expect(find.text('当前格式无法快速验证，将在导入时最终确认。'), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'resonance.import.preview.extraction-progress-is-visibly-moving',
    (tester) async {
      final passwordController = TextEditingController();
      addTearDown(passwordController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImportPreviewView(
              state: ImportState(
                status: ImportStatus.importing,
                current: -1,
                total: 0,
                preview: _preview().copyWith(sourceType: ImportSourceType.zip),
              ),
              onReselect: () {},
              onImport: () {},
              onToggle: (_) {},
              onSelectAll: () {},
              onInvertSelection: () {},
              passwordController: passwordController,
              onZipPasswordChanged: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('正在解压...'), findsOneWidget);
      expect(find.bySemanticsLabel('导入处理中，请稍候'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final segment = find.byKey(
        const ValueKey('resonance.import.busy-progress.segment'),
      );
      final firstOffset =
          tester.widget<Transform>(segment).transform.getTranslation().x;
      await tester.pump(const Duration(milliseconds: 400));
      final secondOffset =
          tester.widget<Transform>(segment).transform.getTranslation().x;
      expect(secondOffset, isNot(firstOffset));
    },
  );

  testWidgets('resonance.import.preview.item-progress-remains-visibly-moving', (
    tester,
  ) async {
    final passwordController = TextEditingController();
    addTearDown(passwordController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportPreviewView(
            state: ImportState(
              status: ImportStatus.importing,
              current: 12,
              total: 12,
              preview: _preview(),
            ),
            onReselect: () {},
            onImport: () {},
            onToggle: (_) {},
            onSelectAll: () {},
            onInvertSelection: () {},
            passwordController: passwordController,
            onZipPasswordChanged: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('正在导入 12/12'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('导入处理中，请稍候'), findsOneWidget);
    final segment = find.byKey(
      const ValueKey('resonance.import.busy-progress.segment'),
    );
    final firstOffset =
        tester.widget<Transform>(segment).transform.getTranslation().x;
    await tester.pump(const Duration(milliseconds: 400));
    final secondOffset =
        tester.widget<Transform>(segment).transform.getTranslation().x;
    expect(secondOffset, isNot(firstOffset));
  });

  testWidgets('resonance.import.preview.shows-and-invokes-cancel', (
    tester,
  ) async {
    final passwordController = TextEditingController();
    addTearDown(passwordController.dispose);
    var cancelCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportPreviewView(
            state: ImportState(
              status: ImportStatus.importing,
              current: -1,
              preview: _preview().copyWith(sourceType: ImportSourceType.zip),
            ),
            onReselect: () {},
            onImport: () {},
            onToggle: (_) {},
            onSelectAll: () {},
            onInvertSelection: () {},
            passwordController: passwordController,
            onZipPasswordChanged: (_) {},
            onCancel: () => cancelCount++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('取消导入'));
    expect(cancelCount, 1);
  });

  testWidgets('resonance.import.preview.hides-footer-while-keyboard-is-open', (
    tester,
  ) async {
    final passwordController = TextEditingController();
    addTearDown(passwordController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            child: ImportPreviewView(
              state: ImportState(
                status: ImportStatus.preview,
                preview: _preview().copyWith(
                  sourceType: ImportSourceType.zip,
                  requiresZipPassword: true,
                ),
              ),
              onReselect: () {},
              onImport: () {},
              onToggle: (_) {},
              onSelectAll: () {},
              onInvertSelection: () {},
              passwordController: passwordController,
              onZipPasswordChanged: (_) {},
              keyboardVisible: true,
            ),
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('开始导入'), findsNothing);
    expect(find.text('重新选择'), findsNothing);
  });
}

ImportPreview _preview() => const ImportPreview(
  sourceType: ImportSourceType.files,
  items: [
    ImportPreviewItem(
      path: '/imports/audio.mp3',
      name: 'audio.mp3',
      type: ImportPreviewItemType.audio,
      selected: true,
      selectable: true,
    ),
    ImportPreviewItem(
      path: '/imports/audio.srt',
      name: 'audio.srt',
      type: ImportPreviewItemType.subtitle,
      selected: false,
      selectable: true,
    ),
    ImportPreviewItem(
      path: '/imports/cover.jpg',
      name: 'cover.jpg',
      type: ImportPreviewItemType.cover,
      selected: false,
      selectable: true,
    ),
    ImportPreviewItem(
      path: '/imports/readme.docx',
      name: 'readme.docx',
      type: ImportPreviewItemType.unsupported,
      selected: false,
      selectable: false,
    ),
  ],
);
