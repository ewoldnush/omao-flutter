import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/presentation/widgets/audio_entry_action_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  testWidgets('resonance.entry.delete.runtime-playlist.removes-noncurrent', (
    tester,
  ) async {
    final harness = await _DeleteHarness.create(tester, entryCount: 3);
    addTearDown(harness.dispose);
    final current = harness.entries[1];
    final deleted = harness.entries[2];
    await harness.start(current);
    harness.audio.emitPlaying(true);
    await tester.pump();
    harness.audio.resetCalls();
    var playlistWasCleanedBeforeDelete = false;
    harness.repository.onBeforeDelete = (id) {
      playlistWasCleanedBeforeDelete = harness.playlist.currentPlaylist.items
          .every((item) => item.entry.id != id);
    };

    await harness.deleteFromAll(deleted);

    expect(playlistWasCleanedBeforeDelete, isTrue);
    expect(
      harness.playlist.currentPlaylist.items.map((item) => item.entry.id),
      [harness.entries[0].id, current.id],
    );
    expect(harness.playlist.currentPlaylist.currentItem!.entry.id, current.id);
    expect(harness.audio.loadedEntries, isEmpty);
    expect(harness.audio.stopCalls, 0);
    expect(harness.playerState.currentEntry!.id, current.id);
    expect(harness.playerState.isPlaying, isTrue);
    expect(await harness.repository.getEntry(deleted.id), isNull);
  });

  testWidgets(
    'resonance.entry.delete.runtime-playlist.current-advances-preserving-play-state',
    (tester) async {
      final harness = await _DeleteHarness.create(tester, entryCount: 3);
      addTearDown(harness.dispose);
      final current = harness.entries.first;
      final next = harness.entries[1];
      await harness.start(current);
      harness.audio.emitPlaying(true);
      await tester.pump();
      harness.audio.resetCalls();
      var playlistWasCleanedBeforeDelete = false;
      harness.repository.onBeforeDelete = (id) {
        playlistWasCleanedBeforeDelete = harness.playlist.currentPlaylist.items
            .every((item) => item.entry.id != id);
      };

      await harness.deleteFromAll(current);

      expect(playlistWasCleanedBeforeDelete, isTrue);
      expect(harness.playlist.currentPlaylist.currentItem!.entry.id, next.id);
      expect(harness.audio.loadedEntries, [next]);
      expect(harness.audio.playCalls, 1);
      expect(harness.playerState.currentEntry!.id, next.id);
      expect(harness.playerState.isPlaying, isTrue);
      expect(await harness.repository.getEntry(current.id), isNull);
    },
  );

  testWidgets(
    'resonance.entry.delete.runtime-playlist.current-tail-wraps-preserving-paused',
    (tester) async {
      final harness = await _DeleteHarness.create(tester, entryCount: 3);
      addTearDown(harness.dispose);
      final current = harness.entries.last;
      final first = harness.entries.first;
      await harness.start(current);
      harness.audio.resetCalls();

      await harness.deleteFromAll(current);

      expect(harness.playlist.currentPlaylist.currentItem!.entry.id, first.id);
      expect(harness.audio.loadedEntries, [first]);
      expect(harness.audio.playCalls, 0);
      expect(harness.playerState.currentEntry!.id, first.id);
      expect(harness.playerState.isPlaying, isFalse);
      expect(await harness.repository.getEntry(current.id), isNull);
    },
  );

  testWidgets(
    'resonance.entry.delete.runtime-playlist.current-only-stops-and-resets',
    (tester) async {
      final harness = await _DeleteHarness.create(tester, entryCount: 1);
      addTearDown(harness.dispose);
      final current = harness.entries.single;
      await harness.start(current);
      harness.audio.emitPlaying(true);
      harness.audio.emitPosition(const Duration(seconds: 12));
      harness.audio.emitDuration(const Duration(minutes: 3));
      await tester.pump();
      harness.audio.resetCalls();

      await harness.deleteFromAll(current);

      expect(harness.playlist.currentPlaylist.isEmpty, isTrue);
      expect(harness.audio.stopCalls, 1);
      expect(harness.playerState.currentEntry, isNull);
      expect(harness.playerState.isPlaying, isFalse);
      expect(harness.playerState.position, Duration.zero);
      expect(harness.playerState.duration, Duration.zero);
      expect(await harness.repository.getEntry(current.id), isNull);
    },
  );
}

class _DeleteHarness {
  _DeleteHarness._(
    this.resources,
    this.container,
    this.repository,
    this.playlist,
    this.audio,
    this.entries,
    this.context,
    this.tester,
  );

  final TestResources resources;
  final ProviderContainer container;
  final _RecordingRepository repository;
  final PlaylistService playlist;
  final _FakeAudioPlayerService audio;
  final List<AudioEntry> entries;
  final BuildContext context;
  final WidgetTester tester;

  PlayerState get playerState => container.read(playerStateNotifierProvider);

  static Future<_DeleteHarness> create(
    WidgetTester tester, {
    required int entryCount,
  }) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final database = resources.own(TestDatabase(), (db) => db.close());
    final root = Directory.current;
    final repository = _RecordingRepository(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: '${root.path}/imports',
        userRoot: root.path,
      ),
    );
    final entries = <AudioEntry>[];
    for (var index = 0; index < entryCount; index++) {
      final title = '条目${index + 1}';
      final id = await repository.insertEntry(
        AudioEntry(id: 0, title: title, filePath: '${root.path}/$title.mp3'),
      );
      entries.add(
        AudioEntry(id: id, title: title, filePath: '${root.path}/$title.mp3'),
      );
    }
    final audio = _FakeAudioPlayerService();
    final playlist = PlaylistService();
    resources.own(audio, (audio) => audio.dispose());
    final container = resources.providerContainer(
      overrides: [
        resonanceRepositoryProvider.overrideWithValue(repository),
        audioPlayerServiceProvider.overrideWithValue(audio),
        playlistServiceProvider.overrideWithValue(playlist),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('delete-test-user');
    container
        .read(playerStateNotifierProvider.notifier)
        .activateSessionPlayback();
    late BuildContext context;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (buildContext) {
                context = buildContext;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return _DeleteHarness._(
      resources,
      container,
      repository,
      playlist,
      audio,
      entries,
      context,
      tester,
    );
  }

  Future<void> start(AudioEntry entry) {
    playlist.playEntryFromCollection(entry, entries);
    return container
        .read(playerStateNotifierProvider.notifier)
        .playAllEntry(entry, playlistTitle: '全部音频');
  }

  Future<void> deleteFromAll(AudioEntry entry) async {
    unawaited(AudioEntryActionSheet.show(context, entry: entry));
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsIdentifier('resonance.audio.action.delete'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsIdentifier('common.dialog.confirm'));
    await tester.pumpAndSettle();
  }

  Future<void> dispose() => resources.dispose();
}

class _RecordingRepository extends ResonanceRepositoryImpl {
  _RecordingRepository(super.dao, super.paths);

  void Function(int id)? onBeforeDelete;

  @override
  Future<void> deleteEntryCompletely(int id) async {
    onBeforeDelete?.call(id);
    await super.deleteEntryCompletely(id);
  }
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playing = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();
  final loadedEntries = <AudioEntry>[];
  int playCalls = 0;
  int stopCalls = 0;

  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration?> get durationStream => _duration.stream;
  @override
  Stream<void> get completionStream => const Stream.empty();
  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  void emitPlaying(bool value) => _playing.add(value);
  void emitPosition(Duration value) => _position.add(value);
  void emitDuration(Duration value) => _duration.add(value);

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
  Future<void> play() async => playCalls++;
  @override
  Future<void> stop() async => stopCalls++;
  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}
  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}
  @override
  Future<void> dispose() async {
    await _playing.close();
    await _position.close();
    await _duration.close();
  }

  void resetCalls() {
    loadedEntries.clear();
    playCalls = 0;
    stopCalls = 0;
  }
}
