import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/playlist.dart';

void main() {
  late PlaylistService service;

  setUp(() => service = PlaylistService());
  tearDown(() => service.dispose());

  test('resonance.playlist.direct-all.new-entry-inserts-and-selects', () {
    final previous = _entry(1);
    final selected = _entry(3);
    service.addEntry(previous);

    service.playEntryFromAll(selected);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      previous.id,
      selected.id,
    ]);
    expect(playlist.currentIndex, 1);
    expect(playlist.currentItem!.entry.id, selected.id);
  });

  test('resonance.playlist.direct-all.empty-creates-single-entry', () {
    final entry = _entry(1);

    service.playEntryFromAll(entry);

    expect(service.currentPlaylist.items.map((item) => item.entry.id), [
      entry.id,
    ]);
    expect(service.currentPlaylist.currentItem!.entry.id, entry.id);
  });

  test('resonance.playlist.direct-all.existing-moves-and-selects', () {
    final first = _entry(1);
    final current = _entry(2);
    final existing = _entry(3);
    final last = _entry(4);
    service.playEntryFromCollection(current, [existing, current, first, last]);

    service.playEntryFromAll(existing);

    expect(service.currentPlaylist.items.map((item) => item.entry.id), [
      current.id,
      existing.id,
      first.id,
      last.id,
    ]);
    expect(service.currentPlaylist.currentItem!.entry.id, existing.id);
  });

  test('resonance.playlist.direct-collection.sequential-rebuilds', () {
    final previous = _entry(1);
    final first = _entry(2);
    final selected = _entry(3);
    final last = _entry(4);
    service.addEntry(previous);

    service.playEntryFromCollection(selected, [first, selected, last]);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      first.id,
      selected.id,
      last.id,
    ]);
    expect(playlist.currentIndex, 1);
    expect(playlist.currentItem!.entry.id, selected.id);
    expect(playlist.repeatMode, RepeatMode.sequential);
  });

  test('resonance.playlist.direct-collection.single-rebuilds', () {
    final previous = _entry(1);
    final first = _entry(2);
    final selected = _entry(3);
    final last = _entry(4);
    service.addEntry(previous);
    service.setRepeatMode(RepeatMode.single);

    service.playEntryFromCollection(selected, [first, selected, last]);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      first.id,
      selected.id,
      last.id,
    ]);
    expect(playlist.currentIndex, 1);
    expect(playlist.currentItem!.entry.id, selected.id);
    expect(playlist.repeatMode, RepeatMode.single);
  });

  test('resonance.playlist.direct-collection.empty-rebuilds-sequential', () {
    final first = _entry(1);
    final middle = _entry(2);
    final selected = _entry(3);

    service.playEntryFromCollection(selected, [first, middle, selected]);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      first.id,
      middle.id,
      selected.id,
    ]);
    expect(playlist.currentIndex, 2);
    expect(playlist.currentItem!.entry.id, selected.id);
    expect(playlist.repeatMode, RepeatMode.sequential);
  });

  test(
    'resonance.playlist.direct-collection.shuffle-rebuilds-complete-cycle',
    () {
      final previous = _entry(1);
      final first = _entry(2);
      final selected = _entry(3);
      final next = _entry(4);
      final last = _entry(5);
      final collection = [first, selected, next, last];
      service.addEntry(previous);
      service.setRepeatMode(RepeatMode.shuffle);

      service.playEntryFromCollection(selected, collection);

      final playlist = service.currentPlaylist;
      expect(playlist.repeatMode, RepeatMode.shuffle);
      expect(playlist.currentIndex, 0);
      expect(playlist.currentItem!.entry.id, selected.id);
      expect(
        playlist.items.map((item) => item.entry.id).toSet(),
        collection.map((entry) => entry.id).toSet(),
      );
      expect(playlist.items, hasLength(collection.length));

      final playedIds = <int>[];
      for (var index = 0; index < collection.length; index++) {
        playedIds.add(service.currentPlaylist.currentItem!.entry.id);
        if (index < collection.length - 1) {
          expect(service.next(), isTrue);
        }
      }
      expect(playedIds.toSet(), collection.map((entry) => entry.id).toSet());
      expect(playedIds, hasLength(collection.length));
    },
  );

  test('resonance.playlist.add-after-current.new-entry', () {
    final first = _entry(1);
    final current = _entry(2);
    final last = _entry(3);
    final added = _entry(4);
    service.playEntryFromCollection(current, [first, current, last]);
    final currentUid = service.currentPlaylist.currentItem!.uid;

    service.addEntry(added);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      first.id,
      current.id,
      added.id,
      last.id,
    ]);
    expect(playlist.currentItem!.uid, currentUid);
  });

  test('resonance.playlist.add-after-current.existing-entry', () {
    final first = _entry(1);
    final current = _entry(2);
    final existing = _entry(3);
    final last = _entry(4);
    service.playEntryFromCollection(current, [existing, current, first, last]);
    final currentUid = service.currentPlaylist.currentItem!.uid;

    service.addEntry(existing);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.entry.id), [
      current.id,
      existing.id,
      first.id,
      last.id,
    ]);
    expect(
      playlist.items.where((item) => item.entry.id == existing.id),
      hasLength(1),
    );
    expect(playlist.currentItem!.uid, currentUid);
  });

  test('resonance.playlist.add-after-current.empty-playlist', () {
    final entry = _entry(1);

    service.addEntry(entry);

    expect(service.currentPlaylist.items.map((item) => item.entry.id), [
      entry.id,
    ]);
    expect(service.currentPlaylist.currentIndex, 0);
  });

  test('resonance.playlist.repeat-mode-preserves-current', () {
    final first = _entry(1);
    final current = _entry(2);
    final last = _entry(3);
    service.playEntryFromCollection(current, [first, current, last]);

    for (final expectedMode in [
      RepeatMode.single,
      RepeatMode.shuffle,
      RepeatMode.listOne,
      RepeatMode.sequential,
    ]) {
      expect(service.cycleRepeatMode(), expectedMode);
      expect(service.currentPlaylist.currentItem!.entry.id, current.id);
    }
  });

  test('resonance.playlist.repeat-mode.single-preserves-queue', () {
    final entries = [_entry(1), _entry(2), _entry(3)];
    final current = entries[1];
    service.playEntryFromCollection(current, entries);
    final beforeUids =
        service.currentPlaylist.items.map((item) => item.uid).toList();

    service.setRepeatMode(RepeatMode.single);

    final playlist = service.currentPlaylist;
    expect(playlist.repeatMode, RepeatMode.single);
    expect(playlist.items.map((item) => item.uid), beforeUids);
    expect(playlist.currentItem!.entry.id, current.id);
  });

  test('resonance.playlist.repeat-mode.shuffle-reorders-upcoming', () {
    final entries = [_entry(1), _entry(2), _entry(3), _entry(4)];
    final current = entries[1];
    service.playEntryFromCollection(current, entries);
    final beforeUids =
        service.currentPlaylist.items.map((item) => item.uid).toSet();

    service.setRepeatMode(RepeatMode.shuffle);

    final playlist = service.currentPlaylist;
    expect(playlist.repeatMode, RepeatMode.shuffle);
    expect(playlist.currentIndex, 0);
    expect(playlist.currentItem!.entry.id, current.id);
    expect(playlist.items.length, entries.length);
    expect(playlist.items.map((item) => item.uid).toSet(), beforeUids);
  });

  test('resonance.playlist.shuffle.next-before-tail-keeps-order', () {
    final entries = [_entry(1), _entry(2), _entry(3), _entry(4)];
    service.playEntryFromCollection(entries.first, entries);
    service.setRepeatMode(RepeatMode.shuffle);
    final beforeUids =
        service.currentPlaylist.items.map((item) => item.uid).toList();
    final expectedNextUid = beforeUids[1];

    expect(service.next(), isTrue);

    final playlist = service.currentPlaylist;
    expect(playlist.items.map((item) => item.uid), beforeUids);
    expect(playlist.currentItem!.uid, expectedNextUid);
  });

  test('resonance.playlist.tail-next-by-repeat-mode.wraps', () {
    for (final mode in [
      RepeatMode.single,
      RepeatMode.sequential,
      RepeatMode.listOne,
    ]) {
      final first = _entry(1);
      final last = _entry(2);
      service.playEntryFromCollection(last, [first, last]);
      service.setRepeatMode(mode);

      expect(service.next(), isTrue, reason: '$mode should advance at tail');
      expect(service.currentPlaylist.currentItem!.entry.id, first.id);
      expect(service.currentPlaylist.repeatMode, mode);
      service.clear();
    }
  });

  test('resonance.playlist.tail-next-by-repeat-mode.shuffle-rebuilds', () {
    final entries = [_entry(1), _entry(2), _entry(3), _entry(4)];
    service.playEntryFromCollection(entries.first, entries);
    service.setRepeatMode(RepeatMode.shuffle);
    final tail = service.currentPlaylist.items.last;
    expect(service.playItem(tail.uid), isTrue);
    final previousUids =
        service.currentPlaylist.items.map((item) => item.uid).toSet();

    expect(service.next(), isTrue);

    final playlist = service.currentPlaylist;
    expect(playlist.repeatMode, RepeatMode.shuffle);
    expect(playlist.currentIndex, 0);
    expect(playlist.currentItem!.uid, isNot(tail.uid));
    expect(
      playlist.items.map((item) => item.entry.id).toSet(),
      entries.map((entry) => entry.id).toSet(),
    );
    expect(playlist.items.map((item) => item.uid).toSet(), previousUids);
    expect(
      playlist.items.map((item) => item.entry.id).toSet(),
      hasLength(entries.length),
    );
  });
}

AudioEntry _entry(int id) =>
    AudioEntry(id: id, title: '条目$id', filePath: 'entry_$id.mp3');
