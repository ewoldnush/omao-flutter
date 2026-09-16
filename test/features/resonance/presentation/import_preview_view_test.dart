import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/presentation/screens/import/import_preview_view.dart';

void main() {
  testWidgets('resonance.import.preview.selection-count-displays', (
    tester,
  ) async {
    var preview = _preview();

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
