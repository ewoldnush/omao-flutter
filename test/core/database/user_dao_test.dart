import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('core.database.user', () {
    test('preference.upsert.replaces-value', () async {
      await database.db.userDao.setPreference('theme', 'dark');
      await database.db.userDao.setPreference('theme', 'light');

      expect(await database.db.userDao.getPreference('theme'), 'light');
      expect(await database.db.userDao.getPreference('missing'), isNull);
      expect(
        await database.db.select(database.db.userPreferences).get(),
        hasLength(1),
      );
    });

    test('device-binding.upsert-orders-and-deactivates', () async {
      final olderAt = DateTime(2026, 1, 1);
      final newerAt = DateTime(2026, 1, 2);
      await database.db.userDao.saveDeviceBinding(
        DeviceBindingsCompanion.insert(
          deviceId: 'older',
          deviceName: '旧设备',
          boundAt: Value(olderAt),
        ),
      );
      final older = (await database.db.userDao.getAllDeviceBindings()).single;
      await database.db.userDao.saveDeviceBinding(
        DeviceBindingsCompanion(
          id: Value(older.id),
          deviceId: const Value('older'),
          deviceName: const Value('更新后的旧设备'),
          boundAt: Value(olderAt),
          isActive: const Value(true),
        ),
      );
      await database.db.userDao.saveDeviceBinding(
        DeviceBindingsCompanion.insert(
          deviceId: 'newer',
          deviceName: '新设备',
          boundAt: Value(newerAt),
        ),
      );

      expect(
        (await database.db.userDao.getAllDeviceBindings()).map(
          (binding) => binding.deviceId,
        ),
        ['newer', 'older'],
      );
      expect(
        (await database.db.userDao.getAllDeviceBindings()).last.deviceName,
        '更新后的旧设备',
      );
      await database.db.userDao.deactivateAllBindings();

      expect(await database.db.userDao.getActiveDeviceBinding(), isNull);
      expect(
        (await database.db.userDao.getAllDeviceBindings()).every(
          (binding) => !binding.isActive,
        ),
        isTrue,
      );
    });

    test(
      'device-binding.retains-logical-platform-and-serial-identities',
      () async {
        await database.db.userDao.saveDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'legacy-platform-id',
            logicalDeviceId: const Value('omao.one:SN-9'),
            platformDeviceId: const Value('AA:BB:CC:DD:EE:FF'),
            serialNumber: const Value('SN-9'),
            deviceName: 'OMAO Test',
          ),
        );

        final binding = (await database.db.userDao.getActiveDeviceBinding())!;
        expect(binding.deviceId, 'legacy-platform-id');
        expect(binding.logicalDeviceId, 'omao.one:SN-9');
        expect(binding.platformDeviceId, 'AA:BB:CC:DD:EE:FF');
        expect(binding.serialNumber, 'SN-9');
      },
    );
  });
}
