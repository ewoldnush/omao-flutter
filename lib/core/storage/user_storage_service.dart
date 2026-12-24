import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/resonance/application/services/import_orphan_cleanup.dart';
import '../../features/resonance/data/import_cleanup_database_impl.dart';
import '../../features/resonance/domain/models/import_cleanup_contract.dart';
import '../database/app_database.dart';
import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import 'anchored_file_system.dart';
import 'media_path_migration.dart';
import 'media_path_resolver.dart';
import 'token_storage.dart';
import 'user_database_write_coordinator.dart';

part 'user_storage_service.g.dart';

final Object _initializationOpportunityZoneKey = Object();

final userStorageEpochProvider = StateProvider<int>((ref) => 0);

typedef UserStorageDatabaseFactory = AppDatabase Function(File databaseFile);
typedef UserStorageFactory = Future<UserStorageService> Function(String userId);

/// Immutable local-storage target captured before session termination.
///
/// Cleanup code must use this instead of resolving the current account after
/// an await, otherwise A's delayed logout could delete B's user directory.
class UserStorageClearTarget {
  const UserStorageClearTarget({
    required this.resourceContext,
    required this.userRoot,
  });

  final SessionResourceContext resourceContext;
  final String userRoot;

  String get userId => resourceContext.userId;
  int get storageEpoch => resourceContext.storageEpoch;
}

/// Result of a strictly scoped session-storage cleanup.
enum UserStorageClearResult { cleared, scopeMismatch }

/// 用户存储所需的环境能力。
///
/// 生产环境使用 [production]；测试可替换目录和数据库创建方式，而不改变
/// 用户目录规则、迁移逻辑或 [UserStorageService] 的业务行为。
class UserStorageDependencies {
  const UserStorageDependencies({
    required this.getDocumentsDirectory,
    required this.openDatabase,
  });

  final Future<Directory> Function() getDocumentsDirectory;
  final UserStorageDatabaseFactory openDatabase;

  static const production = UserStorageDependencies(
    getDocumentsDirectory: getApplicationDocumentsDirectory,
    openDatabase: _openProductionDatabase,
  );
}

AppDatabase _openProductionDatabase(File databaseFile) {
  return AppDatabase(
    NativeDatabase.createInBackground(
      databaseFile,
      setup: (db) {
        db.execute('PRAGMA journal_mode=WAL');
        db.execute('PRAGMA busy_timeout=5000');
      },
    ),
  );
}

/// Creates the user storage used by [UserStorageNotifier].
///
/// Production feature code must obtain the opened storage from
/// [userStorageNotifierProvider], rather than opening a second connection to
/// the same account database.
final userStorageFactoryProvider = Provider<UserStorageFactory>((ref) {
  return _createProductionUserStorage;
});

Future<UserStorageService> _createProductionUserStorage(String userId) {
  return UserStorageService._create(userId);
}

/// 管理用户隔离的存储路径和数据库生命周期。
class UserStorageService {
  UserStorageService._(this.userId, this._userRoot, this._openDatabase)
    : writeCoordinator = UserDatabaseWriteCoordinator(
        accountHash: _accountHash(userId),
      );

  static final Set<String> _leasedDatabasePaths = <String>{};

  final String userId;
  final String _userRoot;
  final UserStorageDatabaseFactory _openDatabase;
  AppDatabase? _db;
  bool _holdsDatabaseLease = false;
  final UserDatabaseWriteCoordinator writeCoordinator;

  String get userRoot => _userRoot;
  String get importDirectory => p.join(_userRoot, 'imports');
  String get avatarDirectory => p.join(_userRoot, 'avatars');
  String get exportDirectory => p.join(_userRoot, 'exports');
  String get databasePath => p.join(_userRoot, 'omao.db');

  AppDatabase get db {
    if (_db == null) {
      throw StateError('UserStorageService 未初始化，请先调用 initialize()');
    }
    return _db!;
  }

  /// Runs a short database write section in this user's serial write lane.
  /// Network, Bluetooth and file operations must remain outside [action].
  Future<T> runDatabaseWrite<T>(
    String operation,
    Future<T> Function() action,
  ) => writeCoordinator.run(operation, action);

  /// Test-only factory for an isolated user-storage environment.
  ///
  /// Production feature code must get the current storage through
  /// [userStorageNotifierProvider].
  @visibleForTesting
  static Future<UserStorageService> createForTesting(
    String userId, {
    UserStorageDependencies? dependencies,
  }) => _create(userId, dependencies: dependencies);

  /// 创建用户目录结构 + 打开数据库。
  static Future<UserStorageService> _create(
    String userId, {
    UserStorageDependencies? dependencies,
  }) async {
    final environment = dependencies ?? UserStorageDependencies.production;
    final appDir = await environment.getDocumentsDirectory();
    final userRoot = p.normalize(p.join(appDir.path, 'users', userId));
    // Every opening consumes its root's opportunity, including direct opens.
    // Only the notifier's production initialization may use the opportunity.
    var scanAllowed = false;
    try {
      final claim = AnchoredFileSystem().claimUserRoot(userRoot);
      if (claim == 0) {
        AppLogger().warning('[UserStorage] user root identity unavailable');
      }
      scanAllowed =
          claim == 1 && Zone.current[_initializationOpportunityZoneKey] == true;
    } catch (error) {
      AppLogger().warning(
        '[UserStorage] orphan scan opportunity unavailable: $error',
      );
    }
    AppLogger().info('[UserStorage] create');
    final service = UserStorageService._(
      userId,
      userRoot,
      environment.openDatabase,
    );
    await service._initialize(scanAllowed: scanAllowed);
    return service;
  }

  Future<void> _initialize({required bool scanAllowed}) async {
    // 确保各子目录存在
    for (final dir in [importDirectory, avatarDirectory, exportDirectory]) {
      final directory = Directory(dir);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
    }

    // If the root did not exist when claimed, retain its now-known directory
    // identity as well as its canonical name for later alias detection.
    try {
      if (AnchoredFileSystem().claimUserRoot(_userRoot) != 2) {
        scanAllowed = false;
        AppLogger().warning('[UserStorage] user root identity not retained');
      }
    } catch (error) {
      scanAllowed = false;
      AppLogger().warning('[UserStorage] user root identity unavailable: $error');
    }

    // 打开用户专属数据库
    final dbFile = File(databasePath);
    AppLogger().info(
      '[UserStorage] initialized: dbExists=${await dbFile.exists()}',
    );
    _acquireDatabaseLease();
    try {
      _db = _openDatabase(dbFile);
      final pathResolver = MediaPathResolver(
        importDirectory: importDirectory,
        userRoot: _userRoot,
        avatarDirectory: avatarDirectory,
      );
      // A failed optional snapshot must not change the existing migration or
      // database-open behavior. Never scan from a partial reference set.
      ImportReferenceSnapshot? beforeMigration;
      ImportCleanupDatabaseImpl? cleanupDatabase;
      if (scanAllowed) {
        try {
          cleanupDatabase = ImportCleanupDatabaseImpl.fromStorage(this);
          beforeMigration = await cleanupDatabase.readAllReferences();
        } catch (error, stackTrace) {
          AppLogger().error(
            '[UserStorage] pre-migration orphan snapshot unavailable',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      await MediaPathMigration.repairStoredPaths(
        _db!.resonanceDao,
        pathResolver,
      );
      if (scanAllowed && cleanupDatabase != null && beforeMigration != null) {
        try {
          final afterMigration = await cleanupDatabase.readAllReferences();
          await ImportOrphanCleanup().run(
            ImportOrphanScanContext(
              userRoot: _userRoot,
              beforeMigration: beforeMigration,
              afterMigration: afterMigration,
              initializationWindowConfirmed: true,
            ),
          );
        } catch (error, stackTrace) {
          AppLogger().error(
            '[UserStorage] orphan cleanup skipped',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    } catch (_) {
      try {
        await _db?.close();
      } catch (error, stackTrace) {
        AppLogger().error(
          '[UserStorage] failed to close database after initialization error',
          error: error,
          stackTrace: stackTrace,
        );
      }
      _db = null;
      _releaseDatabaseLease();
      rethrow;
    }

    // await MediaPathDiagnostics.logUserStorageSnapshot(
    //   userId: userId,
    //   importDirectory: importDirectory,
    // );
  }

  Future<void> dispose() async {
    await writeCoordinator.invalidateAndWaitForIdle();
    try {
      await _db?.close();
    } finally {
      _db = null;
      _releaseDatabaseLease();
    }
  }

  void _acquireDatabaseLease() {
    final path = p.normalize(databasePath);
    if (!_leasedDatabasePaths.add(path)) {
      throw StateError('同一用户数据库已被当前 Dart isolate 打开: $path');
    }
    _holdsDatabaseLease = true;
  }

  void _releaseDatabaseLease() {
    if (!_holdsDatabaseLease) return;
    _leasedDatabasePaths.remove(p.normalize(databasePath));
    _holdsDatabaseLease = false;
  }

  /// Rejects writes that are still queued for this storage.
  ///
  /// Account transitions call this before they enter their lifecycle queue so
  /// no old-account write can start while the transition is waiting its turn.
  void _invalidatePendingDatabaseWrites() {
    unawaited(writeCoordinator.invalidateAndWaitForIdle());
  }
}

String _accountHash(String userId) =>
    sha256.convert(utf8.encode(userId)).toString().substring(0, 16);

@Riverpod(keepAlive: true)
class UserStorageNotifier extends _$UserStorageNotifier {
  @override
  AsyncValue<UserStorageService> build() {
    _tryRestoreFromCache();
    return const AsyncLoading();
  }

  UserStorageService? _current;
  Future<void> _operationQueue = Future.value();

  void _bumpEpoch(String reason) {
    final notifier = ref.read(userStorageEpochProvider.notifier);
    final nextEpoch = notifier.state + 1;
    notifier.state = nextEpoch;
    AppLogger().info(
      '[UserStorage] epoch bumped: epoch=$nextEpoch, reason=$reason',
    );
  }

  Future<void> _enqueueOperation(Future<void> Function() operation) {
    final next = _operationQueue.then((_) => operation());
    _operationQueue = next.catchError((Object error, StackTrace stackTrace) {
      AppLogger().error(
        '[UserStorage] queued operation failed',
        error: error,
        stackTrace: stackTrace,
      );
    });
    return next;
  }

  /// 尝试从 TokenStorage 恢复上次登录的用户。
  Future<void> _tryRestoreFromCache() async {
    final userId = await TokenStorage().getCurrentUserId();
    AppLogger().info('[UserStorage] restore from cached account');
    if (userId != null && userId.trim().isNotEmpty) {
      await switchUser(userId.trim());
    } else {
      AppLogger().warning(
        '[UserStorage] _tryRestoreFromCache: no cached userId, '
        'storage stays in AsyncLoading',
      );
    }
  }

  /// 切换到指定用户的存储空间。
  Future<void> switchUser(String userId, {bool force = false}) async {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) {
      AppLogger().warning('[UserStorage] switchUser: empty userId, skipping');
      return;
    }

    final current = _current;
    if (current != null && (force || current.userId != normalizedUserId)) {
      current._invalidatePendingDatabaseWrites();
    }

    await _enqueueOperation(() async {
      // 相同用户则跳过，避免重复 dispose/create
      if (!force && _current != null && _current!.userId == normalizedUserId) {
        AppLogger().info('[UserStorage] switchUser: current account unchanged');
        return;
      }

      AppLogger().info('[UserStorage] switchUser: force=$force');

      // 关闭旧数据库
      await _current?.dispose();

      final factory = ref.read(userStorageFactoryProvider);
      final service = await runZoned(
        () => factory(normalizedUserId),
        zoneValues: {
          // Replacement/test factories cannot establish the production
          // initialization and writer-exclusion assumptions.
          _initializationOpportunityZoneKey:
              factory == _createProductionUserStorage,
        },
      );
      _current = service;
      state = AsyncData(service);
      _bumpEpoch('switchUser:$normalizedUserId:force=$force');
    });
  }

  /// 登出时清理。账号注销场景可额外删除当前用户的本地目录。
  Future<void> clear({
    bool deleteCurrentUserData = false,
    UserStorageClearTarget? target,
  }) async {
    final current = _current;
    if (current != null &&
        (target == null ||
            (current.userId == target.userId &&
                current._userRoot == target.userRoot &&
                ref.read(userStorageEpochProvider) == target.storageEpoch))) {
      current._invalidatePendingDatabaseWrites();
    }
    await _enqueueOperation(() async {
      if (target != null &&
          (_current?.userId != target.userId ||
              _current?._userRoot != target.userRoot ||
              ref.read(userStorageEpochProvider) != target.storageEpoch)) {
        AppLogger().warning('[UserStorage] ignored stale clear target');
        return;
      }
      final previousUserRoot = target?.userRoot ?? _current?._userRoot;
      await _current?.dispose();
      _current = null;
      state = const AsyncLoading();
      _bumpEpoch(deleteCurrentUserData ? 'purge' : 'clear');

      if (!deleteCurrentUserData ||
          previousUserRoot == null ||
          previousUserRoot.isEmpty) {
        return;
      }

      final userRootDir = Directory(previousUserRoot);
      try {
        if (await userRootDir.exists()) {
          await userRootDir.delete(recursive: true);
          AppLogger().info('[UserStorage] deleted captured user root');
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          '[UserStorage] failed to delete captured user root',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
  }

  /// Clears the captured session storage and never falls back to `_current`.
  ///
  /// This is the only cleanup API permitted for authentication termination.
  /// It is intentionally separate from [clear], whose target-less behavior is
  /// retained for non-session maintenance callers.
  Future<UserStorageClearResult> clearSessionScope(
    UserStorageClearTarget target, {
    bool deleteCurrentUserData = false,
  }) async {
    var result = UserStorageClearResult.scopeMismatch;
    final current = _current;
    if (current != null &&
        current.userId == target.userId &&
        current._userRoot == target.userRoot &&
        ref.read(userStorageEpochProvider) == target.storageEpoch) {
      current._invalidatePendingDatabaseWrites();
    }
    await _enqueueOperation(() async {
      if (_current?.userId != target.userId ||
          _current?._userRoot != target.userRoot ||
          ref.read(userStorageEpochProvider) != target.storageEpoch) {
        AppLogger().warning('[UserStorage] rejected stale session scope');
        return;
      }

      await _current?.dispose();
      _current = null;
      state = const AsyncLoading();
      _bumpEpoch(deleteCurrentUserData ? 'purge' : 'clear');
      result = UserStorageClearResult.cleared;

      if (!deleteCurrentUserData) return;
      final userRootDir = Directory(target.userRoot);
      try {
        if (await userRootDir.exists()) {
          await userRootDir.delete(recursive: true);
          AppLogger().info('[UserStorage] deleted captured user root');
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          '[UserStorage] failed to delete captured user root',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
    return result;
  }

  /// Captures the currently mounted user storage for a later termination.
  UserStorageClearTarget? captureClearTarget(
    SessionResourceContext resourceContext,
  ) {
    final current = _current;
    if (current == null ||
        current.userId != resourceContext.userId ||
        ref.read(userStorageEpochProvider) != resourceContext.storageEpoch) {
      return null;
    }
    return UserStorageClearTarget(
      resourceContext: resourceContext,
      userRoot: current._userRoot,
    );
  }
}
