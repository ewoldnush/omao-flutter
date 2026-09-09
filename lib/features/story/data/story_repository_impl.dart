import 'package:drift/drift.dart';
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart'
    show StoryCheckpointsCompanion, StoryProgressesCompanion;
import '../../../core/database/daos/story_dao.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../domain/models/story_progress.dart';
import '../domain/models/story_checkpoint.dart';
import '../domain/repositories/story_repository.dart';

class StoryRepositoryImpl implements StoryRepository {
  StoryRepositoryImpl(this._dao, this._apiClient);

  final StoryDao _dao;
  final ApiClient _apiClient;

  static final DateFormat _backendDateTimeFormat = DateFormat(
    'yyyy-MM-dd HH:mm:ss',
  );

  @override
  Future<StoryProgress?> getProgress(String characterId, String storyId) async {
    final row = await _dao.getProgress(characterId, storyId);
    if (row == null) return null;

    return StoryProgress(
      characterId: row.characterId,
      storyId: row.storyId,
      currentSectionId: row.currentSectionId,
      isCompleted: row.isCompleted,
    );
  }

  @override
  Future<void> saveProgress(StoryProgress progress) async {
    await _dao.upsertProgress(
      StoryProgressesCompanion(
        characterId: Value(progress.characterId),
        storyId: Value(progress.storyId),
        currentSectionId: Value(progress.currentSectionId),
        isCompleted: Value(progress.isCompleted),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async {
    final rows = await _dao.getCheckpoints(storyId);
    return rows
        .map(
          (row) => StoryCheckpoint(
            storyId: row.storyId,
            checkpointId: row.checkpointId,
            sectionId: row.sectionId,
            isEnding: row.isEnding,
            isUnlocked: row.isUnlocked,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    final storyCode = storyId.trim();
    if (storyCode.isEmpty) return const [];

    final json = await _apiClient.get(ApiEndpoints.storyProcess(storyCode));
    final code = _readInt(json['code']);
    if (code != 200 && code != 0) {
      final message = json['message'] ?? json['msg'] ?? '剧情进度同步失败';
      throw Exception(message);
    }

    final data = json['data'];
    if (data is! List) {
      AppLogger().warning(
        '[StoryProgress] storyProcess returned non-list data: '
        '${data.runtimeType}',
      );
      return getCheckpoints(storyCode);
    }

    final checkpoints = data
        .whereType<Map>()
        .map((item) => _parseRemoteCheckpoint(storyCode, item))
        .whereType<StoryCheckpoint>()
        .toList(growable: false);

    for (final checkpoint in checkpoints) {
      await saveCheckpoint(checkpoint);
    }

    final unlockedCount =
        checkpoints.where((checkpoint) => checkpoint.isUnlocked).length;
    AppLogger().info(
      '[StoryProgress] pulled story=$storyCode '
      'checkpoints=${checkpoints.length} unlocked=$unlockedCount',
    );
    return getCheckpoints(storyCode);
  }

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {
    await _dao.upsertCheckpoint(
      StoryCheckpointsCompanion(
        storyId: Value(checkpoint.storyId),
        checkpointId: Value(checkpoint.checkpointId),
        sectionId: Value(checkpoint.sectionId),
        isEnding: Value(checkpoint.isEnding),
        isUnlocked: Value(checkpoint.isUnlocked),
      ),
    );
  }

  @override
  Future<void> unlockCheckpoint(String storyId, String checkpointId) async {
    await _dao.unlockCheckpoint(storyId, checkpointId);
  }

  @override
  Future<void> uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {
    final storyCode = storyId.trim();
    final checkpointCode = checkpointId.trim();
    if (storyCode.isEmpty || checkpointCode.isEmpty) return;

    final resolvedCheckpointOrder =
        checkpointOrder ??
        await _resolveCheckpointOrder(storyCode, checkpointCode);
    if (resolvedCheckpointOrder == null) {
      AppLogger().warning(
        '[StoryProgress] skip upload without checkpointOrder: '
        'story=$storyCode checkpoint=$checkpointCode',
      );
      return;
    }

    final now = _backendDateTimeFormat.format(DateTime.now());
    final body = [
      {
        'storyCode': storyCode,
        'checkpointCode': checkpointCode,
        'checkpointOrder': resolvedCheckpointOrder,
        if (roleCode != null && roleCode.trim().isNotEmpty)
          'roleCode': roleCode.trim(),
        'recordedAt': now,
      },
    ];

    final json = await _apiClient.post(
      '${ApiEndpoints.userProgresses}/batchCreate',
      data: body,
    );
    final code = _readInt(json['code']);
    if (code != 200 && code != 0) {
      final message = json['message'] ?? json['msg'] ?? '剧情进度上报失败';
      throw Exception(message);
    }

    AppLogger().info(
      '[StoryProgress] uploaded story=$storyCode '
      'checkpoint=$checkpointCode order=$resolvedCheckpointOrder',
    );
  }

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> pullAllStoryProgressFromServer() async {
    // 当前后端只提供按 storyCode 拉取带用户完成状态的接口。
    // 全量同步由 story_catalog 驱动，进入具体剧情前也会再拉一次当前 story。
  }

  StoryCheckpoint? _parseRemoteCheckpoint(
    String fallbackStoryId,
    Map<dynamic, dynamic> item,
  ) {
    final checkpointId = _readString(item, const [
      'checkpointCode',
      'checkpointId',
      'id',
    ]);
    if (checkpointId == null || checkpointId.isEmpty) {
      AppLogger().warning('[StoryProgress] skip checkpoint without id: $item');
      return null;
    }

    final storyCode =
        _readString(item, const ['storyCode', 'storyId']) ?? fallbackStoryId;
    final checkpointName =
        _readString(item, const ['checkpointName', 'sectionId']) ??
        checkpointId;
    final isUnlocked =
        _readBool(item, const ['isUnlocked']) ??
        _readBool(item, const ['userIsFinished']) ??
        (_readInt(item['status']) == 1);
    final isEnding =
        _readBool(item, const ['isEnding']) ??
        _readBool(item, const ['isEnd']) ??
        false;

    return StoryCheckpoint(
      storyId: storyCode,
      checkpointId: checkpointId,
      sectionId: checkpointName,
      isEnding: isEnding,
      isUnlocked: isUnlocked,
    );
  }

  String? _readString(Map<dynamic, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  bool? _readBool(Map<dynamic, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      if (value is bool) return value;
      if (value is num) return value != 0;
      if (value is String) {
        final text = value.trim().toLowerCase();
        if (text == '1' || text == 'true' || text == 'yes') return true;
        if (text == '0' || text == 'false' || text == 'no') return false;
      }
    }
    return null;
  }

  int? _readInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  Future<int?> _resolveCheckpointOrder(
    String storyCode,
    String checkpointCode,
  ) async {
    final remote = await getCheckpoints(storyCode);
    for (var index = 0; index < remote.length; index += 1) {
      final checkpoint = remote[index];
      if (checkpoint.checkpointId == checkpointCode) {
        return index + 1;
      }
    }
    final match = RegExp(r'checkpoint(\d+)$').firstMatch(checkpointCode);
    if (match == null) return null;
    final raw = int.tryParse(match.group(1)!);
    if (raw == null) return null;
    return raw + 1;
  }
}
