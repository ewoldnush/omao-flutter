import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/screens/player_screen.dart';
import 'package:omao_app/shared/widgets/marquee_text.dart';
import 'package:omao_app/features/resonance/presentation/widgets/player_bottom_device_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('resonance.player.fullscreen.short-title-static', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 240,
          child: MarqueeText(text: '短歌名', style: TextStyle(fontSize: 20)),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Transform), findsNothing);
    expect(find.text('短歌名'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.long-title-marquee-loops', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: MarqueeText(
              text: '这是一段足够长的歌名用于验证滚动显示',
              style: TextStyle(fontSize: 20),
              startPause: Duration.zero,
              endPause: Duration.zero,
              velocity: 1000,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final scrolling = tester.widget<Transform>(find.byType(Transform).first);
    expect(scrolling.transform.getTranslation().x, lessThan(0));

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 1));
    final reset = tester.widget<Transform>(find.byType(Transform).first);
    expect(reset.transform.getTranslation().x, greaterThanOrEqualTo(0));
  });

  testWidgets('resonance.player.fullscreen.bottom-control-panel', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    expect(find.byType(PlayerBottomDevicePanel), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.cover-subtitle-horizontal-swipe', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    final swipeSurface = _enabledSwipeSurface();
    expect(swipeSurface, findsOneWidget);
    final swipeCenter = tester.getCenter(swipeSurface);
    await tester.flingFrom(swipeCenter, const Offset(-400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到剧本'), findsOneWidget);

    await tester.flingFrom(swipeCenter, const Offset(400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到字幕'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.script-horizontal-swipe-disabled', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();
    final swipeCenter = tester.getCenter(_enabledSwipeSurface());

    await tester.tap(find.bySemanticsLabel('切换到字幕'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('切换到剧本'));
    await tester.pump();
    expect(find.bySemanticsLabel('切换到封面'), findsOneWidget);

    await tester.flingFrom(swipeCenter, const Offset(-400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到封面'), findsOneWidget);
  });
}

Finder _enabledSwipeSurface() => find.byWidgetPredicate(
  (widget) => widget is GestureDetector && widget.onHorizontalDragEnd != null,
);

Future<_Harness> _pumpPlayer(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final audio = _FakeAudioPlayerService();
  final container = ProviderContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audio),
      playlistServiceProvider.overrideWithValue(PlaylistService()),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PlayerScreen()),
    ),
  );
  container.read(sessionLifecycleProvider).beginSession('test-user');
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();
  return _Harness(container, audio);
}

class _Harness {
  _Harness(this.container, this.audio);
  final ProviderContainer container;
  final _FakeAudioPlayerService audio;

  Future<void> startPlaying() => container
      .read(playerStateNotifierProvider.notifier)
      .playAllEntry(
        const AudioEntry(
          id: 1,
          title: '测试条目',
          artist: '测试歌手',
          filePath: 'test.mp3',
        ),
        context: const [AudioEntry(id: 1, title: '测试条目', filePath: 'test.mp3')],
        playlistTitle: '全部音频',
      );

  Future<void> dispose() async {
    container.dispose();
    await audio.dispose();
  }
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playingController = StreamController<bool>.broadcast();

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

  @override
  Future<void> initialize() async {}

  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async => null;

  @override
  Future<void> play() async => _playingController.add(true);

  @override
  Future<void> pause() async => _playingController.add(false);

  @override
  Future<void> stop() async => _playingController.add(false);

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}

  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}

  @override
  Future<void> dispose() => _playingController.close();
}
