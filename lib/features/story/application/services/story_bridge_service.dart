import 'dart:async';
import 'dart:convert';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/story_catalog.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/repositories/story_repository.dart';

class StoryBridgeService {
  StoryBridgeService({
    required Stream<UnityMessage> unityMessages,
    required Future<void> Function(UnityMessage message) sendToUnity,
    required Future<void> Function() showUnity,
    required Future<void> Function() showFlutter,
    required Future<void> Function() initUnityEngine,
    required StoryRepository storyRepository,
    Future<void> Function()? pauseResonancePlayback,
    required void Function(String characterId, String storyId)
    invalidateStoryProgress,
    required void Function(String storyId) invalidateStoryCheckpoints,
    void Function()? onNextStoryAccepted,
    void Function(bool visible)? onUnitySurfaceVisibilityChanged,
    SessionLifecycle? sessionLifecycle,
    Object? Function()? currentVisit,
    bool listenToUnityMessages = true,
  }) : _sendToUnity = sendToUnity,
       _showUnity = showUnity,
       _showFlutter = showFlutter,
       _initUnityEngine = initUnityEngine,
       _storyRepository = storyRepository,
       _pauseResonancePlayback = pauseResonancePlayback,
       _invalidateStoryProgress = invalidateStoryProgress,
       _invalidateStoryCheckpoints = invalidateStoryCheckpoints,
       _onNextStoryAccepted = onNextStoryAccepted,
       _onUnitySurfaceVisibilityChanged = onUnitySurfaceVisibilityChanged,
       _sessionLifecycle = sessionLifecycle,
       _currentVisit = currentVisit,
       instanceId = ++_nextInstanceId {
    if (listenToUnityMessages) {
      _unitySubscription = unityMessages.listen(
        handleUnityMessage,
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            '[Story] unity message stream error',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
    }
  }

  final Future<void> Function(UnityMessage message) _sendToUnity;
  final Future<void> Function() _showUnity;
  final Future<void> Function() _showFlutter;
  final Future<void> Function() _initUnityEngine;
  final StoryRepository _storyRepository;
  final Future<void> Function()? _pauseResonancePlayback;
  final void Function(String characterId, String storyId)
  _invalidateStoryProgress;
  final void Function(String storyId) _invalidateStoryCheckpoints;
  final void Function()? _onNextStoryAccepted;
  final void Function(bool visible)? _onUnitySurfaceVisibilityChanged;
  final SessionLifecycle? _sessionLifecycle;
  final Object? Function()? _currentVisit;

  static var _nextInstanceId = 0;

  /// Identifies this provider-owned instance in lifecycle diagnostics.
  final int instanceId;

  StreamSubscription<UnityMessage>? _unitySubscription;

  _StorySession? _activeSession;
  Future<void>? _exitInFlight;
  bool _storyControlActive = false;
  String? _lastAnimationState;

  String? get lastAnimationState => _lastAnimationState;
  int get unityVisitCount => _unityVisitCount;

  /// Tracks Unity surface visits for progress publishing.
  void onUnitySurfaceShown() { _unityVisitCount += 1; }

  int _unityVisitCount = 0;
  int? _configProgressPublishedVisit;
  int? _configProgressSyncingVisit;
  Future<bool>? _configProgressSyncInFlight;
  int _progressPublishEpoch = 0;
  int _sceneEntryGeneration = 0;
  bool _disposed = false;

  _SceneEntryGuard? _beginSceneEntry() {
    final generation = ++_sceneEntryGeneration;
    final lease = _sessionLifecycle?.activeLease;
    final visit = _currentVisit?.call();
    final progress = _captureProgressPublishGuard();
    if (_disposed || (_sessionLifecycle != null && lease == null) ||
        (_currentVisit != null && visit == null) || progress == null) return null;
    return _SceneEntryGuard(generation, lease, visit, progress);
  }

  bool _sceneCurrent(_SceneEntryGuard guard) => !_disposed &&
      guard.generation == _sceneEntryGeneration &&
      (guard.lease == null || guard.lease!.isCurrent) &&
      (_currentVisit == null || _currentVisit() == guard.visit);

  /// Invalidates all account-scoped progress publishing continuations.
  ///
  /// The account lifecycle invalidates its [SessionLease] independently. This
  /// epoch also covers an in-flight Unity visit that must stop publishing
  /// before its next asynchronous continuation.
  void invalidateUserProgressPublishing({required String reason}) {
    _progressPublishEpoch += 1;
    _sceneEntryGeneration += 1;
    AppLogger().info(
      '[StorySync] invalidate progress publishing reason=$reason '
      'visit=$_unityVisitCount epoch=$_progressPublishEpoch',
    );
  }

  Future<void> prepareEngine() => _initUnityEngine();

  /// Show Unity's story main page (hero Live2D + chapter menu) without
  /// entering a specific story. Unity handles story selection internally.
  Future<void> showStoryMenu() async {
    final scene = _beginSceneEntry();
    if (scene == null) return;
    try {
      await _initUnityEngine();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] initUnityEngine failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) throw StateError('Unity 引擎初始化失败：$error');
      return;
    }

    if (!_sceneCurrent(scene)) return;

    try {
      await _pauseResonancePlayback?.call();
    } catch (error) {
      AppLogger().warning(
        '[Story] pause resonance playback failed before entering Unity: $error',
      );
    }

    if (!_sceneCurrent(scene)) return;

    // No active session — the user picks a story from Unity's menu.
    _activeSession = null;
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        _storyControlActive = false;
        throw StateError('打开 Unity 视图失败：$error');
      }
      return;
    }
    if (!_sceneCurrent(scene)) return;
    onUnitySurfaceShown();
    _onUnitySurfaceVisibilityChanged?.call(true);
  }

  Future<void> enterScene({
    required String characterId,
    required String sceneId,
    String? storyId,
    int? unityStoryId,
    List<String> permissions = const [],
  }) async {
    final scene = _beginSceneEntry();
    if (scene == null) return;
    final scenePermissions = List<String>.unmodifiable(permissions);
    // Unity 相关调用都捕获异常并向上抛统一信息，避免 MethodChannel 未实现、
    // Unity 场景加载失败等底层错误直接让 APP 闪退。
    try {
      await _initUnityEngine();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] initUnityEngine failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) throw StateError('Unity 引擎初始化失败：$error');
      return;
    }

    if (!_sceneCurrent(scene)) return;

    try {
      await _pauseResonancePlayback?.call();
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] pause resonance playback failed before entering Unity: $error',
      );
      AppLogger().debug(
        '[Story] pause resonance playback stackTrace: $stackTrace',
      );
    }

    if (!_sceneCurrent(scene)) return;

    _activeSession = _StorySession(
      characterId: characterId,
      storyId: storyId,
      unityStoryId: unityStoryId,
    );
    _storyControlActive = true;

    try {
      await _showUnity();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] showUnity failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (_sceneCurrent(scene)) {
        _activeSession = null;
        _storyControlActive = false;
        throw StateError('打开 Unity 视图失败：$error');
      }
      return;
    }

    if (!_sceneCurrent(scene)) return;

    onUnitySurfaceShown();
    _onUnitySurfaceVisibilityChanged?.call(true);

    if (storyId != null) {
      await _syncStoryProgressBeforeEnter(storyId, scene: scene);
    }

    if (!_sceneCurrent(scene)) return;

    await _sendEnterSceneBootstrap(
      characterId: characterId,
      sceneId: sceneId,
      storyId: storyId,
      unityStoryId: unityStoryId,
      permissions: scenePermissions,
      scene: scene,
    );
  }

  /// Ends the Flutter-side story session exactly once.
  ///
  /// The app-lifetime lease coordinator owns device and host cleanup.
  Future<void> exitScene({
    bool notifyUnity = true,
    bool releaseStoryControl = true,
    bool Function()? canFinishExit,
  }) {
    if (canFinishExit != null && !canFinishExit()) return Future.value();
    if (!notifyUnity && releaseStoryControl && !_storyControlActive) {
      AppLogger().warning(
        '[BT-Sync] exitScene ignored: no active story control '
        'service=$instanceId visit=$_unityVisitCount notifyUnity=$notifyUnity '
        'hasActiveSession=${_activeSession != null}',
      );
      return Future.value();
    }
    final inFlight = _exitInFlight;
    if (inFlight != null) return inFlight;
    _sceneEntryGeneration++;

    late final Future<void> exit;
    exit = _exitScene(
      notifyUnity: notifyUnity,
      canFinishExit: canFinishExit,
    ).whenComplete(() {
      if (identical(_exitInFlight, exit)) {
        _exitInFlight = null;
      }
    });
    _exitInFlight = exit;
    return exit;
  }

  Future<void> _exitScene({
    required bool notifyUnity,
    bool Function()? canFinishExit,
  }) async {
    if (canFinishExit != null && !canFinishExit()) return;
    AppLogger().info(
      '[BT-Sync] exitScene service=$instanceId visit=$_unityVisitCount '
      'notifyUnity=$notifyUnity '
      'ts=${DateTime.now().toIso8601String()}',
    );
    _activeSession = null;
    _storyControlActive = false;
    _lastAnimationState = null;
    AppLogger().info(
      '[Story] exitScene completed '
      'visit=$_unityVisitCount ts=${DateTime.now().toIso8601String()}',
    );

    if (!notifyUnity) {
      // `requestExit` is sent after Android has already returned Flutter to
      // the foreground, so Flutter overlays may be shown again now.
      if (canFinishExit == null || canFinishExit()) _onUnitySurfaceVisibilityChanged?.call(false);
      return;
    }

    try {
      await _sendToUnity(
        const UnityMessage(type: FlutterToUnityMessages.exitScene),
      );
    } finally {
      if (canFinishExit == null || canFinishExit()) {
        await _showFlutter();
        // Keep Unity marked visible if the native surface switch itself fails.
        if (canFinishExit == null || canFinishExit()) _onUnitySurfaceVisibilityChanged?.call(false);
      }
    }
  }

  Future<void> skipToCheckpoint(String checkpointId) {
    return _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.skipToCheckpoint,
        data: {'checkpointId': checkpointId},
      ),
    );
  }

  Future<void> syncUserProgress({String? storyId}) async {
    final targetStoryId = storyId ?? _activeSession?.storyId;
    if (targetStoryId == null) return;

    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final checkpoints = await _storyRepository.getCheckpoints(targetStoryId);
    if (!_isProgressPublishGuardCurrent(guard)) return;
    await _sendUserProgressPayload(
      storyId: targetStoryId,
      checkpoints: checkpoints,
      guard: guard,
    );
  }

  /// 菜单/章节列表：向 Unity 推送解锁进度（配置表就绪或章节 UI 打开时调用）。
  ///
  /// [storyId] 为空时遍历 [StoryCatalog.entries]；有活跃剧情会话时仅推当前章。
  Future<void> publishMenuUserProgressToUnity({String? storyId}) async {
    final guard = _captureProgressPublishGuard();
    if (guard == null) return;
    final sessionStoryId = _activeSession?.storyId;
    if (sessionStoryId != null && sessionStoryId.isNotEmpty) {
      await _publishStoryProgressToUnity(
        storyId: sessionStoryId,
        unityStoryId: _activeSession?.unityStoryId,
        characterId: _activeSession?.characterId,
        guard: guard,
      );
      return;
    }

    if (storyId != null && storyId.isNotEmpty) {
      final matched = _resolveCatalogEntry(rawStoryId: storyId);
      await _publishStoryProgressToUnity(
        storyId: matched?.storyId ?? storyId,
        unityStoryId: matched?.unityStoryId,
        characterId: matched?.characterId,
        guard: guard,
      );
      return;
    }

    for (final entry in StoryCatalog.entries) {
      if (!_isProgressPublishGuardCurrent(guard)) return;
      await _publishStoryProgressToUnity(
        storyId: entry.storyId,
        unityStoryId: entry.unityStoryId,
        characterId: entry.characterId,
        guard: guard,
      );
    }
  }

  Future<void> _publishStoryProgressToUnity({
    required String storyId,
    int? unityStoryId,
    String? characterId,
    required _ProgressPublishGuard guard,
  }) async {
    try {
      await _storyRepository.syncStoryProgressFromServer(storyId);
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] sync progress before userProgress failed for '
        '$storyId: $error',
      );
      AppLogger().debug('[Story] userProgress sync stackTrace: $stackTrace');
    }
    if (!_isProgressPublishGuardCurrent(guard)) return;

    final checkpoints = await _storyRepository.getCheckpoints(storyId);
    if (!_isProgressPublishGuardCurrent(guard)) return;
    await _sendUserProgressPayload(
      storyId: storyId,
      unityStoryId: unityStoryId,
      characterId: characterId,
      checkpoints: checkpoints,
      guard: guard,
    );
  }

  Future<void> _sendEnterSceneBootstrap({
    required String characterId,
    required String sceneId,
    required String? storyId,
    int? unityStoryId,
    required List<String> permissions,
    required _SceneEntryGuard scene,
  }) async {
    if (storyId == null) return;

    final checkpoints = await _storyRepository.getCheckpoints(storyId);
    if (!_sceneCurrent(scene)) return;
    _logCheckpointPayload(
      reason: 'enterScene',
      storyId: storyId,
      checkpoints: checkpoints,
    );
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.enterScene,
        data: {
          'characterId': characterId,
          'sceneId': sceneId,
          'storyId': storyId,
          if (unityStoryId != null) 'unityStoryId': unityStoryId,
          'permissions': permissions,
          'checkpoints': _buildUnityCheckpoints(
            storyId: storyId,
            characterId: characterId,
            checkpoints: checkpoints,
          ),
        },
      ),
    );
    await _sendUserProgressPayload(
      storyId: storyId,
      unityStoryId: unityStoryId,
      checkpoints: checkpoints,
      guard: scene.progress,
      characterId: characterId,
      scene: scene,
    );
  }

  Future<void> _syncStoryProgressBeforeEnter(String storyId, {_SceneEntryGuard? scene}) async {
    try {
      final checkpoints = await _storyRepository.syncStoryProgressFromServer(
        storyId,
      );
      if (scene != null && !_sceneCurrent(scene)) return;
      _logCheckpointPayload(
        reason: 'preEnterSync',
        storyId: storyId,
        checkpoints: checkpoints,
      );
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] pre-enter story progress sync failed: storyId=$storyId '
        'error=$error',
      );
      AppLogger().debug('[Story] pre-enter sync stackTrace: $stackTrace');
    }
  }

  Future<void> _sendUserProgressPayload({
    required String storyId,
    int? unityStoryId,
    String? characterId,
    required List<StoryCheckpoint> checkpoints,
    _ProgressPublishGuard? guard,
    _SceneEntryGuard? scene,
  }) async {
    final effectiveGuard = guard ?? _captureProgressPublishGuard();
    if ((scene != null && !_sceneCurrent(scene)) || effectiveGuard == null ||
        !_isProgressPublishGuardCurrent(effectiveGuard)) {
      return;
    }
    final effectiveUnityStoryId = scene == null ? unityStoryId ?? _activeSession?.unityStoryId : unityStoryId;
    final effectiveCharacterId =
        characterId ?? _activeSession?.characterId ?? '';
    final completedSections =
        checkpoints
            .where((checkpoint) => checkpoint.isUnlocked)
            .map((checkpoint) => checkpoint.sectionId)
            .where((sectionId) => sectionId.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final unityCheckpoints = _buildUnityCheckpoints(
      storyId: storyId,
      characterId: effectiveCharacterId,
      checkpoints: checkpoints,
    );
    final payload = {
      'storyId': storyId,
      'storyCode': storyId,
      if (effectiveUnityStoryId != null) 'unityStoryId': effectiveUnityStoryId,
      'completedSections': completedSections,
      'checkpoints': unityCheckpoints,
    };

    AppLogger().info(
      '[Story] send userProgress storyId=$storyId '
      'unityStoryId=$effectiveUnityStoryId '
      'checkpoints=${unityCheckpoints.length} '
      'completedSections=${completedSections.length}',
    );

    await _sendToUnity(
      UnityMessage(type: FlutterToUnityMessages.userProgress, data: payload),
    );
    if (!_isProgressPublishGuardCurrent(effectiveGuard) ||
        (scene != null && !_sceneCurrent(scene))) return;
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.restoreUnlockProgress,
        data: {
          'storyId': storyId,
          if (effectiveUnityStoryId != null)
            'unityStoryId': effectiveUnityStoryId,
          'payloadJson': jsonEncode({
            'storyId': storyId,
            'storyCode': storyId,
            if (effectiveUnityStoryId != null)
              'unityStoryId': effectiveUnityStoryId,
            'completedSections': completedSections,
            'checkpoints': unityCheckpoints,
          }),
        },
      ),
    );
  }

  List<Map<String, dynamic>> _buildUnityCheckpoints({
    required String storyId,
    required String characterId,
    required List<StoryCheckpoint> checkpoints,
  }) {
    return List<Map<String, dynamic>>.generate(checkpoints.length, (index) {
      final checkpoint = checkpoints[index];
      final parsedCheckpointId = int.tryParse(checkpoint.checkpointId);
      final order = index + 1;
      final checkpointName =
          checkpoint.sectionId.isNotEmpty
              ? checkpoint.sectionId
              : checkpoint.checkpointId;
      return {
        'checkpointCode': checkpoint.checkpointId,
        'checkpointId': parsedCheckpointId,
        'checkpointName': checkpointName,
        'checkpointOrder': order,
        'description': '',
        'isEnd': checkpoint.isEnding ? 1 : 0,
        'isStart': index == 0 ? 1 : 0,
        'roleCode': characterId,
        'status': checkpoint.isUnlocked ? 1 : 0,
        'storyCode': storyId,
        'userIsFinished': checkpoint.isUnlocked ? '1' : '0',
      };
    }, growable: false);
  }

  Future<bool> handleUnityMessage(UnityMessage message) async {
    if (message.type == UnityToFlutterMessages.enterSceneAck) {
      return true;
    }
    try {
      var handled = true;
      switch (message.type) {
        case UnityToFlutterMessages.unityReady:
          break;
        case UnityToFlutterMessages.configReady:
          handled = await _handleConfigReady();
          break;
        case UnityToFlutterMessages.requestUserProgress:
          final storyCode = _readString(message.data, const [
            'storyCode',
            'storyId',
          ]);
          await publishMenuUserProgressToUnity(storyId: storyCode);
          break;
        case UnityToFlutterMessages.sectionComplete:
          await _handleSectionComplete(message.data);
          break;
        case UnityToFlutterMessages.checkpointReached:
          await _handleCheckpointReached(message.data);
          break;
        case UnityToFlutterMessages.checkpointProgress:
          await _handleCheckpointProgress(message.data);
          break;
        case UnityToFlutterMessages.animationState:
          _lastAnimationState = _readString(message.data, const ['state']);
          break;
        case UnityToFlutterMessages.requestExit:
          await exitScene(notifyUnity: false);
          break;
        case UnityToFlutterMessages.storyComplete:
          await _handleStoryComplete(message.data);
          break;
        case UnityToFlutterMessages.storyEntered:
          await _handleStoryEntered(message.data);
          break;
        case UnityToFlutterMessages.requestNextStory:
          await _handleRequestNextStory(message.data);
          break;
      }
      return handled;
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Story] handleUnityMessage FAILED type=${message.type}',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<bool> _handleConfigReady() async {
    final visit = _unityVisitCount;
    if (_configProgressPublishedVisit == visit) {
      AppLogger().info('[Story] ignore duplicate configReady visit=$visit');
      return true;
    }
    if (_configProgressSyncingVisit == visit &&
        _configProgressSyncInFlight != null) {
      return _configProgressSyncInFlight!;
    }
    final sync = () async {
      try {
        await publishMenuUserProgressToUnity();
        _configProgressPublishedVisit = visit;
        return true;
      } catch (error, stackTrace) {
        AppLogger().warning('[Story] configReady progress sync failed: $error');
        AppLogger().debug('[Story] configReady stackTrace: $stackTrace');
        return false;
      }
    }();
    _configProgressSyncingVisit = visit;
    _configProgressSyncInFlight = sync;
    try {
      return await sync;
    } finally {
      if (_configProgressSyncingVisit == visit) {
        _configProgressSyncingVisit = null;
        _configProgressSyncInFlight = null;
      }
    }
  }

  /// Unity entered a story (from its own menu). Create a Flutter-side session
  /// so that requestNextStory / sectionComplete / storyComplete work.
  /// Also sync progress from server → send restoreUnlockProgress to Unity.
  Future<void> _handleStoryEntered(Map<String, dynamic> data) async {
    final rawStoryId = _readString(data, const ['storyId']);
    final unityStoryId = _readInt(data, const ['unityStoryId']);
    if (rawStoryId == null && unityStoryId == null) return;

    final matched = _resolveCatalogEntry(
      rawStoryId: rawStoryId,
      unityStoryId: unityStoryId,
    );
    final resolvedStoryId = matched?.storyId ?? rawStoryId;
    final resolvedUnityStoryId = matched?.unityStoryId ?? unityStoryId;

    _activeSession = _StorySession(
      characterId: matched?.characterId ?? '',
      storyId: resolvedStoryId,
      unityStoryId: resolvedUnityStoryId,
    );
    AppLogger().info(
      '[Story] session created from Unity storyEntered: '
      'rawStoryId=$rawStoryId resolvedStoryId=$resolvedStoryId '
      'unityStoryId=$resolvedUnityStoryId',
    );

    // Sync checkpoint progress from server and send to Unity so it can
    // restore UnlockManager state (CurMarkPointIndex, AddMarkPoint).
    // Without this, entering from Unity's menu skips the restoreUnlockProgress
    // that normally happens via enterScene.
    if (resolvedStoryId != null) {
      try {
        await _syncStoryProgressBeforeEnter(resolvedStoryId);
        final checkpoints = await _storyRepository.getCheckpoints(
          resolvedStoryId,
        );
        await _sendUserProgressPayload(
          storyId: resolvedStoryId,
          unityStoryId: resolvedUnityStoryId,
          checkpoints: checkpoints,
        );
        AppLogger().info(
          '[Story] storyEntered: synced progress to Unity '
          'checkpoints=${checkpoints.length}',
        );
      } catch (error) {
        AppLogger().warning(
          '[Story] storyEntered: progress sync failed: $error',
        );
      }
    }

  }

  Future<void> _handleSectionComplete(Map<String, dynamic> data) async {
    final session = _activeSession;
    if (session == null || session.storyId == null) {
      AppLogger().warning(
        'Ignoring sectionComplete because no active story session exists.',
      );
      return;
    }

    final sectionId = _readString(data, const ['sectionId']);
    if (sectionId == null || sectionId.isEmpty) return;

    await _storyRepository.saveProgress(
      StoryProgress(
        characterId: session.characterId,
        storyId: session.storyId!,
        currentSectionId: sectionId,
      ),
    );
    _invalidateStoryProgress(session.characterId, session.storyId!);
  }

  Future<void> _handleCheckpointReached(Map<String, dynamic> data) async {
    final session = _activeSession;
    final storyId = _readString(data, const ['storyId']) ?? session?.storyId;
    final checkpointId = _readString(data, const ['checkpointId']);

    if (storyId == null || checkpointId == null || checkpointId.isEmpty) {
      return;
    }

    final sectionId =
        _readString(data, const ['sectionId']) ??
        session?.lastCompletedSectionId ??
        '';
    final isEnding = _readBool(data, const ['isEnding']) ?? false;

    await _storyRepository.saveCheckpoint(
      StoryCheckpoint(
        storyId: storyId,
        checkpointId: checkpointId,
        sectionId: sectionId,
        isEnding: isEnding,
        isUnlocked: true,
      ),
    );
    _invalidateStoryCheckpoints(storyId);

    if (session != null && session.storyId == storyId) {
      session.lastCompletedSectionId = sectionId.isEmpty ? null : sectionId;
      await _uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: _readInt(data, const ['checkpointOrder']),
        roleCode: session.characterId,
      );
      await syncUserProgress(storyId: storyId);
    }
  }

  Future<void> _handleCheckpointProgress(Map<String, dynamic> data) async {
    final session = _activeSession;
    var storyId = _resolveStoryId(data);
    final checkpointId = _readString(data, const [
      'checkpointCode',
      'checkpointId',
    ]);

    if (storyId == null || checkpointId == null || checkpointId.isEmpty) {
      AppLogger().warning('[Story] ignore checkpointProgress: $data');
      return;
    }

    await _storyRepository.saveCheckpoint(
      StoryCheckpoint(
        storyId: storyId,
        checkpointId: checkpointId,
        sectionId: checkpointId,
        isUnlocked: true,
      ),
    );
    _invalidateStoryCheckpoints(storyId);

    await _uploadCheckpointProgress(
      storyId: storyId,
      checkpointId: checkpointId,
      checkpointOrder: _readInt(data, const ['checkpointOrder']),
      roleCode:
          _readString(data, const ['roleCode', 'characterId']) ??
          session?.characterId,
    );

    if (session != null && session.storyId == storyId) {
      await syncUserProgress(storyId: storyId);
    }
  }

  Future<void> _uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {
    try {
      await _storyRepository.uploadCheckpointProgress(
        storyId: storyId,
        checkpointId: checkpointId,
        checkpointOrder: checkpointOrder,
        roleCode: roleCode,
      );
      await _storyRepository.syncStoryProgressFromServer(storyId);
      _invalidateStoryCheckpoints(storyId);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[Story] upload checkpoint progress failed: '
        'storyId=$storyId checkpointId=$checkpointId error=$error',
      );
      AppLogger().debug(
        '[Story] upload checkpoint progress stackTrace: $stackTrace',
      );
    }
  }

  Future<void> _handleStoryComplete(Map<String, dynamic> data) async {
    final session = _activeSession;
    if (session == null || session.storyId == null) {
      AppLogger().warning(
        'Ignoring storyComplete because no active story session exists.',
      );
      return;
    }

    final storyId = _readString(data, const ['storyId']) ?? session.storyId!;
    if (storyId != session.storyId) return;

    final currentProgress = await _storyRepository.getProgress(
      session.characterId,
      storyId,
    );

    await _storyRepository.saveProgress(
      StoryProgress(
        characterId: session.characterId,
        storyId: storyId,
        currentSectionId:
            currentProgress?.currentSectionId ?? session.lastCompletedSectionId,
        isCompleted: true,
      ),
    );
    _invalidateStoryProgress(session.characterId, storyId);
  }

  Future<void> _handleRequestNextStory(Map<String, dynamic> data) async {
    AppLogger().info('[Story] requestNextStory received data=$data');

    final session = _activeSession;
    // Prefer session storyId, fallback to storyId in message data
    final currentStoryId =
        session?.storyId ?? _readString(data, const ['storyId']);
    if (currentStoryId == null) {
      AppLogger().warning(
        '[Story] requestNextStory: no storyId found, ignoring',
      );
      return;
    }

    const entries = StoryCatalog.entries;
    // Use unified catalog resolution — handles Unity int storyId, string storyId,
    // and session.unityStoryId fallback in one place.
    final unityId =
        session?.unityStoryId ?? _readInt(data, const ['unityStoryId']);
    final currentEntry = _resolveCatalogEntry(
      rawStoryId: currentStoryId,
      unityStoryId: unityId,
    );
    final idx =
        currentEntry != null
            ? entries.indexWhere((e) => e.storyId == currentEntry.storyId)
            : -1;
    if (idx < 0 || idx >= entries.length - 1) {
      AppLogger().warning(
        '[Story] requestNextStory: no next story '
        'currentStoryId=$currentStoryId idx=$idx total=${entries.length}, ignoring',
      );
      // Don't exitScene — Unity will handle the UI (e.g., show finish screen).
      return;
    }

    final next = entries[idx + 1];
    final scene = _beginSceneEntry();
    if (scene == null) return;
    _onNextStoryAccepted?.call();
    if (!_sceneCurrent(scene)) return;
    AppLogger().info(
      '[Story] requestNextStory: transitioning '
      '$currentStoryId → ${next.storyId} (unityId=${next.unityStoryId})',
    );

    _lastAnimationState = null;

    _activeSession = _StorySession(
      characterId: next.characterId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
    );

    await _syncStoryProgressBeforeEnter(next.storyId, scene: scene);
    if (!_sceneCurrent(scene)) return;

    AppLogger().info('[Story] requestNextStory: sending enterScene');
    await _sendEnterSceneBootstrap(
      characterId: next.characterId,
      sceneId: next.sceneId,
      storyId: next.storyId,
      unityStoryId: next.unityStoryId,
      permissions: [next.permission],
      scene: scene,
    );
    AppLogger().info('[Story] requestNextStory: enterScene sent');
  }

  String? _readString(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  int? _readInt(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is int) return value;
      if (value is double) return value.round();
      if (value is String) return int.tryParse(value);
    }
    return null;
  }

  /// Resolve a storyId that may be a Unity int string (e.g. "1") or a Flutter
  /// catalog string (e.g. "ch01_v0_stage_sec01") into a [StoryCatalogEntry].
  /// Tries [unityStoryId] (int) first, then [rawStoryId] (string) against
  /// both [StoryCatalogEntry.unityStoryId] and [StoryCatalogEntry.storyId].
  static StoryCatalogEntry? _resolveCatalogEntry({
    String? rawStoryId,
    int? unityStoryId,
  }) {
    for (final e in StoryCatalog.entries) {
      if (unityStoryId != null && e.unityStoryId == unityStoryId) return e;
    }
    if (rawStoryId != null) {
      for (final e in StoryCatalog.entries) {
        if (e.storyId == rawStoryId) return e;
      }
      // rawStoryId might be a Unity int string like "1"
      final parsed = int.tryParse(rawStoryId);
      if (parsed != null) {
        for (final e in StoryCatalog.entries) {
          if (e.unityStoryId == parsed) return e;
        }
      }
    }
    return null;
  }

  /// Resolve a storyId from Unity message data into a Flutter catalog storyId.
  /// Returns the canonical catalog storyId, or the raw value as fallback.
  String? _resolveStoryId(Map<String, dynamic> data) {
    final raw = _readString(data, const ['storyCode', 'storyId']);
    final unityId = _readInt(data, const ['unityStoryId']);
    // Also check session for unityStoryId
    final effectiveUnityId = unityId ?? _activeSession?.unityStoryId;
    final entry = _resolveCatalogEntry(
      rawStoryId: raw,
      unityStoryId: effectiveUnityId,
    );
    if (entry != null) return entry.storyId;
    // If session already has a resolved storyId and raw matches Unity int, use session
    final session = _activeSession;
    if (raw != null &&
        session?.storyId != null &&
        session?.unityStoryId != null) {
      if (raw == session!.unityStoryId.toString()) return session.storyId;
    }
    return raw;
  }

  bool? _readBool(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is bool) return value;
      if (value is String) {
        switch (value.toLowerCase()) {
          case 'true':
          case '1':
            return true;
          case 'false':
          case '0':
            return false;
        }
      }
      if (value is num) return value != 0;
    }
    return null;
  }

  void _logCheckpointPayload({
    required String reason,
    required String storyId,
    required List<StoryCheckpoint> checkpoints,
  }) {
    final unlocked =
        checkpoints.where((checkpoint) => checkpoint.isUnlocked).length;
    AppLogger().info(
      '[Story] $reason storyId=$storyId '
      'checkpoints=${checkpoints.length} unlocked=$unlocked',
    );
  }

  void dispose() {
    _disposed = true;
    _sceneEntryGeneration++;
    unawaited(_unitySubscription?.cancel() ?? Future<void>.value());
  }

  _ProgressPublishGuard? _captureProgressPublishGuard() {
    final lifecycle = _sessionLifecycle;
    if (lifecycle == null) {
      return _ProgressPublishGuard(epoch: _progressPublishEpoch);
    }
    final lease = lifecycle.activeLease;
    if (lease == null) {
      AppLogger().warning(
        '[StorySync] skip user progress publish: no active account session',
      );
      return null;
    }
    return _ProgressPublishGuard(epoch: _progressPublishEpoch, lease: lease);
  }

  bool _isProgressPublishGuardCurrent(_ProgressPublishGuard guard) {
    return guard.epoch == _progressPublishEpoch &&
        (guard.lease == null || guard.lease!.isCurrent);
  }
}

final class _SceneEntryGuard {
  const _SceneEntryGuard(this.generation, this.lease, this.visit, this.progress);
  final int generation;
  final SessionLease? lease;
  final Object? visit;
  final _ProgressPublishGuard progress;
}

class _ProgressPublishGuard {
  const _ProgressPublishGuard({required this.epoch, this.lease});

  final int epoch;
  final SessionLease? lease;
}

class _StorySession {
  _StorySession({
    required this.characterId,
    required this.storyId,
    this.unityStoryId,
  });

  final String characterId;
  final String? storyId;
  final int? unityStoryId;
  String? lastCompletedSectionId;
}
