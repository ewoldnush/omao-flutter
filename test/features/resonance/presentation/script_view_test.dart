import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:omao_app/features/resonance/domain/repositories/resonance_repository.dart';
import 'package:omao_app/features/resonance/presentation/widgets/script_view.dart';

void main() {
  testWidgets('resonance.script.display', (tester) async {
    await _pump(tester, path: 'script.md', contents: '# 第一幕\n角色进入房间');
    expect(find.text('# 第一幕\n角色进入房间'), findsOneWidget);

    await _pump(tester, path: null);
    expect(find.textContaining('暂无台本'), findsOneWidget);

    await _pump(tester, path: 'empty.txt', contents: '   ');
    expect(find.textContaining('暂无台本'), findsOneWidget);

    await _pump(
      tester,
      path: 'unreadable.md',
      readError: Exception('read failed'),
    );
    expect(find.textContaining('暂无台本'), findsOneWidget);
  });

  testWidgets('resonance.script.scroll', (tester) async {
    final longScript = List<String>.generate(
      160,
      (index) => '第 ${index + 1} 行台本文本，用于验证独立纵向滚动。',
    ).join('\n');
    await _pump(tester, path: 'long-script.md', contents: longScript);

    final scrollView = find.byType(SingleChildScrollView);
    expect(scrollView, findsOneWidget);
    await tester.drag(scrollView, const Offset(0, -400));
    await tester.pump();
    final scrollable = find.descendant(
      of: scrollView,
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required String? path,
  String? contents,
  Object? readError,
}) async {
  final container = ProviderContainer(
    overrides: [
      resonanceRepositoryProvider.overrideWithValue(_ScriptRepository(path)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: ScriptView(
            entryId: path?.hashCode ?? -1,
            textReader: (_) async {
              if (readError != null) throw readError;
              return contents!;
            },
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

class _ScriptRepository implements ResonanceRepository {
  _ScriptRepository(this.path);
  final String? path;
  @override
  Future<void> addEntriesToCollection(List<int> a, int b) async {}
  @override
  Future<void> addEntryToCollection(int a, int b) async {}
  @override
  Future<int> createCollection(AudioCollection a) async => 0;
  @override
  Future<void> deleteCollection(int a) async {}
  @override
  Future<void> deleteEntries(List<int> a) async {}
  @override
  Future<void> deleteEntriesCompletely(List<int> a) async {}
  @override
  Future<void> deleteEntry(int a) async {}
  @override
  Future<void> deleteEntryCompletely(int a) async {}
  @override
  Future<void> deleteScriptFilesForEntry(int a) async {}
  @override
  Future<void> deleteSignalFilesForEntry(int a) async {}
  @override
  Future<void> deleteSubtitlesForEntry(int a) async {}
  @override
  Future<void> deleteSubtitlesForEntryLanguage(int a, String b) async {}
  @override
  Future<List<AudioCollection>> getAllCollections() async => const [];
  @override
  Future<List<AudioEntry>> getAllEntries() async => const [];
  @override
  Future<List<String>> getAllCollectionTitles() async => const [];
  @override
  Future<List<String>> getAllEntryTitles() async => const [];
  @override
  Future<AudioCollection?> getCollection(int a) async => null;
  @override
  Future<AudioEntry?> getEntry(int a) async => null;
  @override
  Future<Set<int>> getCollectionIdsContainingAllEntries(List<int> a) async =>
      const {};
  @override
  Future<List<AudioEntry>> getEntriesForCollection(int a) async => const [];
  @override
  Future<String?> getScriptFilePathForEntry(int a) async => path;
  @override
  Future<String?> getSignalFilePathForEntry(int a) async => null;
  @override
  Future<List<SubtitleRef>> getSubtitlesForEntry(int a) async => const [];
  @override
  Future<int> insertEntry(AudioEntry a) async => 0;
  @override
  Future<void> insertEntries(List<AudioEntry> a) async {}
  @override
  Future<void> insertScriptFile(int a, String b) async {}
  @override
  Future<void> insertSignalFile(int a, String b) async {}
  @override
  Future<int> insertSubtitle(SubtitleRef a) async => 0;
  @override
  Future<void> removeEntryFromCollection(int a, int b) async {}
  @override
  Future<void> reorderEntriesInCollection(int a, List<int> b) async {}
  @override
  Future<void> updateCollection(AudioCollection a) async {}
  @override
  Future<void> updateEntry(AudioEntry a) async {}
  @override
  Stream<List<AudioCollection>> watchCollections() => Stream.value(const []);
  @override
  Stream<List<AudioEntry>> watchAllEntries() => Stream.value(const []);
  @override
  Stream<List<AudioEntry>> watchEntriesForCollection(int a) =>
      Stream.value(const []);
}
