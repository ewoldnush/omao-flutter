import 'unity_message.dart';

/// Evidence about the native relay, not acknowledgement by Unity.
enum StoryDataRelayOutcome { relayed, rejected, unknown, notAttempted, busy, inProgress, identityConflict, retiredUnknown }
enum StoryDataScope { scene, catalog }

final class StoryDataDispatchResult {
  const StoryDataDispatchResult({
    required this.entryOperationId,
    required this.nativeIncarnation,
    required this.hostVisitToken,
    required this.sceneGeneration,
    required this.dispatchSequence,
    required this.dispatchOperationId,
    required this.messageType,
    required this.outcome,
    this.scope = StoryDataScope.scene,
    this.platformSubmitted = true,
  });

  final String entryOperationId;
  final String? nativeIncarnation;
  final int? hostVisitToken;
  final int sceneGeneration;
  final int dispatchSequence;
  final String dispatchOperationId;
  final String messageType;
  final StoryDataRelayOutcome outcome;
  final StoryDataScope scope;
  /// False only when Dart knows no platform invocation was made.
  final bool platformSubmitted;
}

typedef StoryDataRelay = Future<StoryDataDispatchResult> Function(
  String entryOperationId,
  int generation,
  int dispatchSequence,
  UnityMessage message,
);
typedef StoryCatalogDataRelay = Future<StoryDataDispatchResult> Function(
  String entryOperationId,
  int dispatchSequence,
  UnityMessage message,
);
