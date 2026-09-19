import 'dart:io';

import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart';
import '../database/waveform_startup_repair.dart';
import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import 'media_path_migration.dart';
import 'media_path_resolver.dart';
import 'token_storage.dart';

part 'user_storage_service.g.dart';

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

/// 创建用户存储的入口；测试可 override 为使用临时目录和内存数据库的工厂。
final userStorageFactoryProvider = Provider<UserStorageFactory>((ref) {
  return (userId) => UserStorageService.create(userId);
});

/// 管理用户隔离的存储路径和数据库生命周期。
class UserStorageService {
  UserStorageService._(this.userId, this._userRoot, this._openDatabase);

  final String userId;
  final String _userRoot;
  final UserStorageDatabaseFactory _openDatabase;
  AppDatabase? _db;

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

  /// 创建用户目录结构 + 打开数据库。
  static Future<UserStorageService> create(
    String userId, {
    UserStorageDependencies? dependencies,
  }) async {
    final environment = dependencies ?? UserStorageDependencies.production;
    final appDir = await environment.getDocumentsDirectory();
    final userRoot = p.join(appDir.path, 'users', userId);
    AppLogger().info('[UserStorage] create');
    final service = UserStorageService._(
      userId,
      userRoot,
      environment.openDatabase,
    );
    await service._initialize();
    return service;
  }

  Future<void> _initialize() async {
    // 确保各子目录存在
    for (final dir in [importDirectory, avatarDirectory, exportDirectory]) {
      final directory = Directory(dir);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
    }

    // 打开用户专属数据库
    final dbFile = File(databasePath);
    AppLogger().info(
      '[UserStorage] initialized: dbExists=${await dbFile.exists()}',
    );
    _db = _openDatabase(dbFile);
    try {
      final pathResolver = MediaPathResolver(
        importDirectory: importDirectory,
        userRoot: _userRoot,
        avatarDirectory: avatarDirectory,
      );
      await MediaPathMigration.repairStoredPaths(
        _db!.resonanceDao,
        pathResolver,
      );
      await WaveformStartupRepair(_db!.controllerDao).run();
    } catch (_) {
      await _db?.close();
      _db = null;
      rethrow;
    }

    // await MediaPathDiagnostics.logUserStorageSnapshot(
    //   userId: userId,
    //   importDirectory: importDirectory,
    // );
  }

  Future<void> dispose() async {
    await _db?.close();
    _db = null;
  }
}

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

    await _enqueueOperation(() async {
      // 相同用户则跳过，避免重复 dispose/create
      if (!force && _current != null && _current!.userId == normalizedUserId) {
        AppLogger().info('[UserStorage] switchUser: current account unchanged');
        return;
      }

      AppLogger().info('[UserStorage] switchUser: force=$force');

      // 关闭旧数据库
      await _current?.dispose();

      final service = await ref.read(userStorageFactoryProvider)(
        normalizedUserId,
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
