import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/story/data/story_repository_impl.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';

import '../../../support/recording_http_adapter.dart';
import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('story.progress.pull', () {
    test('trims-story-code-and-persists-checkpoints', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 0,
          'data': [
            {
              'checkpointCode': 'checkpoint-1',
              'checkpointName': '第一节',
              'userIsFinished': 'true',
              'isEnd': 0,
            },
            {
              'checkpointId': 'checkpoint-2',
              'sectionId': '第二节',
              'status': 1,
              'isEnding': true,
            },
          ],
        }),
      );
      final repository = _repository(database, adapter);

      final checkpoints = await repository.syncStoryProgressFromServer(
        ' story-a ',
      );

      expect(adapter.requests.single.method, 'GET');
      expect(adapter.requests.single.path, '/checkPoints/storyProcess/story-a');
      expect(checkpoints, [
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'checkpoint-1',
          sectionId: '第一节',
          isUnlocked: true,
        ),
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'checkpoint-2',
          sectionId: '第二节',
          isEnding: true,
          isUnlocked: true,
        ),
      ]);
    });

    test('empty-story.skips-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      expect(
        await _repository(database, adapter).syncStoryProgressFromServer('  '),
        isEmpty,
      );
      expect(adapter.requests, isEmpty);
    });

    test('non-list.keeps-local-checkpoints', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {'not': 'a list'},
        }),
      );
      final repository = _repository(database, adapter);
      await repository.saveCheckpoint(
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'local',
          sectionId: '本地进度',
          isUnlocked: true,
        ),
      );

      expect(await repository.syncStoryProgressFromServer('story-a'), [
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'local',
          sectionId: '本地进度',
          isUnlocked: true,
        ),
      ]);
    });

    test('server-failure.reports-message', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 500, 'message': '同步失败'}),
      );
      final repository = _repository(database, adapter);
      await repository.saveCheckpoint(
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'local',
          sectionId: '本地',
        ),
      );

      expect(
        () => repository.syncStoryProgressFromServer('story-a'),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('同步失败'),
          ),
        ),
      );
      expect(
        (await repository.getCheckpoints('story-a')).single.checkpointId,
        'local',
      );
    });
  });

  group('story.progress.upload', () {
    test('serializes-resolved-order', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': '200'}),
      );
      final repository = _repository(database, adapter);
      await repository.saveCheckpoint(
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'checkpoint-0',
          sectionId: '第一节',
        ),
      );
      await repository.saveCheckpoint(
        const StoryCheckpoint(
          storyId: 'story-a',
          checkpointId: 'checkpoint-1',
          sectionId: '第二节',
        ),
      );

      await repository.uploadCheckpointProgress(
        storyId: ' story-a ',
        checkpointId: ' checkpoint-1 ',
        roleCode: ' role-a ',
      );

      final request = adapter.requests.single;
      final item = (request.data as List).single as Map<String, dynamic>;
      expect(request.method, 'POST');
      expect(request.path, '/userProgresses/batchCreate');
      expect(item['storyCode'], 'story-a');
      expect(item['checkpointCode'], 'checkpoint-1');
      expect(item['checkpointOrder'], 2);
      expect(item['roleCode'], 'role-a');
      expect(
        item['recordedAt'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$')),
      );
    });

    test('missing-order.skips-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(database, adapter).uploadCheckpointProgress(
        storyId: 'story-a',
        checkpointId: 'not-a-checkpoint',
      );

      expect(adapter.requests, isEmpty);
    });

    test('server-failure.reports-message', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 400, 'msg': '上传失败'}),
      );

      expect(
        () => _repository(database, adapter).uploadCheckpointProgress(
          storyId: 'story-a',
          checkpointId: 'checkpoint-1',
          checkpointOrder: 1,
        ),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('上传失败'),
          ),
        ),
      );
    });
  });
}

StoryRepositoryImpl _repository(
  TestDatabase database,
  RecordingHttpAdapter adapter,
) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
  return StoryRepositoryImpl(database.db.storyDao, ApiClient(dio));
}

ResponseBody _jsonResponse(Map<String, dynamic> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
