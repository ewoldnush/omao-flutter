import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/notification_permission_bridge.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../domain/models/audio_entry.dart';
import '../../domain/models/player_state.dart';
import '../../domain/models/playlist.dart';
import '../../presentation/widgets/android_notification_permission_sheet.dart';
import '../services/audio_player_service.dart';
import '../services/notification_permission_prompt_storage.dart';
import '../services/play_settings_storage.dart';
import '../services/playlist_service.dart';
import 'resonance_providers.dart';

part 'player_providers.g.dart';

@Riverpod(keepAlive: true)
AudioPlayerService audioPlayerService(Ref ref) {
  // 不随 userStorageEpoch 重建：AudioService.init 全进程只能调用一次。
  final lifecycle = ref.watch(sessionLifecycleProvider);
  final service = AudioPlayerService(
    isSessionGenerationActive: lifecycle.isActiveGeneration,
  );
  ref.onDispose(() => service.dispose());
  return service;
}

@Riverpod(keepAlive: true)
PlaylistService playlistService(Ref ref) {
  ref.watch(userStorageEpochProvider);
  final service = PlaylistService();
  ref.onDispose(() => service.dispose());
  return service;
}

@Riverpod(keepAlive: true)
Stream<Playlist> playlistState(Ref ref) {
  final service = ref.watch(playlistServiceProvider);
  return service.playlistStream;
}

@Riverpod(keepAlive: true)
class PlayerStateNotifier extends _$PlayerStateNotifier {
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final List<String> _playbackAdvanceTrace = [];
  bool _suppressAutoAdvanceOnNextCompletion = false;
  bool _sessionPlaybackEnabled = false;
  bool _notificationPermissionPromptShown = false;
  SessionLease? _sessionLease;

  /// 串行化 setSource/play，避免快速切歌或后台 auto-next 与旧 play() 重叠。
  int _loadGeneration = 0;
  Future<void> _loadChain = Future<void>.value();

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  bool get isSessionPlaybackEnabled => _hasActiveSessionLease;

  /// 对外暴露当前是否播放，避免跨 feature 直接读取 Notifier 的受保护 state。
  bool get isPlaying => state.isPlaying;

  bool get _hasActiveSessionLease {
    final lease = _sessionLease;
    return _sessionPlaybackEnabled && lease != null && lease.isCurrent;
  }

  SessionLease? get _activeSessionLease {
    final lease = _sessionLease;
    return _sessionPlaybackEnabled && lease != null && lease.isCurrent
        ? lease
        : null;
  }

  bool _isCurrentLease(SessionLease lease) {
    return _sessionPlaybackEnabled &&
        identical(_sessionLease, lease) &&
        lease.isCurrent;
  }

  /// Clears all in-memory playback state for a terminating account session.
  Future<void> terminateSessionPlayback() async {
    _sessionPlaybackEnabled = false;
    _sessionLease = null;
    _notificationPermissionPromptShown = false;
    _loadGeneration++;
    _suppressAutoAdvanceOnNextCompletion = true;
    ref.read(playlistServiceProvider).clear();
    await ref.read(audioPlayerServiceProvider).terminateSessionPlayback();
    state = const PlayerState();
  }

  /// Enables playback commands for a newly initialized account. It never
  /// restores an old playlist, source or playback position.
  void activateSessionPlayback() {
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null) {
      _sessionPlaybackEnabled = false;
      _sessionLease = null;
      return;
    }
    _sessionLease = lease;
    _sessionPlaybackEnabled = true;
    _notificationPermissionPromptShown = false;
    state = const PlayerState();
    ref
        .read(audioPlayerServiceProvider)
        .activateSessionPlayback(sessionGeneration: lease.generation);
  }

  @override
  PlayerState build() {
    ref.watch(userStorageEpochProvider);
    _cancelSubscriptions();
    _suppressAutoAdvanceOnNextCompletion = false;
    _loadGeneration++;
    _loadChain = Future<void>.value();

    final audioPlayer = ref.read(audioPlayerServiceProvider);
    unawaited(audioPlayer.stop());
    audioPlayer.setPlaybackStartedHandler(() {
      unawaited(_maybePromptNotificationPermission());
    });
    final notificationBridge = NotificationPermissionBridge();
    notificationBridge.setOnSettingsReturned(() {
      unawaited(
        _confirmNotificationPermissionAndRebroadcast(notificationBridge),
      );
    });
    final playlistSvc = ref.read(playlistServiceProvider);
    audioPlayer.setSkipHandlers(
      onSkipToNext: () => next(),
      onSkipToPrevious: () => previous(),
    );

    _subscriptions.add(
      audioPlayer.playingStream.listen((playing) {
        if (!_hasActiveSessionLease) return;
        state = state.copyWith(isPlaying: playing);
      }),
    );

    _subscriptions.add(
      audioPlayer.positionStream.listen((position) {
        if (!_hasActiveSessionLease) return;
        state = state.copyWith(position: position);
      }),
    );

    _subscriptions.add(
      audioPlayer.durationStream.listen((duration) {
        if (!_hasActiveSessionLease) return;
        if (duration != null) {
          state = state.copyWith(duration: duration);
        }
      }),
    );

    _subscriptions.add(
      playlistSvc.playlistStream.listen((playlist) {
        if (!_hasActiveSessionLease) return;
        unawaited(
          audioPlayer.setSingleTrackLooping(_shouldLoopCurrentSource(playlist)),
        );
        final currentEntry = playlist.currentItem?.entry;
        state = state.copyWith(currentEntry: currentEntry);
      }),
    );

    _subscriptions.add(
      audioPlayer.completionStream.listen((_) {
        if (!_hasActiveSessionLease) return;
        _recordPlaybackAdvance(
          '[PlaybackAdvance] completion received '
          '${_playlistCursor(playlistSvc.currentPlaylist)}',
        );
        unawaited(_onTrackComplete());
      }),
    );

    _subscriptions.add(
      audioPlayer.playbackErrorStream.listen((error) {
        if (!_hasActiveSessionLease) return;
        _suppressAutoAdvanceOnNextCompletion = true;
        unawaited(_handlePlaybackError(error));
      }),
    );

    ref.onDispose(() {
      notificationBridge.setOnSettingsReturned(null);
      audioPlayer.setPlaybackStartedHandler(null);
      _cancelSubscriptions();
    });

    // App 启动后异步从 SharedPreferences 恢复上次选中的播放模式,
    // 让 PlayerControls 的图标默认显示用户上一次的选择,而非 enum 默认值。
    unawaited(_restorePersistedRepeatMode());

    return const PlayerState();
  }

  /// 从本地 SharedPreferences 读取上次保存的播放模式,
  /// 同步到 PlaylistService 与 AudioPlayer 的单曲循环 flag。
  Future<void> _restorePersistedRepeatMode() async {
    final playlistSvc = ref.read(playlistServiceProvider);
    // 恢复是异步的。保存启动时的模式，以免恢复完成前用户或业务代码
    // 已选择了新的模式，却被过期的本地偏好覆盖。
    final initialMode = playlistSvc.currentPlaylist.repeatMode;
    final mode = await PlaySettingsStorage().getRepeatMode();
    if (playlistSvc.currentPlaylist.repeatMode != initialMode) return;
    await setRepeatMode(mode, persist: false);
  }

  Future<void> playEntry(AudioEntry entry, {List<AudioEntry>? context}) async {
    if (_activeSessionLease == null) return;
    if (context != null) {
      await playCollectionEntry(entry, context: context, playlistTitle: '合集播放');
      return;
    }

    await playAllEntry(entry, playlistTitle: '全部音频');
  }

  Future<void> playAllEntry(
    AudioEntry entry, {
    List<AudioEntry>? context,
    required String playlistTitle,
  }) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    final playlistSvc = ref.read(playlistServiceProvider);
    // If this entry is already the currently loaded one, just continue playing
    // without reloading (avoids restarting from the beginning).
    if (state.currentEntry?.id == entry.id) {
      // Keep the queue ordering in sync, but don't reload the audio source.
      playlistSvc.playEntryFromAll(entry);
      state = state.copyWith(playlistTitle: playlistTitle);
      await audioPlayer.setSingleTrackLooping(
        _shouldLoopCurrentSource(playlistSvc.currentPlaylist),
      );
      if (!_isCurrentLease(lease)) return;
      if (!state.isPlaying) {
        await audioPlayer.play();
      }
      return;
    }

    await audioPlayer.initialize();
    if (!_isCurrentLease(lease)) return;

    playlistSvc.playEntryFromAll(entry);

    state = state.copyWith(playlistTitle: playlistTitle);
    await audioPlayer.setSingleTrackLooping(
      _shouldLoopCurrentSource(playlistSvc.currentPlaylist),
    );
    if (!_isCurrentLease(lease)) return;

    await _loadEntry(entry, autoplay: true, lease: lease);
  }

  Future<void> playCollectionEntry(
    AudioEntry entry, {
    required List<AudioEntry> context,
    required String playlistTitle,
  }) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    final playlistSvc = ref.read(playlistServiceProvider);

    if (state.currentEntry?.id == entry.id) {
      playlistSvc.playEntryFromCollection(entry, context);
      state = state.copyWith(playlistTitle: playlistTitle);
      await audioPlayer.setSingleTrackLooping(
        _shouldLoopCurrentSource(playlistSvc.currentPlaylist),
      );
      if (!_isCurrentLease(lease)) return;
      if (!state.isPlaying) {
        await audioPlayer.play();
      }
      return;
    }

    await audioPlayer.initialize();
    if (!_isCurrentLease(lease)) return;
    playlistSvc.playEntryFromCollection(entry, context);

    state = state.copyWith(playlistTitle: playlistTitle);
    await audioPlayer.setSingleTrackLooping(
      _shouldLoopCurrentSource(playlistSvc.currentPlaylist),
    );
    if (!_isCurrentLease(lease)) return;

    await _loadEntry(entry, autoplay: true, lease: lease);
  }

  Future<void> play() async {
    if (_activeSessionLease == null) return;
    await ref.read(audioPlayerServiceProvider).play();
  }

  Future<void> _maybePromptNotificationPermission() async {
    final accountId = _sessionLease?.userId;
    if (accountId == null || accountId.trim().isEmpty) return;

    final notificationBridge = NotificationPermissionBridge();
    final status = await notificationBridge.getStatus();
    final promptStorage = NotificationPermissionPromptStorage();
    if (status.enabled) {
      await promptStorage.clearForAccount(accountId);
      return;
    }

    if (_notificationPermissionPromptShown ||
        await promptStorage.isSuppressedForAccount(accountId)) {
      return;
    }

    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    _notificationPermissionPromptShown = true;
    final result = await AndroidNotificationPermissionSheet.show(context);
    if (result == null) return;
    if (result.dontRemindAgain) {
      await promptStorage.suppressForAccount(accountId);
    }
    if (result.openSettings) {
      await notificationBridge.openSettings();
    }
  }

  Future<void> _confirmNotificationPermissionAndRebroadcast(
    NotificationPermissionBridge bridge,
  ) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    final result = await AndroidNotificationPermissionSheet.show(
      context,
      afterSettings: true,
    );
    if (result == null) return;

    final status = await bridge.getStatus();
    if (!status.enabled) return;
    final accountId = _sessionLease?.userId;
    if (accountId != null && accountId.trim().isNotEmpty) {
      await NotificationPermissionPromptStorage().clearForAccount(accountId);
    }
    ref.read(audioPlayerServiceProvider).rebroadcast(forceForeground: true);
  }

  Future<void> pause() async {
    await ref.read(audioPlayerServiceProvider).pause();
  }

  Future<void> seekTo(Duration position) async {
    if (_activeSessionLease == null) return;
    await ref.read(audioPlayerServiceProvider).seekTo(position);
  }

  /// [source] 用于区分用户/系统触发的切歌与曲终自动推进，便于排查
  /// 两个触发源在短时间内竞争时的实际推进路径。
  Future<void> next({
    bool fromAutoAdvance = false,
    String source = 'manual',
  }) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final playlistSvc = ref.read(playlistServiceProvider);
    final before = playlistSvc.currentPlaylist;
    // 用户主动切歌应保留当前播放/暂停状态；只有曲终自动推进才强制续播。
    final shouldAutoplay = fromAutoAdvance || state.isPlaying;
    _recordPlaybackAdvance(
      '[PlaybackAdvance] next requested source=$source '
      '${_playlistCursor(before)}',
    );

    final advanced = playlistSvc.next();
    final after = playlistSvc.currentPlaylist;
    _recordPlaybackAdvance(
      '[PlaybackAdvance] next ${advanced ? 'advanced' : 'ignored'} '
      'source=$source before={${_playlistCursor(before)}} '
      'after={${_playlistCursor(after)}}',
    );

    if (advanced) {
      final entry = playlistSvc.currentPlaylist.currentItem?.entry;
      if (entry != null) {
        if (fromAutoAdvance) {
          // 曲终路径的调用方已经持有 keep-alive，避免嵌套结束时过早
          // 清除保活标记。
          await _loadEntry(
            entry,
            autoplay: true,
            skipValidation: true,
            lease: lease,
          );
        } else {
          await _loadEntryWithTransitionKeepAlive(
            entry,
            autoplay: shouldAutoplay,
            lease: lease,
          );
        }
      }
    }
  }

  Future<void> previous() async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final playlistSvc = ref.read(playlistServiceProvider);

    if (playlistSvc.previous()) {
      final entry = playlistSvc.currentPlaylist.currentItem?.entry;
      if (entry != null) {
        await _loadEntryWithTransitionKeepAlive(
          entry,
          autoplay: true,
          lease: lease,
        );
      }
    }
  }

  /// 唯一的循环模式写入口：播放列表、底层播放器和持久化偏好必须同步。
  Future<void> setRepeatMode(RepeatMode mode, {bool persist = true}) async {
    final playlistSvc = ref.read(playlistServiceProvider);
    if (playlistSvc.currentPlaylist.repeatMode != mode) {
      playlistSvc.setRepeatMode(mode);
    }
    await ref
        .read(audioPlayerServiceProvider)
        .setSingleTrackLooping(
          _shouldLoopCurrentSource(playlistSvc.currentPlaylist),
        );
    if (persist) {
      await PlaySettingsStorage().setRepeatMode(mode);
    }
  }

  RepeatMode cycleRepeatMode() {
    const modes = RepeatMode.values;
    final current =
        ref.read(playlistServiceProvider).currentPlaylist.repeatMode;
    final mode = modes[(modes.indexOf(current) + 1) % modes.length];
    unawaited(setRepeatMode(mode));
    return mode;
  }

  void addToCurrentPlaylist(AudioEntry entry) {
    ref.read(playlistServiceProvider).addEntry(entry);
  }

  Future<void> playPlaylistItem(String uid) async {
    final lease = _activeSessionLease;
    if (lease == null) return;
    final playlistSvc = ref.read(playlistServiceProvider);
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    final currentUid = playlistSvc.currentPlaylist.currentItem?.uid;
    final isSameCurrent = currentUid == uid;

    final changed = playlistSvc.playItem(uid);
    if (!changed) return;

    if (isSameCurrent) {
      if (!state.isPlaying) {
        await audioPlayer.play();
      }
      return;
    }

    final entry = playlistSvc.currentPlaylist.currentItem?.entry;
    if (entry == null) return;

    if (!_isCurrentLease(lease)) return;
    await _loadEntry(entry, autoplay: true, lease: lease);
  }

  Future<void> removeFromPlaylist(String uid) async {
    final playlistSvc = ref.read(playlistServiceProvider);
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    final previous = playlistSvc.currentPlaylist;
    final removedIndex = previous.items.indexWhere((item) => item.uid == uid);
    if (removedIndex < 0) return;

    final wasCurrent = removedIndex == previous.currentIndex;
    final wasPlaying = state.isPlaying;

    playlistSvc.removeItem(uid);
    final nextPlaylist = playlistSvc.currentPlaylist;

    if (nextPlaylist.isEmpty) {
      await audioPlayer.stop();
      state = state.copyWith(
        isPlaying: false,
        position: Duration.zero,
        duration: Duration.zero,
        currentEntry: null,
        playlistTitle: '全部音频',
      );
      return;
    }

    if (wasCurrent) {
      final nextEntry = nextPlaylist.currentItem?.entry;
      if (nextEntry != null) {
        final lease = _activeSessionLease;
        if (lease != null) {
          await _loadEntry(nextEntry, autoplay: wasPlaying, lease: lease);
        }
      }
    }
  }

  Future<void> clearPlaylist() async {
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    ref.read(playlistServiceProvider).clear();
    await audioPlayer.stop();
    state = state.copyWith(
      isPlaying: false,
      position: Duration.zero,
      duration: Duration.zero,
      currentEntry: null,
      playlistTitle: '全部音频',
    );
  }

  Future<void> removeEntriesByEntryIds(Set<int> entryIds) async {
    if (entryIds.isEmpty) return;

    final playlistSvc = ref.read(playlistServiceProvider);
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    final previous = playlistSvc.currentPlaylist;
    final wasCurrentRemoved =
        previous.currentItem != null &&
        entryIds.contains(previous.currentItem!.entry.id);
    final wasPlaying = state.isPlaying;
    final changed = playlistSvc.removeEntriesByEntryIds(entryIds);

    if (!changed) return;

    final nextPlaylist = playlistSvc.currentPlaylist;
    if (nextPlaylist.isEmpty) {
      await audioPlayer.stop();
      state = state.copyWith(
        isPlaying: false,
        position: Duration.zero,
        duration: Duration.zero,
        currentEntry: null,
        playlistTitle: '全部音频',
      );
      return;
    }

    if (wasCurrentRemoved) {
      final nextEntry = nextPlaylist.currentItem?.entry;
      if (nextEntry != null) {
        final lease = _activeSessionLease;
        if (lease != null) {
          await _loadEntry(nextEntry, autoplay: wasPlaying, lease: lease);
        }
      }
    }
  }

  void setSignalMode(SignalMode mode) {
    state = state.copyWith(signalMode: mode);
  }

  /// Refresh the current entry's metadata.
  /// When [updatedEntry] is provided, update in-memory state directly.
  /// Otherwise reload the current entry from the repository.
  Future<void> refreshCurrentEntry([AudioEntry? updatedEntry]) async {
    final resolvedEntry = updatedEntry ?? state.currentEntry;
    if (resolvedEntry == null) return;

    AudioEntry? nextEntry = updatedEntry;
    if (nextEntry == null) {
      final repo = ref.read(resonanceRepositoryProvider);
      nextEntry = await repo.getEntry(resolvedEntry.id);
    }
    if (nextEntry == null) return;

    if (state.currentEntry?.id == nextEntry.id) {
      state = state.copyWith(currentEntry: nextEntry);
      ref.read(audioPlayerServiceProvider).updateMediaItem(nextEntry);
    }
    ref.read(playlistServiceProvider).updateEntry(nextEntry);
  }

  Future<void> _onTrackComplete() async {
    if (_activeSessionLease == null) return;
    final playlistSvc = ref.read(playlistServiceProvider);
    _recordPlaybackAdvance(
      '[PlaybackAdvance] completion handling '
      'suppressed=$_suppressAutoAdvanceOnNextCompletion '
      '${_playlistCursor(playlistSvc.currentPlaylist)}',
    );
    if (_suppressAutoAdvanceOnNextCompletion) {
      _suppressAutoAdvanceOnNextCompletion = false;
      return;
    }

    final playlist = playlistSvc.currentPlaylist;
    final audioPlayer = ref.read(audioPlayerServiceProvider);

    if (playlist.repeatMode == RepeatMode.single) {
      return;
    } else if (playlist.repeatMode == RepeatMode.listOne) {
      // 列表一次：按顺序播完当前列表；最后一首自然结束才暂停，不循环回第一首。
      final isLastTrack = playlist.currentIndex >= playlist.length - 1;
      if (isLastTrack || playlist.length <= 1) {
        _recordPlaybackAdvance(
          '[PlaybackAdvance] completion pauses at list-once boundary '
          '${_playlistCursor(playlist)}',
        );
        await audioPlayer.pause();
        state = state.copyWith(isPlaying: false, position: Duration.zero);
      } else {
        await next(source: 'completion-list-once');
      }
    } else if (playlist.length <= 1) {
      if (_shouldLoopCurrentSource(playlist)) {
        await audioPlayer.setSingleTrackLooping(true);
        await audioPlayer.play();
        return;
      }
      _recordPlaybackAdvance(
        '[PlaybackAdvance] completion pauses at single-item boundary '
        '${_playlistCursor(playlist)}',
      );
      await audioPlayer.pause();
      state = state.copyWith(isPlaying: false, position: Duration.zero);
    } else {
      // 先保活 Now Playing / session，再切歌，缩短 iOS 后台静默窗口副作用。
      await audioPlayer.beginTransitionKeepAlive();
      try {
        await next(fromAutoAdvance: true, source: 'completion');
      } finally {
        audioPlayer.endTransitionKeepAlive();
      }
    }
  }

  /// Keeps Android's foreground media notification attached while a manually
  /// requested track change replaces the underlying source. A paused manual
  /// next does not need the temporary playing state.
  Future<void> _loadEntryWithTransitionKeepAlive(
    AudioEntry entry, {
    required bool autoplay,
    required SessionLease lease,
    bool skipValidation = false,
  }) async {
    if (!autoplay) {
      await _loadEntry(
        entry,
        autoplay: false,
        lease: lease,
        skipValidation: skipValidation,
      );
      return;
    }

    final audioPlayer = ref.read(audioPlayerServiceProvider);
    await audioPlayer.beginTransitionKeepAlive();
    try {
      await _loadEntry(
        entry,
        autoplay: true,
        lease: lease,
        skipValidation: skipValidation,
      );
    } finally {
      audioPlayer.endTransitionKeepAlive();
    }
  }

  Future<void> _loadEntry(
    AudioEntry entry, {
    required bool autoplay,
    required SessionLease lease,
    bool skipValidation = false,
  }) {
    if (!_isCurrentLease(lease)) return Future<void>.value();
    final generation = ++_loadGeneration;
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'audio-load');
    final previous = _loadChain;
    final gate = Completer<void>();
    _loadChain = gate.future;

    return () async {
      try {
        try {
          await previous;
        } catch (_) {
          // 前一次 load 失败不阻断后续切歌。
        }
        if (!_isCurrentLease(lease) || generation != _loadGeneration) return;

        _suppressAutoAdvanceOnNextCompletion = false;
        final audioPlayer = ref.read(audioPlayerServiceProvider);
        AppLogger().debug(
          '[PlaybackLoad] begin generation=$generation entryId=${entry.id} '
          'path=${entry.filePath} autoplay=$autoplay '
          'skipValidation=$skipValidation',
        );
        try {
          await audioPlayer.setSource(entry, skipValidation: skipValidation);
        } catch (error, stackTrace) {
          AppLogger().error(
            '[PlaybackLoad] setSource failed generation=$generation '
            'entryId=${entry.id} path=${entry.filePath}',
            error: error,
            stackTrace: stackTrace,
          );
          rethrow;
        }
        if (!_isCurrentLease(lease) || generation != _loadGeneration) return;

        AppLogger().debug(
          '[PlaybackLoad] source ready generation=$generation '
          'entryId=${entry.id} duration=${audioPlayer.player.duration} '
          'processingState=${audioPlayer.player.processingState.name}',
        );

        await audioPlayer.setSingleTrackLooping(
          _shouldLoopCurrentSource(
            ref.read(playlistServiceProvider).currentPlaylist,
          ),
        );
        if (!_isCurrentLease(lease) || generation != _loadGeneration) return;

        if (autoplay) {
          // just_audio 的 play() 会等到曲终/pause/stop 才返回。
          // 若在此 await，会占住 _loadChain，导致首次播放后无法切歌。
          AppLogger().debug(
            '[PlaybackLoad] play requested generation=$generation '
            'entryId=${entry.id}',
          );
          unawaited(audioPlayer.play());
        } else {
          await audioPlayer.pause();
        }
      } finally {
        if (!gate.isCompleted) {
          gate.complete();
        }
        registration.complete();
      }
    }();
  }

  Future<void> _handlePlaybackError(Object error) async {
    AppLogger().error('Playback error', error: error);
    // 作废进行中的 load，避免错误恢复与新切歌打架。
    _loadGeneration++;
    final audioPlayer = ref.read(audioPlayerServiceProvider);
    await audioPlayer.stop();
    state = state.copyWith(isPlaying: false, position: Duration.zero);
  }

  String _playlistCursor(Playlist playlist) {
    final item = playlist.currentItem;
    return 'mode=${playlist.repeatMode.name} index=${playlist.currentIndex} '
        'length=${playlist.length} uid=${item?.uid} entryId=${item?.entry.id}';
  }

  bool _shouldLoopCurrentSource(Playlist playlist) {
    if (playlist.repeatMode == RepeatMode.single) return true;
    if (playlist.length != 1) return false;
    return playlist.repeatMode == RepeatMode.sequential ||
        playlist.repeatMode == RepeatMode.shuffle;
  }

  /// 最近的播放推进轨迹。用于诊断手动切歌与曲终回调的竞争；保留上限避免
  /// 长时间播放时无界增长。
  List<String> get playbackAdvanceTrace =>
      List.unmodifiable(_playbackAdvanceTrace);

  void _recordPlaybackAdvance(String message) {
    const maxTraceEntries = 40;
    if (_playbackAdvanceTrace.length == maxTraceEntries) {
      _playbackAdvanceTrace.removeAt(0);
    }
    final line = '${DateTime.now().toIso8601String()} $message';
    _playbackAdvanceTrace.add(line);
    AppLogger().info(line);
  }
}
