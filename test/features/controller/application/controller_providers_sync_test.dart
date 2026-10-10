import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_editing_session.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_sync_coordinator.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/fake_user_storage.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestResources resources;
  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late ProviderContainer container;
  late SessionLifecycle lifecycle;
  late WaveformConfigEditingSession editingSession;
  late WaveformConfigSyncCoordinator Function(ApiClient api) coordinatorFor;

  setUp(() async {
    resources = TestResources();
    database = resources.own(TestDatabase(), (value) => value.close());
    repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
    await repository.initializeOfficialCatalog();
    lifecycle = resources.own(SessionLifecycle(), (value) => value.dispose());
    lifecycle.beginSession('user-1');
    editingSession = resources.own(
      WaveformConfigEditingSession(),
      (value) => value.dispose(),
    );
    container = resources.providerContainer(
      overrides: [controllerRepositoryProvider.overrideWithValue(repository)],
    );
    coordinatorFor =
        (api) => WaveformConfigSyncCoordinator(
          repository: repository,
          apiClient: api,
          lifecycle: lifecycle,
          editingSession: editingSession,
          onConfigDataChanged: () {
            container.read(waveformConfigDataVersionProvider.notifier).state++;
          },
        );
  });

  tearDown(() => resources.dispose());

  test(
    'controller.catalog-init.clears-cross-channel-official-history',
    () async {
      await database.db.customStatement('DELETE FROM favorite_slots');
      await database.db.customStatement('DELETE FROM waveform_keyframes');
      await database.db.customStatement('DELETE FROM waveforms');
      final fallbackRepository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final bundled =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.swing,
          ).first;
      await fallbackRepository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(
          bundled.copyWith(
            channel: WaveformChannel.vibration,
            contentRevision: null,
          ),
        ),
      ]);
      final malformed =
          (await fallbackRepository.getWaveformsByChannel(
            WaveformChannel.vibration,
          )).single;
      final slot = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: malformed.id,
      );
      await fallbackRepository.setFavoriteSlot(slot);
      final fallbackContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(fallbackRepository),
        ],
      );

      final results = await Future.wait([
        fallbackContainer.read(waveformsProvider.future),
        fallbackContainer.read(favoriteSlotsProvider.future),
      ]);
      final waveforms = results[0] as List<Waveform>;
      final slots = results[1] as List<FavoriteSlot>;

      // A bundled official key has a fixed channel. A historical row with the
      // key in the other channel is corrupt, so initialization removes it and
      // rebuilds the affected channels from bundled data instead of downgrading
      // the whole catalog load.
      expect(waveforms, isNot(contains(malformed)));
      expect(slots, isNot(contains(slot)));
      expect(
        waveforms.map((waveform) => waveform.officialKey).toSet(),
        BundledOfficialWaveformCatalog.buildAll()
            .map((waveform) => waveform.officialKey)
            .toSet(),
      );
      expect(
        fallbackContainer
            .read(controllerCatalogInitializationProvider)
            .valueOrNull,
        ControllerCatalogInitializationResult.initialized,
      );
    },
  );

  test(
    'controller.catalog-init.unexpected-database-error-is-not-downgraded',
    () async {
      await database.db.customStatement('DELETE FROM favorite_slots');
      await database.db.customStatement('DELETE FROM waveform_keyframes');
      await database.db.customStatement('DELETE FROM waveforms');
      await database.db.customStatement('''
        CREATE TRIGGER reject_catalog_waveform_insert
        BEFORE INSERT ON waveforms
        BEGIN
          SELECT RAISE(ABORT, 'simulated database write failure');
        END
      ''');
      final failingRepository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final failingContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(failingRepository),
        ],
      );

      await expectLater(
        failingContainer.read(waveformsProvider.future),
        throwsA(anything),
      );
      expect(
        failingContainer.read(controllerCatalogInitializationProvider).hasError,
        isTrue,
      );
    },
  );

  test('controller.catalog-init.retry-gate-backs-off-per-storage-epoch', () {
    var now = DateTime(2026, 1, 1, 12);
    final gate = ControllerCatalogRetryGate(
      now: () => now,
      retryDelay: const Duration(seconds: 30),
    );

    gate.recordFailure(3, StateError('same historical conflict'));
    expect(gate.shouldRetry(3), isFalse);
    expect(gate.shouldRetry(4), isTrue);

    now = now.add(const Duration(seconds: 30));
    expect(gate.shouldRetry(3), isTrue);
    gate.recordSuccess(3);
    expect(gate.shouldRetry(3), isTrue);
  });

  test(
    'controller.config.data-version.cloud-apply-refreshes-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;

      final coordinator = coordinatorFor(
        _ConfigApiClient(
          responses: {
            ApiEndpoints.querySwing: _response('cloud provider waveform'),
          },
        ),
      );
      final result = await coordinator.useLatestCloud([WaveformChannel.swing]);
      expect(result.failed, isEmpty);
      expect(
        container.read(waveformConfigDataVersionProvider),
        0,
        reason: '协调器不得在处理中的逐通道事务后提前刷新页面数据',
      );
      coordinator.notifyResolvedConfigDataChanged();

      await observations.settle(container);
      expect(
        container.read(waveformConfigDataVersionProvider),
        1,
        reason: '云端事务成功后必须发布一次配置数据版本变更',
      );
      observations.expectAllRecomputedAfter(before);
      expect(
        observations.waveforms.last.valueOrNull?.any(
          (item) => item.name == 'cloud provider waveform',
        ),
        isTrue,
      );
      expect(observations.swingSlots.last.valueOrNull, isNotEmpty);
    },
  );

  test(
    'controller.config.data-version.cloud-apply-failure-does-not-refresh-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;

      final result = await coordinatorFor(
        _ConfigApiClient(failGets: true),
      ).useLatestCloud([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(container.read(waveformConfigDataVersionProvider), 0);
      await observations.settle(container);
      observations.expectNoRecomputeAfter(before);
    },
  );

  test(
    'controller.config.data-version.local-edit-refreshes-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;
      final waveformId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'local provider waveform',
          channel: WaveformChannel.vibration,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: waveformId,
        ),
      );
      coordinatorFor(
        _ConfigApiClient(),
      ).notifyLocalConfigDataChanged(editLease: lifecycle.activeLease);

      await observations.settle(container);
      expect(container.read(waveformConfigDataVersionProvider), 1);
      observations.expectAllRecomputedAfter(before);
      expect(observations.vibrationSlots.last.valueOrNull, isNotEmpty);
    },
  );

  test(
    'controller.config.data-version.failed-local-upload-does-not-refresh-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;

      final result = await coordinatorFor(
        _ConfigApiClient(failPosts: true),
      ).keepLatestLocal([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(container.read(waveformConfigDataVersionProvider), 0);
      await observations.settle(container);
      observations.expectNoRecomputeAfter(before);
    },
  );

  test(
    'controller.config.data-version.legacy-sync-refreshes-only-on-success',
    () async {
      final failureContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          apiClientProvider.overrideWithValue(_ConfigApiClient(failGets: true)),
        ],
      );
      final failedObservations = _observeConfigProviders(failureContainer);
      await failedObservations.settle(failureContainer);
      final beforeFailure = failedObservations.completedCounts;
      expect(await failureContainer.read(_legacySyncProvider), isFalse);
      await failedObservations.settle(failureContainer);
      expect(failureContainer.read(waveformConfigDataVersionProvider), 0);
      failedObservations.expectNoRecomputeAfter(beforeFailure);

      final successContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          apiClientProvider.overrideWithValue(
            _ConfigApiClient(
              responses: {ApiEndpoints.querySwing: _response('legacy sync')},
              failPaths: {ApiEndpoints.queryVibration},
            ),
          ),
        ],
      );
      final successObservations = _observeConfigProviders(successContainer);
      await successObservations.settle(successContainer);
      final beforeSuccess = successObservations.completedCounts;
      expect(await successContainer.read(_legacySyncProvider), isTrue);
      await successObservations.settle(successContainer);
      expect(successContainer.read(waveformConfigDataVersionProvider), 1);
      successObservations.expectAllRecomputedAfter(beforeSuccess);
    },
  );

  test(
    'controller.write-coordinator.production-provider-prevents-old-controller-write-after-account-switch',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storageFixture = resources.own(
        await FakeUserStorage.create(),
        (value) => value.dispose(),
      );
      final productionContainer = resources.providerContainer(
        overrides: [storageFixture.providerOverride],
      );
      final storageNotifier = productionContainer.read(
        userStorageNotifierProvider.notifier,
      );
      await storageNotifier.switchUser('first');
      final firstStorage =
          productionContainer.read(userStorageNotifierProvider).requireValue;
      final firstRepository = productionContainer.read(
        controllerRepositoryProvider,
      );
      final runningStarted = Completer<void>();
      final releaseRunning = Completer<void>();
      final running = firstStorage.runDatabaseWrite(
        'test.blocking-write',
        () async {
          runningStarted.complete();
          await releaseRunning.future;
        },
      );
      await runningStarted.future;
      final queued = firstRepository.saveWaveform(
        const Waveform(
          id: 0,
          name: 'old-account queued waveform',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );

      final queuedExpectation = expectLater(
        queued,
        throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
      );
      final switching = storageNotifier.switchUser('second');
      releaseRunning.complete();

      await running;
      await queuedExpectation;
      await switching;
      final secondStorage =
          productionContainer.read(userStorageNotifierProvider).requireValue;
      expect(secondStorage.userId, 'second');
      expect(
        (await secondStorage.db.controllerDao.getWaveformsByChannel(
          'swing',
        )).where((row) => row.waveform.name == 'old-account queued waveform'),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.session.stale-cloud-response-cannot-write-new-user-storage',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storageFixture = resources.own(
        await FakeUserStorage.create(),
        (value) => value.dispose(),
      );
      final api = _DeferredConfigApiClient();
      final productionContainer = resources.providerContainer(
        overrides: [
          storageFixture.providerOverride,
          apiClientProvider.overrideWithValue(api),
        ],
      );
      final storageNotifier = productionContainer.read(
        userStorageNotifierProvider.notifier,
      );
      await storageNotifier.switchUser('first');
      final lifecycle = productionContainer.read(sessionLifecycleProvider);
      lifecycle.beginSession('first');
      final coordinator = productionContainer.read(
        waveformConfigSyncCoordinatorProvider,
      );

      final resolving = coordinator.useLatestCloud([WaveformChannel.swing]);
      await api.waitForGet(ApiEndpoints.querySwing);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      await storageNotifier.switchUser('second');
      lifecycle.beginSession('second');
      api.complete(ApiEndpoints.querySwing, _response('old account cloud'));

      expect((await resolving).cancelled, isTrue);
      final secondStorage =
          productionContainer.read(userStorageNotifierProvider).requireValue;
      expect(secondStorage.userId, 'second');
      expect(
        await secondStorage.db.controllerDao.getWaveformsByChannel('swing'),
        isEmpty,
      );
      expect(
        await secondStorage.db.controllerDao.getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
      expect(
        await secondStorage.db.controllerDao.getWaveformConfigSyncState(
          'swing',
        ),
        isNull,
      );
    },
  );
}

final _legacySyncProvider = Provider<Future<bool>>(
  (ref) => syncWaveformsFromRemote(ref),
);

class _ConfigProviderObservations {
  _ConfigProviderObservations(ProviderContainer container) {
    container.listen<AsyncValue<List<Waveform>>>(
      waveformsProvider,
      (_, next) => waveforms.add(next),
      fireImmediately: true,
    );
    container.listen<AsyncValue<List<FavoriteSlot>>>(
      favoriteSlotsProvider,
      (_, next) => slots.add(next),
      fireImmediately: true,
    );
    container.listen<AsyncValue<List<FavoriteSlot>>>(
      favoriteSlotsByChannelProvider(WaveformChannel.swing),
      (_, next) => swingSlots.add(next),
      fireImmediately: true,
    );
    container.listen<AsyncValue<List<FavoriteSlot>>>(
      favoriteSlotsByChannelProvider(WaveformChannel.vibration),
      (_, next) => vibrationSlots.add(next),
      fireImmediately: true,
    );
  }

  final waveforms = <AsyncValue<List<Waveform>>>[];
  final slots = <AsyncValue<List<FavoriteSlot>>>[];
  final swingSlots = <AsyncValue<List<FavoriteSlot>>>[];
  final vibrationSlots = <AsyncValue<List<FavoriteSlot>>>[];

  List<int> get completedCounts => [
    _completed(waveforms),
    _completed(slots),
    _completed(swingSlots),
    _completed(vibrationSlots),
  ];

  Future<void> settle(ProviderContainer container) async {
    await Future.wait([
      container.read(waveformsProvider.future),
      container.read(favoriteSlotsProvider.future),
      container.read(
        favoriteSlotsByChannelProvider(WaveformChannel.swing).future,
      ),
      container.read(
        favoriteSlotsByChannelProvider(WaveformChannel.vibration).future,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
  }

  void expectAllRecomputedAfter(List<int> before) {
    expect(completedCounts, [
      greaterThan(before[0]),
      greaterThan(before[1]),
      greaterThan(before[2]),
      greaterThan(before[3]),
    ]);
  }

  void expectNoRecomputeAfter(List<int> before) =>
      expect(completedCounts, before);

  static int _completed<T>(List<AsyncValue<T>> values) =>
      values.where((value) => value.hasValue).length;
}

_ConfigProviderObservations _observeConfigProviders(
  ProviderContainer container,
) => _ConfigProviderObservations(container);

class _ConfigApiClient extends ApiClient {
  _ConfigApiClient({
    this.responses = const {},
    this.failPaths = const {},
    this.failGets = false,
    this.failPosts = false,
  }) : super(Dio());

  final Map<String, Map<String, dynamic>> responses;
  final Set<String> failPaths;
  final bool failGets;
  final bool failPosts;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    if (failGets || failPaths.contains(path)) {
      return Future<Map<String, dynamic>>.error(StateError('network failed'));
    }
    return Future.value(
      responses[path] ??
          const {
            'code': 200,
            'data': {'optionalWaveformsData': []},
          },
    );
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) {
    if (failPosts) {
      return Future<Map<String, dynamic>>.error(StateError('upload failed'));
    }
    return Future.value(const {'code': 200});
  }
}

class _DeferredConfigApiClient extends ApiClient {
  _DeferredConfigApiClient() : super(Dio());

  final _gets = <String, Completer<Map<String, dynamic>>>{};

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => (_gets[path] ??= Completer<Map<String, dynamic>>()).future;

  Future<void> waitForGet(String path) async {
    while (!_gets.containsKey(path)) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void complete(String path, Map<String, dynamic> response) {
    _gets[path]!.complete(response);
  }
}

Map<String, dynamic> _response(String name) => {
  'code': 200,
  'data': {
    'optionalWaveformsData': [
      {'waveformName': name, 'sliderValue': []},
    ],
  },
};
