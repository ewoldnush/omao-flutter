import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  test('device.binding.prerelease-v15.restores-missing-capability-column', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-v15-binding-');
    final file = File('${directory.path}/app.db');
    final initial = AppDatabase(NativeDatabase(file));
    await initial.customSelect('SELECT 1').get();
    await initial.close();
    final legacy = sqlite3.open(file.path);
    try {
      legacy.execute('ALTER TABLE device_bindings DROP COLUMN capability_version');
      legacy.execute("INSERT INTO device_bindings (device_id, logical_device_id, profile_id, identity_status, device_name, bound_at, is_active) VALUES ('platform', 'logical', 'profile', 'resolved', 'ONE', 1, 1)");
      legacy.execute('PRAGMA user_version = 15');
    } finally {
      legacy.dispose();
    }
    final database = AppDatabase(NativeDatabase(file));
    addTearDown(database.close);
    final binding = (await database.select(database.deviceBindings).get()).single;
    expect(binding.logicalDeviceId, 'logical');
    expect(binding.profileId, 'profile');
    expect(binding.capabilityVersion, isNull);
    expect((await database.customSelect('PRAGMA user_version').get()).single.read<int>('user_version'), 15);
  });
}
