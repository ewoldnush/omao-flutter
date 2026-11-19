import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestResources resources;
  late TestDatabase database;
  late DeviceBindingRepositoryImpl repository;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = DeviceBindingRepositoryImpl(database.db.userDao);
  });

  tearDown(() => resources.dispose());

  DeviceBinding binding({
    required String logicalDeviceId,
    required String profileId,
    String? deviceId,
    int? capabilityVersion = 1,
  }) => DeviceBinding(
    deviceId: deviceId ?? '$logicalDeviceId-platform',
    logicalDeviceId: logicalDeviceId,
    profileId: profileId,
    capabilityVersion: capabilityVersion,
    deviceName: logicalDeviceId,
    boundAt: DateTime.utc(2026, 1, 1),
    identityStatus: DeviceBindingIdentityStatus.resolved,
  );

  test('device.binding.save.persists-and-updates-capability-version', () async {
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
      ),
    );
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        capabilityVersion: 2,
      ),
    );

    final stored = await repository.getByLogicalDeviceId('one');
    expect(stored?.capabilityVersion, 2);
    expect(await repository.getActiveBindings(), hasLength(1));
  });

  test('device.binding.save.replaces-same-product-only', () async {
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'one-old',
        profileId: OmaoOneBleProfileConfiguration.profileId,
      ),
    );
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'mio',
        profileId: OmaoMioBleProfileConfiguration.profileId,
      ),
    );
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'one-new',
        profileId: OmaoOneBleProfileConfiguration.profileId,
      ),
    );

    expect(await repository.getByLogicalDeviceId('one-old'), isNull);
    expect(
      (await repository.getByLogicalDeviceId('one-new'))?.isActive,
      isTrue,
    );
    expect((await repository.getByLogicalDeviceId('mio'))?.isActive, isTrue);
  });

  test('device.binding.save.keeps-unknown-profiles-independent', () async {
    await repository.saveResolved(
      binding(logicalDeviceId: 'future-a', profileId: 'future.profile'),
    );
    await repository.saveResolved(
      binding(logicalDeviceId: 'future-b', profileId: 'future.profile'),
    );

    expect(
      (await repository.getActiveBindings())
          .map((binding) => binding.logicalDeviceId)
          .toSet(),
      {'future-a', 'future-b'},
    );
  });

  test('device.binding.save.rejects-unconfirmed-identity', () async {
    await expectLater(
      repository.saveResolved(
        DeviceBinding(
          deviceId: 'platform',
          deviceName: 'missing logical identity',
          boundAt: DateTime.utc(2026),
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.saveResolved(
        DeviceBinding(
          deviceId: 'platform',
          logicalDeviceId: 'logical',
          deviceName: 'missing profile identity',
          boundAt: DateTime.utc(2026),
        ),
      ),
      throwsArgumentError,
    );
    expect(await repository.getActiveBindings(), isEmpty);
  });

  test('resolved binding requires positive capability version', () async {
    for (final version in <int?>[null, 0, -1]) {
      await expectLater(
        repository.saveResolved(
          binding(
            logicalDeviceId: 'one',
            profileId: 'p',
            capabilityVersion: version,
          ),
        ),
        throwsArgumentError,
      );
    }
  });

  test(
    'incomplete stored identity is projected consistently as legacy',
    () async {
      await repository.saveResolved(
        binding(logicalDeviceId: 'one', profileId: 'p'),
      );
      for (final assignment in [
        "profile_id = ' '",
        'capability_version = NULL',
        'capability_version = 0',
      ]) {
        await database.db.customStatement(
          'UPDATE device_bindings SET profile_id = ?, capability_version = ? WHERE logical_device_id = ?',
          ['p', 1, 'one'],
        );
        await database.db.customStatement(
          'UPDATE device_bindings SET $assignment WHERE logical_device_id = ?',
          ['one'],
        );
        expect(
          (await repository.getByLogicalDeviceId('one'))!.identityStatus,
          DeviceBindingIdentityStatus.legacy,
        );
        expect(
          (await repository.getActiveBindings()).single.identityStatus,
          DeviceBindingIdentityStatus.legacy,
        );
      }
    },
  );

  test('device.binding.write-token.protects-newer-binding', () async {
    final first = await repository.saveResolved(
      binding(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        deviceId: 'old',
      ),
    );
    final second = await repository.saveResolved(
      binding(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        deviceId: 'new',
      ),
    );

    expect(
      await repository.deleteIfWriteTokenMatches(
        first.logicalDeviceId,
        first.writeToken,
      ),
      isFalse,
    );
    expect((await repository.getByLogicalDeviceId('one'))?.deviceId, 'new');
    expect(
      await repository.deleteIfWriteTokenMatches(
        second.logicalDeviceId,
        second.writeToken,
      ),
      isTrue,
    );
    expect(await repository.getByLogicalDeviceId('one'), isNull);
  });

  test('device.binding.save.failure-preserves-replaced-product', () async {
    await repository.saveResolved(
      binding(
        logicalDeviceId: 'one-old',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        deviceId: 'old',
      ),
    );
    await database.db.customStatement('''
      CREATE TRIGGER abort_new_binding
      BEFORE INSERT ON device_bindings
      WHEN NEW.device_id = 'blocked'
      BEGIN SELECT RAISE(ABORT, 'injected failure'); END
    ''');

    await expectLater(
      repository.saveResolved(
        binding(
          logicalDeviceId: 'one-new',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          deviceId: 'blocked',
        ),
      ),
      throwsA(anything),
    );
    expect(
      (await repository.getByLogicalDeviceId('one-old'))?.isActive,
      isTrue,
    );
  });

  test('device.binding.save.rejects-expired-write-lease', () async {
    final coordinator = UserDatabaseWriteCoordinator();
    final guarded = DeviceBindingRepositoryImpl(
      database.db.userDao,
      writeCoordinator: coordinator,
    );
    await coordinator.invalidateAndWaitForIdle();

    await expectLater(
      guarded.saveResolved(
        binding(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      ),
      throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
    );
    expect(await guarded.getActiveBindings(), isEmpty);
  });
}
