import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/widgets/player_controls.dart';

import '../../../support/test_app_harness.dart';

void main() {
  testWidgets('resonance.player.fullscreen.play-pause', (tester) async {
    final harness = await _pumpControls(tester);
    addTearDown(harness.dispose);
    await harness.start(0);
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('暂停'));
    await tester.pump();
    expect(harness.audio.pauseCalls, 1);
    expect(find.bySemanticsLabel('播放'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump();
    expect(harness.audio.playCalls, 2);
    expect(find.bySemanticsLabel('暂停'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.previous-next', (tester) async {
    final harness = await _pumpControls(tester);
    addTearDown(harness.dispose);
    await harness.start(1);
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('下一首'));
    await tester.pumpAndSettle();
    expect(harness.audio.sources, contains(2));
    await tester.tap(find.bySemanticsLabel('上一首'));
    await tester.pumpAndSettle();
    expect(harness.audio.sources, containsAll([2, 1]));
    expect(harness.audio.sources, containsAll([2, 1]));
  });
}

Future<_Harness> _pumpControls(WidgetTester tester) async {
  final audio = _FakeAudio();
  final app = TestAppHarness(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audio),
      playlistServiceProvider.overrideWithValue(PlaylistService()),
    ],
  );
  final container = app.container;
  await tester.pumpWidget(
    app.material(home: const Scaffold(body: Center(child: PlayerControls()))),
  );
  container.read(sessionLifecycleProvider).beginSession('test-user');
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();
  return _Harness(app, audio);
}

class _Harness {
  _Harness(this.app, this.audio);
  final TestAppHarness app;
  final _FakeAudio audio;
  ProviderContainer get container => app.container;
  int? get currentId =>
      container.read(playerStateNotifierProvider).currentEntry?.id;
  Future<void> start(int index) async {
    await container
        .read(playerStateNotifierProvider.notifier)
        .playCollectionEntry(
          entries[index],
          context: entries,
          playlistTitle: '测试列表',
        );
  }

  Future<void> dispose() async {
    await app.dispose();
    await audio.dispose();
  }
}

const entries = [
  AudioEntry(id: 1, title: '第一首', filePath: 'one.mp3'),
  AudioEntry(id: 2, title: '第二首', filePath: 'two.mp3'),
];

class _FakeAudio extends AudioPlayerService {
  final playing = StreamController<bool>.broadcast();
  final sources = <int>[];
  int playCalls = 0;
  int pauseCalls = 0;
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<void> get completionStream => const Stream.empty();
  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();
  @override
  Future<void> initialize() async {}
  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async {
    sources.add(entry.id);
    return null;
  }

  @override
  Future<void> play() async {
    playCalls++;
    playing.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    playing.add(false);
  }

  @override
  Future<void> stop() async {
    playing.add(false);
  }

  @override
  Future<void> beginTransitionKeepAlive() async {}

  @override
  void endTransitionKeepAlive() {}

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}
  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}
  @override
  Future<void> dispose() => playing.close();
}
