import 'dart:async';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:path/path.dart' as p;

import '../../../../core/logging/app_logger.dart';
import '../../domain/models/audio_entry.dart';
import 'media_support.dart';

/// Wraps just_audio AudioPlayer + audio_service AudioHandler for background
/// playback and system media controls.
class AudioPlayerService {
  /// [AudioService.init] 在单进程内只能成功调用一次，用静态 Future 去重。
  static Future<OmaoAudioHandler>? _globalAudioHandlerFuture;

  final AudioPlayer _player = AudioPlayer();
  final _playbackErrorController = StreamController<Object>.broadcast();
  late final OmaoAudioHandler _audioHandler;
  bool _initialized = false;
  Future<void>? _initializeFuture;
  VoidCallback? _onSkipToNext;
  VoidCallback? _onSkipToPrevious;
  StreamSubscription<PlaybackEvent>? _playbackErrorSubscription;

  AudioPlayer get player => _player;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<bool> get playingStream => _player.playingStream;
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;
  Stream<Object> get playbackErrorStream => _playbackErrorController.stream;

  /// Stream that emits when a track completes naturally.
  Stream<void> get completionStream => _player.processingStateStream.where(
    (state) => state == ProcessingState.completed,
  );

  Future<void> initialize() {
    if (_initialized) return Future.value();
    return _initializeFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.speech());

      _globalAudioHandlerFuture ??= AudioService.init(
        builder: () => OmaoAudioHandler(_player),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.omao.audio',
          androidNotificationChannelName: 'OMAO Playback',
          androidNotificationIcon: 'mipmap/ic_launcher',
          // 无封面时不要依赖系统自动取色，固定深色通知底避免白底白字。
          notificationColor: Color(0xFF5D3ABC),
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
      _audioHandler = await _globalAudioHandlerFuture!;
      _audioHandler.onSkipToNext = _onSkipToNext;
      _audioHandler.onSkipToPrevious = _onSkipToPrevious;
      _playbackErrorSubscription ??= _player.playbackEventStream.listen(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            'Playback stream error',
            error: error,
            stackTrace: stackTrace,
          );
          if (!_playbackErrorController.isClosed) {
            _playbackErrorController.add(error);
          }
        },
      );

      _initialized = true;
      AppLogger().info('AudioPlayerService initialized');
    } catch (error, stackTrace) {
      _initializeFuture = null;
      AppLogger().error(
        'AudioPlayerService initialize failed',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void setSkipHandlers({
    VoidCallback? onSkipToNext,
    VoidCallback? onSkipToPrevious,
  }) {
    _onSkipToNext = onSkipToNext;
    _onSkipToPrevious = onSkipToPrevious;
    if (_initialized) {
      _audioHandler.onSkipToNext = onSkipToNext;
      _audioHandler.onSkipToPrevious = onSkipToPrevious;
    }
  }

  Future<Duration?> setSource(AudioEntry entry) async {
    String path = '';
    try {
      path = entry.filePath.trim();
      if (path.isEmpty) {
        throw Exception('音频路径为空');
      }

      await ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
        path,
        label: '音频文件',
      );

      final duration = await _player.setFilePath(path);
      _audioHandler.mediaItem.add(
        MediaItem(
          id: entry.id.toString(),
          title: entry.title,
          artist: entry.artist,
          album: entry.album,
          duration:
              duration ??
              (entry.durationMs > 0
                  ? Duration(milliseconds: entry.durationMs)
                  : null),
          artUri: entry.coverPath != null ? Uri.file(entry.coverPath!) : null,
        ),
      );
      return duration;
    } catch (e, st) {
      // await MediaPathDiagnostics.logMissingMediaPath(
      //   storedPath: path,
      //   entryId: entry.id,
      //   entryTitle: entry.title,
      //   reason: 'playback',
      // );
      AppLogger().error(
        'Failed to set source, path=$path',
        error: e,
        stackTrace: st,
      );
      throw Exception(_normalizePlaybackError(e, path));
    }
  }

  String _normalizePlaybackError(Object error, String path) {
    final raw = '$error'.trim();
    if (raw.startsWith('Exception: ')) {
      return raw.substring('Exception: '.length);
    }

    final lower = raw.toLowerCase();
    if (lower.contains('line') &&
        (lower.contains('pos') ||
            lower.contains('column') ||
            lower.contains('character'))) {
      final name = path.isEmpty ? '当前文件' : p.basename(path);
      return '媒体文件解析失败，可能导入了非音频文件：$name';
    }

    if (error is PlayerException) {
      final name = path.isEmpty ? '当前文件' : p.basename(path);
      return '音频加载失败，请检查文件格式或重新导入：$name';
    }

    return '当前音频无法播放，请检查文件格式后重试';
  }

  Future<void> play() async {
    await _player.play();
  }

  Future<void> pause() async {
    await _player.pause();
  }

  Future<void> seekTo(Duration position) async {
    await _player.seek(position);
  }

  Future<void> stop() async {
    await _player.stop();
  }

  Future<void> setSingleTrackLooping(bool enabled) async {
    await _player.setLoopMode(enabled ? LoopMode.one : LoopMode.off);
  }

  void updateMediaItem(AudioEntry entry) {
    if (!_initialized) return;

    _audioHandler.mediaItem.add(
      MediaItem(
        id: entry.id.toString(),
        title: entry.title,
        artist: entry.artist,
        album: entry.album,
        duration: Duration(milliseconds: entry.durationMs),
        artUri: entry.coverPath != null ? Uri.file(entry.coverPath!) : null,
      ),
    );
  }

  Future<void> dispose() async {
    await _playbackErrorSubscription?.cancel();
    await _playbackErrorController.close();
    await _player.dispose();
  }
}

/// Bridges system media controls (lock screen, notification) to the app.
class OmaoAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player;

  OmaoAudioHandler(this._player) {
    _player.playbackEventStream.listen(_broadcastState);
  }

  VoidCallback? onSkipToNext;
  VoidCallback? onSkipToPrevious;

  void _broadcastState(PlaybackEvent event) {
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (_player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: _player.playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    return super.stop();
  }

  @override
  Future<void> skipToNext() async {
    onSkipToNext?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    onSkipToPrevious?.call();
  }
}
