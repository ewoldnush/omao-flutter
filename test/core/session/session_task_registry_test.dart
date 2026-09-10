import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/session/session_task_registry.dart';

void main() {
  group('core.session.session-task-registry', () {
    test('invalidates-a-generation-and-cancels-each-task-once', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final lease = lifecycle.requireActiveLease();
      final registry = SessionTaskRegistry();
      var cancelled = 0;
      registry.register(
        lease,
        label: 'audio-load',
        onCancel: () => cancelled++,
      );

      await registry.invalidateGeneration(lease.generation);
      await registry.invalidateGeneration(lease.generation);

      expect(cancelled, 1);
    });

    test('cancellation-errors-are-isolated-from-later-tasks', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final lease = lifecycle.requireActiveLease();
      final errors = <String>[];
      final registry = SessionTaskRegistry(
        onCancelError: (label, _, __) => errors.add(label),
      );
      var laterTaskCancelled = false;
      registry.register(
        lease,
        label: 'failing-task',
        onCancel: () => throw StateError('cancel failed'),
      );
      registry.register(
        lease,
        label: 'later-task',
        onCancel: () => laterTaskCancelled = true,
      );

      await registry.invalidateGeneration(lease.generation);

      expect(errors, ['failing-task']);
      expect(laterTaskCancelled, isTrue);
    });

    test(
      'registration-for-an-invalid-lease-is-cancelled-immediately',
      () async {
        final lifecycle = SessionLifecycle();
        addTearDown(lifecycle.dispose);
        lifecycle.beginSession('user-1');
        final lease = lifecycle.requireActiveLease();
        final registry = SessionTaskRegistry();
        await registry.invalidateGeneration(lease.generation);
        var cancelled = false;

        registry.register(
          lease,
          label: 'late-task',
          onCancel: () => cancelled = true,
        );
        await Future<void>.delayed(Duration.zero);

        expect(cancelled, isTrue);
      },
    );

    test('run-does-not-start-work-for-an-invalidated-lease', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final lease = lifecycle.requireActiveLease();
      final registry = SessionTaskRegistry();
      await registry.invalidateGeneration(lease.generation);
      var started = false;
      var cancelled = false;

      await expectLater(
        registry.run<void>(
          lease,
          label: 'late-analysis',
          start: () => started = true,
          onCancel: () => cancelled = true,
        ),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);

      expect(started, isFalse);
      expect(cancelled, isTrue);
    });

    test('run-releases-a-completed-task-before-later-invalidation', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final lease = lifecycle.requireActiveLease();
      final registry = SessionTaskRegistry();
      var cancelled = false;

      final result = await registry.run<String>(
        lease,
        label: 'completed-load',
        start: () => 'ready',
        onCancel: () => cancelled = true,
      );
      await registry.invalidateGeneration(lease.generation);

      expect(result, 'ready');
      expect(cancelled, isFalse);
    });
  });
}
