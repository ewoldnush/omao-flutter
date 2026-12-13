import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/story_data_dispatch.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_data_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_scene_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

final class _Repository implements StoryRepository {
  _Repository({this.readBarrier, this.syncBarrier, this.checkpoints = const []});
  final Completer<List<StoryCheckpoint>>? readBarrier;
  final Completer<List<StoryCheckpoint>>? syncBarrier;
  final List<StoryCheckpoint> checkpoints;
  final readStarted = Completer<void>();
  final syncStarted = Completer<void>();
  int syncCalls = 0;
  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(String storyId) {
    syncCalls++;
    if (!syncStarted.isCompleted) syncStarted.complete();
    return syncBarrier?.future ?? Future.value([]);
  }
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) {
    if (!readStarted.isCompleted) readStarted.complete();
    return readBarrier?.future ?? Future.value(checkpoints);
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Harness {
  _Harness(this.relay, {this.catalogRelay, int Function()? nowMs, StorySceneRegistrationSlot? slot,
      bool initialEntryCompleted = true}) {
    sessions.beginSession('account');
    owner = StorySceneCoordinator(advance: (_, __) async => true, relay: relay, catalogRelay: catalogRelay,
      nowMs: nowMs, registrationSlot: slot);
    owner.bindHost(visit, '1:1:1');
    task = owner.accept(visit: visit, target: target, requestKey: 'request',
      isValid: () => sessions.isActiveGeneration(visit.sessionGeneration), entryCompleted: initialEntryCompleted,
      entryDeadlineMs: initialEntryCompleted ? null : 120000);
  }
  static const visit = (sessionGeneration: 1, visitToken: 1);
  static const target = StoryEntryTarget(characterId: 'role', sceneId: 'scene', storyId: 'story');
  final StoryDataRelay relay;
  final StoryCatalogDataRelay? catalogRelay;
  final sessions = SessionLifecycle();
  final registry = StoryDataBindingRegistry();
  final services = <StoryBridgeService>[];
  late final StorySceneCoordinator owner;
  late final StorySceneTask task;
  void bind(_Repository repo, int epoch) {
    final bridge = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: const Stream.empty(), sendToUnity: (_) async {},
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repo, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, listenToUnityMessages: false);
    services.add(bridge);
    final data = StoryDataBridgeService(storyRepository: repo, sendToUnity: (_) async {},
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, sessionLifecycle: sessions);
    registry.register(session: sessions.activeLease!, storageEpoch: epoch, service: bridge, dataService: data);
  }
  void dispose() {
    owner.dispose(); registry.dispose();
    for (final service in services) { service.dispose(); }
    sessions.dispose();
  }
}

StoryDataDispatchResult _result(String entry, int generation, int sequence, UnityMessage message) =>
    StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
      sceneGeneration: generation, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
      messageType: message.type, outcome: StoryDataRelayOutcome.relayed);

void main() {
  test('story.entry.direct-bootstrap.waits-for-current-host-ready', () async {
    final sent = <String>[];
    final readiness = Completer<bool>();
    var ready = false;
    final h = _Harness((entry, generation, sequence, message) async {
      sent.add(message.type); return _result(entry, generation, sequence, message);
    });
    final repository = _Repository();
    h.bind(repository, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry,
      waitUntilRelayReady: () => readiness.future, canRelay: () => ready);
    await repository.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(sent, isEmpty);
    ready = true;
    readiness.complete(true);
    expect(await delivery, isTrue);
    expect(sent, [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(h.task.phase, StorySceneTaskPhase.completed);
    h.dispose();
  });

  test('story.entry.direct-bootstrap.cancelled-while-waiting-never-sends', () async {
    var sent = 0;
    final readiness = Completer<bool>();
    final h = _Harness((entry, generation, sequence, message) async {
      sent++; return _result(entry, generation, sequence, message);
    });
    final repository = _Repository();
    h.bind(repository, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry,
      waitUntilRelayReady: () => readiness.future, canRelay: () => false);
    await repository.readStarted.future;
    h.owner.endVisit(_Harness.visit);
    expect(await delivery, isFalse);
    readiness.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(sent, 0);
    h.dispose();
  });

  test('story.entry.direct-bootstrap.partial-relay-is-not-replayed-after-pause', () async {
    final sent = <String>[];
    var ready = true;
    final h = _Harness((entry, generation, sequence, message) async {
      sent.add(message.type);
      ready = false;
      return _result(entry, generation, sequence, message);
    });
    h.bind(_Repository(), 1);
    final delivered = await h.owner.prepareAndRelayWithBinding(h.task, h.registry,
      waitUntilRelayReady: () async => true, canRelay: () => ready);
    expect(delivered, isFalse);
    expect(sent, [FlutterToUnityMessages.enterScene]);
    expect(h.task.failure, StorySceneFailure.dispatchUnknown);
    h.dispose();
  });

  test('story.scene.binding.unsubmitted-read-rebuilds-once-with-current-snapshot', () async {
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async {
      sent.add(message); return _result(entry, generation, sequence, message);
    });
    final oldRead = Completer<List<StoryCheckpoint>>();
    final old = _Repository(readBarrier: oldRead);
    h.bind(old, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await old.readStarted.future;
    const newCheckpoint = StoryCheckpoint(storyId: 'story', checkpointId: '7', sectionId: 'new', isUnlocked: true);
    final replacement = _Repository(checkpoints: [newCheckpoint]);
    h.bind(replacement, 2);
    expect(await delivery, isTrue);
    expect(old.syncCalls, 1);
    expect(replacement.syncCalls, 0);
    expect(h.task.rebindCount, 1);
    expect(sent.map((m) => m.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(sent[1].data['completedSections'], ['new']);
    oldRead.complete(const [StoryCheckpoint(storyId: 'story', checkpointId: '1', sectionId: 'old')]);
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(3));
    h.dispose();
  });

  test('story.scene.binding.possible-submission-never-replays-or-completes-pair', () async {
    final pending = Completer<StoryDataDispatchResult>();
    final started = Completer<void>();
    final sent = <String>[];
    final h = _Harness((entry, generation, sequence, message) {
      sent.add(message.type);
      if (!started.isCompleted) started.complete();
      return pending.future;
    });
    final old = _Repository();
    h.bind(old, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await started.future;
    expect(h.task.platformSubmission, StoryPlatformSubmission.possible);
    final replacement = _Repository();
    h.bind(replacement, 2);
    expect(await delivery, isFalse);
    expect(h.task.failure, StorySceneFailure.dispatchUnknown);
    expect(replacement.syncCalls, 0);
    expect(sent, [FlutterToUnityMessages.enterScene]);
    pending.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    await Future<void>.delayed(Duration.zero);
    expect(sent, [FlutterToUnityMessages.enterScene]);
    h.dispose();
  });

  test('story.entry.pending-cutover.waits-for-old-send-and-relays-latest', () async {
    final oldStarted = Completer<void>();
    final oldReply = Completer<StoryDataDispatchResult>();
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) {
      sent.add(message);
      if (message.type == FlutterToUnityMessages.enterScene && message.data['storyId'] == 'story') {
        oldStarted.complete();
        return oldReply.future;
      }
      return Future.value(_result(entry, generation, sequence, message));
    }, nowMs: () => 0, initialEntryCompleted: false);
    h.bind(_Repository(), 1);
    final old = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await oldStarted.future;
    final next = h.owner.accept(visit: _Harness.visit,
      target: const StoryEntryTarget(characterId: 'role', sceneId: 'scene', storyId: 'next'),
      requestKey: 'next', isValid: () => true, entryDeadlineMs: 120000);
    final current = h.owner.prepareAndRelayWithBinding(next, h.registry);
    expect(await old, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(sent.map((m) => m.data['storyId']), ['story']);
    oldReply.complete(_result('1:1:1', h.task.generation, 1, sent.first));
    expect(await current, isTrue);
    expect(sent.map((m) => m.data['storyId']), ['story', 'next', 'next', 'next']);
    expect(sent.map((m) => m.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.enterScene, FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress]);
    h.dispose();
  });

  test('story.scene.binding.second-replacement-fails-without-sending', () async {
    var sends = 0;
    final h = _Harness((entry, generation, sequence, message) async {
      sends++; return _result(entry, generation, sequence, message);
    });
    final first = _Repository(readBarrier: Completer<List<StoryCheckpoint>>());
    final second = _Repository(readBarrier: Completer<List<StoryCheckpoint>>());
    h.bind(first, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await first.readStarted.future;
    h.bind(second, 2);
    await second.readStarted.future;
    h.bind(_Repository(), 3);
    expect(await delivery, isFalse);
    expect(h.task.failure, StorySceneFailure.dataPreparationFailed);
    expect(h.task.rebindCount, 1);
    expect(sends, 0);
    first.readBarrier!.complete([]); second.readBarrier!.complete([]);
    await Future<void>.delayed(Duration.zero);
    h.dispose();
  });

  test('story.scene.binding.pending-refresh-is-never-repeated-after-rebind', () async {
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message));
    final sync = Completer<List<StoryCheckpoint>>();
    final first = _Repository(syncBarrier: sync);
    h.bind(first, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await first.syncStarted.future;
    final second = _Repository();
    h.bind(second, 2);
    expect(await delivery, isTrue);
    expect(first.syncCalls, 1);
    expect(second.syncCalls, 0);
    sync.complete([]);
    await Future<void>.delayed(Duration.zero);
    expect(first.syncCalls, 1);
    expect(second.syncCalls, 0);
    h.dispose();
  });

  test('story.scene.binding.partial-progress-pair-is-never-completed-after-rebind', () async {
    final progressStarted = Completer<void>();
    final pending = Completer<StoryDataDispatchResult>();
    final sent = <String>[];
    final h = _Harness((entry, generation, sequence, message) {
      sent.add(message.type);
      if (message.type == FlutterToUnityMessages.userProgress) {
        progressStarted.complete();
        return pending.future;
      }
      return Future.value(_result(entry, generation, sequence, message));
    });
    h.bind(_Repository(), 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await progressStarted.future;
    h.bind(_Repository(), 2);
    expect(await delivery, isFalse);
    expect(h.task.failure, StorySceneFailure.dispatchUnknown);
    expect(sent, [FlutterToUnityMessages.enterScene, FlutterToUnityMessages.userProgress]);
    pending.complete(_result('1:1:1', h.task.generation, 2,
      const UnityMessage(type: FlutterToUnityMessages.userProgress)));
    await Future<void>.delayed(Duration.zero);
    expect(sent, [FlutterToUnityMessages.enterScene, FlutterToUnityMessages.userProgress]);
    h.dispose();
  });

  test('story.catalog.binding.unsubmitted-snapshot-rebinds-once', () async {
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) async {
        sent.add(message);
        return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
          sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
          messageType: message.type, outcome: StoryDataRelayOutcome.relayed, scope: StoryDataScope.catalog);
      });
    final oldRead = Completer<List<StoryCheckpoint>>();
    final old = _Repository(readBarrier: oldRead);
    h.bind(old, 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final result = h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role');
    await old.readStarted.future;
    final replacement = _Repository(checkpoints: const [
      StoryCheckpoint(storyId: 'story', checkpointId: '3', sectionId: 'new', isUnlocked: true)]);
    h.bind(replacement, 2);
    expect(await result, isTrue);
    expect(task.rebindCount, 1);
    expect(old.syncCalls, 1);
    expect(replacement.syncCalls, 0);
    expect(sent.map((m) => m.type), [FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(sent.first.data['completedSections'], ['new']);
    oldRead.complete([]);
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(2));
    h.dispose();
  });

  test('story.catalog.host.pending-request-waits-for-matching-visit', () async {
    final owner = StorySceneCoordinator(advance: (_, __) async => true);
    const visit = (sessionGeneration: 1, visitToken: 1);
    final task = owner.acceptCatalog(visit: visit, requestKey: 'request', isValid: () => true);
    var finished = false;
    final ready = owner.waitForCatalogHost(task).then((value) { finished = true; return value; });
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    owner.bindHost(visit, '1:1:1');
    expect(await ready, isTrue);
    owner.dispose();
  });

  test('story.checkpoint-progress.scene-replacement-retains-visit-task', () async {
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) async {
        sent.add(message);
        return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
          sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
          messageType: message.type, outcome: StoryDataRelayOutcome.relayed, scope: StoryDataScope.catalog);
      });
    final repository = _Repository();
    h.bind(repository, 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    h.owner.accept(visit: _Harness.visit, target: _Harness.target, requestKey: 'next',
      isValid: () => true, entryCompleted: true);
    expect(h.owner.isCatalogOwned(task), isTrue);
    expect(await h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role', refreshFromServer: false), isTrue);
    expect(sent.map((m) => m.type), [FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(repository.syncCalls, 0);
    h.dispose();
  });

  test('story.checkpoint-progress.cutover.completes-original-pair', () async {
    final firstStarted = Completer<void>();
    final firstResult = Completer<StoryDataDispatchResult>();
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) {
        sent.add(message);
        if (sent.length == 1) {
          firstStarted.complete();
          return firstResult.future;
        }
        return Future.value(StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native',
          hostVisitToken: 7, sceneGeneration: 0, dispatchSequence: sequence,
          dispatchOperationId: '$entry:$sequence', messageType: message.type,
          outcome: StoryDataRelayOutcome.relayed, scope: StoryDataScope.catalog));
      });
    h.bind(_Repository(), 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role', refreshFromServer: false);
    await firstStarted.future;
    h.owner.accept(visit: _Harness.visit,
      target: const StoryEntryTarget(characterId: 'other', sceneId: 'other', storyId: 'next'),
      requestKey: 'new-scene', isValid: () => true, entryCompleted: true);
    expect(h.owner.isCatalogOwned(task), isTrue);
    firstResult.complete(StoryDataDispatchResult(entryOperationId: '1:1:1', nativeIncarnation: 'native',
      hostVisitToken: 7, sceneGeneration: 0, dispatchSequence: 1, dispatchOperationId: '1:1:1:1',
      messageType: FlutterToUnityMessages.userProgress, outcome: StoryDataRelayOutcome.relayed,
      scope: StoryDataScope.catalog));
    expect(await progress, isTrue);
    expect(sent.map((message) => message.type), [FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress]);
    expect(sent.map((message) => message.data['storyId']), ['story', 'story']);
    h.dispose();
  });

  test('story.checkpoint-progress.binding-change.stops-partial-pair', () async {
    final firstStarted = Completer<void>();
    final firstResult = Completer<StoryDataDispatchResult>();
    final sent = <String>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) {
        sent.add(message.type);
        if (!firstStarted.isCompleted) firstStarted.complete();
        return firstResult.future;
      });
    h.bind(_Repository(), 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role', refreshFromServer: false);
    await firstStarted.future;
    h.bind(_Repository(), 2);
    expect(await progress, isFalse);
    expect(task.platformSubmission, StoryPlatformSubmission.possible);
    firstResult.complete(StoryDataDispatchResult(entryOperationId: '1:1:1', nativeIncarnation: 'native',
      hostVisitToken: 7, sceneGeneration: 0, dispatchSequence: 1, dispatchOperationId: '1:1:1:1',
      messageType: FlutterToUnityMessages.userProgress, outcome: StoryDataRelayOutcome.relayed,
      scope: StoryDataScope.catalog));
    await Future<void>.delayed(Duration.zero);
    expect(sent, [FlutterToUnityMessages.userProgress]);
    h.dispose();
  });

  test('story.checkpoint-progress.capacity-is-bounded-and-released', () {
    final owner = StorySceneCoordinator(advance: (_, __) async => true);
    const visit = (sessionGeneration: 1, visitToken: 1);
    final tasks = <StoryCatalogTask>[];
    for (var i = 0; i < StorySceneCoordinator.maxCheckpointProgressTasks; i++) {
      tasks.add(owner.acceptCatalog(visit: visit, requestKey: i, isValid: () => true, checkpointProgress: true));
    }
    expect(owner.checkpointProgressAvailable, isFalse);
    expect(() => owner.acceptCatalog(visit: visit, requestKey: 'overflow',
      isValid: () => true, checkpointProgress: true), throwsStateError);
    owner.finishCheckpointProgress(tasks.first);
    expect(owner.checkpointProgressAvailable, isTrue);
    owner.endVisit(visit);
    expect(owner.checkpointProgressAvailable, isTrue);
    owner.dispose();
  });

  test('story.checkpoint-progress.concurrent-demands.keep-independent-targets', () async {
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) async {
        sent.add(message);
        return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
          sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
          messageType: message.type, outcome: StoryDataRelayOutcome.relayed, scope: StoryDataScope.catalog);
      });
    h.bind(_Repository(), 1);
    final first = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint-a',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    final second = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint-b',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    expect(h.owner.isCatalogOwned(first), isTrue);
    expect(h.owner.isCatalogOwned(second), isTrue);
    final a = h.owner.prepareAndRelayCatalogWithBinding(first, h.registry,
      storyId: 'story-a', characterId: 'role-a', refreshFromServer: false);
    final b = h.owner.prepareAndRelayCatalogWithBinding(second, h.registry,
      storyId: 'story-b', characterId: 'role-b', refreshFromServer: false);
    expect(await a, isTrue);
    expect(await b, isTrue);
    expect(sent.where((m) => m.data['storyId'] == 'story-a').map((m) => m.type),
      [FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(sent.where((m) => m.data['storyId'] == 'story-b').map((m) => m.type),
      [FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    h.owner.finishCheckpointProgress(first);
    expect(h.owner.isCatalogOwned(second), isTrue);
    h.owner.endVisit(_Harness.visit);
    expect(h.owner.isCatalogOwned(second), isFalse);
    h.dispose();
  });

  test('story.checkpoint-progress.capacity-prunes-deadline-before-timer', () {
    var now = 0;
    final owner = StorySceneCoordinator(advance: (_, __) async => true, nowMs: () => now);
    const visit = (sessionGeneration: 1, visitToken: 1);
    final tasks = <StoryCatalogTask>[];
    for (var i = 0; i < StorySceneCoordinator.maxCheckpointProgressTasks; i++) {
      tasks.add(owner.acceptCatalog(visit: visit, requestKey: i, isValid: () => true, checkpointProgress: true));
    }
    expect(owner.checkpointProgressAvailable, isFalse);
    now = tasks.first.deadlineMs;
    expect(owner.checkpointProgressAvailable, isTrue);
    expect(owner.isCatalogOwned(tasks.first), isFalse);
    final next = owner.acceptCatalog(visit: visit, requestKey: 'after-deadline',
      isValid: () => true, checkpointProgress: true);
    expect(owner.isCatalogOwned(next), isTrue);
    owner.dispose();
  });

  test('story.checkpoint-progress.unsubmitted-binding-replacement-builds-once', () async {
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) async {
        sent.add(message);
        return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
          sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
          messageType: message.type, outcome: StoryDataRelayOutcome.relayed, scope: StoryDataScope.catalog);
      });
    final original = _Repository();
    h.bind(original, 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'checkpoint',
      isValid: () => true, checkpointProgress: true, initialBinding: h.registry.current);
    final replacement = _Repository(checkpoints: const [StoryCheckpoint(storyId: 'story', checkpointId: '2',
      sectionId: 'new-binding', isUnlocked: true)]);
    h.bind(replacement, 2);
    expect(await h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role', refreshFromServer: false), isTrue);
    expect(task.rebindCount, 1);
    expect(original.syncCalls, 0);
    expect(replacement.syncCalls, 0);
    expect(sent.first.data['completedSections'], ['new-binding']);
    h.dispose();
  });

  test('story.dispatch.scene-and-catalog.share-platform-slot', () async {
    final sceneStarted = Completer<void>();
    final sceneReply = Completer<StoryDataDispatchResult>();
    final catalogSent = <String>[];
    final h = _Harness((entry, generation, sequence, message) {
      sceneStarted.complete();
      return sceneReply.future;
    }, catalogRelay: (entry, sequence, message) async {
      catalogSent.add(message.type);
      return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
        sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
        messageType: message.type, scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
    });
    h.bind(_Repository(), 1);
    final scene = h.owner.relayOnce(h.task, const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await sceneStarted.future;
    final catalog = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(catalog, h.registry,
      storyId: 'story', characterId: 'role');
    await Future<void>.delayed(Duration.zero);
    expect(catalogSent, isEmpty);
    sceneReply.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    expect(await scene, isTrue);
    expect(await progress, isTrue);
    expect(catalogSent, [FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    h.dispose();
  });

  test('story.dispatch.cancelled-waiter.cannot-send-after-late-slot-release', () async {
    final started = Completer<void>();
    final reply = Completer<StoryDataDispatchResult>();
    var catalogSends = 0;
    final h = _Harness((entry, generation, sequence, message) {
      started.complete(); return reply.future;
    }, catalogRelay: (entry, sequence, message) async {
      catalogSends++;
      return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
        sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
        messageType: message.type, scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
    });
    h.bind(_Repository(), 1);
    final scene = h.owner.relayOnce(h.task, const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await started.future;
    final catalog = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(catalog, h.registry,
      storyId: 'story', characterId: 'role');
    await Future<void>.delayed(Duration.zero);
    h.owner.endVisit(_Harness.visit);
    expect(await progress, isFalse);
    reply.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    await scene;
    await Future<void>.delayed(Duration.zero);
    expect(catalogSends, 0);
    h.dispose();
  });

  test('story.dispatch.waiting-catalog-rebinds-before-platform-submission', () async {
    final started = Completer<void>();
    final reply = Completer<StoryDataDispatchResult>();
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) {
      started.complete(); return reply.future;
    }, catalogRelay: (entry, sequence, message) async {
      sent.add(message);
      return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
        sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
        messageType: message.type, scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
    });
    final original = _Repository();
    h.bind(original, 1);
    final scene = h.owner.relayOnce(h.task, const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await started.future;
    final catalog = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(catalog, h.registry,
      storyId: 'story', characterId: 'role');
    await original.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(catalog.platformSubmission, StoryPlatformSubmission.notStarted);
    h.bind(_Repository(checkpoints: const [StoryCheckpoint(storyId: 'story', checkpointId: '3',
      sectionId: 'replacement', isUnlocked: true)]), 2);
    reply.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    expect(await scene, isTrue);
    expect(await progress, isTrue);
    expect(catalog.rebindCount, 1);
    expect(sent.first.data['completedSections'], ['replacement']);
    h.dispose();
  });

  test('story.dispatch.binding-replacement-detaches-old-slot-waiter', () async {
    final slot = StorySceneRegistrationSlot();
    final started = Completer<void>();
    final reply = Completer<StoryDataDispatchResult>();
    final h = _Harness((entry, generation, sequence, message) {
      started.complete(); return reply.future;
    }, slot: slot, catalogRelay: (entry, sequence, message) async => StoryDataDispatchResult(
      entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7, sceneGeneration: 0,
      dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence', messageType: message.type,
      scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed));
    final original = _Repository();
    h.bind(original, 1);
    final scene = h.owner.relayOnce(h.task, const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await started.future;
    final catalog = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final result = h.owner.prepareAndRelayCatalogWithBinding(catalog, h.registry,
      storyId: 'story', characterId: 'role');
    await original.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(slot.dispatchWaitingCount, 1);
    final replacement = _Repository();
    h.bind(replacement, 2);
    await replacement.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(slot.dispatchWaitingCount, 1);
    h.owner.endVisit(_Harness.visit);
    expect(await result, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(slot.dispatchWaitingCount, 0);
    reply.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    await scene;
    h.dispose();
  });

  test('story.dispatch.scene-rebind.detaches-old-waiter-and-sends-new-snapshot', () async {
    final slot = StorySceneRegistrationSlot();
    final blockerEnded = Completer<void>();
    final blocker = (await slot.acquireDispatch(() => true, blockerEnded.future))!;
    final sent = <UnityMessage>[];
    final h = _Harness((entry, generation, sequence, message) async {
      sent.add(message); return _result(entry, generation, sequence, message);
    }, slot: slot);
    final original = _Repository();
    h.bind(original, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await original.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(slot.dispatchWaitingCount, 1);
    final replacement = _Repository(checkpoints: const [StoryCheckpoint(storyId: 'story', checkpointId: '2',
      sectionId: 'new-binding', isUnlocked: true)]);
    h.bind(replacement, 2);
    await replacement.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(slot.dispatchWaitingCount, 1);
    expect(sent, isEmpty);
    slot.releaseDispatch(blocker);
    expect(await delivery, isTrue);
    expect(h.task.rebindCount, 1);
    expect(sent[1].data['completedSections'], ['new-binding']);
    expect(sent.map((m) => m.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    blockerEnded.complete();
    h.dispose();
  });

  test('story.dispatch.waiter-deadline-rechecked-before-platform-call', () async {
    var now = 0;
    final started = Completer<void>();
    final reply = Completer<StoryDataDispatchResult>();
    var catalogSends = 0;
    final h = _Harness((entry, generation, sequence, message) {
      started.complete(); return reply.future;
    }, nowMs: () => now, catalogRelay: (entry, sequence, message) async {
      catalogSends++;
      return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
        sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
        messageType: message.type, scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
    });
    final repository = _Repository();
    h.bind(repository, 1);
    final scene = h.owner.relayOnce(h.task, const UnityMessage(type: FlutterToUnityMessages.enterScene));
    await started.future;
    final catalog = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final progress = h.owner.prepareAndRelayCatalogWithBinding(catalog, h.registry,
      storyId: 'story', characterId: 'role');
    await repository.readStarted.future;
    await Future<void>.delayed(Duration.zero);
    now = catalog.deadlineMs;
    reply.complete(_result('1:1:1', h.task.generation, 1,
      const UnityMessage(type: FlutterToUnityMessages.enterScene)));
    await scene;
    expect(await progress, isFalse);
    expect(catalogSends, 0);
    h.dispose();
  });

  test('story.catalog.binding.partial-pair-does-not-replay-after-rebind', () async {
    final started = Completer<void>();
    final pending = Completer<StoryDataDispatchResult>();
    final sent = <String>[];
    final h = _Harness((entry, generation, sequence, message) async => _result(entry, generation, sequence, message),
      catalogRelay: (entry, sequence, message) {
        sent.add(message.type); started.complete(); return pending.future;
      });
    h.bind(_Repository(), 1);
    final task = h.owner.acceptCatalog(visit: _Harness.visit, requestKey: 'catalog', isValid: () => true);
    final result = h.owner.prepareAndRelayCatalogWithBinding(task, h.registry,
      storyId: 'story', characterId: 'role');
    await started.future;
    h.bind(_Repository(), 2);
    expect(await result, isFalse);
    expect(task.platformSubmission, StoryPlatformSubmission.possible);
    expect(sent, [FlutterToUnityMessages.userProgress]);
    pending.complete(StoryDataDispatchResult(entryOperationId: '1:1:1', nativeIncarnation: 'native', hostVisitToken: 7,
      sceneGeneration: 0, dispatchSequence: 1, dispatchOperationId: '1:1:1:1',
      messageType: FlutterToUnityMessages.userProgress, outcome: StoryDataRelayOutcome.relayed,
      scope: StoryDataScope.catalog));
    await Future<void>.delayed(Duration.zero);
    expect(sent, [FlutterToUnityMessages.userProgress]);
    h.dispose();
  });

  test('story.scene.binding.account-switch-never-adopts-new-account', () async {
    var sends = 0;
    final h = _Harness((entry, generation, sequence, message) async {
      sends++; return _result(entry, generation, sequence, message);
    });
    final read = Completer<List<StoryCheckpoint>>();
    final old = _Repository(readBarrier: read);
    h.bind(old, 1);
    final delivery = h.owner.prepareAndRelayWithBinding(h.task, h.registry);
    await old.readStarted.future;
    final termination = h.sessions.beginTermination(SessionTerminationReason.accountSwitch);
    h.sessions.completeTermination(termination);
    h.sessions.beginSession('other');
    final replacement = _Repository();
    h.bind(replacement, 2);
    expect(await delivery, isFalse);
    expect(sends, 0);
    expect(replacement.syncCalls, 0);
    read.complete([]);
    await Future<void>.delayed(Duration.zero);
    expect(sends, 0);
    h.dispose();
  });
}
