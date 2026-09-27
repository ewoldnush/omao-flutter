import 'dart:async';

import 'package:sqlite3/sqlite3.dart';

/// Thrown when a queued write belongs to storage that was switched away from
/// or logged out before the write could start.
class UserDatabaseWriteLeaseExpiredException extends StateError {
  UserDatabaseWriteLeaseExpiredException(String operation)
    : super('用户数据库写入租约已失效: $operation');
}

/// Describes a retryable SQLite write that remained blocked after all retries.
class UserDatabaseWriteRetryExhaustedException implements Exception {
  const UserDatabaseWriteRetryExhaustedException({
    required this.operation,
    required this.accountHash,
    required this.retryCount,
    required this.sqliteException,
  });

  final String operation;
  final String accountHash;
  final int retryCount;
  final SqliteException sqliteException;

  @override
  String toString() =>
      'UserDatabaseWriteRetryExhaustedException('
      'operation=$operation, '
      'account_hash=$accountHash, '
      'retry_count=$retryCount, '
      'sqlite_result_code=${sqliteException.resultCode}, '
      'cause=$sqliteException)';
}

/// Serializes database write sections for one opened user storage.
///
/// Callers must perform network and file work before entering [run]. The
/// coordinator deliberately owns no database connection, so repositories can
/// keep using their existing short DAO transactions inside the queued action.
class UserDatabaseWriteCoordinator {
  UserDatabaseWriteCoordinator({
    this.retryDelays = _defaultRetryDelays,
    this.accountHash = 'unknown',
  });

  static const _defaultRetryDelays = [
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
    Duration(milliseconds: 450),
  ];

  final List<Duration> retryDelays;
  final String accountHash;
  Future<void> _tail = Future<void>.value();
  bool _acceptingWrites = true;

  /// Prevents queued writes from starting and waits until an in-flight write
  /// has finished. It is safe to call more than once.
  ///
  /// A running transaction is deliberately allowed to finish: closing its
  /// database underneath it could leave the caller with a partial failure.
  Future<void> invalidateAndWaitForIdle() {
    _acceptingWrites = false;
    return _tail;
  }

  Future<T> run<T>(String operation, Future<T> Function() action) {
    if (!_acceptingWrites) {
      return Future<T>.error(UserDatabaseWriteLeaseExpiredException(operation));
    }
    final task = _tail.then((_) => _runWithBusyRetry(operation, action));
    // A failed task must not prevent the next queued write from starting.
    _tail = task.then<void>((_) {}, onError: (_, _) {});
    return task;
  }

  Future<T> _runWithBusyRetry<T>(
    String operation,
    Future<T> Function() action,
  ) async {
    for (var attempt = 0; ; attempt++) {
      if (!_acceptingWrites) {
        throw UserDatabaseWriteLeaseExpiredException(operation);
      }
      try {
        return await action();
      } on SqliteException catch (error) {
        final retryable =
            error.resultCode == SqlError.SQLITE_BUSY ||
            error.resultCode == SqlError.SQLITE_LOCKED;
        if (!retryable) rethrow;
        if (attempt >= retryDelays.length) {
          throw UserDatabaseWriteRetryExhaustedException(
            operation: operation,
            accountHash: accountHash,
            retryCount: attempt,
            sqliteException: error,
          );
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }
}
