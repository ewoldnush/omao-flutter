import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_editing_session.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_sync_coordinator.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestResources resources;
  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late SessionLifecycle lifecycle;
  late WaveformConfigEditingSession editingSession;
  late WaveformConfigSyncCoordinator Function(ApiClient api) coordinatorFor;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (value) => value.close());
    repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    lifecycle = resources.own(SessionLifecycle(), (value) => value.dispose());
    editingSession = resources.own(
      WaveformConfigEditingSession(),
      (value) => value.dispose(),
    );
    await repository.initializeOfficialCatalog();
    lifecycle.beginSession('user-1');
    coordinatorFor =
        (api) => WaveformConfigSyncCoordinator(
          repository: repository,
          apiClient: api,
          lifecycle: lifecycle,
          editingSession: editingSession,
        );
  });

  tearDown(() => resources.dispose());

  test('controller.config.mio-sync.accepts-scope-bound-repository', () {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(ConfigurationScope.omaoMio),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    final coordinator = WaveformConfigSyncCoordinator(
      repository: mioRepository,
      apiClient: _RecordingConfigApiClient(),
      lifecycle: lifecycle,
      editingSession: editingSession,
      configurationScope: ConfigurationScope.omaoMio,
    );
    expect(coordinator, isNotNull);
  });

  test('controller.config.mio-sync.requests-scoped-vibration-only', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(ConfigurationScope.omaoMio),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    await mioRepository.initializeOfficialCatalog();
    final api = _RecordingConfigApiClient(
      getResponses: {
        ApiEndpoints.queryVibration: _response(
          'mio vibration',
          scope: ConfigurationScope.omaoMio,
        ),
      },
    );
    final coordinator = WaveformConfigSyncCoordinator(
      repository: mioRepository,
      apiClient: api,
      lifecycle: lifecycle,
      editingSession: editingSession,
      configurationScope: ConfigurationScope.omaoMio,
    );

    await coordinator.startForActiveSession();
    expect(api.getPaths, [ApiEndpoints.queryVibration]);
    expect(api.getQueries, [
      {'scope': ConfigurationScope.omaoMio.storageCode},
    ]);
  });

  test(
    'controller.config.mio-sync.rejects-unscoped-or-cross-scope-response',
    () async {
      final mioRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(ConfigurationScope.omaoMio),
        database.db.userDao,
        configurationScope: ConfigurationScope.omaoMio,
      );
      await mioRepository.initializeOfficialCatalog();
      final api = _RecordingConfigApiClient(
        getResponses: {
          // Missing scope remains legacy OMAO One data.
          ApiEndpoints.queryVibration: _response('legacy one vibration'),
        },
      );
      final coordinator = WaveformConfigSyncCoordinator(
        repository: mioRepository,
        apiClient: api,
        lifecycle: lifecycle,
        editingSession: editingSession,
        configurationScope: ConfigurationScope.omaoMio,
      );

      await coordinator.startForActiveSession();

      expect(api.getPaths, [ApiEndpoints.queryVibration]);
      expect(
        await mioRepository.getPendingRemoteChannelConfig(
          WaveformChannel.vibration,
        ),
        isNull,
      );
    },
  );

  test('controller.config.mio-sync.uploads-scoped-payload', () async {
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(ConfigurationScope.omaoMio),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    await mioRepository.initializeOfficialCatalog();
    final api = _RecordingConfigApiClient();
    final coordinator = WaveformConfigSyncCoordinator(
      repository: mioRepository,
      apiClient: api,
      lifecycle: lifecycle,
      editingSession: editingSession,
      configurationScope: ConfigurationScope.omaoMio,
    );

    final result = await coordinator.keepLatestLocal([
      WaveformChannel.vibration,
    ]);

    expect(result.failed, isEmpty);
    expect(api.postPaths, [ApiEndpoints.saveVibration]);
    expect(api.postBodies.single, isA<Map<String, dynamic>>());
    expect(
      (api.postBodies.single as Map<String, dynamic>)['scope'],
      ConfigurationScope.omaoMio.storageCode,
    );
  });

  test('controller.config.startup.fetches-channels-before-comparing', () async {
    final api = _RecordingConfigApiClient(delayedGets: true);
    final coordinator = coordinatorFor(api);

    final started = coordinator.startForActiveSession();
    await Future<void>.delayed(Duration.zero);
    expect(
      api.getPaths,
      containsAll([ApiEndpoints.querySwing, ApiEndpoints.queryVibration]),
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNull,
    );

    api.completeGet(ApiEndpoints.querySwing, _response('cloud swing'));
    api.completeGet(ApiEndpoints.queryVibration, _response('cloud vibration'));
    await started;

    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNotNull,
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.vibration),
      isNotNull,
    );
  });

  test('controller.config.startup.deduplicates-current-session', () async {
    final api = _RecordingConfigApiClient();
    final coordinator = coordinatorFor(api);

    await Future.wait([
      coordinator.startForActiveSession(),
      coordinator.startForActiveSession(),
    ]);

    expect(
      api.getPaths.where((path) => path == ApiEndpoints.querySwing),
      hasLength(1),
    );
    expect(
      api.getPaths.where((path) => path == ApiEndpoints.queryVibration),
      hasLength(1),
    );
  });

  test(
    'controller.config.startup.rejects-content-invalid-remote-custom-before-pending',
    () async {
      var stateChanges = 0;
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: {
              'code': 200,
              'data': {
                'optionalWaveformsData': [
                  {'waveformName': 'empty timeline', 'sliderValue': []},
                ],
              },
            },
            ApiEndpoints.queryVibration: _response('valid vibration'),
          },
        ),
        lifecycle: lifecycle,
        editingSession: editingSession,
        onStateChanged: () => stateChanges++,
      );

      await coordinator.startForActiveSession();

      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
      expect(
        await repository.getPendingRemoteChannelConfig(
          WaveformChannel.vibration,
        ),
        isNotNull,
      );
      expect(stateChanges, greaterThanOrEqualTo(2));
    },
  );

  test(
    'controller.config.startup.rejects-collection-conflicting-remote-custom-before-pending',
    () async {
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: _customResponse(const [
              ('duplicated custom', 'custom:remote-one'),
              ('duplicated custom', 'custom:remote-two'),
            ]),
            ApiEndpoints.queryVibration: _response('valid vibration'),
          },
        ),
        lifecycle: lifecycle,
        editingSession: editingSession,
      );

      await coordinator.startForActiveSession();

      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
      expect(
        await repository.getPendingRemoteChannelConfig(
          WaveformChannel.vibration,
        ),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.startup.rejects-duplicate-remote-slot-reference-before-pending',
    () async {
      final official = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).firstWhere(
        (waveform) => waveform.effectiveKind == WaveformKind.official,
      );
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: _officialResponse([
              official.waveformKey,
              official.waveformKey,
            ]),
            ApiEndpoints.queryVibration: _response('valid vibration'),
          },
        ),
        lifecycle: lifecycle,
        editingSession: editingSession,
      );

      await coordinator.startForActiveSession();

      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
      expect(
        await repository.getPendingRemoteChannelConfig(
          WaveformChannel.vibration,
        ),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.use-cloud.revalidates-invalid-content-before-apply',
    () async {
      final localBefore = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      final result = await coordinatorFor(
        _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: {
              'code': 200,
              'data': {
                'optionalWaveformsData': [
                  {'waveformName': 'empty timeline', 'sliderValue': []},
                ],
              },
            },
          },
        ),
      ).useLatestCloud([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(
        (await repository.getLocalChannelConfigSnapshot(
          WaveformChannel.swing,
        )).hash,
        localBefore.hash,
      );
    },
  );

  test(
    'controller.config.factory-reset.transport-failure-retains-official-defaults',
    () async {
      final customId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'local custom before reset',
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
          waveformId: customId,
        ),
      );

      final result =
          await coordinatorFor(
            _RecordingConfigApiClient(failGets: true),
          ).restoreFactoryDefaultsAndFetchRemote();

      expect(result, WaveformConfigFactoryResetResult.officialDefaultsRetained);
      expect(
        (await repository.getAllWaveforms()).where(
          (waveform) => waveform.name == 'local custom before reset',
        ),
        isEmpty,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isNotEmpty,
      );
    },
  );

  test(
    'controller.config.factory-reset.applies-valid-remote-configuration',
    () async {
      final result =
          await coordinatorFor(
            _RecordingConfigApiClient(
              getResponses: {
                ApiEndpoints.querySwing: _response('restored remote swing'),
                ApiEndpoints.queryVibration: _response(
                  'restored remote vibration',
                ),
              },
            ),
          ).restoreFactoryDefaultsAndFetchRemote();

      expect(
        result,
        WaveformConfigFactoryResetResult.remoteConfigurationApplied,
      );
      final swingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      expect(swingSlots, isNotEmpty);
      expect(
        (await repository.getWaveformById(swingSlots.first.waveformId))?.name,
        'restored remote swing',
      );
    },
  );

  test(
    'controller.config.factory-reset.invalid-remote-restores-official-defaults',
    () async {
      final result =
          await coordinatorFor(
            _RecordingConfigApiClient(
              getResponses: {
                ApiEndpoints.querySwing: _response('temporary remote swing'),
                ApiEndpoints.queryVibration: const {'code': 200, 'data': {}},
              },
            ),
          ).restoreFactoryDefaultsAndFetchRemote();

      expect(
        result,
        WaveformConfigFactoryResetResult.officialDefaultsAfterRemoteFailure,
      );
      expect(
        (await repository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == 'temporary remote swing'),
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
    },
  );

  test(
    'controller.config.factory-reset.remote-apply-database-failure-restores-official-defaults',
    () async {
      await database.db.customStatement('''
        CREATE TRIGGER abort_remote_vibration_waveform
        BEFORE INSERT ON waveforms
        WHEN NEW.name = 'remote vibration that fails to save'
        BEGIN
          SELECT RAISE(ABORT, 'injected remote apply failure');
        END
      ''');

      final result =
          await coordinatorFor(
            _RecordingConfigApiClient(
              getResponses: {
                ApiEndpoints.querySwing: _response('temporary remote swing'),
                ApiEndpoints.queryVibration: _response(
                  'remote vibration that fails to save',
                ),
              },
            ),
          ).restoreFactoryDefaultsAndFetchRemote();

      expect(
        result,
        WaveformConfigFactoryResetResult.officialDefaultsAfterRemoteFailure,
      );
      expect(
        (await repository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == 'temporary remote swing'),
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
    },
  );

  test(
    'controller.config.factory-reset.mixed-remote-result-keeps-default-for-unavailable-channel',
    () async {
      final result =
          await coordinatorFor(
            _RecordingConfigApiClient(
              failGetPaths: {ApiEndpoints.queryVibration},
              getResponses: {
                ApiEndpoints.querySwing: _response('available remote swing'),
              },
            ),
          ).restoreFactoryDefaultsAndFetchRemote();

      expect(
        result,
        WaveformConfigFactoryResetResult.remoteConfigurationApplied,
      );
      final swingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      expect(
        (await repository.getWaveformById(swingSlots.first.waveformId))?.name,
        'available remote swing',
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isNotEmpty,
      );
    },
  );

  test(
    'controller.config.factory-reset.network-wait-does-not-hold-database-write-lock',
    () async {
      final writeCoordinator = UserDatabaseWriteCoordinator();
      final coordinatedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: writeCoordinator,
      );
      final api = _RecordingConfigApiClient(delayedGets: true);
      final coordinator = WaveformConfigSyncCoordinator(
        repository: coordinatedRepository,
        apiClient: api,
        lifecycle: lifecycle,
        editingSession: editingSession,
      );

      final reset = coordinator.restoreFactoryDefaultsAndFetchRemote();
      await Future<void>.delayed(Duration.zero);
      expect(
        api.getPaths,
        containsAll([ApiEndpoints.querySwing, ApiEndpoints.queryVibration]),
      );

      final savedId = await coordinatedRepository
          .saveWaveform(
            const Waveform(
              id: 0,
              name: 'saved while reset fetch is pending',
              channel: WaveformChannel.swing,
              kind: WaveformKind.custom,
              isBuiltIn: false,
            ),
          )
          .timeout(const Duration(seconds: 1));
      expect(savedId, greaterThan(0));

      api.completeGet(ApiEndpoints.querySwing, _response('remote swing'));
      api.completeGet(
        ApiEndpoints.queryVibration,
        _response('remote vibration'),
      );
      await reset;
    },
  );

  test(
    'controller.config.factory-reset.discards-response-after-account-switch',
    () async {
      final api = _RecordingConfigApiClient(delayedGets: true);
      final reset = coordinatorFor(api).restoreFactoryDefaultsAndFetchRemote();
      await Future<void>.delayed(Duration.zero);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      api.completeGet(ApiEndpoints.querySwing, _response('old account swing'));
      api.completeGet(
        ApiEndpoints.queryVibration,
        _response('old account vibration'),
      );

      expect(await reset, WaveformConfigFactoryResetResult.cancelled);
      expect(
        (await repository.getAllWaveforms()).where(
          (waveform) => waveform.name == 'old account swing',
        ),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.factory-reset.account-switch-between-channels-restores-official-defaults',
    () async {
      var configDataChangedCount = 0;
      final blockingRepository = _BlockingVibrationApplyControllerRepository(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final coordinator = WaveformConfigSyncCoordinator(
        repository: blockingRepository,
        apiClient: _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: _response('old account remote swing'),
            ApiEndpoints.queryVibration: _response(
              'old account remote vibration',
            ),
          },
        ),
        lifecycle: lifecycle,
        editingSession: editingSession,
        onConfigDataChanged: () => configDataChangedCount++,
      );

      final reset = coordinator.restoreFactoryDefaultsAndFetchRemote();
      await blockingRepository.waitForVibrationApply();
      expect(
        (await repository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == 'old account remote swing'),
        isNotEmpty,
        reason: '切换前第一频道已经写入，才能覆盖半完成回滚分支',
      );

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      blockingRepository.releaseVibrationApply();

      expect(await reset, WaveformConfigFactoryResetResult.cancelled);
      expect(configDataChangedCount, 1, reason: '旧会话的二次默认重置不得刷新新会话 UI');
      for (final channel in WaveformChannel.values) {
        final waveforms = await repository.getWaveformsByChannel(channel);
        expect(
          waveforms.where(
            (waveform) => waveform.name.startsWith('old account remote'),
          ),
          isEmpty,
        );
        expect(await repository.getFavoriteSlotsByChannel(channel), isNotEmpty);
      }
    },
  );

  test(
    'controller.config.factory-reset.stale-invalid-response-skips-fallback-reset',
    () async {
      var configDataChangedCount = 0;
      final api = _RecordingConfigApiClient(delayedGets: true);
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: api,
        lifecycle: lifecycle,
        editingSession: editingSession,
        onConfigDataChanged: () => configDataChangedCount++,
      );
      final reset = coordinator.restoreFactoryDefaultsAndFetchRemote();
      await Future<void>.delayed(Duration.zero);
      expect(configDataChangedCount, 1);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      const invalid = {
        'code': 200,
        'data': {'optionalWaveformsData': <Map<String, dynamic>>[]},
      };
      api.completeGet(ApiEndpoints.querySwing, invalid);
      api.completeGet(ApiEndpoints.queryVibration, invalid);

      expect(await reset, WaveformConfigFactoryResetResult.cancelled);
      expect(configDataChangedCount, 1);
    },
  );

  test(
    'controller.config.pending.local-catch-up-clears-stale-snapshot',
    () async {
      final swingPayload = await repository.buildLocalChannelConfigSavePayload(
        WaveformChannel.swing,
      );
      final vibrationPayload = await repository
          .buildLocalChannelConfigSavePayload(WaveformChannel.vibration);
      final coordinator = coordinatorFor(
        _RecordingConfigApiClient(
          getResponses: {
            ApiEndpoints.querySwing: {'code': 200, 'data': swingPayload},
            ApiEndpoints.queryVibration: {
              'code': 200,
              'data': vibrationPayload,
            },
          },
        ),
      );
      await coordinator.startForActiveSession();
      final local = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: local,
        localHash: 'old-local-hash',
      );
      expect(
        (await repository.getPendingRemoteChannelConfig(
          WaveformChannel.swing,
        ))?.hash,
        (await repository.getLocalChannelConfigSnapshot(
          WaveformChannel.swing,
        )).hash,
      );

      expect(await coordinator.pendingForController(), isEmpty);
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
    },
  );

  test('controller.config.startup.discards-stale-session-result', () async {
    final delayedApi = _RecordingConfigApiClient(delayedGets: true);
    final coordinator = coordinatorFor(delayedApi);
    final firstSession = coordinator.startForActiveSession();
    await Future<void>.delayed(Duration.zero);

    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('user-2');
    final secondSession = coordinator.startForActiveSession();
    delayedApi.completeGet(ApiEndpoints.querySwing, _response('late A swing'));
    delayedApi.completeGet(
      ApiEndpoints.queryVibration,
      _response('late A vibration'),
    );
    await firstSession;
    await secondSession;
    expect(
      delayedApi.getPaths.where((path) => path == ApiEndpoints.querySwing),
      hasLength(2),
    );
    expect(
      await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
      isNotNull,
    );
  });

  test('controller.config.keep-local.uploads-latest-slot-snapshot', () async {
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'latest local waveform',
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
    final api = _RecordingConfigApiClient();

    final result = await coordinatorFor(
      api,
    ).keepLatestLocal([WaveformChannel.swing]);

    expect(result.failed, isEmpty);
    expect(api.postPaths, [ApiEndpoints.saveSwing]);
    expect(api.postBodies.single.toString(), contains('latest local waveform'));
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNull,
    );
  });

  test('controller.config.keep-local.does-not-mutate-waveforms', () async {
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'local waveform must remain intact',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 1000, value: 80)],
      ),
    );
    final originalWaveform = (await repository.getWaveformById(waveformId))!;
    final originalSlot = FavoriteSlot(
      channel: WaveformChannel.swing,
      page: 0,
      index: 0,
      waveformId: waveformId,
    );
    await repository.setFavoriteSlot(originalSlot);
    final originalSlots = await repository.getFavoriteSlotsByChannel(
      WaveformChannel.swing,
    );

    final result = await coordinatorFor(
      _RecordingConfigApiClient(),
    ).keepLatestLocal([WaveformChannel.swing]);

    expect(result.failed, isEmpty);
    expect(await repository.getWaveformById(waveformId), originalWaveform);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
      originalSlots,
    );
  });

  test(
    'controller.config.resolution.cloud-refetches-latest-snapshot',
    () async {
      final api = _RecordingConfigApiClient(
        getResponses: {
          ApiEndpoints.querySwing: _response('latest cloud waveform'),
        },
      );

      final result = await coordinatorFor(
        api,
      ).useLatestCloud([WaveformChannel.swing]);

      expect(result.failed, isEmpty);
      expect(api.getPaths, [ApiEndpoints.querySwing]);
      final slots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      expect(slots, isNotEmpty);
      expect(
        (await repository.getWaveformById(slots.single.waveformId))?.name,
        'latest cloud waveform',
      );
    },
  );

  test(
    'controller.config.use-cloud.discards-response-after-account-switch',
    () async {
      final api = _RecordingConfigApiClient(delayedGets: true);
      final resolving = coordinatorFor(
        api,
      ).useLatestCloud([WaveformChannel.swing]);
      await Future<void>.delayed(Duration.zero);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      api.completeGet(ApiEndpoints.querySwing, _response('old account cloud'));

      final result = await resolving;
      expect(result.cancelled, isTrue);
      expect(result.succeeded, isEmpty);
      expect(result.failed, isEmpty);
      expect(
        (await repository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == 'old account cloud'),
        isEmpty,
      );
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNull,
      );
    },
  );

  test(
    'controller.config.use-cloud.discards-completed-response-before-apply-after-account-switch',
    () async {
      final api = _RecordingConfigApiClient(delayedGets: true);
      final resolving = coordinatorFor(
        api,
      ).useLatestCloud([WaveformChannel.swing]);
      await Future<void>.delayed(Duration.zero);

      api.completeGet(
        ApiEndpoints.querySwing,
        _response('completed old cloud'),
      );
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');

      final result = await resolving;
      expect(result.cancelled, isTrue);
      expect(
        (await repository.getWaveformsByChannel(
          WaveformChannel.swing,
        )).where((waveform) => waveform.name == 'completed old cloud'),
        isEmpty,
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState('swing'),
        isNull,
      );
    },
  );

  test(
    'controller.config.resolution.records-specific-custom-key-rejection',
    () async {
      final vibrationId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'vibration-owned-key',
          channel: WaveformChannel.vibration,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final vibration = (await repository.getWaveformById(vibrationId))!;
      final api = _RecordingConfigApiClient(
        getResponses: {
          ApiEndpoints.querySwing: _keyedCustomResponse(
            'invalid cross-channel remote custom',
            vibration.waveformKey,
          ),
        },
      );

      final result = await coordinatorFor(
        api,
      ).useLatestCloud([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(
        (await database.controllerDaoFor().getWaveformConfigSyncState(
          'swing',
        ))?.lastSyncError,
        contains('belongs to another channel'),
      );
      expect(
        (await repository.getWaveformsByChannel(WaveformChannel.swing)).where(
          (waveform) => waveform.name == 'invalid cross-channel remote custom',
        ),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.cloud-apply.preserves-local-save-during-refetch',
    () async {
      final api = _RecordingConfigApiClient(delayedGets: true);
      final coordinator = coordinatorFor(api);
      final guards = await coordinator.captureLocalGuards([
        WaveformChannel.swing,
      ]);
      final resolving = coordinator.useLatestCloud([
        WaveformChannel.swing,
      ], expectedLocalGuards: guards);
      await Future<void>.delayed(Duration.zero);

      final localId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'saved while dialog was open',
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
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);

      api.completeGet(
        ApiEndpoints.querySwing,
        _response('fresh cloud waveform'),
      );
      final result = await resolving;

      expect(result.failed, isEmpty);
      expect(result.applied, isEmpty);
      expect(result.localChanged, [WaveformChannel.swing]);
      final slots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      final savedSlot = slots.singleWhere(
        (slot) => slot.page == 0 && slot.index == 0,
      );
      expect(
        (await repository.getWaveformById(savedSlot.waveformId))?.name,
        'saved while dialog was open',
      );
      expect(
        (await repository.getPendingLocalUpload(
          WaveformChannel.swing,
        ))?.snapshot.hash,
        isNotNull,
      );
    },
  );

  test(
    'controller.config.keep-local.retains-pending-after-upload-failure',
    () async {
      final api = _RecordingConfigApiClient(failPosts: true);
      final result = await coordinatorFor(
        api,
      ).keepLatestLocal([WaveformChannel.vibration]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.vibration]);
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.vibration),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.keep-local.discards-post-completion-after-account-switch',
    () async {
      final api = _DeferredPostApiClient();
      final remote =
          (await repository.decodeRemoteChannelConfigSnapshot(
            WaveformChannel.swing,
            _response('待确认远端配置'),
          ))!;
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: remote,
        localHash: 'different',
      );
      var stateChanged = 0;
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: api,
        lifecycle: lifecycle,
        editingSession: editingSession,
        onStateChanged: () => stateChanged++,
      );
      final resultFuture = coordinator.keepLatestLocal([WaveformChannel.swing]);
      await api.waitForPost();

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      api.completeNext();

      final result = await resultFuture;
      expect(result.cancelled, isTrue);
      expect(stateChanged, 0);
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNotNull,
      );
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.local-edit.does-not-clear-remote-pending-after-account-switch',
    () async {
      final writeCoordinator = UserDatabaseWriteCoordinator();
      final guardedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: writeCoordinator,
      );
      final remote =
          (await guardedRepository.decodeRemoteChannelConfigSnapshot(
            WaveformChannel.swing,
            _response('待确认远端配置'),
          ))!;
      await guardedRepository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: remote,
        localHash: 'different',
      );
      final editLease = lifecycle.activeLease!;
      var stateChanged = 0;
      final coordinator = WaveformConfigSyncCoordinator(
        repository: guardedRepository,
        apiClient: _RecordingConfigApiClient(),
        lifecycle: lifecycle,
        editingSession: editingSession,
        onStateChanged: () => stateChanged++,
      );
      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      final runningWrite = writeCoordinator.run<void>(
        'test.blocking-write',
        () async {
          writeStarted.complete();
          await releaseWrite.future;
        },
      );
      await writeStarted.future;

      final discarding = coordinator.discardRemotePendingAfterLocalEdit(
        WaveformChannel.swing,
        editLease: editLease,
      );

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      final invalidation = writeCoordinator.invalidateAndWaitForIdle();
      releaseWrite.complete();
      await runningWrite;
      await invalidation;
      await discarding;

      expect(stateChanged, 0);
      expect(
        await guardedRepository.getPendingRemoteChannelConfig(
          WaveformChannel.swing,
        ),
        isNotNull,
      );
    },
  );

  test(
    'controller.config.local-edit.does-not-refresh-data-after-account-switch',
    () async {
      final editLease = lifecycle.activeLease!;
      var dataChanged = 0;
      final coordinator = WaveformConfigSyncCoordinator(
        repository: repository,
        apiClient: _RecordingConfigApiClient(),
        lifecycle: lifecycle,
        editingSession: editingSession,
        onConfigDataChanged: () => dataChanged++,
      );

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');

      coordinator.notifyLocalConfigDataChanged(editLease: editLease);

      expect(dataChanged, 0);
    },
  );

  test('controller.config.upload.retries-after-network-recovery', () async {
    await coordinatorFor(
      _RecordingConfigApiClient(failPosts: true),
    ).keepLatestLocal([WaveformChannel.swing]);
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNotNull,
    );

    final recovered = coordinatorFor(_RecordingConfigApiClient());
    await recovered.retryPendingLocalUploads();

    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNull,
    );
  });

  test(
    'controller.config.upload.discards-post-completion-after-account-switch',
    () async {
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final api = _DeferredPostApiClient();
      final retrying = coordinatorFor(api).retryPendingLocalUploads();
      await api.waitForPost();
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final newest = await repository.getPendingLocalUpload(
        WaveformChannel.swing,
      );

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-2');
      api.completeNext();
      await retrying;

      final remaining = await repository.getPendingLocalUpload(
        WaveformChannel.swing,
      );
      expect(remaining?.revision, newest?.revision);
      expect(api.postPaths, hasLength(1));
    },
  );

  test(
    'controller.config.upload.coalesces-concurrent-retry-triggers',
    () async {
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final api = _DeferredPostApiClient();
      final coordinator = coordinatorFor(api);

      final first = coordinator.retryPendingLocalUploads();
      await api.waitForPost();
      final second = coordinator.retryPendingLocalUploads();
      await Future<void>.delayed(Duration.zero);

      expect(api.postPaths, hasLength(1));
      api.completeNext();
      await Future.wait([first, second]);
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
      );
    },
  );

  test(
    'controller.config.network-wait-does-not-hold-database-write-lock',
    () async {
      final writeCoordinator = UserDatabaseWriteCoordinator();
      final coordinatedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
        writeCoordinator: writeCoordinator,
      );
      final api = _DeferredPostApiClient();
      final syncCoordinator = WaveformConfigSyncCoordinator(
        repository: coordinatedRepository,
        apiClient: api,
        lifecycle: lifecycle,
        editingSession: editingSession,
      );

      final upload = syncCoordinator.keepLatestLocal([WaveformChannel.swing]);
      await api.waitForPost();

      final waveformId = await coordinatedRepository
          .saveWaveform(
            const Waveform(
              id: 0,
              name: 'saved while upload network is pending',
              channel: WaveformChannel.swing,
              kind: WaveformKind.custom,
              isBuiltIn: false,
            ),
          )
          .timeout(const Duration(seconds: 1));
      expect(waveformId, greaterThan(0));

      api.completeNext();
      await upload;
    },
  );

  test('controller.config.upload.restores-pending-after-restart', () async {
    await coordinatorFor(
      _RecordingConfigApiClient(failPosts: true),
    ).keepLatestLocal([WaveformChannel.vibration]);
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.vibration),
      isNotNull,
    );

    final restartedCoordinator = coordinatorFor(_RecordingConfigApiClient());
    await restartedCoordinator.flushPendingLocalUpload(
      WaveformChannel.vibration,
    );

    expect(
      await repository.getPendingLocalUpload(WaveformChannel.vibration),
      isNull,
    );
  });

  test(
    'controller.config.upload.late-old-completion-keeps-newer-revision',
    () async {
      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final api = _DeferredPostApiClient();
      final coordinator = coordinatorFor(api);
      final flushing = coordinator.flushPendingLocalUpload(
        WaveformChannel.swing,
      );
      await api.waitForPost();

      await repository.enqueueLatestLocalUpload(WaveformChannel.swing);
      final newer = await repository.getPendingLocalUpload(
        WaveformChannel.swing,
      );
      api.completeNext();
      await api.waitForPost(count: 2);
      expect(
        (await repository.getPendingLocalUpload(
          WaveformChannel.swing,
        ))?.revision,
        newer?.revision,
      );

      api.completeNext();
      await flushing;
      expect(
        await repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
      );
    },
  );

  test(
    'controller.config.editing.remote-result-defers-then-cancel-reconciles',
    () async {
      final token = editingSession.begin();
      final api = _RecordingConfigApiClient(delayedGets: true);
      final coordinator = coordinatorFor(api);
      final started = coordinator.startForActiveSession();
      await Future<void>.delayed(Duration.zero);
      api.completeGet(ApiEndpoints.querySwing, _response('remote during edit'));
      api.completeGet(
        ApiEndpoints.queryVibration,
        _response('remote during edit'),
      );
      await started;

      expect(await coordinator.pendingForController(), isEmpty);
      editingSession.end(token);
      expect(await coordinator.pendingForController(), hasLength(2));
    },
  );

  test(
    'controller.config.editing.remote-result-save-discards-stale-pending',
    () async {
      final token = editingSession.begin();
      final api = _RecordingConfigApiClient(delayedGets: true);
      final coordinator = coordinatorFor(api);
      final started = coordinator.startForActiveSession();
      await Future<void>.delayed(Duration.zero);
      editingSession.markLocalSave(token, WaveformChannel.swing);
      api.completeGet(ApiEndpoints.querySwing, _response('stale remote'));
      api.completeGet(ApiEndpoints.queryVibration, _response('other remote'));
      await started;
      editingSession.end(token);

      final pending = await coordinator.pendingForController();
      expect(pending.map((snapshot) => snapshot.channel), [
        WaveformChannel.vibration,
      ]);
    },
  );
}

Map<String, dynamic> _response(String name, {ConfigurationScope? scope}) => {
  'code': 200,
  'data': {
    if (scope != null) 'scope': scope.storageCode,
    'optionalWaveformsData': [
      {
        'waveformName': name,
        'sliderValue': [
          {'value1': 50},
        ],
      },
    ],
  },
};

Map<String, dynamic> _keyedCustomResponse(String name, String waveformKey) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      {
        'waveformName': name,
        'kind': 'custom',
        'waveformKey': waveformKey,
        'sliderValue': [
          {'value1': 50},
        ],
      },
    ],
  },
};

Map<String, dynamic> _customResponse(List<(String, String)> waveforms) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      for (final (name, waveformKey) in waveforms)
        {
          'waveformName': name,
          'kind': 'custom',
          'waveformKey': waveformKey,
          'sliderValue': [
            {'value1': 50},
          ],
        },
    ],
  },
};

Map<String, dynamic> _officialResponse(List<String> waveformKeys) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      for (final waveformKey in waveformKeys)
        {'waveformName': '', 'kind': 'official', 'waveformKey': waveformKey},
    ],
  },
};

class _BlockingVibrationApplyControllerRepository
    extends ControllerRepositoryImpl {
  _BlockingVibrationApplyControllerRepository(
    super.controllerDao,
    super.userDao,
  );

  final _vibrationApplyStarted = Completer<void>();
  final _releaseVibrationApply = Completer<void>();

  @override
  Future<WaveformConfigCloudApplyOutcome> applyLatestRemoteChannelConfig({
    required WaveformConfigSnapshot snapshot,
    required WaveformConfigLocalGuard expectedLocal,
  }) async {
    if (snapshot.channel == WaveformChannel.vibration) {
      _vibrationApplyStarted.complete();
      await _releaseVibrationApply.future;
    }
    return super.applyLatestRemoteChannelConfig(
      snapshot: snapshot,
      expectedLocal: expectedLocal,
    );
  }

  Future<void> waitForVibrationApply() => _vibrationApplyStarted.future;

  void releaseVibrationApply() => _releaseVibrationApply.complete();
}

class _RecordingConfigApiClient extends ApiClient {
  _RecordingConfigApiClient({
    this.delayedGets = false,
    this.failGets = false,
    this.failGetPaths = const {},
    this.failPosts = false,
    this.getResponses = const {},
  }) : super(Dio());

  final bool delayedGets;
  final bool failGets;
  final Set<String> failGetPaths;
  final bool failPosts;
  final Map<String, Map<String, dynamic>> getResponses;
  final getPaths = <String>[];
  final getQueries = <Map<String, dynamic>?>[];
  final postPaths = <String>[];
  final postBodies = <Object?>[];
  final _getCompleters = <String, Completer<Map<String, dynamic>>>{};

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    getPaths.add(path);
    getQueries.add(queryParameters);
    if (failGets || failGetPaths.contains(path)) {
      return Future.error(StateError('network unavailable'));
    }
    if (!delayedGets) {
      final configured = getResponses[path];
      if (configured != null) return Future.value(configured);
      return Future.value(
        _response(path == ApiEndpoints.querySwing ? 'swing' : 'vibration'),
      );
    }
    return (_getCompleters[path] ??= Completer<Map<String, dynamic>>()).future;
  }

  void completeGet(String path, Map<String, dynamic> response) =>
      _getCompleters[path]!.complete(response);

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    postPaths.add(path);
    postBodies.add(data);
    if (failPosts) return Future.error(StateError('network unavailable'));
    return Future.value(const {'code': 200});
  }
}

class _DeferredPostApiClient extends _RecordingConfigApiClient {
  _DeferredPostApiClient();

  final _posts = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    postPaths.add(path);
    postBodies.add(data);
    final completer = Completer<Map<String, dynamic>>();
    _posts.add(completer);
    return completer.future;
  }

  Future<void> waitForPost({int count = 1}) async {
    while (_posts.length < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void completeNext() => _posts
      .firstWhere((item) => !item.isCompleted)
      .complete(const {'code': 200});
}
