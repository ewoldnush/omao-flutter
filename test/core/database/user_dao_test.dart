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

    test(
      'core.database.device-binding.upsert-logical-device.preserves-other-products',
      () async {
        final olderAt = DateTime(2026, 1, 1);
        final newerAt = DateTime(2026, 1, 2);
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'one-platform',
            logicalDeviceId: const Value('one-logical'),
            profileId: const Value('profile.one'),
            identityStatus: const Value('resolved'),
            writeToken: const Value('one-write-1'),
            deviceName: 'ONE',
            boundAt: Value(olderAt),
          ),
        );
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'mio-platform',
            logicalDeviceId: const Value('mio-logical'),
            profileId: const Value('profile.mio'),
            identityStatus: const Value('resolved'),
            writeToken: const Value('mio-write-1'),
            deviceName: 'MIO',
            boundAt: Value(newerAt),
          ),
        );

        expect(
          (await database.db.userDao.getActiveDeviceBindings()).map(
            (binding) => binding.logicalDeviceId,
          ),
          ['mio-logical', 'one-logical'],
        );
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'one-platform',
            logicalDeviceId: const Value('one-logical'),
            profileId: const Value('profile.one'),
            identityStatus: const Value('resolved'),
            writeToken: const Value('one-write-2'),
            deviceName: '更新后的 ONE',
            boundAt: Value(DateTime(2026, 1, 3)),
          ),
        );

        expect(
          (await database.db.userDao.getAllDeviceBindings())
              .where((binding) => binding.logicalDeviceId == 'one-logical')
              .single
              .deviceName,
          '更新后的 ONE',
        );
        expect(
          await database.db.userDao.getDeviceBinding('mio-logical'),
          isNotNull,
        );
        await database.db.userDao.deactivateBinding('one-logical');
        expect(
          await database.db.userDao.getDeviceBinding('one-logical'),
          isNull,
        );
        expect(
          (await database.db.userDao.getActiveDeviceBindings())
              .single
              .logicalDeviceId,
          'mio-logical',
        );
        expect(
          await database.db.userDao.deleteBindingIfWriteTokenMatches(
            'mio-logical',
            'stale-write',
          ),
          isFalse,
        );
        expect(
          await database.db.userDao.deleteBindingIfWriteTokenMatches(
            'mio-logical',
            'mio-write-1',
          ),
          isTrue,
        );
      },
    );

    test(
      'core.database.device-binding.delete-logical-device.preserves-other-products',
      () async {
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'one-platform',
            logicalDeviceId: const Value('one-logical'),
            profileId: const Value('profile.one'),
            identityStatus: const Value('resolved'),
            deviceName: 'ONE',
          ),
        );
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'mio-platform',
            logicalDeviceId: const Value('mio-logical'),
            profileId: const Value('profile.mio'),
            identityStatus: const Value('resolved'),
            deviceName: 'MIO',
          ),
        );

        await database.db.userDao.deleteBinding('one-logical');

        expect(
          await database.db.userDao.getDeviceBinding('one-logical'),
          isNull,
        );
        expect(
          (await database.db.userDao.getDeviceBinding('mio-logical'))
              ?.deviceName,
          'MIO',
        );
      },
    );

    test(
      'core.database.device-binding.identity-fields.persist',
      () async {
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'legacy-platform-id',
            logicalDeviceId: const Value('omao.one:SN-9'),
            platformDeviceId: const Value('AA:BB:CC:DD:EE:FF'),
            serialNumber: const Value('SN-9'),
            profileId: const Value('profile.one'),
            identityStatus: const Value('resolved'),
            writeToken: const Value('write-1'),
            deviceName: 'OMAO Test',
          ),
        );

        final binding =
            (await database.db.userDao.getDeviceBinding('omao.one:SN-9'))!;
        expect(binding.deviceId, 'legacy-platform-id');
        expect(binding.logicalDeviceId, 'omao.one:SN-9');
        expect(binding.platformDeviceId, 'AA:BB:CC:DD:EE:FF');
        expect(binding.serialNumber, 'SN-9');
        expect(binding.profileId, 'profile.one');
      },
    );

    test(
      'core.database.device-binding.compatibility-read.ignores-legacy',
      () async {
        await database.db.userDao.upsertResolvedDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'resolved-device',
            logicalDeviceId: const Value('resolved-logical'),
            profileId: const Value('profile.one'),
            identityStatus: const Value('resolved'),
            deviceName: 'Resolved ONE',
            boundAt: Value(DateTime(2026, 1, 1)),
          ),
        );
        await database.db.userDao.saveDeviceBinding(
          DeviceBindingsCompanion.insert(
            deviceId: 'legacy-device',
            deviceName: 'Legacy OMAO',
            boundAt: Value(DateTime(2026, 1, 2)),
          ),
        );

        final compatibilityBinding =
            await database.db.userDao.getActiveDeviceBinding();

        expect(compatibilityBinding?.logicalDeviceId, 'resolved-logical');
        expect(compatibilityBinding?.identityStatus, 'resolved');
      },
    );
  });
}
