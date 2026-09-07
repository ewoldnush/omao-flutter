import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/sort_providers.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';

void main() {
  test('entry sorting changes order for every supported mode', () {
    final entries = [
      AudioEntry(
        id: 1,
        title: 'Beta',
        filePath: 'beta.mp3',
        createdAt: DateTime(2024, 1, 2),
      ),
      AudioEntry(
        id: 2,
        title: 'alpha',
        filePath: 'alpha.mp3',
        createdAt: DateTime(2024, 1, 1),
      ),
    ];

    expect(sortEntries(entries, SortMode.alphabeticalAsc).map((e) => e.id), [
      2,
      1,
    ]);
    expect(sortEntries(entries, SortMode.alphabeticalDesc).map((e) => e.id), [
      1,
      2,
    ]);
    expect(sortEntries(entries, SortMode.timeAsc).map((e) => e.id), [2, 1]);
    expect(sortEntries(entries, SortMode.timeDesc).map((e) => e.id), [1, 2]);
    expect(entries.map((e) => e.id), [1, 2]);
  });

  test('collection sorting uses title or stable collection creation id', () {
    final collections = [
      AudioCollection(id: 2, title: 'Beta', createdAt: DateTime(2024, 1, 2)),
      AudioCollection(id: 1, title: 'alpha', createdAt: DateTime(2024, 1, 1)),
    ];

    expect(
      sortCollections(collections, SortMode.alphabeticalAsc).map((c) => c.id),
      [1, 2],
    );
    expect(
      sortCollections(collections, SortMode.alphabeticalDesc).map((c) => c.id),
      [2, 1],
    );
    expect(sortCollections(collections, SortMode.timeAsc).map((c) => c.id), [
      1,
      2,
    ]);
    expect(sortCollections(collections, SortMode.timeDesc).map((c) => c.id), [
      2,
      1,
    ]);
    expect(collections.map((c) => c.id), [2, 1]);
  });
}
