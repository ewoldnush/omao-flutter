import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/platform/story_data_dispatch.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_data_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_scene_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

final class _Repository implements StoryRepository {
  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(String storyId) async => [];
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StoryDataDispatchResult _result(String entry, int generation, int sequence,
    UnityMessage message, StoryDataRelayOutcome outcome, {StoryDataScope scope = StoryDataScope.scene}) => StoryDataDispatchResult(
  entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 1,
  sceneGeneration: generation, dispatchSequence: sequence,
  dispatchOperationId: '$entry:$sequence', messageType: message.type, outcome: outcome, scope: scope,
);

void main() {
  test('story.dispatch.hung-slot.cancelled-visits-detach-waiters', () async {
    final slot = StorySceneRegistrationSlot();
    final originalEnded = Completer<void>();
    final original = (await slot.acquireDispatch(() => true, originalEnded.future))!;
    for (var visit = 0; visit < 5; visit++) {
      final cancellations = <Completer<void>>[];
      final waiting = <Future<Completer<void>?>>[];
      var active = true;
      for (var i = 0; i < StorySceneCoordinator.maxCheckpointProgressTasks; i++) {
        final cancelled = Completer<void>();
        cancellations.add(cancelled);
        waiting.add(slot.acquireDispatch(() => active, cancelled.future));
      }
      expect(slot.dispatchWaitingCount, StorySceneCoordinator.maxCheckpointProgressTasks);
      active = false;
      for (final cancellation in cancellations) { cancellation.complete(); }
      for (final future in waiting) { expect(await future, isNull); }
      expect(slot.dispatchWaitingCount, 0);
    }
    // None of the cancellations may release the actual platform owner.
    final nextEnded = Completer<void>();
    var nextActive = true;
    final next = slot.acquireDispatch(() => nextActive, nextEnded.future);
    expect(slot.dispatchWaitingCount, 1);
    slot.releaseDispatch(original);
    final nextOwner = await next;
    expect(nextOwner, isNotNull);
    nextActive = false;
    slot.releaseDispatch(nextOwner!);
    originalEnded.complete();
    nextEnded.complete();
  });

  test('story.dispatch.catalog-and-32-checkpoints.serialize-platform-calls', () async {
    final slot = StorySceneRegistrationSlot();
    final blockerEnded = Completer<void>();
    final blocker = (await slot.acquireDispatch(() => true, blockerEnded.future))!;
    var active = 0;
    var peak = 0;
    final sent = <String>[];
    final owner = StorySceneCoordinator(registrationSlot: slot, advance: (_, __) async => true,
      catalogRelay: (entry, sequence, message) async {
        active++;
        if (active > peak) peak = active;
        sent.add(message.type);
        await Future<void>.value();
        active--;
        return StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: 'native', hostVisitToken: 7,
          sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: '$entry:$sequence',
          messageType: message.type, scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
      });
    const visit = (sessionGeneration: 1, visitToken: 1);
    owner.bindHost(visit, '1:1:1');
    const messages = [UnityMessage(type: FlutterToUnityMessages.userProgress),
      UnityMessage(type: FlutterToUnityMessages.restoreUnlockProgress)];
    final deliveries = <Future<bool>>[];
    final menu = owner.acceptCatalog(visit: visit, requestKey: 'menu', isValid: () => true);
    deliveries.add(owner.dispatchCatalog(menu, messages));
    for (var i = 0; i < StorySceneCoordinator.maxCheckpointProgressTasks; i++) {
      final checkpoint = owner.acceptCatalog(visit: visit, requestKey: i,
        isValid: () => true, checkpointProgress: true);
      deliveries.add(owner.dispatchCatalog(checkpoint, messages));
    }
    expect(slot.dispatchWaitingCount, 33);
    expect(sent, isEmpty);
    slot.releaseDispatch(blocker);
    for (final delivery in deliveries) { expect(await delivery, isTrue); }
    expect(peak, 1);
    expect(sent, hasLength(66));
    expect(slot.dispatchWaitingCount, 0);
    blockerEnded.complete();
    owner.dispose();
  });
  const visit = (sessionGeneration: 1, visitToken: 1);
  const target = StoryEntryTarget(characterId: 'role', sceneId: 'scene', storyId: 'story');

  test('story.scene.deadline.pending-requires-original-entry-budget', () {
    final owner = StorySceneCoordinator(advance: (_, __) async => true);
    expect(() => owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true), throwsArgumentError);
    owner.dispose();
  });

  test('story.scene.token-pending.registers-only-latest-generation', () async {
    final calls = <(String, int)>[];
    final owner = StorySceneCoordinator(advance: (entry, generation) async {
      calls.add((entry, generation));
      return true;
    });
    final first = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    final latest = owner.accept(visit: visit, target: target, requestKey: 'b', isValid: () => true, entryCompleted: true);
    expect(await first.registration, isFalse);
    expect(owner.isCurrent(first), isFalse);
    owner.bindHost(visit, '1:1:1');
    expect(await latest.registration, isTrue);
    expect(calls, [('1:1:1', latest.generation)]);
    owner.dispose();
  });

  test('story.scene.registration-busy.does-not-retry-after-late-reply', () async {
    final replies = <Completer<bool>>[];
    final owner = StorySceneCoordinator(advance: (_, __) {
      final result = Completer<bool>();
      replies.add(result);
      return result.future;
    });
    owner.bindHost(visit, '1:1:1');
    final first = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    final second = owner.accept(visit: visit, target: target, requestKey: 'b', isValid: () => true, entryCompleted: true);
    expect(await first.registration, isFalse);
    expect(await second.registration, isFalse);
    expect(replies, hasLength(1));
    replies.single.complete(true);
    await Future<void>.value();
    expect(replies, hasLength(1));
    expect(owner.registrationBusy, isFalse);
    owner.dispose();
  });

  test('story.scene.duplicate.conflicting-target-is-rejected', () {
    final owner = StorySceneCoordinator(advance: (_, __) async => true);
    final first = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true), same(first));
    expect(() => owner.accept(visit: visit, requestKey: 'a', isValid: () => true, entryCompleted: true,
      target: const StoryEntryTarget(characterId: 'role', sceneId: 'scene', storyId: 'other')), throwsStateError);
    owner.endVisit(visit);
    expect(owner.isCurrent(first), isFalse);
    owner.dispose();
  });

  test('story.scene.relay.duplicate-reuses-original-attempt', () async {
    final pending = Completer<StoryDataDispatchResult>();
    final started = Completer<void>();
    var calls = 0;
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (_, __, ___, ____) {
        calls++;
        if (!started.isCompleted) started.complete();
        return pending.future;
      });
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    await task.registration;
    const message = UnityMessage(type: FlutterToUnityMessages.enterScene, data: {'storyId': 'story'});
    final first = owner.relayOnce(task, message);
    final duplicate = owner.relayOnce(task, message);
    await started.future.timeout(const Duration(seconds: 1));
    expect(calls, 1);
    pending.complete(_result('1:1:1', task.generation, 1, message, StoryDataRelayOutcome.relayed));
    expect(await first, isTrue);
    expect(await duplicate, isTrue);
    expect(await owner.relayOnce(task, const UnityMessage(
      type: FlutterToUnityMessages.enterScene, data: {'storyId': 'other'})), isFalse);
    expect(calls, 1);
    owner.dispose();
  });

  test('story.scene.bootstrap.registers-before-data-and-ordered-relay', () async {
    final account = SessionLifecycle()..beginSession('account');
    final events = <String>[];
    final gate = Completer<bool>();
    final owner = StorySceneCoordinator(advance: (_, __) {
      events.add('register');
      return gate.future;
    }, relay: (entry, generation, sequence, message) async {
      events.add(message.type);
      return _result(entry, generation, sequence, message, StoryDataRelayOutcome.relayed);
    });
    final data = StoryDataBridgeService(storyRepository: _Repository(),
      sendToUnity: (_) async { throw StateError('unguarded send'); },
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: account);
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    final delivery = owner.prepareAndRelay(task, data);
    expect(events, ['register']);
    gate.complete(true);
    expect(await delivery, isTrue);
    expect(events, ['register', FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(owner.lastRelayedTargetFor(visit), same(target));
    owner.endVisit(visit);
    expect(owner.lastRelayedTargetFor(visit), isNull);
    owner.dispose();
    account.dispose();
  });

  test('story.scene.dispatch.unknown-progress-stops-and-never-replays', () async {
    final account = SessionLifecycle()..beginSession('account');
    final calls = <(int, String)>[];
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (entry, generation, sequence, message) async {
        calls.add((sequence, message.type));
        return _result(entry, generation, sequence, message,
          message.type == FlutterToUnityMessages.userProgress
            ? StoryDataRelayOutcome.unknown : StoryDataRelayOutcome.relayed);
      });
    final data = StoryDataBridgeService(storyRepository: _Repository(), sendToUnity: (_) async {},
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, sessionLifecycle: account);
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(await owner.prepareAndRelay(task, data), isFalse);
    expect(await owner.prepareAndRelay(task, data), isFalse);
    expect(calls, [(1, FlutterToUnityMessages.enterScene), (2, FlutterToUnityMessages.userProgress)]);
    expect(task.outcomes[FlutterToUnityMessages.enterScene], StoryDataRelayOutcome.relayed);
    expect(task.outcomes[FlutterToUnityMessages.userProgress], StoryDataRelayOutcome.unknown);
    expect(task.outcomes[FlutterToUnityMessages.restoreUnlockProgress], StoryDataRelayOutcome.notAttempted);
    expect(task.dispatchResults[FlutterToUnityMessages.userProgress]!.dispatchSequence, 2);
    owner.dispose();
    account.dispose();
  });

  test('story.scene.dispatch.sequence-survives-scene-change', () async {
    final account = SessionLifecycle()..beginSession('account');
    final sequences = <int>[];
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (entry, generation, sequence, message) async {
        sequences.add(sequence);
        return _result(entry, generation, sequence, message, StoryDataRelayOutcome.relayed);
      });
    final data = StoryDataBridgeService(storyRepository: _Repository(), sendToUnity: (_) async {},
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, sessionLifecycle: account);
    owner.bindHost(visit, '1:1:1');
    final first = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(await owner.prepareAndRelay(first, data), isTrue);
    final second = owner.accept(visit: visit, target: target, requestKey: 'b', isValid: () => true, entryCompleted: true);
    expect(await owner.prepareAndRelay(second, data), isTrue);
    expect(sequences, [1, 2, 3, 4, 5, 6]);
    owner.dispose();
    account.dispose();
  });

  test('story.scene.dispatch.unknown-entry-is-never-replayed', () async {
    final account = SessionLifecycle()..beginSession('account');
    final calls = <String>[];
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (entry, generation, sequence, message) async {
        calls.add(message.type);
        return _result(entry, generation, sequence, message, StoryDataRelayOutcome.unknown);
      });
    final data = StoryDataBridgeService(storyRepository: _Repository(), sendToUnity: (_) async {},
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, sessionLifecycle: account);
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(await owner.prepareAndRelay(task, data), isFalse);
    expect(await owner.prepareAndRelay(task, data), isFalse);
    expect(calls, [FlutterToUnityMessages.enterScene]);
    expect(task.outcomes[FlutterToUnityMessages.enterScene], StoryDataRelayOutcome.unknown);
    expect(task.outcomes[FlutterToUnityMessages.userProgress], StoryDataRelayOutcome.notAttempted);
    owner.dispose();
    account.dispose();
  });

  test('story.scene.registration.timeout-keeps-slot-across-visits', () {
    fakeAsync((time) {
      final pending = Completer<bool>();
      final failures = <StorySceneFailure>[];
      var calls = 0;
      final owner = StorySceneCoordinator(nowMs: () => time.elapsed.inMilliseconds,
        advance: (_, __) { calls++; return pending.future; })
        ..setFailureHandler((_, failure) => failures.add(failure));
      owner.bindHost(visit, '1:1:1');
      final first = owner.accept(visit: visit, target: target, requestKey: 'a',
        isValid: () => true, entryCompleted: true);
      expect(first.sceneDeadlineMs, 30000);
      expect(first.registrationDeadlineMs, 2000);
      time.elapse(const Duration(seconds: 2));
      expect(first.failure, StorySceneFailure.registrationUnknown);
      expect(owner.registrationBusy, isTrue);
      owner.endVisit(visit);
      const nextVisit = (sessionGeneration: 1, visitToken: 2);
      owner.bindHost(nextVisit, '1:2:2');
      final second = owner.accept(visit: nextVisit, target: target, requestKey: 'b',
        isValid: () => true, entryCompleted: true);
      expect(second.failure, StorySceneFailure.registrationBusy);
      expect(calls, 1);
      pending.complete(true);
      time.flushMicrotasks();
      expect(owner.registrationBusy, isFalse);
      expect(calls, 1);
      expect(failures, [StorySceneFailure.registrationUnknown, StorySceneFailure.registrationBusy]);
      owner.dispose();
    });
  });

  test('story.scene.registration.deadline-captures-communication-budget', () {
    fakeAsync((time) {
      var communicationDeadline = 1200;
      final pending = Completer<bool>();
      final owner = StorySceneCoordinator(nowMs: () => time.elapsed.inMilliseconds,
        communicationDeadlineMs: () => communicationDeadline,
        advance: (_, __) => pending.future);
      owner.bindHost(visit, '1:1:1');
      final task = owner.accept(visit: visit, target: target, requestKey: 'a',
        isValid: () => true, entryCompleted: true);
      expect(task.registrationDeadlineMs, 1200);
      communicationDeadline = 9000;
      time.elapse(const Duration(milliseconds: 1200));
      expect(task.failure, StorySceneFailure.registrationUnknown);
      pending.complete(true);
      time.flushMicrotasks();
      expect(task.failure, StorySceneFailure.registrationUnknown);
      owner.dispose();
    });
  });

  test('story.scene.deadline.completed-entry-expires-after-thirty-seconds', () {
    fakeAsync((time) {
      final owner = StorySceneCoordinator(nowMs: () => time.elapsed.inMilliseconds,
        advance: (_, __) async => true);
      final task = owner.accept(visit: visit, target: target, requestKey: 'a',
        isValid: () => true, entryCompleted: true);
      time.elapse(const Duration(seconds: 30));
      expect(task.failure, StorySceneFailure.sceneDeadline);
      expect(owner.isCurrent(task), isFalse);
      owner.dispose();
    });
  });

  test('story.scene.registration.initial-entry-keeps-original-deadline', () {
    fakeAsync((time) {
      final pending = Completer<bool>();
      final owner = StorySceneCoordinator(nowMs: () => time.elapsed.inMilliseconds,
        advance: (_, __) => pending.future);
      final task = owner.accept(visit: visit, target: target, requestKey: 'a',
        isValid: () => true, entryDeadlineMs: 10000);
      time.elapse(const Duration(seconds: 4));
      owner.bindHost(visit, '1:1:1');
      expect(task.sceneDeadlineMs, 10000);
      expect(task.registrationDeadlineMs, 10000);
      time.elapse(const Duration(seconds: 2));
      expect(task.failure, isNull);
      time.elapse(const Duration(seconds: 4));
      expect(task.failure, StorySceneFailure.registrationUnknown);
      expect(owner.registrationBusy, isTrue);
      pending.complete(true);
      time.flushMicrotasks();
      owner.dispose();
    });
  });

  test('story.scene.dispatch.sequence-exhaustion-does-not-send', () async {
    final account = SessionLifecycle()..beginSession('account');
    var calls = 0;
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      nextDispatchSequence: () => null,
      relay: (entry, generation, sequence, message) async {
        calls++;
        return _result(entry, generation, sequence, message, StoryDataRelayOutcome.relayed);
      });
    final data = StoryDataBridgeService(storyRepository: _Repository(), sendToUnity: (_) async {},
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, sessionLifecycle: account);
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(await owner.prepareAndRelay(task, data), isFalse);
    expect(calls, 0);
    expect(task.outcomes[FlutterToUnityMessages.enterScene], StoryDataRelayOutcome.notAttempted);
    owner.dispose();
    account.dispose();
  });

  test('story.catalog.dispatch.partial-unknown-stops-and-never-replays', () async {
    final sent = <(int, String)>[];
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      catalogRelay: (entry, sequence, message) async {
        sent.add((sequence, message.type));
        return _result(entry, 0, sequence, message, StoryDataRelayOutcome.unknown,
          scope: StoryDataScope.catalog);
      });
    owner.bindHost(visit, '1:1:1');
    final task = owner.acceptCatalog(visit: visit, requestKey: 'catalog', isValid: () => true);
    const pair = [UnityMessage(type: FlutterToUnityMessages.userProgress, data: {'storyId': 'story'}),
      UnityMessage(type: FlutterToUnityMessages.restoreUnlockProgress, data: {'storyId': 'story'})];
    expect(await owner.dispatchCatalog(task, pair), isFalse);
    expect(await owner.dispatchCatalog(task, pair), isFalse);
    expect(sent, [(1, FlutterToUnityMessages.userProgress)]);
    expect(task.outcomes[FlutterToUnityMessages.userProgress], StoryDataRelayOutcome.unknown);
    expect(task.outcomes[FlutterToUnityMessages.restoreUnlockProgress], StoryDataRelayOutcome.notAttempted);
    owner.dispose();
  });

  test('story.catalog.dispatch.shares-sequence-with-scene', () async {
    final sequences = <int>[];
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (entry, generation, sequence, message) async {
        sequences.add(sequence);
        return _result(entry, generation, sequence, message, StoryDataRelayOutcome.relayed);
      }, catalogRelay: (entry, sequence, message) async {
        sequences.add(sequence);
        return _result(entry, 0, sequence, message, StoryDataRelayOutcome.relayed,
          scope: StoryDataScope.catalog);
      });
    owner.bindHost(visit, '1:1:1');
    final scene = owner.accept(visit: visit, target: target, requestKey: 'scene', isValid: () => true, entryCompleted: true);
    expect(await owner.relayOnce(scene, const UnityMessage(type: FlutterToUnityMessages.enterScene)), isTrue);
    final catalog = owner.acceptCatalog(visit: visit, requestKey: 'catalog', isValid: () => true);
    expect(await owner.dispatchCatalog(catalog, const [
      UnityMessage(type: FlutterToUnityMessages.userProgress),
      UnityMessage(type: FlutterToUnityMessages.restoreUnlockProgress)]), isTrue);
    expect(sequences, [1, 2, 3]);
    owner.dispose();
  });

  test('story.scene.slot.coordinator-rebuild-preserves-inflight-and-generation', () async {
    final slot = StorySceneRegistrationSlot();
    final pending = Completer<bool>();
    var calls = 0;
    final firstOwner = StorySceneCoordinator(registrationSlot: slot, advance: (_, __) {
      calls++;
      return pending.future;
    });
    firstOwner.bindHost(visit, '1:1:1');
    final first = firstOwner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(first.phase, StorySceneTaskPhase.registering);
    firstOwner.dispose();
    expect(first.phase, StorySceneTaskPhase.cancelled);
    expect(slot.busy, isTrue);
    final secondOwner = StorySceneCoordinator(registrationSlot: slot, advance: (_, __) async {
      calls++;
      return true;
    });
    const secondVisit = (sessionGeneration: 1, visitToken: 2);
    secondOwner.bindHost(secondVisit, '1:2:2');
    final second = secondOwner.accept(visit: secondVisit, target: target, requestKey: 'b', isValid: () => true, entryCompleted: true);
    expect(second.generation, greaterThan(first.generation));
    expect(second.failure, StorySceneFailure.registrationBusy);
    expect(calls, 1);
    pending.complete(true);
    await Future<void>.value();
    await Future<void>.value();
    expect(slot.busy, isFalse);
    expect(calls, 1);
    final third = secondOwner.accept(visit: secondVisit, target: target, requestKey: 'c', isValid: () => true, entryCompleted: true);
    expect(await third.registration, isTrue);
    expect(third.generation, greaterThan(second.generation));
    expect(calls, 2);
    secondOwner.dispose();
  });

  test('story.scene.phase.read-binding-replacement-stops-at-platform-submission', () async {
    final pending = Completer<StoryDataDispatchResult>();
    final started = Completer<void>();
    final owner = StorySceneCoordinator(advance: (_, __) async => true,
      relay: (_, __, ___, ____) {
        started.complete();
        return pending.future;
      });
    owner.bindHost(visit, '1:1:1');
    final task = owner.accept(visit: visit, target: target, requestKey: 'a', isValid: () => true, entryCompleted: true);
    expect(await task.registration, isTrue);
    expect(task.phase, StorySceneTaskPhase.registered);
    final firstBinding = Object();
    final secondBinding = Object();
    final firstRead = owner.beginPreparation(task, bindingIdentity: firstBinding)!;
    expect(task.phase, StorySceneTaskPhase.preparing);
    final rebound = owner.beginPreparation(task, bindingIdentity: secondBinding)!;
    expect(task.rebindCount, 1);
    expect(owner.isPreparationCurrent(firstRead), isFalse);
    expect(owner.markPrepared(firstRead), isFalse);
    expect(owner.beginPreparation(task, bindingIdentity: Object()), isNull);
    expect(owner.markPrepared(rebound), isTrue);
    expect(task.phase, StorySceneTaskPhase.prepared);
    const message = UnityMessage(type: FlutterToUnityMessages.enterScene);
    final sending = owner.relayOnce(task, message);
    await started.future.timeout(const Duration(seconds: 1));
    expect(task.platformSubmission, StoryPlatformSubmission.possible);
    expect(owner.beginPreparation(task, bindingIdentity: secondBinding), isNull);
    pending.complete(_result('1:1:1', task.generation, 1, message, StoryDataRelayOutcome.relayed));
    expect(await sending, isTrue);
    expect(task.platformSubmission, StoryPlatformSubmission.submitted);
    owner.dispose();
  });

  test('story.scene.identity.host-replacement-invalidates-original-task', () async {
    final pending = Completer<bool>();
    var calls = 0;
    final owner = StorySceneCoordinator(advance: (_, __) { calls++; return pending.future; });
    owner.bindHost(visit, '1:1:1');
    final original = owner.accept(visit: visit, target: target, requestKey: 'a',
      isValid: () => true, entryCompleted: true);
    expect(original.entryOperationId, '1:1:1');
    owner.bindHost(visit, '1:1:2');
    expect(original.phase, StorySceneTaskPhase.cancelled);
    expect(owner.isCurrent(original), isFalse);
    final next = owner.accept(visit: visit, target: target, requestKey: 'b',
      isValid: () => true, entryCompleted: true);
    expect(next.failure, StorySceneFailure.registrationBusy);
    pending.complete(true);
    await Future<void>.value();
    expect(await original.registration, isFalse);
    expect(calls, 1);
    owner.dispose();
  });
}
