import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('core.storage.user-database-write-coordinator', () {
    test('serializes-writes-in-submission-order', () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final order = <String>[];
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();

      final first = coordinator.run('first', () async {
        order.add('first-start');
        firstStarted.complete();
        await releaseFirst.future;
        order.add('first-end');
      });
      await firstStarted.future;
      final second = coordinator.run('second', () async {
        order.add('second');
      });

      await Future<void>.delayed(Duration.zero);
      expect(order, ['first-start']);
      releaseFirst.complete();
      await Future.wait([first, second]);
      expect(order, ['first-start', 'first-end', 'second']);
    });

    test('continues-after-a-failed-write', () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final failed = coordinator.run<void>('fails', () async {
        throw StateError('expected');
      });
      final succeeding = coordinator.run('next', () async => 42);

      await expectLater(failed, throwsStateError);
      expect(await succeeding, 42);
    });

    test('invalidates-queued-writes-but-lets-running-write-finish', () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      var queuedWriteRan = false;

      final first = coordinator.run('running', () async {
        firstStarted.complete();
        await releaseFirst.future;
      });
      await firstStarted.future;
      final queued = coordinator.run('queued', () async {
        queuedWriteRan = true;
      });
      final queuedExpectation = expectLater(
        queued,
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );

      final invalidation = coordinator.invalidateAndWaitForIdle();
      releaseFirst.complete();

      await first;
      await queuedExpectation;
      await invalidation;
      expect(queuedWriteRan, isFalse);
    });

    test('retries-sqlite-busy-before-releasing-the-next-write', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration.zero, Duration.zero],
      );
      var attempts = 0;

      final result = await coordinator.run('busy', () async {
        attempts++;
        if (attempts < 3) throw SqliteException(5, 'database is busy');
        return 'written';
      });

      expect(result, 'written');
      expect(attempts, 3);
    });

    test('retries-sqlite-locked-before-succeeding', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration.zero, Duration.zero],
      );
      var attempts = 0;

      final result = await coordinator.run('locked', () async {
        attempts++;
        if (attempts < 3) {
          throw SqliteException(SqlError.SQLITE_LOCKED, 'database is locked');
        }
        return 'written';
      });

      expect(result, 'written');
      expect(attempts, 3);
    });

    test(
      'reports-diagnostics-after-busy-retry-limit-and-continues-the-queue',
      () async {
        final coordinator = UserDatabaseWriteCoordinator(
          retryDelays: const [Duration.zero, Duration.zero],
          accountHash: 'test-account-hash',
        );
        var attempts = 0;

        final failing = coordinator.run<void>('always-busy', () async {
          attempts++;
          throw SqliteException(SqlError.SQLITE_BUSY, 'database is busy');
        });
        final following = coordinator.run('following', () async => 'completed');

        await expectLater(
          failing,
          throwsA(
            isA<UserDatabaseWriteRetryExhaustedException>()
                .having((error) => error.operation, 'operation', 'always-busy')
                .having(
                  (error) => error.accountHash,
                  'accountHash',
                  'test-account-hash',
                )
                .having((error) => error.retryCount, 'retryCount', 2)
                .having(
                  (error) => error.sqliteException.resultCode,
                  'sqlite result code',
                  SqlError.SQLITE_BUSY,
                ),
          ),
        );
        expect(attempts, 3);
        expect(await following, 'completed');
      },
    );

    test('does-not-retry-non-retryable-sqlite-error', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration.zero, Duration.zero],
      );
      var attempts = 0;

      final failing = coordinator.run<void>('constraint', () async {
        attempts++;
        throw SqliteException(SqlError.SQLITE_CONSTRAINT, 'constraint failed');
      });
      final following = coordinator.run('following', () async => 'completed');

      await expectLater(
        failing,
        throwsA(
          isA<SqliteException>().having(
            (error) => error.resultCode,
            'resultCode',
            SqlError.SQLITE_CONSTRAINT,
          ),
        ),
      );
      expect(attempts, 1);
      expect(await following, 'completed');
    });

    test('invalidation-during-backoff-aborts-retry', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration(milliseconds: 20)],
      );
      final firstAttempt = Completer<void>();
      var attempts = 0;

      final retrying = coordinator.run<void>('retrying-write', () async {
        attempts++;
        firstAttempt.complete();
        throw SqliteException(SqlError.SQLITE_BUSY, 'database is busy');
      });
      await firstAttempt.future;
      final invalidation = coordinator.invalidateAndWaitForIdle();

      await expectLater(
        retrying,
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );
      await invalidation;
      expect(attempts, 1);
    });

    test('retry-exhaustion-includes-operation-diagnostics', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration.zero],
        accountHash: 'diagnostic-account-hash',
      );

      Object? failure;
      try {
        await coordinator.run<void>('diagnostic-operation', () async {
          throw SqliteException(SqlError.SQLITE_BUSY, 'database is busy');
        });
      } catch (error) {
        failure = error;
      }

      expect(
        failure.toString(),
        allOf(
          contains('operation=diagnostic-operation'),
          contains('account_hash=diagnostic-account-hash'),
          contains('retry_count=1'),
        ),
      );
    });
  });
}
