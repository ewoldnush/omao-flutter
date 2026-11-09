import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  group('controller.product-history.migrate', () {
    test('creates-empty-table', () async {
      configureSqliteForTests();
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory(
        'omao-v15-migration-',
      );
      final databaseFile = File('${directory.path}/app.db');
      final legacy = sqlite3.open(databaseFile.path);
      try {
        legacy.execute('PRAGMA user_version = 14');
        legacy.execute('''
          CREATE TABLE device_bindings (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            device_id TEXT NOT NULL,
            device_name TEXT NOT NULL,
            bound_at INTEGER NOT NULL,
            is_active INTEGER NOT NULL DEFAULT 1
          )
        ''');
        legacy.execute('''
          INSERT INTO device_bindings (
            device_id, device_name, bound_at, is_active
          ) VALUES ('legacy-device', '无法可靠识别的旧设备', 1, 1)
        ''');
      } finally {
        legacy.dispose();
      }

      final database = AppDatabase(NativeDatabase(databaseFile));
      addTearDown(database.close);
      await database.customSelect('SELECT 1').get();

      expect(
        await database.select(database.controllerProductHistories).get(),
        isEmpty,
        reason: '旧 DeviceBindings 无法可靠推断产品类型，迁移不得猜测历史产品',
      );
      final oldBinding = (await database.select(database.deviceBindings).get()).single;
      expect(oldBinding.deviceId, 'legacy-device');
      expect(oldBinding.capabilityVersion, isNull);
      final tableInfo =
          await database
              .customSelect('PRAGMA table_info(controller_product_histories)')
              .get();
      expect(
        tableInfo.map((column) => column.read<String>('name')),
        containsAll(const [
          'product_code',
          'first_connected_at',
          'last_connected_at',
          'last_device_id',
          'last_device_name',
        ]),
      );
      expect(
        tableInfo
            .singleWhere(
              (column) => column.read<String>('name') == 'product_code',
            )
            .read<int>('pk'),
        1,
      );
      expect(
        await database.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
        reason: 'v14 起连续升级至当前版本时，控制器重建和产品历史建表不得留下孤儿引用',
      );
      final version = await database.customSelect('PRAGMA user_version').get();
      expect(
        version.single.read<int>('user_version'),
        15,
        reason: '从 v14 打开数据库会在同一次 v15 迁移中完成产品历史和设备身份字段升级',
      );
    });
  });
}
