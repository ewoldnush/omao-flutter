import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/features/device/data/device_product_history_repository_impl.dart';

import '../../../support/fake_user_storage.dart';
import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDatabase database;
  late DeviceProductHistoryRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = DeviceProductHistoryRepositoryImpl(database.db.userDao);
  });

  tearDown(() => resources.dispose());

  test('device.product-history.record.preserves-first-connection', () async {
    final firstOneConnection = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final latestOneConnection = DateTime.utc(2026, 2, 3, 4, 5, 6);
    final mioConnection = DateTime.utc(2026, 3, 4, 5, 6, 7);

    await repository.recordProductConnected(
      product: OmaoProductId.omaoOne,
      connectedAt: firstOneConnection,
      deviceId: '  one-first-device  ',
      deviceName: '  OMAO-ONE  ',
    );
    await repository.recordProductConnected(
      product: OmaoProductId.omaoMio,
      connectedAt: mioConnection,
      deviceId: '   ',
    );
    await repository.recordProductConnected(
      product: OmaoProductId.omaoOne,
      connectedAt: latestOneConnection,
      deviceId: 'one-latest-device',
      deviceName: 'OMAO-ONE (latest)',
    );

    final histories = await repository.getConnectedProductHistories();
    final one = histories.singleWhere(
      (history) => history.product == OmaoProductId.omaoOne,
    );
    final mio = histories.singleWhere(
      (history) => history.product == OmaoProductId.omaoMio,
    );

    expect(histories, hasLength(2));
    expect(one.firstConnectedAt.isAtSameMomentAs(firstOneConnection), isTrue);
    expect(one.lastConnectedAt.isAtSameMomentAs(latestOneConnection), isTrue);
    expect(one.lastDeviceId, 'one-latest-device');
    expect(one.lastDeviceName, 'OMAO-ONE (latest)');
    expect(mio.firstConnectedAt.isAtSameMomentAs(mioConnection), isTrue);
    expect(mio.lastConnectedAt.isAtSameMomentAs(mioConnection), isTrue);
    expect(mio.lastDeviceId, isNull);
    expect(mio.lastDeviceName, isNull);
  });

  test(
    'device.product-history.record.failure-preserves-existing-history',
    () async {
      final firstConnection = DateTime.utc(2026, 1, 2, 3, 4, 5);
      await repository.recordProductConnected(
        product: OmaoProductId.omaoOne,
        connectedAt: firstConnection,
        deviceId: 'one-device',
        deviceName: 'OMAO-ONE',
      );
      await database.db.customStatement('''
        CREATE TRIGGER abort_device_product_history_update
        BEFORE UPDATE ON controller_product_histories
        WHEN NEW.product_code = 'omao_one'
        BEGIN
          SELECT RAISE(ABORT, 'injected product history failure');
        END
      ''');

      await expectLater(
        repository.recordProductConnected(
          product: OmaoProductId.omaoOne,
          connectedAt: DateTime.utc(2026, 2, 3, 4, 5, 6),
          deviceId: 'new-device',
          deviceName: 'New OMAO-ONE',
        ),
        throwsA(anything),
      );

      final history = (await repository.getConnectedProductHistories()).single;
      expect(
        history.firstConnectedAt.isAtSameMomentAs(firstConnection),
        isTrue,
      );
      expect(history.lastConnectedAt.isAtSameMomentAs(firstConnection), isTrue);
      expect(history.lastDeviceId, 'one-device');
      expect(history.lastDeviceName, 'OMAO-ONE');
    },
  );

  test('device.product-history.record.rejects-expired-write-lease', () async {
    final coordinator = UserDatabaseWriteCoordinator();
    final coordinatedRepository = DeviceProductHistoryRepositoryImpl(
      database.db.userDao,
      writeCoordinator: coordinator,
    );
    await coordinator.invalidateAndWaitForIdle();

    await expectLater(
      coordinatedRepository.recordProductConnected(
        product: OmaoProductId.omaoMio,
        connectedAt: DateTime.utc(2026, 1, 2),
      ),
      throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
    );

    expect(await coordinatedRepository.getConnectedProductHistories(), isEmpty);
  });

  test('device.product-history.record.isolated-by-user-storage', () async {
    final storageFixture = resources.own(
      await FakeUserStorage.create(),
      (value) => value.dispose(),
    );
    final firstUserStorage = await storageFixture.open('history-user-one');
    final secondUserStorage = await storageFixture.open('history-user-two');
    final firstUserRepository = DeviceProductHistoryRepositoryImpl(
      firstUserStorage.db.userDao,
    );
    final secondUserRepository = DeviceProductHistoryRepositoryImpl(
      secondUserStorage.db.userDao,
    );

    await firstUserRepository.recordProductConnected(
      product: OmaoProductId.omaoOne,
      connectedAt: DateTime.utc(2026, 1, 2),
      deviceId: 'one-device',
    );

    expect(
      await firstUserRepository.getConnectedProductHistories(),
      hasLength(1),
    );
    expect(await secondUserRepository.getConnectedProductHistories(), isEmpty);
  });
}
