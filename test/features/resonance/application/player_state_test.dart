import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/play_settings_storage.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/playlist.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resonance.playlist.add-preserves-playback-state', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();

    audioPlayer.emitPlaying(true);
    await Future<void>.delayed(Duration.zero);
    notifier.addToCurrentPlaylist(_entry(1));
    expect(container.read(playerStateNotifierProvider).isPlaying, isTrue);

    audioPlayer.emitPlaying(false);
    await Future<void>.delayed(Duration.zero);
    notifier.addToCurrentPlaylist(_entry(2));
    expect(container.read(playerStateNotifierProvider).isPlaying, isFalse);
  });

  test('resonance.player.direct-tap-autoplays', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();
    final allEntry = _entry(1);
    final collectionFirst = _entry(2);
    final collectionSelected = _entry(3);

    await notifier.playAllEntry(
      allEntry,
      context: [allEntry, collectionFirst],
      playlistTitle: '全部音频',
    );
    await Future<void>.delayed(Duration.zero);
    expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
      allEntry.id,
      collectionFirst.id,
    ]);
    expect(audioPlayer.loadedEntries, [allEntry]);
    expect(audioPlayer.playCalls, 1);

    await notifier.playCollectionEntry(
      collectionSelected,
      context: [collectionFirst, collectionSelected],
      playlistTitle: '测试合集',
    );
    await Future<void>.delayed(Duration.zero);
    expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
      collectionFirst.id,
      collectionSelected.id,
    ]);
    expect(playlist.currentPlaylist.currentIndex, 1);
    expect(audioPlayer.loadedEntries, [allEntry, collectionSelected]);
    expect(audioPlayer.playCalls, 2);
  });

  test('resonance.player.play-pause-delegates', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final container = ProviderContainer(
      overrides: [audioPlayerServiceProvider.overrideWithValue(audioPlayer)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();
    audioPlayer.resetCalls();

    await notifier.play();
    await notifier.pause();

    expect(audioPlayer.playCalls, 1);
    expect(audioPlayer.pauseCalls, 1);
  });

  test('resonance.playlist.repeat-mode-unified-writes', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);

    await notifier.setRepeatMode(RepeatMode.single);
    expect(playlist.currentPlaylist.repeatMode, RepeatMode.single);
    expect(audioPlayer.singleTrackLoopingValues.last, isTrue);
    expect(await PlaySettingsStorage().getRepeatMode(), RepeatMode.single);

    await notifier.setRepeatMode(RepeatMode.sequential);
    expect(playlist.currentPlaylist.repeatMode, RepeatMode.sequential);
    expect(audioPlayer.singleTrackLoopingValues.last, isFalse);
    expect(await PlaySettingsStorage().getRepeatMode(), RepeatMode.sequential);
  });

  test('resonance.player.next-previous-autoplay', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();
    final first = _entry(1);
    final second = _entry(2);
    final third = _entry(3);
    playlist.playEntryFromCollection(second, [first, second, third]);
    audioPlayer.resetCalls();

    await notifier.next();
    expect(playlist.currentPlaylist.currentItem!.entry, third);
    expect(audioPlayer.loadedEntries, [third]);
    expect(audioPlayer.playCalls, 0);

    await notifier.previous();
    expect(playlist.currentPlaylist.currentItem!.entry, second);
    expect(audioPlayer.loadedEntries, [third, second]);
    expect(audioPlayer.playCalls, 1);
  });

  test('resonance.player.clear-stops-and-resets', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    playlist.addEntry(_entry(1));
    audioPlayer.resetCalls();

    await notifier.clearPlaylist();

    expect(playlist.currentPlaylist.isEmpty, isTrue);
    expect(audioPlayer.stopCalls, 1);
    expect(container.read(playerStateNotifierProvider).currentEntry, isNull);
    expect(container.read(playerStateNotifierProvider).isPlaying, isFalse);
  });

  test('resonance.playlist.remove-non-current', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    final first = _entry(1);
    final current = _entry(2);
    final removed = _entry(3);
    playlist.playEntryFromCollection(current, [first, current, removed]);
    final removedUid = playlist.currentPlaylist.items.last.uid;
    audioPlayer.resetCalls();

    await notifier.removeFromPlaylist(removedUid);

    expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
      first.id,
      current.id,
    ]);
    expect(playlist.currentPlaylist.currentItem!.entry, current);
    expect(audioPlayer.loadedEntries, isEmpty);
    expect(audioPlayer.playCalls, 0);
  });

  test('resonance.playlist.remove-current-next-preserves-state', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();
    final current = _entry(1);
    final next = _entry(2);
    final last = _entry(3);
    playlist.playEntryFromCollection(current, [current, next, last]);
    playlist.setRepeatMode(RepeatMode.listOne);
    audioPlayer.emitPlaying(true);
    await Future<void>.delayed(Duration.zero);
    final currentUid = playlist.currentPlaylist.currentItem!.uid;
    audioPlayer.resetCalls();

    await notifier.removeFromPlaylist(currentUid);

    expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
      next.id,
      last.id,
    ]);
    expect(playlist.currentPlaylist.currentItem!.entry, next);
    expect(playlist.currentPlaylist.repeatMode, RepeatMode.listOne);
    expect(audioPlayer.loadedEntries, [next]);
    expect(audioPlayer.playCalls, 1);
  });

  test(
    'resonance.playlist.remove-current-tail-wraps-first-preserves-paused',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = ProviderContainer(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(playerStateNotifierProvider.notifier);
      notifier.activateSessionPlayback();
      final first = _entry(1);
      final current = _entry(2);
      playlist.playEntryFromCollection(current, [first, current]);
      playlist.setRepeatMode(RepeatMode.single);
      final currentUid = playlist.currentPlaylist.currentItem!.uid;
      audioPlayer.resetCalls();

      await notifier.removeFromPlaylist(currentUid);

      expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
        first.id,
      ]);
      expect(playlist.currentPlaylist.currentItem!.entry, first);
      expect(playlist.currentPlaylist.repeatMode, RepeatMode.single);
      expect(audioPlayer.loadedEntries, [first]);
      expect(audioPlayer.playCalls, 0);
    },
  );

  test('resonance.playlist.remove-current-only-stops', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = ProviderContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();
    final entry = _entry(1);
    playlist.addEntry(entry);
    final currentUid = playlist.currentPlaylist.currentItem!.uid;
    audioPlayer.emitPlaying(true);
    await Future<void>.delayed(Duration.zero);
    audioPlayer.resetCalls();

    await notifier.removeFromPlaylist(currentUid);

    expect(playlist.currentPlaylist.isEmpty, isTrue);
    expect(audioPlayer.stopCalls, 1);
    expect(container.read(playerStateNotifierProvider).isPlaying, isFalse);
  });
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playingController = StreamController<bool>.broadcast();
  final loadedEntries = <AudioEntry>[];
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  final singleTrackLoopingValues = <bool>[];

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<void> get completionStream => const Stream.empty();

  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  void emitPlaying(bool isPlaying) => _playingController.add(isPlaying);

  @override
  Future<void> initialize() async {}

  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async {
    loadedEntries.add(entry);
    return null;
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {
    singleTrackLoopingValues.add(enabled);
  }

  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}

  @override
  Future<void> dispose() => _playingController.close();

  void resetCalls() {
    loadedEntries.clear();
    playCalls = 0;
    pauseCalls = 0;
    stopCalls = 0;
  }
}

AudioEntry _entry(int id) =>
    AudioEntry(id: id, title: '条目$id', filePath: 'entry_$id.mp3');
