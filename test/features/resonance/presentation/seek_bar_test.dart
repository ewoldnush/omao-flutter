import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/widgets/seek_bar.dart';

import '../../../support/test_resources.dart';

void main() {
  testWidgets('resonance.player.fullscreen.seek', (tester) async {
    final audio = _SeekAudio();
    final resources = TestResources();
    resources.own(audio, (audio) => audio.dispose());
    final container = resources.providerContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audio),
        playlistServiceProvider.overrideWithValue(PlaylistService()),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('test-user');
    container
        .read(playerStateNotifierProvider.notifier)
        .activateSessionPlayback();
    addTearDown(resources.dispose);
    await container
        .read(playerStateNotifierProvider.notifier)
        .playAllEntry(
          const AudioEntry(id: 1, title: '测试', filePath: 'test.mp3'),
          context: const [AudioEntry(id: 1, title: '测试', filePath: 'test.mp3')],
          playlistTitle: '测试',
        );
    audio.duration.add(const Duration(minutes: 2));
    audio.position.add(const Duration(seconds: 30));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Padding(padding: EdgeInsets.all(20), child: SeekBar()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('00:30'), findsOneWidget);
    expect(find.text('02:00'), findsOneWidget);

    await tester.tapAt(
      tester.getCenter(find.bySemanticsLabel('播放进度')) + const Offset(100, 0),
    );
    await tester.pump();
    expect(audio.seekPositions, isNotEmpty);
    expect(audio.seekPositions.last.inSeconds, greaterThan(60));
  });
}

class _SeekAudio extends AudioPlayerService {
  final playing = StreamController<bool>.broadcast();
  final position = StreamController<Duration>.broadcast();
  final duration = StreamController<Duration?>.broadcast();
  final seekPositions = <Duration>[];
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<Duration> get positionStream => position.stream;
  @override
  Stream<Duration?> get durationStream => duration.stream;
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
  Future<void> seekTo(Duration value) async {
    seekPositions.add(value);
    position.add(value);
  }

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
    await duration.close();
  }
}
