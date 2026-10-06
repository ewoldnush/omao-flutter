import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/play_settings_storage.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/playlist.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resonance.playlist.add-preserves-playback-state', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );

    final notifier = _activatePlayerSession(container);

    audioPlayer.emitPlaying(true);
    await Future<void>.delayed(Duration.zero);
    notifier.addToCurrentPlaylist(_entry(1));
    expect(container.read(playerStateNotifierProvider).isPlaying, isTrue);

    audioPlayer.emitPlaying(false);
    await Future<void>.delayed(Duration.zero);
    notifier.addToCurrentPlaylist(_entry(2));
    expect(container.read(playerStateNotifierProvider).isPlaying, isFalse);
  });

  test('resonance.player.direct-all.loads-selected', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
    final allEntry = _entry(1);

    await notifier.playAllEntry(allEntry, playlistTitle: '全部音频');
    await Future<void>.delayed(Duration.zero);
    expect(playlist.currentPlaylist.items.map((item) => item.entry.id), [
      allEntry.id,
    ]);
    expect(audioPlayer.loadedEntries, [allEntry]);
    expect(audioPlayer.playCalls, 1);
  });

  test('resonance.player.repeat-mode.default-is-sequential', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    playlist.setRepeatMode(RepeatMode.listOne);
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );

    _activatePlayerSession(container);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(playlist.currentPlaylist.repeatMode, RepeatMode.sequential);
  });

  test(
    'resonance.player.repeat-mode.shuffle-preserves-playback-state',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      await Future<void>.delayed(Duration.zero);
      playlist.playEntryFromCollection(_entry(2), [
        _entry(1),
        _entry(2),
        _entry(3),
      ]);

      audioPlayer.emitPlaying(true);
      await Future<void>.delayed(Duration.zero);
      audioPlayer.resetCalls();
      await notifier.setRepeatMode(RepeatMode.shuffle);

      expect(container.read(playerStateNotifierProvider).isPlaying, isTrue);
      expect(audioPlayer.loadedEntries, isEmpty);
      expect(audioPlayer.playCalls, 0);

      await notifier.setRepeatMode(RepeatMode.sequential);
      audioPlayer.emitPlaying(false);
      await Future<void>.delayed(Duration.zero);
      audioPlayer.resetCalls();
      await notifier.setRepeatMode(RepeatMode.shuffle);

      expect(container.read(playerStateNotifierProvider).isPlaying, isFalse);
      expect(audioPlayer.loadedEntries, isEmpty);
      expect(audioPlayer.playCalls, 0);
    },
  );

  test(
    'resonance.player.shuffle.tail-manual-next-plays-reshuffled-first',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      final entries = [_entry(1), _entry(2), _entry(3), _entry(4)];
      await Future<void>.delayed(Duration.zero);
      playlist.playEntryFromCollection(entries.first, entries);
      await notifier.setRepeatMode(RepeatMode.shuffle);
      final tail = playlist.currentPlaylist.items.last;
      expect(playlist.playItem(tail.uid), isTrue);
      audioPlayer.emitPlaying(true);
      await Future<void>.delayed(Duration.zero);
      audioPlayer.resetCalls();

      await notifier.next();

      final rebuilt = playlist.currentPlaylist;
      expect(rebuilt.repeatMode, RepeatMode.shuffle);
      expect(rebuilt.currentIndex, 0);
      expect(rebuilt.currentItem!.uid, isNot(tail.uid));
      expect(audioPlayer.loadedEntries, [rebuilt.currentItem!.entry]);
      expect(audioPlayer.playCalls, 1);
    },
  );

  test(
    'resonance.player.shuffle.tail-completion-plays-reshuffled-first',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      final entries = [_entry(1), _entry(2), _entry(3), _entry(4)];
      await Future<void>.delayed(Duration.zero);
      playlist.playEntryFromCollection(entries.first, entries);
      await notifier.setRepeatMode(RepeatMode.shuffle);
      final tail = playlist.currentPlaylist.items.last;
      expect(playlist.playItem(tail.uid), isTrue);
      audioPlayer.emitPlaying(true);
      await Future<void>.delayed(Duration.zero);
      audioPlayer.resetCalls();

      audioPlayer.emitCompletion();
      await audioPlayer.nextPlay;

      final rebuilt = playlist.currentPlaylist;
      expect(rebuilt.repeatMode, RepeatMode.shuffle);
      expect(rebuilt.currentIndex, 0);
      expect(rebuilt.currentItem!.uid, isNot(tail.uid));
      expect(audioPlayer.loadedEntries, [rebuilt.currentItem!.entry]);
      expect(audioPlayer.playCalls, 1);
    },
  );

  test('resonance.player.single-entry.sequential-keeps-looping', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
    await Future<void>.delayed(Duration.zero);
    await notifier.setRepeatMode(RepeatMode.sequential);

    await notifier.playAllEntry(_entry(1), playlistTitle: '全部音频');

    expect(playlist.currentPlaylist.length, 1);
    expect(playlist.currentPlaylist.repeatMode, RepeatMode.sequential);
    expect(audioPlayer.singleTrackLoopingValues.last, isTrue);
    expect(audioPlayer.playCalls, 1);
  });

  test('resonance.player.single-entry.shuffle-keeps-looping', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
    await Future<void>.delayed(Duration.zero);
    await notifier.setRepeatMode(RepeatMode.shuffle);

    await notifier.playAllEntry(_entry(1), playlistTitle: '全部音频');

    expect(playlist.currentPlaylist.length, 1);
    expect(playlist.currentPlaylist.repeatMode, RepeatMode.shuffle);
    expect(audioPlayer.singleTrackLoopingValues.last, isTrue);
    expect(audioPlayer.playCalls, 1);
  });

  test(
    'resonance.player.direct-collection.sequential-loads-selected',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      final selected = _entry(2);
      await Future<void>.delayed(Duration.zero);
      await notifier.setRepeatMode(RepeatMode.sequential);
      playlist.addEntry(_entry(99));

      await notifier.playCollectionEntry(
        selected,
        context: [_entry(1), selected, _entry(3)],
        playlistTitle: '测试合集',
      );

      expect(playlist.currentPlaylist.currentItem!.entry, selected);
      expect(playlist.currentPlaylist.repeatMode, RepeatMode.sequential);
      expect(audioPlayer.loadedEntries, [selected]);
      expect(audioPlayer.playCalls, 1);
    },
  );

  test(
    'resonance.player.direct-collection.single-enables-track-loop',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      final selected = _entry(2);
      await Future<void>.delayed(Duration.zero);
      await notifier.setRepeatMode(RepeatMode.single);
      playlist.addEntry(_entry(99));

      await notifier.playCollectionEntry(
        selected,
        context: [_entry(1), selected, _entry(3)],
        playlistTitle: '测试合集',
      );

      expect(playlist.currentPlaylist.currentItem!.entry, selected);
      expect(playlist.currentPlaylist.repeatMode, RepeatMode.single);
      expect(audioPlayer.loadedEntries, [selected]);
      expect(audioPlayer.playCalls, 1);
      expect(audioPlayer.singleTrackLoopingValues.last, isTrue);
    },
  );

  test('resonance.player.direct-collection.shuffle-loads-selected', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
    final selected = _entry(2);
    await Future<void>.delayed(Duration.zero);
    await notifier.setRepeatMode(RepeatMode.shuffle);
    playlist.addEntry(_entry(99));

    await notifier.playCollectionEntry(
      selected,
      context: [_entry(1), selected, _entry(3)],
      playlistTitle: '测试合集',
    );

    expect(playlist.currentPlaylist.repeatMode, RepeatMode.shuffle);
    expect(playlist.currentPlaylist.currentIndex, 0);
    expect(playlist.currentPlaylist.currentItem!.entry, selected);
    expect(audioPlayer.loadedEntries, [selected]);
    expect(audioPlayer.playCalls, 1);
  });

  test('resonance.player.play-pause-delegates', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final container = _container(
      overrides: [audioPlayerServiceProvider.overrideWithValue(audioPlayer)],
    );
    final notifier = _activatePlayerSession(container);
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
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);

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
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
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
    expect(audioPlayer.beginTransitionKeepAliveCalls, 1);
    expect(audioPlayer.endTransitionKeepAliveCalls, 1);
  });

  test(
    'resonance.player.manual-next-keeps-session-alive-while-playing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audioPlayer = _FakeAudioPlayerService();
      final playlist = PlaylistService();
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
      final first = _entry(1);
      final second = _entry(2);
      playlist.playEntryFromCollection(first, [first, second]);
      audioPlayer.emitPlaying(true);
      await Future<void>.delayed(Duration.zero);
      audioPlayer.resetCalls();

      await notifier.next();

      expect(audioPlayer.loadedEntries, [second]);
      expect(audioPlayer.playCalls, 1);
      expect(audioPlayer.beginTransitionKeepAliveCalls, 1);
      expect(audioPlayer.endTransitionKeepAliveCalls, 1);
    },
  );

  test('resonance.player.clear-stops-and-resets', () async {
    SharedPreferences.setMockInitialValues({});
    final audioPlayer = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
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
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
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
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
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
      final container = _container(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioPlayer),
          playlistServiceProvider.overrideWithValue(playlist),
        ],
      );
      final notifier = _activatePlayerSession(container);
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
    final container = _container(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    final notifier = _activatePlayerSession(container);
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

PlayerStateNotifier _activatePlayerSession(ProviderContainer container) {
  container.read(sessionLifecycleProvider).beginSession('test-user');
  final player = container.read(playerStateNotifierProvider.notifier);
  player.activateSessionPlayback();
  return player;
}

ProviderContainer _container({List<Override> overrides = const []}) {
  final resources = TestResources();
  addTearDown(resources.dispose);
  return resources.providerContainer(overrides: overrides);
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playingController = StreamController<bool>.broadcast();
  final _completionController = StreamController<void>.broadcast();
  Completer<void> _nextPlay = Completer<void>();
  final loadedEntries = <AudioEntry>[];
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int beginTransitionKeepAliveCalls = 0;
  int endTransitionKeepAliveCalls = 0;
  final singleTrackLoopingValues = <bool>[];

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<void> get completionStream => _completionController.stream;

  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  void emitPlaying(bool isPlaying) => _playingController.add(isPlaying);

  void emitCompletion() => _completionController.add(null);

  Future<void> get nextPlay => _nextPlay.future;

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
    if (!_nextPlay.isCompleted) {
      _nextPlay.complete();
    }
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
  Future<void> beginTransitionKeepAlive() async {
    beginTransitionKeepAliveCalls++;
  }

  @override
  void endTransitionKeepAlive() {
    endTransitionKeepAliveCalls++;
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
  Future<void> dispose() async {
    await _playingController.close();
    await _completionController.close();
  }

  void resetCalls() {
    loadedEntries.clear();
    _nextPlay = Completer<void>();
    playCalls = 0;
    pauseCalls = 0;
    stopCalls = 0;
    beginTransitionKeepAliveCalls = 0;
    endTransitionKeepAliveCalls = 0;
  }
}

AudioEntry _entry(int id) =>
    AudioEntry(id: id, title: '条目$id', filePath: 'entry_$id.mp3');
