import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/database/app_database.dart'
    show FavoriteSlotsCompanion, WaveformsCompanion;
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/device_binding.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/usage_log.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
  });

  tearDown(() => resources.dispose());

  test(
    'controller.config.mio-storage.starts-with-isolated-configuration',
    () async {
      final mioRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        configurationScope: ConfigurationScope.omaoMio,
      );
      expect(await repository.getAllWaveforms(), isEmpty);
      expect(await repository.getAllFavoriteSlots(), isEmpty);
      expect(await mioRepository.getAllWaveforms(), isEmpty);
      expect(await mioRepository.getAllFavoriteSlots(), isEmpty);
      expect(
        await mioRepository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test('controller.config.mio-remote-swing.rejects-without-write', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    const snapshot = WaveformConfigSnapshot(
      channel: WaveformChannel.swing,
      slots: [],
    );

    final outcome = await mioRepository.applyLatestRemoteChannelConfig(
      snapshot: snapshot,
      expectedLocal: WaveformConfigLocalGuard(
        channel: WaveformChannel.swing,
        hash: snapshot.hash,
        revision: 0,
      ),
    );

    expect(outcome, WaveformConfigCloudApplyOutcome.invalid);
    expect(await mioRepository.getAllWaveforms(), isEmpty);
    expect(
      await database.controllerDaoFor().getWaveformConfigSyncState('swing'),
      isNull,
    );
  });

  test('controller.config.scope.isolates-writes-and-reset', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    final oneId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'ONE vibration',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final mioId = await mioRepository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'MIO vibration',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );

    expect((await repository.getAllWaveforms()).map((item) => item.id), [
      oneId,
    ]);
    expect((await mioRepository.getAllWaveforms()).map((item) => item.id), [
      mioId,
    ]);
    await expectLater(mioRepository.deleteWaveform(oneId), throwsArgumentError);
    expect(await repository.getWaveformById(oneId), isNotNull);

    await mioRepository.resetWaveformConfigurationToOfficialDefaults();

    expect(await repository.getWaveformById(oneId), isNotNull);
    expect(
      (await mioRepository.getAllWaveforms()).every(
        (waveform) => waveform.channel == WaveformChannel.vibration,
      ),
      isTrue,
    );
  });

  test('controller.config.mio-swing.rejects-local-write', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );

    await expectLater(
      mioRepository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'Unsupported swing',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      ),
      throwsArgumentError,
    );
    expect(await mioRepository.getAllWaveforms(), isEmpty);
  });

  test(
    'device.storage.scope.repository.rejects-mio-swing-configuration',
    () async {
      final mioRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        configurationScope: ConfigurationScope.omaoMio,
      );
      final swingId = await database.controllerDaoFor().insertWaveform(
        WaveformsCompanion.insert(
          waveformKey: 'custom:legacy-swing',
          name: 'legacy swing',
          channel: 'swing',
          kind: const Value('custom'),
          isBuiltIn: const Value(false),
        ),
      );
      await database.db
          .into(database.db.favoriteSlots)
          .insert(
            FavoriteSlotsCompanion.insert(
              channel: 'swing',
              page: 0,
              slotIndex: 0,
              waveformId: swingId,
            ),
          );

      expect(await mioRepository.getAllWaveforms(), isEmpty);
      expect(await mioRepository.getAllFavoriteSlots(), isEmpty);
      expect(await mioRepository.getWaveformById(swingId), isNull);
      expect(
        await mioRepository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isEmpty,
      );
      expect(
        () => mioRepository.setFavoriteSlot(
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: swingId,
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => mioRepository.removeFavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => mioRepository.ensureLocalChannelConfig(WaveformChannel.swing),
        throwsArgumentError,
      );
      expect(
        () => mioRepository.syncChannelConfigFromRemoteResponse(
          WaveformChannel.swing,
          const <String, dynamic>{'slots': <dynamic>[]},
        ),
        throwsArgumentError,
      );
    },
  );

  test('controller.config.mio-swing.rejects-catalog-write', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );

    expect(
      () => mioRepository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(
          const Waveform(
            id: 0,
            waveformKey: 'official:swing-test',
            officialKey: 'official:swing-test',
            name: 'Unsupported official swing',
            channel: WaveformChannel.swing,
            kind: WaveformKind.official,
            isBuiltIn: true,
          ),
        ),
      ]),
      throwsArgumentError,
    );
    expect(await mioRepository.getAllWaveforms(), isEmpty);
  });

  test('device.binding.capability-version.persists-and-updates', () async {
    final binding = DeviceBinding(
      deviceId: 'one-platform',
      logicalDeviceId: 'one-logical',
      profileId: OmaoOneBleProfileConfiguration.profileId,
      capabilityVersion: 1,
      deviceName: 'ONE',
      boundAt: DateTime(2026, 1, 1),
      identityStatus: DeviceBindingIdentityStatus.resolved,
    );
    await repository.saveDeviceBinding(binding);
    expect(
      (await repository.getDeviceBinding('one-logical'))?.capabilityVersion,
      1,
    );
    await repository.saveDeviceBinding(binding.copyWith(capabilityVersion: 2));
    expect(
      (await repository.getDeviceBinding('one-logical'))?.capabilityVersion,
      2,
    );
    expect(await repository.getAllDeviceBindings(), hasLength(1));
  });

  test('controller.device-binding.save.preserves-products', () async {
    await repository.saveDeviceBinding(
      DeviceBinding(
        deviceId: 'one-platform',
        logicalDeviceId: 'one-logical',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        deviceName: 'ONE',
        boundAt: DateTime(2026, 1, 1),
        identityStatus: DeviceBindingIdentityStatus.resolved,
      ),
    );
    await repository.saveDeviceBinding(
      DeviceBinding(
        deviceId: 'mio-platform',
        logicalDeviceId: 'mio-logical',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        deviceName: 'MIO',
        boundAt: DateTime(2026, 1, 2),
        identityStatus: DeviceBindingIdentityStatus.resolved,
      ),
    );

    expect(
      (await repository.getActiveDeviceBindings())
          .map((binding) => binding.logicalDeviceId)
          .toSet(),
      {'one-logical', 'mio-logical'},
    );

    await repository.saveDeviceBinding(
      DeviceBinding(
        deviceId: 'one-platform-new',
        logicalDeviceId: 'one-logical',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        deviceName: 'ONE updated',
        boundAt: DateTime(2026, 1, 3),
        identityStatus: DeviceBindingIdentityStatus.resolved,
      ),
    );

    final one = await repository.getDeviceBinding('one-logical');
    final mio = await repository.getDeviceBinding('mio-logical');
    expect(one?.deviceName, 'ONE updated');
    expect(one?.deviceId, 'one-platform-new');
    expect(mio?.deviceName, 'MIO');
    expect((await repository.getAllDeviceBindings()), hasLength(2));
  });

  test(
    'controller.device-binding.write-token.protects-newer-binding',
    () async {
      final first = await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'one-platform',
          logicalDeviceId: 'one-logical',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'ONE',
          boundAt: DateTime(2026, 1, 1),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      final second = await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'one-platform-new',
          logicalDeviceId: 'one-logical',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          deviceName: 'ONE newer session',
          boundAt: DateTime(2026, 1, 2),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );

      expect(
        await repository.deleteBindingIfWriteTokenMatches(
          first.logicalDeviceId,
          first.writeToken,
        ),
        isFalse,
      );
      expect(
        (await repository.getDeviceBinding('one-logical'))?.deviceName,
        'ONE newer session',
      );
      expect(
        await repository.deleteBindingIfWriteTokenMatches(
          second.logicalDeviceId,
          second.writeToken,
        ),
        isTrue,
      );
      expect(await repository.getDeviceBinding('one-logical'), isNull);
    },
  );

  test(
    'controller.device-binding.replace-product.keeps-other-product',
    () async {
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'one-old-platform',
          logicalDeviceId: 'one-old-logical',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'ONE old',
          boundAt: DateTime(2026, 1, 1),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'mio-platform',
          logicalDeviceId: 'mio-logical',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'MIO',
          boundAt: DateTime(2026, 1, 2),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'one-new-platform',
          logicalDeviceId: 'one-new-logical',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'ONE new',
          boundAt: DateTime(2026, 1, 3),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );

      expect(await repository.getDeviceBinding('one-old-logical'), isNull);
      expect(
        (await repository.getDeviceBinding('one-new-logical'))?.deviceName,
        'ONE new',
      );
      expect(
        (await repository.getDeviceBinding('mio-logical'))?.deviceName,
        'MIO',
      );
    },
  );

  test('controller.device-binding.save.rejects-unresolved-identity', () async {
    await expectLater(
      repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'platform-id',
          deviceName: 'Missing logical id',
          boundAt: DateTime(2026),
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'platform-id',
          logicalDeviceId: 'logical-id',
          deviceName: 'Missing profile id',
          boundAt: DateTime(2026),
        ),
      ),
      throwsArgumentError,
    );

    expect(await repository.getActiveDeviceBindings(), isEmpty);
  });

  test(
    'controller.device-binding.unknown-profile.keeps-independent-bindings',
    () async {
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'unknown-a',
          logicalDeviceId: 'unknown-logical-a',
          profileId: 'future.unknown.profile',
          deviceName: 'Unknown A',
          boundAt: DateTime(2026, 1, 1),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      await repository.saveDeviceBinding(
        DeviceBinding(
          deviceId: 'unknown-b',
          logicalDeviceId: 'unknown-logical-b',
          profileId: 'future.unknown.profile',
          deviceName: 'Unknown B',
          boundAt: DateTime(2026, 1, 2),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );

      expect(
        (await repository.getActiveDeviceBindings())
            .map((binding) => binding.logicalDeviceId)
            .toSet(),
        {'unknown-logical-a', 'unknown-logical-b'},
      );
    },
  );

  test(
    'controller.config.reset-to-official-defaults.clears-only-waveform-configuration',
    () async {
      await repository.initializeOfficialCatalog();
      final customId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'will be removed by reset',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 75)],
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: customId,
        ),
      );
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      await repository.insertUsageLog(
        UsageLog(
          id: 0,
          startTime: DateTime(2026),
          signalMode: 'swing',
          waveformId: '$customId',
          intensityLevel: 50,
          durationMs: 1000,
        ),
      );

      await repository.resetWaveformConfigurationToOfficialDefaults();

      expect(
        (await repository.getAllWaveforms()).where(
          (waveform) => waveform.name == 'will be removed by reset',
        ),
        isEmpty,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isNotEmpty,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isNotEmpty,
      );
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
      );
      expect((await repository.getUnsynced()).map((log) => log.waveformId), [
        '$customId',
      ]);
    },
  );

  test(
    'controller.config.reset-to-official-defaults.rolls-back-on-local-restore-failure',
    () async {
      final customId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'must survive failed reset',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 1000, value: 80)],
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: customId,
        ),
      );
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      await database.db.customStatement('''
        CREATE TRIGGER abort_official_reset
        BEFORE INSERT ON waveforms
        WHEN NEW.official_key IS NOT NULL
        BEGIN
          SELECT RAISE(ABORT, 'injected official reset failure');
        END
      ''');

      await expectLater(
        repository.resetWaveformConfigurationToOfficialDefaults(),
        throwsA(anything),
      );

      final custom = await repository.getWaveformById(customId);
      expect(custom?.name, 'must survive failed reset');
      expect(custom?.keyframes, [
        const WaveformKeyframe(timeMs: 1000, value: 80),
      ]);
      expect(
        (await repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        )).map((slot) => slot.waveformId),
        contains(customId),
      );
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.check.same-hash-records-success-without-pending',
    () async {
      final snapshot = _snapshot('same');
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: snapshot,
        localHash: snapshot.hash,
      );

      final state = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState('swing');
      expect(state?.lastSeenRemoteHash, snapshot.hash);
      expect(state?.lastSuccessfulCheckAt, isNotNull);
      expect(state?.pendingRemoteHash, isNull);
      expect(state?.pendingRemoteSnapshot, isNull);
    },
  );

  test(
    'controller.config.write-coordinator-serializes-shared-outbox-writes',
    () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final firstRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: coordinator,
      );
      final secondRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: coordinator,
      );

      final uploads = await Future.wait([
        firstRepository.enqueueLatestLocalUpload(WaveformChannel.swing),
        secondRepository.enqueueLatestLocalUpload(WaveformChannel.swing),
      ]);

      expect(
        uploads.map((upload) => upload.revision).toList()..sort(),
        [1, 2],
        reason: '同一用户库的并发待上传写入必须串行递增，不能丢失 revision',
      );
    },
  );

  test(
    'controller.config.write-coordinator.serializes-catalog-initialization-and-remote-apply',
    () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final coordinatedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: coordinator,
      );
      await coordinatedRepository.initializeOfficialCatalog();
      final remote = _completeSnapshot('remote while catalog initializes');
      final guard = await coordinatedRepository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      final initializing = coordinatedRepository.initializeOfficialCatalog();
      final applying = coordinatedRepository.applyLatestRemoteChannelConfig(
        snapshot: remote,
        expectedLocal: guard,
      );
      await initializing;

      expect(await applying, WaveformConfigCloudApplyOutcome.applied);
      final local = await coordinatedRepository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      expect(local.slots.first.name, remote.slots.first.name);
      expect(local.slots.first.waveformKey, startsWith('custom:'));
      expect(
        (await coordinatedRepository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == remote.slots.first.name),
        hasLength(1),
      );
    },
  );

  test(
    'controller.config.write-coordinator.serializes-catalog-initialization-and-outbox-write',
    () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final coordinatedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: coordinator,
      );

      final results = await Future.wait([
        coordinatedRepository.initializeOfficialCatalog(),
        coordinatedRepository.enqueueLatestLocalUpload(WaveformChannel.swing),
      ]);
      final upload = results.last as PendingWaveformConfigUpload;

      expect(upload.revision, 1);
      expect(upload.snapshot.slots, hasLength(12));
      expect(
        upload.snapshot.slots.where((slot) => slot.officialKey != null),
        isNotEmpty,
      );
      expect(
        (await coordinatedRepository.getPendingLocalUpload(
          WaveformChannel.swing,
        ))?.snapshot.hash,
        upload.snapshot.hash,
      );
    },
  );

  test(
    'controller.write-coordinator-rejects-local-config-and-device-binding-writes-after-lease-expiry',
    () async {
      final coordinator = UserDatabaseWriteCoordinator();
      final coordinatedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: coordinator,
      );
      await coordinator.invalidateAndWaitForIdle();

      await expectLater(
        coordinatedRepository.ensureLocalChannelConfig(WaveformChannel.swing),
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );
      await expectLater(
        coordinatedRepository.syncChannelConfigFromRemoteResponse(
          WaveformChannel.swing,
          const {
            'code': 200,
            'data': {
              'optionalWaveformsData': [
                {'waveformName': 'queued remote waveform'},
              ],
            },
          },
        ),
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );
      await expectLater(
        coordinatedRepository.saveDeviceBinding(
          DeviceBinding(
            deviceId: 'device-1',
            deviceName: 'Test device',
            boundAt: DateTime(2026),
          ),
        ),
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );

      expect(await database.db.userDao.getAllDeviceBindings(), isEmpty);
      expect(
        await database.controllerDaoFor().getWaveformsByChannel('swing'),
        isEmpty,
      );
    },
  );

  test(
    'controller.device-binding.save.failure-preserves-replaced-product',
    () async {
      await database.db.customStatement('''
      INSERT INTO device_bindings
        (device_id, logical_device_id, profile_id, identity_status, device_name, is_active)
      VALUES ('old-device', 'old-logical', 'omao.dual-motor.legacy-v1', 'resolved', 'Old device', 1)
    ''');
      await database.db.customStatement('''
      CREATE TRIGGER abort_blocked_device_binding
      BEFORE INSERT ON device_bindings
      WHEN NEW.device_id = 'blocked-device'
      BEGIN
        SELECT RAISE(ABORT, 'injected binding failure');
      END
    ''');

      await expectLater(
        repository.saveDeviceBinding(
          DeviceBinding(
            deviceId: 'blocked-device',
            logicalDeviceId: 'blocked-logical',
            profileId: OmaoOneBleProfileConfiguration.profileId,
            deviceName: 'Blocked device',
            boundAt: DateTime(2026),
            identityStatus: DeviceBindingIdentityStatus.resolved,
          ),
        ),
        throwsA(anything),
      );

      final active = await repository.getDeviceBinding('old-logical');
      expect(active?.deviceId, 'old-device');
      expect(active?.isActive, isTrue);
    },
  );

  test(
    'controller.config.check.different-hash-persists-pending-snapshot',
    () async {
      final snapshot = _snapshot('remote');
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: snapshot,
        localHash: 'local-hash',
      );

      final state = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState('swing');
      expect(state?.pendingRemoteHash, snapshot.hash);
      expect(state?.pendingRemoteSnapshot, snapshot.canonicalJson);
      expect(state?.pendingRemoteFetchedAt, isNotNull);
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNotNull,
      );
    },
  );

  test('controller.config.check.invalid-response-keeps-local-slots', () async {
    final localId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'local',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localId,
      ),
    );

    final decoded = await repository.decodeRemoteChannelConfigSnapshot(
      WaveformChannel.swing,
      const {
        'code': 200,
        'data': {
          'optionalWaveformsData': [
            {'waveformName': 'remote', 'officialKey': 'missing-key'},
          ],
        },
      },
    );

    expect(decoded, isNull);
    expect(await repository.getFavoriteSlotsByChannel(WaveformChannel.swing), [
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localId,
      ),
    ]);
  });

  test('controller.config.session.clear-remote-check-cache', () async {
    final snapshot = _snapshot('previous-session');
    await repository.recordRemoteChannelCheck(
      channel: WaveformChannel.swing,
      remoteSnapshot: snapshot,
      localHash: 'a-different-local-hash',
    );
    final queued = await repository.enqueueLatestLocalUpload(
      WaveformChannel.swing,
    );

    await repository.clearRemoteChannelCheckCache(WaveformChannel.swing);

    final state = await database.controllerDaoFor().getWaveformConfigSyncState(
      'swing',
    );
    expect(state?.lastSeenRemoteHash, isNull);
    expect(state?.lastSuccessfulCheckAt, isNull);
    expect(state?.pendingRemoteHash, isNull);
    expect(state?.pendingRemoteSnapshot, isNull);
    expect(state?.lastSyncError, isNull);
    expect(state?.pendingLocalUploadRevision, queued.revision);
    expect(state?.pendingLocalUploadHash, queued.snapshot.hash);
  });

  test('controller.config.upload.coalesces-latest-local-revision', () async {
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'local upload',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveformId,
      ),
    );

    final first = await repository.enqueueLatestLocalUpload(
      WaveformChannel.swing,
    );
    final second = await repository.enqueueLatestLocalUpload(
      WaveformChannel.swing,
    );
    expect(second.revision, first.revision + 1);

    await repository.completePendingLocalUpload(
      WaveformChannel.swing,
      revision: first.revision,
      hash: first.snapshot.hash,
    );
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNotNull,
    );

    await repository.completePendingLocalUpload(
      WaveformChannel.swing,
      revision: second.revision,
      hash: second.snapshot.hash,
    );
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNull,
    );
  });

  test('controller.config.cloud-apply.commits-channel-atomically', () async {
    final oldId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'old slot',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final untouchedId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'not in favorites',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: oldId,
      ),
    );
    final remote = _completeSnapshot('cloud slot');
    await repository.recordRemoteChannelCheck(
      channel: WaveformChannel.swing,
      remoteSnapshot: remote,
      localHash: 'different',
    );

    expect(await repository.applyPendingRemoteChannelConfig(remote), isTrue);
    final local = await repository.getLocalChannelConfigSnapshot(
      WaveformChannel.swing,
    );
    expect(local.slots.first.name, remote.slots.first.name);
    expect(local.slots.first.waveformKey, startsWith('custom:'));
    expect(local.hash, remote.hash, reason: '应用云端配置后，本地规范化快照必须与远端 hash 收敛');
    expect(await repository.getWaveformById(untouchedId), isNotNull);
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNull,
    );
  });

  test(
    'controller.config.cloud-apply.same-custom-key-updates-in-place',
    () async {
      final originalId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '同 key 自定义',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 1000, value: 10)],
        ),
      );
      final original = (await repository.getWaveformById(originalId))!;
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: List.generate(
          12,
          (flatIndex) =>
              flatIndex == 0
                  ? WaveformConfigSlotSnapshot.custom(0, 0, '同 key 自定义', const [
                    [80, 0, 0, 0, 0, 0, 0, 0],
                  ], waveformKey: original.waveformKey)
                  : WaveformConfigSlotSnapshot.empty(
                    flatIndex ~/ 4,
                    flatIndex % 4,
                  ),
        ),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );

      final updated = await repository.getWaveformById(originalId);
      expect(updated?.id, originalId);
      expect(updated?.waveformKey, original.waveformKey);
      expect(
        updated?.keyframes,
        List.generate(
          8,
          (index) => WaveformKeyframe(
            timeMs: (index + 1) * 1000,
            value: index == 0 ? 80 : 0,
          ),
        ),
      );
    },
  );

  test(
    'controller.config.cloud-apply.keyed-same-name-different-key-replaces-local-custom',
    () async {
      final localId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '同名异 key',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 1000, value: 20)],
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: localId,
        ),
      );
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      final outcome = await repository.applyLatestRemoteChannelConfig(
        snapshot: _completeKeyedSnapshot(
          '同名异 key',
          'custom:remote-replacement',
        ),
        expectedLocal: guard,
      );

      expect(outcome, WaveformConfigCloudApplyOutcome.applied);
      expect(await repository.getWaveformById(localId), isNull);
      final replacement = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.name == '同名异 key');
      expect(replacement.waveformKey, 'custom:remote-replacement');
      expect(replacement.id, isNot(localId));
      expect(
        (await repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        )).first.waveformId,
        replacement.id,
      );
    },
  );

  test(
    'controller.config.cloud-apply.keyed-rename-preserves-referenced-old-key',
    () async {
      final oldId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '原 A',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 1000, value: 20)],
        ),
      );
      final old = (await repository.getWaveformById(oldId))!;
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: List.generate(
          12,
          (flatIndex) => switch (flatIndex) {
            0 => const WaveformConfigSlotSnapshot.custom(0, 0, '原 A', [
              [10, 0, 0, 0, 0, 0, 0, 0],
            ], waveformKey: 'custom:new-a'),
            1 => WaveformConfigSlotSnapshot.custom(0, 1, '改名后的 B', const [
              [20, 0, 0, 0, 0, 0, 0, 0],
            ], waveformKey: old.waveformKey),
            _ => WaveformConfigSlotSnapshot.empty(
              flatIndex ~/ 4,
              flatIndex % 4,
            ),
          },
        ),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );

      final renamed = await repository.getWaveformById(oldId);
      final newA = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.waveformKey == 'custom:new-a');
      expect(renamed?.waveformKey, old.waveformKey);
      expect(renamed?.name, '改名后的 B');
      expect(newA.name, '原 A');
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: newA.id,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 1,
            waveformId: oldId,
          ),
        ],
      );
    },
  );

  test('controller.config.cloud-apply.keyed-name-swap-is-atomic', () async {
    final firstId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: '交换 A',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final secondId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: '交换 B',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final first = (await repository.getWaveformById(firstId))!;
    final second = (await repository.getWaveformById(secondId))!;
    final guard = await repository.getLocalChannelConfigGuard(
      WaveformChannel.swing,
    );
    final snapshot = WaveformConfigSnapshot(
      channel: WaveformChannel.swing,
      slots: List.generate(
        12,
        (flatIndex) => switch (flatIndex) {
          0 => WaveformConfigSlotSnapshot.custom(0, 0, '交换 B', const [
            [10, 0, 0, 0, 0, 0, 0, 0],
          ], waveformKey: first.waveformKey),
          1 => WaveformConfigSlotSnapshot.custom(0, 1, '交换 A', const [
            [20, 0, 0, 0, 0, 0, 0, 0],
          ], waveformKey: second.waveformKey),
          _ => WaveformConfigSlotSnapshot.empty(flatIndex ~/ 4, flatIndex % 4),
        },
      ),
    );

    expect(
      await repository.applyLatestRemoteChannelConfig(
        snapshot: snapshot,
        expectedLocal: guard,
      ),
      WaveformConfigCloudApplyOutcome.applied,
    );
    expect((await repository.getWaveformById(firstId))?.name, '交换 B');
    expect((await repository.getWaveformById(secondId))?.name, '交换 A');
  });

  test(
    'controller.config.cloud-apply.keyed-name-swap-rolls-back-on-slot-failure',
    () async {
      final firstId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '回滚交换 A',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final secondId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '回滚交换 B',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final first = (await repository.getWaveformById(firstId))!;
      final second = (await repository.getWaveformById(secondId))!;
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      await database.db.customStatement('''
        CREATE TRIGGER fail_keyed_rename_slot_replace
        BEFORE INSERT ON favorite_slots
        WHEN NEW.channel = 'swing'
        BEGIN
          SELECT RAISE(ABORT, 'injected favorite-slot failure');
        END;
      ''');

      await expectLater(
        repository.applyLatestRemoteChannelConfig(
          snapshot: _keyedNameSwapSnapshot(
            first.waveformKey,
            second.waveformKey,
            firstName: '回滚交换 A',
            secondName: '回滚交换 B',
          ),
          expectedLocal: guard,
        ),
        throwsA(isA<Object>()),
      );

      expect((await repository.getWaveformById(firstId))?.name, '回滚交换 A');
      expect((await repository.getWaveformById(secondId))?.name, '回滚交换 B');
    },
  );

  test(
    'controller.config.cloud-apply.legacy-same-name-custom-overwrites-content',
    () async {
      final localId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '历史同名 custom',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 1000, value: 20)],
        ),
      );
      final before = (await repository.getWaveformById(localId))!;
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      final outcome = await repository.applyLatestRemoteChannelConfig(
        snapshot: _completeSnapshot('历史同名 custom'),
        expectedLocal: guard,
      );

      final updated = await repository.getWaveformById(localId);
      expect(outcome, WaveformConfigCloudApplyOutcome.applied);
      expect(updated?.waveformKey, before.waveformKey);
      expect(updated?.keyframes.first.value, 1);
    },
  );

  test(
    'controller.config.cloud-apply.legacy-new-custom-generates-local-key',
    () async {
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      final outcome = await repository.applyLatestRemoteChannelConfig(
        snapshot: _completeSnapshot('历史新 custom'),
        expectedLocal: guard,
      );

      final waveform = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((item) => item.name == '历史新 custom');
      expect(outcome, WaveformConfigCloudApplyOutcome.applied);
      expect(waveform.waveformKey, startsWith('custom:'));
      expect(
        (await repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        )).first.waveformId,
        waveform.id,
      );
    },
  );

  test(
    'controller.config.cloud-apply.legacy-official-wins-over-same-name-custom',
    () async {
      await repository.initializeOfficialCatalog();
      final official = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).firstWhere(
        (waveform) => waveform.effectiveKind == WaveformKind.official,
      );
      final customId = await repository.saveWaveform(
        Waveform(
          id: 0,
          name: official.name,
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = await repository.decodeRemoteChannelConfigSnapshot(
        WaveformChannel.swing,
        _remoteCustomResponse(name: official.name),
      );

      final outcome = await repository.applyLatestRemoteChannelConfig(
        snapshot: snapshot!,
        expectedLocal: guard,
      );

      expect(outcome, WaveformConfigCloudApplyOutcome.applied);
      expect(
        (await repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        )).first.waveformId,
        official.id,
      );
      expect(await repository.getWaveformById(customId), isNotNull);
    },
  );

  test(
    'controller.config.cloud-apply.accepts-complete-custom-metadata',
    () async {
      final createdAt = DateTime.utc(2024, 1, 2, 3, 4, 5);
      final updatedAt = DateTime.utc(2025, 6, 7, 8, 9, 10);
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = await repository.decodeRemoteChannelConfigSnapshot(
        WaveformChannel.swing,
        _remoteCustomResponse(
          name: '完整元数据',
          kind: 'custom',
          createdAt: createdAt,
          updatedAt: updatedAt,
        ),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot!,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );
      final waveform = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((item) => item.name == '完整元数据');
      expect(waveform.createdAt, isNotNull);
      expect(waveform.updatedAt, isNotNull);
      expect(waveform.createdAt?.toUtc(), isNot(createdAt));
      expect(waveform.updatedAt?.toUtc(), isNot(updatedAt));
    },
  );

  test(
    'controller.config.cloud-apply.accepts-custom-metadata-all-missing',
    () async {
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = await repository.decodeRemoteChannelConfigSnapshot(
        WaveformChannel.swing,
        _remoteCustomResponse(name: '元数据全缺失'),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot!,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );
      final waveform = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((item) => item.name == '元数据全缺失');
      expect(waveform.effectiveKind, WaveformKind.custom);
      expect(waveform.createdAt, isNotNull);
      expect(waveform.updatedAt, isNotNull);
    },
  );

  test(
    'controller.config.cloud-apply.accepts-partially-missing-custom-metadata',
    () async {
      final localId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '部分元数据',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final before = (await repository.getWaveformById(localId))!;
      final remoteUpdatedAt = DateTime.utc(2025, 2, 3, 4, 5, 6);
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = await repository.decodeRemoteChannelConfigSnapshot(
        WaveformChannel.swing,
        _remoteCustomResponse(name: '部分元数据', updatedAt: remoteUpdatedAt),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot!,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );
      final updated = await repository.getWaveformById(localId);
      expect(updated?.createdAt, before.createdAt);
      expect(updated?.updatedAt, isNotNull);
      expect(updated?.updatedAt?.toUtc(), isNot(remoteUpdatedAt));
    },
  );

  test(
    'controller.config.cloud-apply.local-duplicate-custom-auto-deduplicates-before-apply',
    () async {
      await database.db.customStatement('''
        INSERT INTO waveforms (
          waveform_key, name, channel, kind, is_built_in, created_at, updated_at
        ) VALUES
          ('custom:local-duplicate-a', '本地重复 custom', 'swing', 'custom', 0, 1, 1),
          ('custom:local-duplicate-b', '本地重复 custom', 'swing', 'custom', 0, 2, 2)
      ''');
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final remote = _completeSnapshot('修复后远端 custom');

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: remote,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );
      expect(await repository.getWaveformById(1), isNull);
      final retained = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.name == '本地重复 custom');
      expect(retained.waveformKey, 'custom:local-duplicate-b');
      expect(
        (await repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        )).single.waveformId,
        isPositive,
      );
    },
  );

  test(
    'controller.config.cloud-apply.rejects-custom-key-from-another-channel-before-write',
    () async {
      final vibrationId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '震动已有自定义',
          channel: WaveformChannel.vibration,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final vibration = (await repository.getWaveformById(vibrationId))!;
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      await expectLater(
        repository.applyLatestRemoteChannelConfig(
          snapshot: _completeKeyedSnapshot('远端摇摆自定义', vibration.waveformKey),
          expectedLocal: guard,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('belongs to another channel'),
          ),
        ),
      );

      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
      expect(
        (await repository.getWaveformById(vibrationId))?.waveformKey,
        vibration.waveformKey,
      );
    },
  );

  test(
    'controller.config.cloud-apply.rejects-custom-key-with-invalid-namespace-before-write',
    () async {
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      await expectLater(
        repository.applyLatestRemoteChannelConfig(
          snapshot: _completeKeyedSnapshot('非法 key 自定义', 'official.swing.1'),
          expectedLocal: guard,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('invalid namespace'),
          ),
        ),
      );

      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.cloud-apply.rejects-repeated-custom-key-before-write',
    () async {
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      const repeatedKey = 'custom:repeated-remote-key';
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: List.generate(
          12,
          (flatIndex) =>
              flatIndex == 0 || flatIndex == 1
                  ? WaveformConfigSlotSnapshot.custom(
                    0,
                    flatIndex,
                    '重复 key $flatIndex',
                    const [
                      [1, 0, 0, 0, 0, 0, 0, 0],
                    ],
                    waveformKey: repeatedKey,
                  )
                  : WaveformConfigSlotSnapshot.empty(
                    flatIndex ~/ 4,
                    flatIndex % 4,
                  ),
        ),
      );

      await expectLater(
        repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guard,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('repeated in one channel'),
          ),
        ),
      );

      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.cloud-apply.rejects-repeated-custom-name-before-write',
    () async {
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: List.generate(
          12,
          (flatIndex) =>
              flatIndex == 0 || flatIndex == 1
                  ? WaveformConfigSlotSnapshot.custom(
                    0,
                    flatIndex,
                    '同名远端 custom',
                    const [
                      [1, 0, 0, 0, 0, 0, 0, 0],
                    ],
                    waveformKey: 'custom:remote-$flatIndex',
                  )
                  : WaveformConfigSlotSnapshot.empty(
                    flatIndex ~/ 4,
                    flatIndex % 4,
                  ),
        ),
      );

      await expectLater(
        repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guard,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('name is repeated in one channel'),
          ),
        ),
      );

      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.cloud-apply.rejects-invalid-snapshot-without-write',
    () async {
      final localId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'local slot',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final localSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localId,
      );
      await repository.setFavoriteSlot(localSlot);
      const invalid = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: [WaveformConfigSlotSnapshot.empty(0, 0)],
      );

      expect(
        await repository.applyPendingRemoteChannelConfig(invalid),
        isFalse,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [localSlot],
      );
    },
  );

  test(
    'controller.config.cloud-apply.protects-local-change-after-dialog-guard',
    () async {
      final remote = _completeSnapshot('cloud slot');
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.swing,
      );

      // Simulates a local save after the conflict dialog opened. The current
      // content deliberately remains the same to prove the revision guard is
      // also enforced.
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final localBefore = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );

      final outcome = await repository.applyLatestRemoteChannelConfig(
        snapshot: remote,
        expectedLocal: guard,
      );

      expect(outcome, WaveformConfigCloudApplyOutcome.localChanged);
      expect(
        (await repository.getLocalChannelConfigSnapshot(
          WaveformChannel.swing,
        )).hash,
        localBefore.hash,
      );
      expect(
        (await repository.getPendingRemoteChannelConfig(
          WaveformChannel.swing,
        ))?.hash,
        remote.hash,
      );
      expect(
        (await repository.getPendingLocalUpload(
          WaveformChannel.swing,
        ))?.snapshot.hash,
        localBefore.hash,
      );
    },
  );

  test('controller.config.cloud-apply.failure-rolls-back-channel', () async {
    final oldId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'old slot',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final oldSlot = FavoriteSlot(
      channel: WaveformChannel.swing,
      page: 0,
      index: 0,
      waveformId: oldId,
    );
    await repository.setFavoriteSlot(oldSlot);
    final remote = _completeSnapshot('must roll back');
    await repository.recordRemoteChannelCheck(
      channel: WaveformChannel.swing,
      remoteSnapshot: remote,
      localHash: 'different',
    );
    await database.db.customStatement('''
      CREATE TRIGGER fail_remote_slot_replace
      BEFORE INSERT ON favorite_slots
      WHEN NEW.channel = 'swing'
      BEGIN
        SELECT RAISE(ABORT, 'injected favorite-slot failure');
      END;
    ''');

    await expectLater(
      repository.applyPendingRemoteChannelConfig(remote),
      throwsA(isA<Object>()),
    );

    expect(await repository.getFavoriteSlotsByChannel(WaveformChannel.swing), [
      oldSlot,
    ]);
    expect(
      (await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      )).hash,
      isNot(remote.hash),
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNotNull,
    );
    expect(
      (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).where((waveform) => waveform.name == 'must roll back'),
      isEmpty,
    );
  });
}

WaveformConfigSnapshot _snapshot(String name) => WaveformConfigSnapshot(
  channel: WaveformChannel.swing,
  slots: [
    WaveformConfigSlotSnapshot.custom(0, 0, name, const [
      [1, 0, 0, 0, 0, 0, 0, 0],
    ]),
  ],
);

WaveformConfigSnapshot _completeSnapshot(String name) => WaveformConfigSnapshot(
  channel: WaveformChannel.swing,
  slots: List.generate(
    12,
    (flatIndex) =>
        flatIndex == 0
            ? WaveformConfigSlotSnapshot.custom(0, 0, name, const [
              [1, 0, 0, 0, 0, 0, 0, 0],
            ])
            : WaveformConfigSlotSnapshot.empty(flatIndex ~/ 4, flatIndex % 4),
  ),
);

WaveformConfigSnapshot _completeKeyedSnapshot(
  String name,
  String waveformKey,
) => WaveformConfigSnapshot(
  channel: WaveformChannel.swing,
  slots: List.generate(
    12,
    (flatIndex) =>
        flatIndex == 0
            ? WaveformConfigSlotSnapshot.custom(0, 0, name, const [
              [1, 0, 0, 0, 0, 0, 0, 0],
            ], waveformKey: waveformKey)
            : WaveformConfigSlotSnapshot.empty(flatIndex ~/ 4, flatIndex % 4),
  ),
);

WaveformConfigSnapshot _keyedNameSwapSnapshot(
  String firstKey,
  String secondKey, {
  required String firstName,
  required String secondName,
}) => WaveformConfigSnapshot(
  channel: WaveformChannel.swing,
  slots: List.generate(
    12,
    (flatIndex) => switch (flatIndex) {
      0 => WaveformConfigSlotSnapshot.custom(0, 0, secondName, const [
        [10, 0, 0, 0, 0, 0, 0, 0],
      ], waveformKey: firstKey),
      1 => WaveformConfigSlotSnapshot.custom(0, 1, firstName, const [
        [20, 0, 0, 0, 0, 0, 0, 0],
      ], waveformKey: secondKey),
      _ => WaveformConfigSlotSnapshot.empty(flatIndex ~/ 4, flatIndex % 4),
    },
  ),
);

Map<String, dynamic> _remoteCustomResponse({
  required String name,
  String? kind,
  DateTime? createdAt,
  DateTime? updatedAt,
}) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      {
        'waveformName': name,
        if (kind != null) 'kind': kind,
        if (createdAt != null) 'createdAt': createdAt.toIso8601String(),
        if (updatedAt != null) 'updatedAt': updatedAt.toIso8601String(),
        'sliderValue': [
          {'value1': 80},
        ],
      },
    ],
  },
};
