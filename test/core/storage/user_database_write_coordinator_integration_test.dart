import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/test_database.dart';

void main() {
  group('core.storage.user-database-write-coordinator.real-sqlite-lock', () {
    late Directory directory;
    late File databaseFile;
    late AppDatabase database;
    late sqlite.Database lockConnection;

    setUp(() async {
      configureSqliteForTests();
      directory = await Directory.systemTemp.createTemp('omao_write_lock_');
      databaseFile = File('${directory.path}/omao.db');
      database = AppDatabase(
        NativeDatabase(
          databaseFile,
          setup: (db) {
            db.execute('PRAGMA journal_mode=WAL');
            db.execute('PRAGMA busy_timeout=0');
          },
        ),
      );
      // Completes schema creation before the independent connection acquires
      // its write lock.
      await database.customStatement('SELECT 1');
      lockConnection = sqlite.sqlite3.open(databaseFile.path);
      lockConnection.execute('PRAGMA busy_timeout=0');
    });

    tearDown(() async {
      lockConnection.dispose();
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    test('retries-after-a-real-write-lock-is-released', () async {
      final coordinator = UserDatabaseWriteCoordinator(
        retryDelays: const [Duration(milliseconds: 20)],
        accountHash: 'integration-account-hash',
      );
      final firstBusy = Completer<void>();
      var attempts = 0;
      lockConnection.execute('BEGIN IMMEDIATE');

      final write = coordinator.run<void>('integration.lock-release', () async {
        attempts++;
        try {
          await database.customStatement('''
            INSERT INTO user_preferences (key, value)
            VALUES ('lock-released', 'written')
          ''');
        } on sqlite.SqliteException {
          if (attempts == 1) firstBusy.complete();
          rethrow;
        }
      });
      await firstBusy.future;
      lockConnection.execute('COMMIT');

      await write;
      expect(attempts, 2);
      final stored =
          await database
              .customSelect(
                "SELECT value FROM user_preferences WHERE key = 'lock-released'",
              )
              .getSingle();
      expect(stored.read<String>('value'), 'written');
    });

    test(
      'reports-diagnostics-after-a-real-write-lock-exhausts-retries',
      () async {
        final coordinator = UserDatabaseWriteCoordinator(
          retryDelays: const [Duration.zero, Duration.zero],
          accountHash: 'integration-account-hash',
        );
        var attempts = 0;
        lockConnection.execute('BEGIN IMMEDIATE');

        await expectLater(
          coordinator.run<void>('integration.lock-exhausted', () async {
            attempts++;
            await database.customStatement('''
            INSERT INTO user_preferences (key, value)
            VALUES ('lock-exhausted', 'not-written')
          ''');
          }),
          throwsA(
            isA<UserDatabaseWriteRetryExhaustedException>()
                .having(
                  (error) => error.operation,
                  'operation',
                  'integration.lock-exhausted',
                )
                .having(
                  (error) => error.accountHash,
                  'account hash',
                  'integration-account-hash',
                )
                .having((error) => error.retryCount, 'retry count', 2)
                .having(
                  (error) => error.sqliteException.resultCode,
                  'sqlite result code',
                  anyOf(
                    sqlite.SqlError.SQLITE_BUSY,
                    sqlite.SqlError.SQLITE_LOCKED,
                  ),
                ),
          ),
        );
        expect(attempts, 3);
        lockConnection.execute('COMMIT');
        expect(
          await database
              .customSelect(
                "SELECT value FROM user_preferences WHERE key = 'lock-exhausted'",
              )
              .getSingleOrNull(),
          isNull,
        );
      },
    );
  });
}
