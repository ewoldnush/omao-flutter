import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/models/audio_collection.dart';
import '../../domain/models/audio_entry.dart';
import 'import_providers.dart';

part 'sort_providers.g.dart';

enum SortMode { alphabeticalAsc, alphabeticalDesc, timeAsc, timeDesc }

List<AudioEntry> sortEntries(List<AudioEntry> entries, SortMode mode) {
  final sorted = List<AudioEntry>.of(entries);
  switch (mode) {
    case SortMode.alphabeticalAsc:
      sorted.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    case SortMode.alphabeticalDesc:
      sorted.sort(
        (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
      );
    case SortMode.timeAsc:
      sorted.sort(
        (a, b) =>
            (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)),
      );
    case SortMode.timeDesc:
      sorted.sort(
        (a, b) =>
            (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
      );
  }
  return sorted;
}

List<AudioCollection> sortCollections(
  List<AudioCollection> collections,
  SortMode mode,
) {
  final sorted = List<AudioCollection>.of(collections);
  switch (mode) {
    case SortMode.alphabeticalAsc:
      sorted.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    case SortMode.alphabeticalDesc:
      sorted.sort(
        (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
      );
    case SortMode.timeAsc:
      sorted.sort(
        (a, b) =>
            (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)),
      );
    case SortMode.timeDesc:
      sorted.sort(
        (a, b) =>
            (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
      );
  }
  return sorted;
}

@riverpod
class SortModeNotifier extends _$SortModeNotifier {
  @override
  SortMode build() => SortMode.timeDesc;

  void setSortMode(SortMode mode) {
    if (state != mode) {
      ref.read(recentlyImportedEntryIdsProvider.notifier).state = const [];
    }
    state = mode;
  }
}
