import 'dart:convert';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_message.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/story_catalog.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/repositories/story_repository.dart';

/// User-storage scoped Story data and Unity payload adapter.
///
/// This class deliberately does not own Unity visibility, raw Unity message
/// subscriptions, a BLE source, or a Story control lease. It can therefore be
/// recreated with the current user's repository without changing the lifetime
/// of a running Unity Story visit.
///
/// The binding registry supplies this adapter to stable Story tasks.
class StoryDataBridgeService {
  StoryDataBridgeService({
    required StoryRepository storyRepository,
    required Future<void> Function(UnityMessage message) sendToUnity,
    required void Function(String characterId, String storyId)
    invalidateStoryProgress,
    required void Function(String storyId) invalidateStoryCheckpoints,
    required SessionLifecycle sessionLifecycle,
    // Compatibility for isolated historical tests; never enabled by the
    // production binding provider.
    bool enableLegacyTestTransport = false,
  }) : _storyRepository = storyRepository,
       _sendToUnity = sendToUnity,
       _invalidateStoryProgress = invalidateStoryProgress,
       _invalidateStoryCheckpoints = invalidateStoryCheckpoints,
       _sessionLifecycle = sessionLifecycle,
       _enableLegacyTestTransport = enableLegacyTestTransport && !const bool.fromEnvironment('dart.vm.product');

  final StoryRepository _storyRepository;
  final Future<void> Function(UnityMessage message) _sendToUnity;
  final void Function(String characterId, String storyId)
  _invalidateStoryProgress;
  final void Function(String storyId) _invalidateStoryCheckpoints;
  final SessionLifecycle _sessionLifecycle;
  final bool _enableLegacyTestTransport;

  /// A caller-owned task may start this mutation at most once. Rebinding must
  /// never restart it; only a still-current binding may invalidate providers.
  Future<void> refreshSceneProgressOnce(String storyId, {required bool Function() isCurrent}) async {
    final lease = _sessionLifecycle.activeLease;
    bool current() => lease != null && lease.isCurrent && isCurrent();
    if (!current()) return;
    try {
      await _storyRepository.syncStoryProgressFromServer(storyId);
      if (current()) _invalidateStoryCheckpoints(storyId);
    } catch (error, stack) {
      if (!current()) return;
      AppLogger().warning('[StoryData] scene progress sync failed: $error');
      AppLogger().debug('[StoryData] scene progress sync stack: $stack');
    }
  }

  /// Builds a scene and its progress pair without sending them. The stable
  /// caller owns the scene generation, host registration and relay results.
  Future<List<UnityMessage>?> prepareScene({
    required String characterId,
    required String sceneId,
    required String storyId,
    required bool Function() isCurrent,
    int? unityStoryId,
    List<String> permissions = const [],
    bool refreshFromServer = true,
  }) async {
    final lease = _sessionLifecycle.activeLease;
    final capturedPermissions = List<String>.unmodifiable(permissions);
    bool current() => lease != null && lease.isCurrent && isCurrent();
    if (!current()) return null;
    if (refreshFromServer) {
      try {
        await _storyRepository.syncStoryProgressFromServer(storyId);
        if (!current()) return null;
        _invalidateStoryCheckpoints(storyId);
      } catch (error, stack) {
        if (!current()) return null;
        AppLogger().warning('[StoryData] scene progress sync failed: $error');
        AppLogger().debug('[StoryData] scene progress sync stack: $stack');
      }
    }
    if (!current()) return null;
    final checkpoints = await _storyRepository.getCheckpoints(storyId);
    if (!current()) return null;
    final unityCheckpoints = List.unmodifiable(_buildUnityCheckpoints(
      storyId: storyId, characterId: characterId, checkpoints: checkpoints,
    ).map((item) => Map<String, dynamic>.unmodifiable(item)));
    final completedValues = checkpoints.where((item) => item.isUnlocked)
        .map((item) => item.sectionId).where((item) => item.isNotEmpty).toSet().toList()..sort();
    final completed = List<String>.unmodifiable(completedValues);
    final progress = Map<String, dynamic>.unmodifiable({
      'storyId': storyId, 'storyCode': storyId,
      if (unityStoryId != null) 'unityStoryId': unityStoryId,
      'completedSections': completed, 'checkpoints': unityCheckpoints,
    });
    return List.unmodifiable([
      UnityMessage(type: FlutterToUnityMessages.enterScene, data: Map<String, dynamic>.unmodifiable({
        'characterId': characterId, 'sceneId': sceneId, 'storyId': storyId,
        if (unityStoryId != null) 'unityStoryId': unityStoryId,
        'permissions': capturedPermissions, 'checkpoints': unityCheckpoints,
      })),
      UnityMessage(type: FlutterToUnityMessages.userProgress, data: progress),
      UnityMessage(type: FlutterToUnityMessages.restoreUnlockProgress, data: Map<String, dynamic>.unmodifiable({
        'storyId': storyId, if (unityStoryId != null) 'unityStoryId': unityStoryId,
        'payloadJson': jsonEncode(progress),
      })),
    ]);
  }

  /// Builds the two messages from one read-only snapshot, without sending.
  Future<List<UnityMessage>?> prepareProgressPair({required String storyId,
      required String characterId, int? unityStoryId, required bool Function() isCurrent}) async {
    final messages = await prepareScene(characterId: characterId, sceneId: '', storyId: storyId,
      unityStoryId: unityStoryId, refreshFromServer: false, isCurrent: isCurrent);
    return messages == null ? null : List<UnityMessage>.unmodifiable(messages.skip(1));
  }

  /// Synchronizes one story from the server and publishes its complete Unity
  /// restore payload. The pair is all-or-nothing from the perspective of the
  /// active account session: a stale continuation sends neither later packet.
  Future<void> publishStoryProgress({
    required String storyId,
    String characterId = '',
    int? unityStoryId,
    bool refreshFromServer = true,
  }) async {
    if (!_enableLegacyTestTransport) {
      throw StateError('Use the identity-bound Story progress dispatcher');
    }
    final lease = _sessionLifecycle.activeLease;
    if (lease == null) {
      AppLogger().warning(
        '[StoryData] skip progress publish: no active account session '
        'storyId=$storyId',
      );
      return;
    }

    if (refreshFromServer) {
      try {
        await _storyRepository.syncStoryProgressFromServer(storyId);
        if (!lease.isCurrent) return;
        _invalidateStoryCheckpoints(storyId);
      } catch (error, stackTrace) {
        AppLogger().warning(
          '[StoryData] progress sync failed before Unity publish '
          'storyId=$storyId error=$error',
        );
        AppLogger().debug('[StoryData] progress sync stackTrace: $stackTrace');
      }
    }
    if (!lease.isCurrent) return;

    final checkpoints = await _storyRepository.getCheckpoints(storyId);
    if (!lease.isCurrent) return;
    await _sendProgressPayload(
      storyId: storyId,
      characterId: characterId,
      unityStoryId: unityStoryId,
      checkpoints: checkpoints,
      lease: lease,
    );
  }

  /// Publishes the menu restore data requested by Unity `configReady` or
  /// `requestUserProgress`. A supplied story id may be either a catalog id or
  /// Unity's numeric id encoded as a string.
  Future<void> publishMenuProgress({String? storyId}) async {
    if (!_enableLegacyTestTransport) {
      throw StateError('Use the identity-bound Story progress dispatcher');
    }
    final matched = _resolveCatalogEntry(rawStoryId: storyId);
    if (storyId != null && storyId.isNotEmpty) {
      await publishStoryProgress(
        storyId: matched?.storyId ?? storyId,
        characterId: matched?.characterId ?? '',
        unityStoryId: matched?.unityStoryId,
      );
      return;
    }

    for (final entry in StoryCatalog.entries) {
      await publishStoryProgress(
        storyId: entry.storyId,
        characterId: entry.characterId,
        unityStoryId: entry.unityStoryId,
      );
      if (!_sessionLifecycle.isActive) return;
    }
  }

  /// Builds the current user's bootstrap payload for a Flutter-originated
  /// `enterScene` command. Sending that command remains the caller's UI/Story
  /// visit responsibility.
  Future<UnityMessage?> buildEnterSceneMessage({
    required String characterId,
    required String sceneId,
    required String storyId,
    int? unityStoryId,
    List<String> permissions = const [],
  }) async {
    final lease = _sessionLifecycle.activeLease;
    if (lease == null) return null;
    final checkpoints = await _storyRepository.getCheckpoints(storyId);
    if (!lease.isCurrent) return null;
    return UnityMessage(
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
    );
  }

  Future<void> saveSectionComplete({
    required String characterId,
    required String storyId,
    required String sectionId,
  }) async {
    final lease = _sessionLifecycle.activeLease;
    if (lease == null || sectionId.isEmpty) return;
    await _storyRepository.saveProgress(
      StoryProgress(
        characterId: characterId,
        storyId: storyId,
        currentSectionId: sectionId,
      ),
    );
    if (!lease.isCurrent) return;
    _invalidateStoryProgress(characterId, storyId);
  }

  Future<void> _sendProgressPayload({
    required String storyId,
    required String characterId,
    required int? unityStoryId,
    required List<StoryCheckpoint> checkpoints,
    required SessionLease lease,
  }) async {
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
      characterId: characterId,
      checkpoints: checkpoints,
    );
    final progressPayload = {
      'storyId': storyId,
      'storyCode': storyId,
      if (unityStoryId != null) 'unityStoryId': unityStoryId,
      'completedSections': completedSections,
      'checkpoints': unityCheckpoints,
    };

    AppLogger().info(
      '[StoryData] send userProgress storyId=$storyId '
      'unityStoryId=$unityStoryId checkpoints=${unityCheckpoints.length} '
      'completedSections=${completedSections.length}',
    );
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.userProgress,
        data: progressPayload,
      ),
    );
    if (!lease.isCurrent) return;
    await _sendToUnity(
      UnityMessage(
        type: FlutterToUnityMessages.restoreUnlockProgress,
        data: {
          'storyId': storyId,
          if (unityStoryId != null) 'unityStoryId': unityStoryId,
          'payloadJson': jsonEncode(progressPayload),
        },
      ),
    );
  }

  static List<Map<String, dynamic>> _buildUnityCheckpoints({
    required String storyId,
    required String characterId,
    required List<StoryCheckpoint> checkpoints,
  }) {
    return List<Map<String, dynamic>>.generate(checkpoints.length, (index) {
      final checkpoint = checkpoints[index];
      return {
        'checkpointCode': checkpoint.checkpointId,
        'checkpointId': int.tryParse(checkpoint.checkpointId),
        'checkpointName':
            checkpoint.sectionId.isNotEmpty
                ? checkpoint.sectionId
                : checkpoint.checkpointId,
        'checkpointOrder': index + 1,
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

  static StoryCatalogEntry? _resolveCatalogEntry({String? rawStoryId}) {
    if (rawStoryId == null || rawStoryId.isEmpty) return null;
    for (final entry in StoryCatalog.entries) {
      if (entry.storyId == rawStoryId) return entry;
    }
    final unityStoryId = int.tryParse(rawStoryId);
    if (unityStoryId == null) return null;
    for (final entry in StoryCatalog.entries) {
      if (entry.unityStoryId == unityStoryId) return entry;
    }
    return null;
  }
}
