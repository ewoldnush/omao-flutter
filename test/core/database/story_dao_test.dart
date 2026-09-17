import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('core.database.story', () {
    test('progress.upsert.replaces-existing', () async {
      await database.db.storyDao.upsertProgress(
        StoryProgressesCompanion.insert(
          characterId: 'character-a',
          storyId: 'story-a',
          currentSectionId: const Value('section-1'),
        ),
      );
      await database.db.storyDao.upsertProgress(
        StoryProgressesCompanion.insert(
          characterId: 'character-a',
          storyId: 'story-a',
          currentSectionId: const Value('section-2'),
          isCompleted: const Value(true),
        ),
      );
      await database.db.storyDao.upsertProgress(
        StoryProgressesCompanion.insert(
          characterId: 'character-b',
          storyId: 'story-a',
          currentSectionId: const Value('other-character'),
        ),
      );
      await database.db.storyDao.upsertProgress(
        StoryProgressesCompanion.insert(
          characterId: 'character-a',
          storyId: 'story-b',
          currentSectionId: const Value('other-story'),
        ),
      );

      final progress = await database.db.storyDao.getProgress(
        'character-a',
        'story-a',
      );
      expect(progress!.currentSectionId, 'section-2');
      expect(progress.isCompleted, isTrue);
      expect(
        await database.db.select(database.db.storyProgresses).get(),
        hasLength(3),
      );
      expect(
        (await database.db.storyDao.getProgress(
          'character-b',
          'story-a',
        ))!.currentSectionId,
        'other-character',
      );
    });

    test('checkpoint.upsert-orders-and-unlocks', () async {
      await database.db.storyDao.upsertCheckpoint(
        StoryCheckpointsCompanion.insert(
          storyId: 'story-a',
          checkpointId: 'checkpoint-2',
          sectionId: 'section-2',
        ),
      );
      await database.db.storyDao.upsertCheckpoint(
        StoryCheckpointsCompanion.insert(
          storyId: 'story-a',
          checkpointId: 'checkpoint-1',
          sectionId: 'section-1',
        ),
      );
      await database.db.storyDao.upsertCheckpoint(
        StoryCheckpointsCompanion.insert(
          storyId: 'story-a',
          checkpointId: 'checkpoint-2',
          sectionId: 'section-2-replaced',
          isEnding: const Value(true),
        ),
      );

      await database.db.storyDao.unlockCheckpoint('story-a', 'checkpoint-2');

      final checkpoints = await database.db.storyDao.getCheckpoints('story-a');
      expect(checkpoints.map((checkpoint) => checkpoint.checkpointId), [
        'checkpoint-2',
        'checkpoint-1',
      ]);
      expect(checkpoints.first.sectionId, 'section-2-replaced');
      expect(checkpoints.first.isEnding, isTrue);
      expect(checkpoints.first.isUnlocked, isTrue);
      expect(checkpoints.last.isUnlocked, isFalse);
    });
  });
}
