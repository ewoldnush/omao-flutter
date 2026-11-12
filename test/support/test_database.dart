import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/database/daos/controller_dao.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:sqlite3/open.dart';

/// Creates an isolated real Drift database for each test.
///
/// Call [close] from `tearDown` so streams and SQLite resources cannot leak
/// into the next test case.
class TestDatabase {
  TestDatabase() : db = _openDatabase();

  final AppDatabase db;

  /// Returns a product-bound DAO for functional tests.
  ControllerDao controllerDaoFor([
    ConfigurationScope scope = ConfigurationScope.omaoOne,
  ]) => ControllerDao.forScope(db, scope);

  /// Returns the raw Drift DAO only for schema/migration tests that must
  /// inspect legacy rows before scope binding is applied.
  ControllerDao get migrationControllerDao => db.controllerDao;

  Future<void> close() => db.close();
}

AppDatabase _openDatabase() {
  configureSqliteForTests();
  return AppDatabase(NativeDatabase.memory());
}

/// Ensures direct file-backed Drift databases can open in Linux test runners.
void configureSqliteForTests() {
  if (Platform.isLinux) {
    open.overrideFor(OperatingSystem.linux, _openLinuxSqlite);
  }
}

DynamicLibrary _openLinuxSqlite() {
  for (final libraryName in const ['libsqlite3.so', 'libsqlite3.so.0']) {
    try {
      return DynamicLibrary.open(libraryName);
    } on ArgumentError {
      // Try the next common Linux library name.
    }
  }
  throw StateError('无法加载 Linux SQLite 动态库');
}
