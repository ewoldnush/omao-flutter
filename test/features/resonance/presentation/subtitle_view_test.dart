import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/subtitle_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/subtitle.dart';
import 'package:omao_app/features/resonance/presentation/widgets/subtitle_view.dart';

import '../../../support/test_resources.dart';

void main() {
  testWidgets('resonance.subtitle.import-entry.empty-state', (tester) async {
    var importCalls = 0;
    final harness = await _pumpSubtitleView(tester, subtitle: null);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: MaterialApp(
          home: Scaffold(body: SubtitleView(onImportTap: () => importCalls++)),
        ),
      ),
    );

    expect(find.text('抱歉，未找到字幕'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('导入字幕'));
    expect(importCalls, 1);
  });

  testWidgets('resonance.subtitle.scroll-and-seek', (tester) async {
    final harness = await _pumpSubtitleView(tester, subtitle: _subtitle);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: const MaterialApp(home: Scaffold(body: SubtitleView())),
      ),
    );
    await tester.pump();

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pump();
    await tester.tap(find.text('第二句'));
    await tester.pump();

    expect(harness.audio.seekPositions, contains(const Duration(seconds: 5)));
  });

  testWidgets('resonance.subtitle.follow-toggle', (tester) async {
    final harness = await _pumpSubtitleView(tester, subtitle: _subtitle);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: const MaterialApp(home: Scaffold(body: SubtitleView())),
      ),
    );
    await tester.pump();

    harness.container.read(subtitleFollowEnabledProvider.notifier).state =
        false;
    await tester.pump();
    expect(harness.container.read(subtitleFollowEnabledProvider), isFalse);

    harness.container.read(subtitleFollowEnabledProvider.notifier).state = true;
    await tester.pump();
    expect(harness.container.read(subtitleFollowEnabledProvider), isTrue);
  });

  testWidgets('resonance.subtitle.translation.display', (tester) async {
    final harness = await _pumpSubtitleView(
      tester,
      subtitle: _subtitle,
      translation: _translation,
    );
    addTearDown(harness.dispose);
    harness.container.read(subtitleTranslationEnabledProvider.notifier).state =
        true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: const MaterialApp(home: Scaffold(body: SubtitleView())),
      ),
    );
    await tester.pump();

    expect(find.text('second line'), findsOneWidget);
    harness.container.read(subtitleTranslationEnabledProvider.notifier).state =
        false;
    await tester.pump();
    expect(find.text('second line'), findsNothing);
  });

  testWidgets('resonance.subtitle.translation.failure', (tester) async {
    final harness = await _pumpSubtitleView(
      tester,
      subtitle: _subtitle,
      translationError: StateError('translation unavailable'),
    );
    addTearDown(harness.dispose);
    harness.container.read(subtitleTranslationEnabledProvider.notifier).state =
        true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: const MaterialApp(home: Scaffold(body: SubtitleView())),
      ),
    );
    await tester.pump();

    expect(find.text('翻译暂不可用，当前显示原字幕'), findsOneWidget);
    expect(find.text('第二句'), findsOneWidget);
  });

  testWidgets('resonance.subtitle.follow-auto-scroll', (tester) async {
    final harness = await _pumpSubtitleView(tester, subtitle: _subtitle);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: const MaterialApp(home: Scaffold(body: SubtitleView())),
      ),
    );
    await tester.pump();

    harness.audio.position.add(const Duration(seconds: 5));
    await tester.pump();
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('字幕：第二句'))
          .hasFlag(SemanticsFlag.isSelected),
      isTrue,
    );

    await tester.drag(find.byType(ListView), const Offset(0, -80));
    await tester.pump();
    expect(harness.container.read(followModeNotifierProvider), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(harness.container.read(followModeNotifierProvider), isTrue);
  });
}

Future<_Harness> _pumpSubtitleView(
  WidgetTester tester, {
  required ParsedSubtitle? subtitle,
  ParsedSubtitle? translation,
  Object? translationError,
}) async {
  final audio = _FakeAudio();
  final resources = TestResources();
  resources.own(audio, (audio) => audio.dispose());
  final container = resources.providerContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audio),
      playlistServiceProvider.overrideWithValue(PlaylistService()),
      currentSubtitleNotifierProvider.overrideWith(
        () => _FakeCurrentSubtitle(subtitle),
      ),
      translatedSubtitleProvider.overrideWith((ref) async {
        if (translationError != null) throw translationError;
        return translation;
      }),
    ],
  );
  container.read(sessionLifecycleProvider).beginSession('test-user');
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();
  await container
      .read(playerStateNotifierProvider.notifier)
      .playAllEntry(
        const AudioEntry(id: 1, title: '测试', filePath: 'test.mp3'),
        context: const [AudioEntry(id: 1, title: '测试', filePath: 'test.mp3')],
        playlistTitle: '测试',
      );
  return _Harness(resources, container, audio);
}

class _FakeCurrentSubtitle extends CurrentSubtitleNotifier {
  _FakeCurrentSubtitle(this.subtitle);
  final ParsedSubtitle? subtitle;

  @override
  Future<ParsedSubtitle?> build() async => subtitle;
}

class _Harness {
  _Harness(this.resources, this.container, this.audio);
  final TestResources resources;
  final ProviderContainer container;
  final _FakeAudio audio;
  Future<void> dispose() => resources.dispose();
}

class _FakeAudio extends AudioPlayerService {
  final playing = StreamController<bool>.broadcast();
  final position = StreamController<Duration>.broadcast();
  final seekPositions = <Duration>[];
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<Duration> get positionStream => position.stream;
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
  }) async => null;
  @override
  Future<void> play() async => playing.add(true);
  @override
  Future<void> pause() async => playing.add(false);
  @override
  Future<void> stop() async => playing.add(false);
  @override
  Future<void> seekTo(Duration position) async => seekPositions.add(position);
  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}
  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}
  @override
  Future<void> dispose() async {
    await playing.close();
    await position.close();
  }
}

final _subtitle = ParsedSubtitle(
  ref: const SubtitleRef(
    id: 1,
    entryId: 1,
    language: 'default',
    filePath: 'test.srt',
  ),
  cues: const [
    SubtitleCue(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
      text: '第一句',
    ),
    SubtitleCue(
      start: Duration(seconds: 5),
      end: Duration(seconds: 7),
      text: '第二句',
    ),
    SubtitleCue(
      start: Duration(seconds: 9),
      end: Duration(seconds: 11),
      text: '第三句',
    ),
  ],
);

final _translation = ParsedSubtitle(
  ref: const SubtitleRef(
    id: 2,
    entryId: 1,
    language: 'en',
    filePath: 'test-en.srt',
  ),
  cues: const [
    SubtitleCue(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
      text: 'first line',
    ),
    SubtitleCue(
      start: Duration(seconds: 5),
      end: Duration(seconds: 7),
      text: 'second line',
    ),
    SubtitleCue(
      start: Duration(seconds: 9),
      end: Duration(seconds: 11),
      text: 'third line',
    ),
  ],
);
