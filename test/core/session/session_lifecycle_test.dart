import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';

void main() {
  group('core.session.session-lifecycle', () {
    test('new-lifecycle-is-anonymous', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);

      expect(lifecycle.snapshot, const SessionSnapshot.anonymous());
      expect(lifecycle.isActive, isFalse);
      expect(lifecycle.isActiveGeneration(0), isFalse);
    });

    test('session-activation-trims-user-id-and-advances-generation', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);

      lifecycle.beginSession(' user-1 ');

      expect(
        lifecycle.snapshot,
        const SessionSnapshot(
          status: SessionStatus.active,
          generation: 1,
          userId: 'user-1',
        ),
      );
      expect(lifecycle.isActiveGeneration(1), isTrue);
    });

    test('termination-closes-gate-before-cleanup-completes', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      expect(lifecycle.snapshot.status, SessionStatus.terminating);
      expect(lifecycle.generation, 2);
      expect(lifecycle.isActive, isFalse);
      expect(lifecycle.isActiveGeneration(1), isFalse);
      var terminationCompleted = false;
      termination.completion.then((_) => terminationCompleted = true);
      await Future<void>.delayed(Duration.zero);
      expect(terminationCompleted, isFalse);

      lifecycle.completeTermination(termination);
      await termination.completion;

      expect(
        lifecycle.snapshot,
        const SessionSnapshot(status: SessionStatus.anonymous, generation: 2),
      );
    });

    test('concurrent-termination-requests-share-one-operation', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');

      final first = lifecycle.beginTermination(
        SessionTerminationReason.forceLogout,
      );
      final second = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );

      expect(identical(first, second), isTrue);
      expect(first.reason, SessionTerminationReason.forceLogout);

      lifecycle.completeTermination(second);
      await first.completion;
      expect(lifecycle.snapshot.status, SessionStatus.anonymous);
    });

    test('late-completion-from-a-different-operation-is-ignored', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final first = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      lifecycle.completeTermination(first);
      lifecycle.beginSession('user-2');

      lifecycle.completeTermination(first);

      expect(lifecycle.snapshot.userId, 'user-2');
      expect(lifecycle.snapshot.status, SessionStatus.active);
    });

    test('cannot-start-a-new-session-while-termination-is-in-progress', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      lifecycle.beginTermination(SessionTerminationReason.userLogout);

      expect(() => lifecycle.beginSession('user-2'), throwsStateError);
    });

    test('session-lease-never-revalidates-after-same-user-relogin', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final oldLease = lifecycle.requireActiveLease();

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      expect(oldLease.isCurrent, isFalse);
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-1');
      final newLease = lifecycle.requireActiveLease();

      expect(oldLease.isCurrent, isFalse);
      expect(newLease.isCurrent, isTrue);
      expect(oldLease.userId, newLease.userId);
      expect(oldLease.generation, isNot(newLease.generation));
    });

    test('anonymous-session-cannot-create-a-lease', () {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);

      expect(lifecycle.activeLease, isNull);
      expect(lifecycle.requireActiveLease, throwsStateError);
    });
  });
}
