import '../models/story_progress.dart';
import '../models/story_checkpoint.dart';

abstract class StoryRepository {
  Future<StoryProgress?> getProgress(String characterId, String storyId);
  Future<void> saveProgress(StoryProgress progress);
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId);
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(String storyId);
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint);
  Future<void> unlockCheckpoint(String storyId, String checkpointId);
  Future<void> uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  });
  Future<void> flushPendingCheckpointUploads();
  Future<void> cancelPendingCheckpointUploads();
  Future<void> pullAllStoryProgressFromServer();
}
