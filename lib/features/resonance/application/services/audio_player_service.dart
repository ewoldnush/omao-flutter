import 'dart:async';
import 'dart:io';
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
  static const _mediaControlLogPrefix = '[ColorOsMediaControl]';

  /// [AudioService.init] 在单进程内只能成功调用一次，用静态 Future 去重。
  static Future<OmaoAudioHandler>? _globalAudioHandlerFuture;

  final AudioPlayer _player = AudioPlayer();
  final _playbackErrorController = StreamController<Object>.broadcast();
  late final OmaoAudioHandler _audioHandler;
  bool _initialized = false;
  Future<void>? _initializeFuture;
  VoidCallback? _onSkipToNext;
  VoidCallback? _onSkipToPrevious;
  VoidCallback? _onPlaybackStarted;
  StreamSubscription<PlaybackEvent>? _playbackErrorSubscription;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;

  /// 仅当系统打断导致 pause 时为 true；用户/定时关闭 pause 会清掉，避免误续播。
  bool _playInterrupted = false;

  /// 自动切歌间隙：对外仍报 loading+playing，降低 iOS 撤掉 Now Playing / 挂起 Dart 的概率。
  bool _transitionKeepAlive = false;
  bool _sessionPlaybackEnabled = false;
  final bool Function(int sessionGeneration)? _isSessionGenerationActive;
  int? _sessionGeneration;

  AudioPlayerService({
    bool Function(int sessionGeneration)? isSessionGenerationActive,
  }) : _isSessionGenerationActive = isSessionGenerationActive;

  AudioPlayer get player => _player;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<bool> get playingStream => _player.playingStream;
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;
  Stream<Object> get playbackErrorStream => _playbackErrorController.stream;

  bool get isSessionPlaybackEnabled => _canUseSessionPlayback;

  bool get _canUseSessionPlayback {
    final generation = _sessionGeneration;
    final checker = _isSessionGenerationActive;
    return _sessionPlaybackEnabled &&
        (generation == null || checker == null || checker(generation));
  }

  /// Reopens playback only for a newly initialized account session.
  void activateSessionPlayback({int? sessionGeneration}) {
    _sessionPlaybackEnabled = true;
    _sessionGeneration = sessionGeneration;
    AppLogger().debug(
      '$_mediaControlLogPrefix session-activated '
      'generation=$sessionGeneration initialized=$_initialized',
    );
    if (_initialized) {
      _audioHandler.onSkipToNext = _onSkipToNext;
      _audioHandler.onSkipToPrevious = _onSkipToPrevious;
      _audioHandler.onPlayRequested = play;
      _audioHandler.onPauseRequested = pause;
      _audioHandler.onSeekRequested = seekTo;
    }
  }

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
      await session.configure(const AudioSessionConfiguration.music());

      _interruptionSubscription ??= session.interruptionEventStream.listen((
        event,
      ) {
        unawaited(_handleInterruption(event));
      });
      _becomingNoisySubscription ??= session.becomingNoisyEventStream.listen((
        _,
      ) {
        // 拔出耳机等：暂停，且不标记为系统打断（不会自动续播）。
        unawaited(pause());
      });

      _globalAudioHandlerFuture ??= AudioService.init(
        builder:
            () => OmaoAudioHandler(
              _player,
              keepAlive: () => _transitionKeepAlive,
              canPlay: () => _canUseSessionPlayback,
            ),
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
      _audioHandler.onPlayRequested = play;
      _audioHandler.onPauseRequested = pause;
      _audioHandler.onSeekRequested = seekTo;
      _playbackErrorSubscription ??= _player.playbackEventStream.listen(
        (event) {
          AppLogger().debug(
            '$_mediaControlLogPrefix player-event '
            'processing=${event.processingState.name} '
            'playerPlaying=${_player.playing}',
          );
        },
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            '$_mediaControlLogPrefix player-event-error',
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

  /// 曲终自动切歌前调用：先同步保活，再激活 session。
  Future<void> beginTransitionKeepAlive() async {
    if (!_canUseSessionPlayback) return;
    _transitionKeepAlive = true;
    if (_initialized) {
      _audioHandler.rebroadcast();
    }
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (error, stackTrace) {
      AppLogger().error(
        'beginTransitionKeepAlive setActive failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void endTransitionKeepAlive() {
    if (!_transitionKeepAlive) return;
    _transitionKeepAlive = false;
    if (_initialized) _audioHandler.rebroadcast();
  }

  Future<void> _handleInterruption(AudioInterruptionEvent event) async {
    if (!_canUseSessionPlayback) return;
    if (event.begin) {
      if (_player.playing || _transitionKeepAlive) {
        _playInterrupted = true;
        _transitionKeepAlive = false;
        await _player.pause();
      }
      return;
    }

    // 打断结束：仅恢复「因系统打断而暂停」的播放；定时关闭/用户 pause 不会置位。
    if (!_playInterrupted) return;
    _playInterrupted = false;

    switch (event.type) {
      case AudioInterruptionType.pause:
      case AudioInterruptionType.duck:
        await play();
      case AudioInterruptionType.unknown:
        break;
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

  /// Called immediately before any playback request, including system/media
  /// controls and automatic playback after loading a track.
  void setPlaybackStartedHandler(VoidCallback? handler) {
    _onPlaybackStarted = handler;
  }

  /// Re-publishes the current media state so Android can rebuild its media
  /// notification after notification settings are changed outside the app.
  void rebroadcast({bool forceForeground = false}) {
    if (_initialized) {
      _audioHandler.rebroadcast(forceForeground: forceForeground);
    }
  }

  /// [skipValidation]：自动切歌时跳过文件头校验，缩短后台静默窗。
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async {
    if (!_canUseSessionPlayback) {
      throw StateError('Playback is unavailable outside an active session');
    }
    String path = '';
    try {
      path = entry.filePath.trim();
      if (path.isEmpty) {
        throw Exception('音频路径为空');
      }

      final file = File(path);
      final exists = await file.exists();
      final byteLength = exists ? await file.length() : null;
      AppLogger().debug(
        '[PlaybackLoad] setSource requested '
        'entryId=${entry.id} path=$path exists=$exists bytes=$byteLength '
        'skipValidation=$skipValidation sessionActive=$_canUseSessionPlayback '
        'playerPlaying=${_player.playing} '
        'processingState=${_player.processingState.name}',
      );

      if (!skipValidation) {
        await ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
          path,
          label: '音频文件',
        );
      }

      if (!_canUseSessionPlayback) {
        throw StateError('Playback session ended while loading media');
      }

      AppLogger().debug('[PlaybackLoad] setFilePath begin entryId=${entry.id}');
      final duration = await _player.setFilePath(path);
      AppLogger().debug(
        '[PlaybackLoad] setFilePath completed '
        'entryId=${entry.id} returnedDuration=$duration '
        'playerDuration=${_player.duration} '
        'processingState=${_player.processingState.name} '
        'playerPlaying=${_player.playing}',
      );
      if (!_canUseSessionPlayback) {
        await _player.stop();
        throw StateError('Playback session ended while loading media');
      }
      _audioHandler.mediaItem.add(
        MediaSessionProjection.mediaItemForEntry(entry, duration: duration),
      );
      return duration;
    } catch (e, st) {
      AppLogger().error('Failed to set audio source', error: e, stackTrace: st);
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
    final canUseSessionPlayback = _canUseSessionPlayback;
    AppLogger().debug(
      '$_mediaControlLogPrefix player-play-request '
      'canUseSessionPlayback=$canUseSessionPlayback '
      'generation=$_sessionGeneration '
      'processing=${_player.processingState.name} '
      'playerPlaying=${_player.playing}',
    );
    if (!canUseSessionPlayback) return;
    _onPlaybackStarted?.call();
    try {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      await _player.play();
      AppLogger().debug(
        '$_mediaControlLogPrefix player-play-complete '
        'processing=${_player.processingState.name} '
        'playerPlaying=${_player.playing}',
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        '$_mediaControlLogPrefix player-play-error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> pause() async {
    // 主动暂停（含定时关闭）→ 不允许打断结束后自动续播。
    AppLogger().debug(
      '$_mediaControlLogPrefix player-pause-request '
      'generation=$_sessionGeneration '
      'processing=${_player.processingState.name} '
      'playerPlaying=${_player.playing}',
    );
    _playInterrupted = false;
    _transitionKeepAlive = false;
    await _player.pause();
    AppLogger().debug(
      '$_mediaControlLogPrefix player-pause-complete '
      'processing=${_player.processingState.name} '
      'playerPlaying=${_player.playing}',
    );
  }

  Future<void> seekTo(Duration position) async {
    if (!_canUseSessionPlayback) return;
    await _player.seek(position);
  }

  Future<void> stop() async {
    _playInterrupted = false;
    _transitionKeepAlive = false;
    await _player.stop();
  }

  Future<void> setSingleTrackLooping(bool enabled) async {
    if (!_canUseSessionPlayback) return;
    await _player.setLoopMode(enabled ? LoopMode.one : LoopMode.off);
  }

  void updateMediaItem(AudioEntry entry) {
    if (!_initialized || !_canUseSessionPlayback) return;

    _audioHandler.mediaItem.add(
      MediaSessionProjection.mediaItemForEntry(entry),
    );
  }

  Future<void> dispose() async {
    await _interruptionSubscription?.cancel();
    await _becomingNoisySubscription?.cancel();
    await _playbackErrorSubscription?.cancel();
    await _playbackErrorController.close();
    await _player.dispose();
  }

  /// Stops playback, revokes media-control callbacks and releases the active
  /// audio session. Late system callbacks cannot restart playback afterwards.
  Future<void> terminateSessionPlayback() async {
    _sessionPlaybackEnabled = false;
    _sessionGeneration = null;
    _playInterrupted = false;
    _transitionKeepAlive = false;
    _onSkipToNext = null;
    _onSkipToPrevious = null;
    if (_initialized) {
      _audioHandler.onSkipToNext = null;
      _audioHandler.onSkipToPrevious = null;
      _audioHandler.onPlayRequested = null;
      _audioHandler.onPauseRequested = null;
      _audioHandler.onSeekRequested = null;
    }
    await stop();
    try {
      final session = await AudioSession.instance;
      await session.setActive(false);
    } catch (error, stackTrace) {
      AppLogger().warning(
        'terminateSessionPlayback setActive(false) failed: $error',
      );
      AppLogger().debug('terminateSessionPlayback stackTrace: $stackTrace');
    }
  }
}

/// Bridges system media controls (lock screen, notification) to the app.
class OmaoAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player;
  final bool Function() keepAlive;
  final bool Function() canPlay;
  String? _lastLoggedPlaybackSignature;

  OmaoAudioHandler(
    this._player, {
    required this.keepAlive,
    required this.canPlay,
  }) {
    _player.playbackEventStream.listen(_broadcastState);
  }

  late final MediaSessionCommandRouter _commands = MediaSessionCommandRouter(
    canHandle: canPlay,
  );

  FutureOr<void> Function()? get onSkipToNext => _commands.onSkipToNext;
  set onSkipToNext(FutureOr<void> Function()? value) =>
      _commands.onSkipToNext = value;

  FutureOr<void> Function()? get onSkipToPrevious => _commands.onSkipToPrevious;
  set onSkipToPrevious(FutureOr<void> Function()? value) =>
      _commands.onSkipToPrevious = value;

  FutureOr<void> Function()? get onPlayRequested => _commands.onPlay;
  set onPlayRequested(FutureOr<void> Function()? value) =>
      _commands.onPlay = value;

  FutureOr<void> Function()? get onPauseRequested => _commands.onPause;
  set onPauseRequested(FutureOr<void> Function()? value) =>
      _commands.onPause = value;

  FutureOr<void> Function(Duration position)? get onSeekRequested =>
      _commands.onSeek;
  set onSeekRequested(FutureOr<void> Function(Duration position)? value) =>
      _commands.onSeek = value;

  void rebroadcast({bool forceForeground = false}) {
    final event = _player.playbackEvent;
    if (forceForeground && _player.playing) {
      // audio_service starts the Android foreground notification only on a
      // non-playing -> playing transition. If notification permission was
      // disabled during the original transition, replaying PLAYING alone is
      // not enough to attach the notification after permission is restored.
      _broadcastState(event, playingOverride: false);
    }
    _broadcastState(event);
  }

  void _broadcastState(PlaybackEvent event, {bool? playingOverride}) {
    final state = MediaSessionProjection.playbackStateFor(
      previous: playbackState.value,
      processing: _player.processingState,
      playing: playingOverride ?? _player.playing,
      keepAlive: keepAlive(),
      position: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
    );
    final signature =
        'processing=${state.processingState.name} playing=${state.playing} '
        'keepAlive=${keepAlive()} queueIndex=${state.queueIndex}';
    if (signature != _lastLoggedPlaybackSignature) {
      _lastLoggedPlaybackSignature = signature;
      AppLogger().debug('[ColorOsMediaControl] handler-broadcast $signature');
    }
    playbackState.add(state);
  }

  @override
  Future<void> play() {
    AppLogger().debug(
      '[ColorOsMediaControl] handler-play received '
      'playerPlaying=${_player.playing} canPlay=${canPlay()}',
    );
    return _commands.play();
  }

  @override
  Future<void> pause() {
    AppLogger().debug(
      '[ColorOsMediaControl] handler-pause received '
      'playerPlaying=${_player.playing} canPlay=${canPlay()}',
    );
    return _commands.pause();
  }

  @override
  Future<void> seek(Duration position) => _commands.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    return super.stop();
  }

  @override
  Future<void> skipToNext() {
    AppLogger().debug('[ColorOsMediaControl] handler-skip-next received');
    return _commands.skipToNext();
  }

  @override
  Future<void> skipToPrevious() {
    AppLogger().debug('[ColorOsMediaControl] handler-skip-previous received');
    return _commands.skipToPrevious();
  }
}

/// Pure Dart projection used by the native media-session adapter.
///
/// Keeping this mapping free from method channels lets normal Flutter tests
/// protect the data we send to Android/iOS without pretending to render a
/// system notification.
class MediaSessionProjection {
  const MediaSessionProjection._();

  static MediaItem mediaItemForEntry(AudioEntry entry, {Duration? duration}) {
    return MediaItem(
      id: entry.id.toString(),
      title: entry.title,
      artist: entry.artist,
      album: entry.album,
      duration:
          duration ??
          (entry.durationMs > 0
              ? Duration(milliseconds: entry.durationMs)
              : null),
      artUri: entry.coverPath == null ? null : Uri.file(entry.coverPath!),
    );
  }

  static PlaybackState playbackStateFor({
    required PlaybackState previous,
    required ProcessingState processing,
    required bool playing,
    required bool keepAlive,
    required Duration position,
    required Duration bufferedPosition,
    required double speed,
    required int? queueIndex,
  }) {
    // During automatic track changes and just after completion, keep the
    // system session alive instead of briefly publishing a terminal state.
    final AudioProcessingState reportedProcessing;
    final bool reportedPlaying;
    if (keepAlive) {
      reportedProcessing = AudioProcessingState.loading;
      reportedPlaying = true;
    } else if (processing == ProcessingState.completed) {
      reportedProcessing = AudioProcessingState.ready;
      reportedPlaying = playing;
    } else {
      reportedProcessing = switch (processing) {
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      };
      reportedPlaying = playing;
    }

    return previous.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (reportedPlaying) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: reportedProcessing,
      playing: reportedPlaying,
      updatePosition: position,
      bufferedPosition: bufferedPosition,
      speed: speed,
      queueIndex: queueIndex,
    );
  }
}

/// Session-gated routing for system play/pause/skip/seek commands.
class MediaSessionCommandRouter {
  MediaSessionCommandRouter({required bool Function() canHandle})
    : _canHandle = canHandle;

  final bool Function() _canHandle;
  FutureOr<void> Function()? onPlay;
  FutureOr<void> Function()? onPause;
  FutureOr<void> Function()? onSkipToNext;
  FutureOr<void> Function()? onSkipToPrevious;
  FutureOr<void> Function(Duration position)? onSeek;

  Future<void> play() => _dispatch('play', onPlay);
  Future<void> pause() => _dispatch('pause', onPause);
  Future<void> skipToNext() => _dispatch('skip-next', onSkipToNext);
  Future<void> skipToPrevious() => _dispatch('skip-previous', onSkipToPrevious);

  Future<void> seek(Duration position) {
    final canHandle = _canHandle();
    final callback = onSeek;
    AppLogger().debug(
      '[ColorOsMediaControl] router action=seek '
      'canHandle=$canHandle callbackPresent=${callback != null} '
      'positionMs=${position.inMilliseconds}',
    );
    if (!canHandle) return Future.value();
    return callback == null
        ? Future.value()
        : Future.sync(() => callback(position));
  }

  Future<void> _dispatch(String action, FutureOr<void> Function()? callback) {
    final canHandle = _canHandle();
    AppLogger().debug(
      '[ColorOsMediaControl] router action=$action '
      'canHandle=$canHandle callbackPresent=${callback != null}',
    );
    if (!canHandle || callback == null) return Future.value();
    return Future.sync(callback);
  }
}
