import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';

void main() {
  const position = Duration(seconds: 12);
  const bufferedPosition = Duration(seconds: 18);

  test('resonance.media-session.metadata.publishes-current-entry', () {
    final item = MediaSessionProjection.mediaItemForEntry(
      _entry(
        7,
        title: '当前曲目',
        artist: '测试作者',
        album: '测试专辑',
        durationMs: 32100,
        coverPath: '/private/imports/current-cover.png',
      ),
    );

    expect(item.id, '7');
    expect(item.title, '当前曲目');
    expect(item.artist, '测试作者');
    expect(item.album, '测试专辑');
    expect(item.duration, const Duration(milliseconds: 32100));
    expect(item.artUri, Uri.file('/private/imports/current-cover.png'));
    expect(
      MediaSessionProjection.mediaItemForEntry(_entry(8)).duration,
      isNull,
      reason: '没有有效时长时不得保留上一首的 duration',
    );
  });

  test(
    'resonance.media-session.playback-state.publishes-controls-and-progress',
    () {
      final state = _stateFor(
        processing: ProcessingState.buffering,
        playing: false,
      );

      expect(state.processingState, AudioProcessingState.buffering);
      expect(state.playing, isFalse);
      expect(state.updatePosition, position);
      expect(state.bufferedPosition, bufferedPosition);
      expect(state.speed, 1.25);
      expect(state.queueIndex, 2);
      expect(state.controls, [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.skipToNext,
      ]);
      expect(state.androidCompactActionIndices, const [0, 1, 2]);
      expect(state.systemActions, {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      });
    },
  );

  test(
    'resonance.media-session.command.play-pause.routes-to-player-state',
    () async {
      var sessionActive = true;
      var playCalls = 0;
      var pauseCalls = 0;
      final commands = MediaSessionCommandRouter(
        canHandle: () => sessionActive,
      );
      commands.onPlay = () {
        playCalls++;
      };
      commands.onPause = () {
        pauseCalls++;
      };

      await commands.play();
      await commands.pause();
      expect((playCalls, pauseCalls), (1, 1));

      sessionActive = false;
      await commands.play();
      await commands.pause();
      expect((playCalls, pauseCalls), (1, 1));
    },
  );

  test('resonance.media-session.command.skip.routes-to-playlist', () async {
    var sessionActive = true;
    final actions = <String>[];
    final commands = MediaSessionCommandRouter(canHandle: () => sessionActive);
    commands.onSkipToPrevious = () {
      actions.add('previous');
    };
    commands.onSkipToNext = () {
      actions.add('next');
    };

    await commands.skipToPrevious();
    await commands.skipToNext();
    expect(actions, ['previous', 'next']);

    sessionActive = false;
    await commands.skipToNext();
    expect(actions, ['previous', 'next']);
  });

  test('resonance.media-session.command.seek.routes-to-player', () async {
    var sessionActive = true;
    Duration? requestedPosition;
    final commands = MediaSessionCommandRouter(canHandle: () => sessionActive)
      ..onSeek = (position) => requestedPosition = position;

    const target = Duration(minutes: 1, seconds: 7, milliseconds: 250);
    await commands.seek(target);
    expect(requestedPosition, target);

    sessionActive = false;
    await commands.seek(const Duration(seconds: 2));
    expect(requestedPosition, target);
  });

  test(
    'resonance.media-session.transition.keeps-session-alive-between-tracks',
    () {
      final state = _stateFor(
        processing: ProcessingState.completed,
        playing: false,
        keepAlive: true,
      );
      expect(state.processingState, AudioProcessingState.loading);
      expect(state.playing, isTrue);
      expect(state.controls[1], MediaControl.pause);

      final settled = _stateFor(
        processing: ProcessingState.completed,
        playing: false,
      );
      expect(settled.processingState, AudioProcessingState.ready);
      expect(settled.playing, isFalse);
    },
  );

  test(
    'resonance.media-session.session-termination.revokes-late-commands',
    () async {
      var sessionActive = true;
      var calls = 0;
      final commands = MediaSessionCommandRouter(
        canHandle: () => sessionActive,
      );
      commands.onPlay = () {
        calls++;
      };
      commands.onPause = () {
        calls++;
      };
      commands.onSkipToNext = () {
        calls++;
      };
      commands.onSkipToPrevious = () {
        calls++;
      };
      commands.onSeek = (_) {
        calls++;
      };

      sessionActive = false;
      await commands.play();
      await commands.pause();
      await commands.skipToNext();
      await commands.skipToPrevious();
      await commands.seek(const Duration(seconds: 1));
      expect(calls, 0);
    },
  );
}

PlaybackState _stateFor({
  required ProcessingState processing,
  required bool playing,
  bool keepAlive = false,
}) {
  return MediaSessionProjection.playbackStateFor(
    previous: PlaybackState(),
    processing: processing,
    playing: playing,
    keepAlive: keepAlive,
    position: const Duration(seconds: 12),
    bufferedPosition: const Duration(seconds: 18),
    speed: 1.25,
    queueIndex: 2,
  );
}

AudioEntry _entry(
  int id, {
  String title = '曲目',
  String? artist,
  String? album,
  int durationMs = 0,
  String? coverPath,
}) => AudioEntry(
  id: id,
  title: title,
  filePath: '/private/imports/$id.mp3',
  artist: artist,
  album: album,
  durationMs: durationMs,
  coverPath: coverPath,
);
