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
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/application/services/controller_catalog_initialization_coordinator.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_repair_coordinator.dart';
import 'package:omao_app/features/controller/application/services/controller_catalog_initialization_recovery_policy.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_editing_session.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_sync_coordinator.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/data/bundled_official_catalog_source.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/data/generated/controller_official_catalog_migration_index.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot_configuration_commit.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';
import 'package:omao_app/features/controller/application/services/waveform_mutation_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/fake_user_storage.dart';
import '../../../support/test_resources.dart';

const _bundledDefaultSlotCount = 24;
const _initializationSucceeded = ControllerCatalogInitializationSucceeded(
  authoritySource: OfficialCatalogAuthoritySource.bundled,
  authorityRevision: 1,
  authorityHash: 'test-authority',
  readRefreshRevision: 0,
);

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
      database.controllerDaoFor(),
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
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        controllerCatalogInitializationProvider.overrideWith(
          (ref) async => _initializationSucceeded,
        ),
      ],
    );
    coordinatorFor =
        (api) => WaveformConfigSyncCoordinator(
          repository: repository,
          apiClient: api,
          lifecycle: lifecycle,
          editingSession: editingSession,
          onConfigDataChanged: () {
            container
                .read(controllerConfigurationReadRefreshProvider.notifier)
                .publishCommittedChange();
          },
        );
  });

  tearDown(() => resources.dispose());

  test(
    'controller.configuration-read-refresh.starts-at-zero-and-publishes-monotonically',
    () {
      final refresh = container.read(
        controllerConfigurationReadRefreshProvider.notifier,
      );

      expect(container.read(controllerConfigurationReadRefreshProvider), 0);
      expect(refresh.publishCommittedChange(), 1);
      expect(container.read(controllerConfigurationReadRefreshProvider), 1);
      expect(refresh.publishCommittedChange(), 2);
      expect(container.read(controllerConfigurationReadRefreshProvider), 2);
    },
  );

  test(
    'controller.configuration-read-refresh.notifies-listeners-once-per-publication',
    () {
      final observedRevisions = <int>[];
      final subscription = container.listen<int>(
        controllerConfigurationReadRefreshProvider,
        (_, next) => observedRevisions.add(next),
        fireImmediately: true,
      );
      addTearDown(subscription.close);

      final refresh = container.read(
        controllerConfigurationReadRefreshProvider.notifier,
      );
      refresh.publishCommittedChange();
      refresh.publishCommittedChange();

      expect(observedRevisions, [0, 1, 2]);
    },
  );

  test(
    'controller.configuration-read-refresh.is-isolated-per-provider-container',
    () {
      final first = ProviderContainer();
      final second = ProviderContainer();
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      first
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();

      expect(first.read(controllerConfigurationReadRefreshProvider), 1);
      expect(second.read(controllerConfigurationReadRefreshProvider), 0);
    },
  );

  test(
    'controller.configuration-read-refresh.mutation-provider-publishes-after-changed-commit',
    () async {
      final mutationRepository = _ChangedCommitRepository(database);
      final mutationContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(mutationRepository),
        ],
      );

      final outcome = await mutationContainer
          .read(waveformMutationCoordinatorProvider)
          .commitFavoriteSlotConfiguration(
            FavoriteSlotConfigurationCommitRequest(plansByChannel: const {}),
          );

      expect(outcome, isA<WaveformMutationSucceeded>());
      expect(
        mutationContainer.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.clears-cross-channel-official-history',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'cross-channel-history',
      );
      final fallbackRepository = production.container.read(
        controllerRepositoryProvider,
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
      final waveformsSubscription = production.container
          .listen<AsyncValue<List<Waveform>>>(
            waveformsProvider,
            (_, __) {},
            fireImmediately: true,
          );
      final slotsSubscription = production.container
          .listen<AsyncValue<List<FavoriteSlot>>>(
            favoriteSlotsProvider,
            (_, __) {},
            fireImmediately: true,
          );
      resources
        ..addCleanup(waveformsSubscription.close)
        ..addCleanup(slotsSubscription.close);
      final results = await Future.wait([
        production.container.read(waveformsProvider.future),
        production.container.read(favoriteSlotsProvider.future),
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
        production.container
            .read(controllerCatalogInitializationProvider)
            .valueOrNull,
        isA<ControllerCatalogInitializationSucceeded>(),
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.storage-error-is-returned-as-initialization-failure',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'storage-failure-history',
      );
      await production.storage.db.customStatement('''
        CREATE TRIGGER reject_catalog_waveform_insert
        BEFORE INSERT ON waveforms
        BEGIN
          SELECT RAISE(ABORT, 'simulated database write failure');
        END
      ''');
      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode
                  .configurationRepairFailed,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.repairingConfiguration,
            ),
      );
      expect(
        await production.storage.db.controllerDao.getAllWaveforms(),
        isEmpty,
      );
    },
  );

  test(
    'controller.catalog-init.favorite-slots-by-channel-awaits-shared-initialization',
    () async {
      final initialization = Completer<ControllerCatalogInitializationResult>();
      final delayedContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          controllerCatalogInitializationProvider.overrideWith(
            (ref) => initialization.future,
          ),
        ],
      );
      final provider = favoriteSlotsByChannelProvider(WaveformChannel.swing);
      final result = delayedContainer.read(provider.future);

      await Future<void>.delayed(Duration.zero);
      expect(delayedContainer.read(provider).isLoading, isTrue);

      initialization.complete(_initializationSucceeded);
      expect(await result, isNotEmpty);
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
    'controller.catalog-init.user-storage-error-is-mapped-without-starting-repair',
    () async {
      final storageError = StateError('database migration failed');
      final unavailableContainer = resources.providerContainer(
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _FailingUserStorageNotifier(storageError),
          ),
        ],
      );

      expect(
        await unavailableContainer.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode.userStorageUnavailable,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.awaitingUserStorage,
            )
            .having(
              (result) => result.diagnostics.single,
              'diagnostic',
              same(storageError),
            ),
      );
    },
  );

  test(
    'controller.catalog-init.user-storage-loading-then-error-is-mapped',
    () async {
      final storageError = StateError('delayed schema initialization failed');
      final notifier = _DeferredFailingUserStorageNotifier();
      final unavailableContainer = resources.providerContainer(
        overrides: [userStorageNotifierProvider.overrideWith(() => notifier)],
      );

      final result = unavailableContainer.read(
        controllerCatalogInitializationProvider.future,
      );
      await Future<void>.delayed(Duration.zero);
      notifier.fail(storageError);

      expect(
        await result,
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode.userStorageUnavailable,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.awaitingUserStorage,
            )
            .having(
              (result) => result.diagnostics.single,
              'diagnostic',
              same(storageError),
            ),
      );
    },
  );

  test(
    'controller.catalog-init.read-providers-block-on-non-success-result',
    () async {
      final failed = ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode.invalidAuthority,
        phase: ControllerCatalogInitializationPhase.validatingAuthority,
      );
      for (final result in <ControllerCatalogInitializationResult>[
        failed,
        const ControllerCatalogInitializationStale(),
      ]) {
        final blockedContainer = resources.providerContainer(
          overrides: [
            controllerRepositoryProvider.overrideWith(
              (ref) => throw StateError('repository must not be read'),
            ),
            controllerCatalogInitializationProvider.overrideWith(
              (ref) async => result,
            ),
          ],
        );

        for (final provider in [
          waveformsProvider,
          favoriteSlotsProvider,
          favoriteSlotsByChannelProvider(WaveformChannel.swing),
        ]) {
          await expectLater(
            blockedContainer.read(provider.future),
            throwsA(
              isA<ControllerCatalogInitializationReadBlocked>().having(
                (error) => error.result,
                'result',
                same(result),
              ),
            ),
          );
        }
      }
    },
  );

  test(
    'controller.catalog-init.read-providers-allow-committed-catalog-when-version-publication-fails',
    () async {
      final committedButUnpublished = ControllerCatalogInitializationFailed(
        code:
            ControllerCatalogInitializationFailureCode
                .readRefreshPublicationFailed,
        phase: ControllerCatalogInitializationPhase.publishingReadRefresh,
      );
      final readableContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          controllerCatalogInitializationProvider.overrideWith(
            (ref) async => committedButUnpublished,
          ),
        ],
      );

      expect(
        await readableContainer.read(waveformsProvider.future),
        isNotEmpty,
      );
      expect(
        await readableContainer.read(favoriteSlotsProvider.future),
        isNotEmpty,
      );
      expect(
        await readableContainer.read(
          favoriteSlotsByChannelProvider(WaveformChannel.swing).future,
        ),
        isNotEmpty,
      );
    },
  );

  test(
    'controller.catalog-init.remote-sync-launcher-does-not-start-on-non-success-result',
    () async {
      final failed = ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode.invalidAuthority,
        phase: ControllerCatalogInitializationPhase.validatingAuthority,
      );
      var starts = 0;
      await startWaveformConfigSyncAfterCatalogInitialization(
        initialization: Future.value(failed),
        startCoordinator: () async => starts++,
      );
      expect(starts, 0);
    },
  );

  test(
    'controller.catalog-init.remote-sync-launcher-starts-after-success',
    () async {
      var starts = 0;
      await startWaveformConfigSyncAfterCatalogInitialization(
        initialization: Future.value(_initializationSucceeded),
        startCoordinator: () async => starts++,
      );
      expect(starts, 1);
    },
  );

  test('controller.catalog-init.recovery-policy-maps-failure-codes', () {
    const policy = ControllerCatalogInitializationRecoveryPolicy();
    const phase = ControllerCatalogInitializationPhase.resolvingAuthority;

    expect(
      policy.actionFor(_initializationSucceeded),
      ControllerCatalogInitializationRecoveryAction.none,
    );
    expect(
      policy.actionFor(const ControllerCatalogInitializationStale()),
      ControllerCatalogInitializationRecoveryAction.none,
    );
    expect(
      policy.actionFor(
        ControllerCatalogInitializationFailed(
          code: ControllerCatalogInitializationFailureCode.authorityUnavailable,
          phase: phase,
        ),
      ),
      ControllerCatalogInitializationRecoveryAction.retryOnly,
    );
    expect(
      policy.actionFor(
        ControllerCatalogInitializationFailed(
          code: ControllerCatalogInitializationFailureCode.invalidAuthority,
          phase: phase,
        ),
      ),
      ControllerCatalogInitializationRecoveryAction.retryOnly,
    );
    expect(
      policy.actionFor(
        ControllerCatalogInitializationFailed(
          code:
              ControllerCatalogInitializationFailureCode
                  .configurationRepairFailed,
          phase: phase,
        ),
      ),
      ControllerCatalogInitializationRecoveryAction.retryAndReset,
    );
    expect(
      policy.actionFor(
        ControllerCatalogInitializationFailed(
          code:
              ControllerCatalogInitializationFailureCode
                  .readRefreshPublicationFailed,
          phase: phase,
        ),
      ),
      ControllerCatalogInitializationRecoveryAction.refreshReadsOnly,
    );
    for (final code in [
      ControllerCatalogInitializationFailureCode.userStorageUnavailable,
      ControllerCatalogInitializationFailureCode.unexpected,
    ]) {
      expect(
        policy.actionFor(
          ControllerCatalogInitializationFailed(code: code, phase: phase),
        ),
        ControllerCatalogInitializationRecoveryAction.storageRecovery,
      );
    }
  });

  test('controller.catalog-init.result-diagnostics-are-immutable', () {
    final source = <Object>[StateError('source diagnostic')];
    final result = ControllerCatalogInitializationFailed(
      code: ControllerCatalogInitializationFailureCode.invalidAuthority,
      phase: ControllerCatalogInitializationPhase.validatingAuthority,
      diagnostics: source,
    );

    source.add(StateError('later mutation'));
    expect(result.diagnostics, hasLength(1));
    expect(
      () => result.diagnostics.add(StateError('external mutation')),
      throwsUnsupportedError,
    );
    expect(
      result.toString(),
      contains(
        'code: ControllerCatalogInitializationFailureCode.invalidAuthority',
      ),
    );
    expect(
      ControllerCatalogInitializationReadBlocked(result).toString(),
      contains(
        'phase: ControllerCatalogInitializationPhase.validatingAuthority',
      ),
    );
  });

  test(
    'controller.catalog-init.maps-each-coordinator-failure-and-success-identity',
    () async {
      final unexpected = await _openFreshProductionContainer(
        resources,
        userId: 'unexpected-initialization-error',
        overrides: [
          controllerCatalogInitializationCoordinatorProvider.overrideWith(
            (ref) => throw StateError('unexpected coordinator construction'),
          ),
        ],
      );
      expect(
        await unexpected.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode.unexpected,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.resolvingAuthority,
            )
            .having(
              (result) => result.diagnostics.single,
              'diagnostic',
              isA<StateError>(),
            ),
      );

      final unavailable = await _openFreshProductionContainer(
        resources,
        userId: 'authority-unavailable',
        overrides: [
          _coordinatorOverride(const _ThrowingBundledCatalogSource()),
        ],
      );
      expect(
        await unavailable.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode.authorityUnavailable,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.resolvingAuthority,
            ),
      );

      final invalid = await _openFreshProductionContainer(
        resources,
        userId: 'authority-invalid',
        overrides: [
          _coordinatorOverride(const _MetadataInvalidBundledCatalogSource()),
        ],
      );
      expect(
        await invalid.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode.invalidAuthority,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.validatingAuthority,
            ),
      );

      final publicationFailure = await _openFreshProductionContainer(
        resources,
        userId: 'publication-failure',
        overrides: [
          _coordinatorOverride(
            _TestBundledOfficialCatalogSource(),
            failPublication: true,
          ),
        ],
      );
      expect(
        await publicationFailure.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>()
            .having(
              (result) => result.code,
              'code',
              ControllerCatalogInitializationFailureCode
                  .readRefreshPublicationFailed,
            )
            .having(
              (result) => result.phase,
              'phase',
              ControllerCatalogInitializationPhase.publishingReadRefresh,
            ),
      );

      final success = await _openFreshProductionContainer(
        resources,
        userId: 'success-identity',
      );
      expect(
        await success.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationSucceeded>()
            .having(
              (result) => result.authoritySource,
              'authoritySource',
              OfficialCatalogAuthoritySource.bundled,
            )
            .having(
              (result) => result.authorityRevision,
              'authorityRevision',
              ControllerOfficialCatalogMigrationIndex.catalogRevision,
            )
            .having(
              (result) => result.authorityHash,
              'authorityHash',
              ControllerOfficialCatalogMigrationIndex.catalogHash,
            )
            .having(
              (result) => result.readRefreshRevision,
              'readRefreshRevision',
              1,
            ),
      );
    },
  );

  test(
    'controller.config.read-refresh.cloud-apply-refreshes-providers',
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
        container.read(controllerConfigurationReadRefreshProvider),
        0,
        reason: '协调器不得在处理中的逐通道事务后提前刷新页面数据',
      );
      coordinator.notifyResolvedConfigDataChanged();

      await observations.settle(container);
      expect(
        container.read(controllerConfigurationReadRefreshProvider),
        1,
        reason: '云端事务成功后必须发布一次读取刷新变更',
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
    'controller.config.read-refresh.cloud-apply-failure-does-not-refresh-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;

      final result = await coordinatorFor(
        _ConfigApiClient(failGets: true),
      ).useLatestCloud([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(container.read(controllerConfigurationReadRefreshProvider), 0);
      await observations.settle(container);
      observations.expectNoRecomputeAfter(before);
    },
  );

  test(
    'controller.config.read-refresh.local-edit-refreshes-providers',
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
      expect(container.read(controllerConfigurationReadRefreshProvider), 1);
      observations.expectAllRecomputedAfter(before);
      expect(observations.vibrationSlots.last.valueOrNull, isNotEmpty);
    },
  );

  test(
    'controller.config.read-refresh.failed-local-upload-does-not-refresh-providers',
    () async {
      final observations = _observeConfigProviders(container);
      await observations.settle(container);
      final before = observations.completedCounts;

      final result = await coordinatorFor(
        _ConfigApiClient(failPosts: true),
      ).keepLatestLocal([WaveformChannel.swing]);

      expect(result.succeeded, isEmpty);
      expect(result.failed.keys, [WaveformChannel.swing]);
      expect(container.read(controllerConfigurationReadRefreshProvider), 0);
      await observations.settle(container);
      observations.expectNoRecomputeAfter(before);
    },
  );

  test(
    'controller.config.read-refresh.legacy-sync-refreshes-only-on-success',
    () async {
      final failureContainer = resources.providerContainer(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          apiClientProvider.overrideWithValue(_ConfigApiClient(failGets: true)),
          controllerCatalogInitializationProvider.overrideWith(
            (ref) async => _initializationSucceeded,
          ),
        ],
      );
      final failedObservations = _observeConfigProviders(failureContainer);
      await failedObservations.settle(failureContainer);
      final beforeFailure = failedObservations.completedCounts;
      expect(await failureContainer.read(_legacySyncProvider), isFalse);
      await failedObservations.settle(failureContainer);
      expect(
        failureContainer.read(controllerConfigurationReadRefreshProvider),
        0,
      );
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
          controllerCatalogInitializationProvider.overrideWith(
            (ref) async => _initializationSucceeded,
          ),
        ],
      );
      final successObservations = _observeConfigProviders(successContainer);
      await successObservations.settle(successContainer);
      final beforeSuccess = successObservations.completedCounts;
      expect(await successContainer.read(_legacySyncProvider), isTrue);
      await successObservations.settle(successContainer);
      expect(
        successContainer.read(controllerConfigurationReadRefreshProvider),
        1,
      );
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
    'controller.catalog-init.fresh-user-database-uses-initialization-coordinator',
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
      await storageNotifier.switchUser('fresh-user');
      final lifecycle = productionContainer.read(sessionLifecycleProvider);
      lifecycle.beginSession(
        'fresh-user',
        storageEpoch: productionContainer.read(userStorageEpochProvider),
      );

      final waveformsSubscription = productionContainer
          .listen<AsyncValue<List<Waveform>>>(
            waveformsProvider,
            (_, __) {},
            fireImmediately: true,
          );
      resources.addCleanup(waveformsSubscription.close);
      final waveforms = await productionContainer.read(
        waveformsProvider.future,
      );
      final storage =
          productionContainer.read(userStorageNotifierProvider).requireValue;
      final slots = await storage.db.controllerDao.getAllFavoriteSlots();
      final state = await storage.db.controllerDao.getOfficialCatalogState();

      expect(
        waveforms.map((item) => item.officialKey).toSet(),
        BundledOfficialWaveformCatalog.buildAll()
            .map((item) => item.officialKey)
            .toSet(),
      );
      expect(slots, hasLength(_bundledDefaultSlotCount));
      expect(state!.source, 'bundled');
      expect(
        productionContainer.read(controllerConfigurationReadRefreshProvider),
        1,
      );
      expect(
        productionContainer.read(controllerCatalogInitializationProvider),
        isA<AsyncData<ControllerCatalogInitializationResult>>().having(
          (value) => value.value,
          'value',
          isA<ControllerCatalogInitializationSucceeded>(),
        ),
      );
    },
  );

  test(
    'controller.catalog-init.fresh-user-database-persists-complete-bundled-authority-state',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'complete-authority',
      );

      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationSucceeded>(),
      );
      final state =
          await production.storage.db.controllerDao.getOfficialCatalogState();
      expect(state!.source, 'bundled');
      expect(
        state.catalogRevision,
        ControllerOfficialCatalogMigrationIndex.catalogRevision,
      );
      expect(
        state.catalogHash,
        ControllerOfficialCatalogMigrationIndex.catalogHash,
      );
      expect(state.lastSuccessfulRefreshAt, isNotNull);

      for (final channel in WaveformChannel.values) {
        final slots = await production.storage.db.controllerDao
            .getFavoriteSlotsByChannel(channel.name);
        expect(slots, hasLength(12));
        expect(slots.map((slot) => (slot.page, slot.slotIndex)), [
          for (var offset = 0; offset < 12; offset++) (offset ~/ 4, offset % 4),
        ]);
        for (final slot in slots) {
          final waveform = await production.storage.db.controllerDao
              .getWaveformById(slot.waveformId);
          expect(waveform!.waveform.channel, channel.name);
          expect(waveform.waveform.kind, WaveformKind.official.name);
        }
      }
    },
  );

  test(
    'controller.catalog-init.fresh-user-database.concurrent-first-reads-share-one-initialization',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'concurrent-first-read',
      );
      final waveformSubscription = production.container
          .listen<AsyncValue<List<Waveform>>>(
            waveformsProvider,
            (_, __) {},
            fireImmediately: true,
          );
      final slotSubscription = production.container
          .listen<AsyncValue<List<FavoriteSlot>>>(
            favoriteSlotsProvider,
            (_, __) {},
            fireImmediately: true,
          );
      resources
        ..addCleanup(waveformSubscription.close)
        ..addCleanup(slotSubscription.close);

      final results = await Future.wait([
        production.container.read(waveformsProvider.future),
        production.container.read(favoriteSlotsProvider.future),
      ]);

      expect(
        results[0],
        hasLength(BundledOfficialWaveformCatalog.buildAll().length),
      );
      _expectBundledDefaultSlotLayout(results[1] as List<FavoriteSlot>);
      expect(
        await production.storage.db.controllerDao.getAllWaveforms(),
        hasLength(BundledOfficialWaveformCatalog.buildAll().length),
      );
      expect(
        await production.storage.db.controllerDao.getAllFavoriteSlots(),
        hasLength(_bundledDefaultSlotCount),
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.fresh-user-database.storage-failure-rolls-back-and-keeps-load-failed',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'initialization-failure',
      );
      await production.storage.db.customStatement(
        "CREATE TRIGGER reject_initial_slot BEFORE INSERT ON favorite_slots BEGIN SELECT RAISE(ABORT, 'fail'); END",
      );

      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>(),
      );
      expect(
        await production.storage.db.controllerDao.getAllWaveforms(),
        isEmpty,
      );
      expect(
        await production.storage.db.controllerDao.getAllFavoriteSlots(),
        isEmpty,
      );
      expect(
        await production.storage.db.controllerDao.getOfficialCatalogState(),
        isNull,
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        0,
      );
    },
  );

  test(
    'controller.catalog-init.fresh-user-database.retry-after-storage-failure-commits-once',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'initialization-retry',
      );
      await production.storage.db.customStatement(
        "CREATE TRIGGER reject_initial_retry_slot BEFORE INSERT ON favorite_slots BEGIN SELECT RAISE(ABORT, 'fail'); END",
      );
      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationFailed>(),
      );
      await production.storage.db.customStatement(
        'DROP TRIGGER reject_initial_retry_slot',
      );

      production.container.invalidate(controllerCatalogInitializationProvider);
      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationSucceeded>(),
      );
      expect(
        await production.storage.db.controllerDao.getAllWaveforms(),
        hasLength(BundledOfficialWaveformCatalog.buildAll().length),
      );
      expect(
        await production.storage.db.controllerDao.getAllFavoriteSlots(),
        hasLength(_bundledDefaultSlotCount),
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.history-with-custom-row-uses-new-repair-and-preserves-custom-row',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'existing-history',
      );
      final repository =
          production.container.read(controllerRepositoryProvider)
              as ControllerRepositoryImpl;
      final customId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          waveformKey: 'custom:existing-history',
          name: 'existing custom',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );

      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationSucceeded>(),
      );
      final custom = await production.storage.db.controllerDao.getWaveformById(
        customId,
      );
      expect(custom!.waveform.name, 'existing custom');
      expect(
        await production.storage.db.controllerDao.getAllWaveforms(),
        hasLength(BundledOfficialWaveformCatalog.buildAll().length + 1),
      );
      expect(
        await production.storage.db.controllerDao.getAllFavoriteSlots(),
        hasLength(_bundledDefaultSlotCount),
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.healthy-history-uses-no-change-repair',
    () async {
      final production = await _openFreshProductionContainer(
        resources,
        userId: 'healthy-history',
      );
      final repository =
          production.container.read(controllerRepositoryProvider)
              as ControllerRepositoryImpl;
      await repository.initializeOfficialCatalog();
      final waveformsBefore =
          await production.storage.db.controllerDao.getAllWaveforms();
      final slotsBefore =
          await production.storage.db.controllerDao.getAllFavoriteSlots();

      expect(
        await production.container.read(
          controllerCatalogInitializationProvider.future,
        ),
        isA<ControllerCatalogInitializationSucceeded>(),
      );

      final waveformsAfter =
          await production.storage.db.controllerDao.getAllWaveforms();
      final slotsAfter =
          await production.storage.db.controllerDao.getAllFavoriteSlots();
      expect(
        waveformsAfter.map((row) => row.waveform.id),
        unorderedEquals(waveformsBefore.map((row) => row.waveform.id)),
      );
      expect(
        slotsAfter
            .map(
              (row) => (row.channel, row.page, row.slotIndex, row.waveformId),
            )
            .toList(),
        unorderedEquals(
          slotsBefore
              .map(
                (row) => (row.channel, row.page, row.slotIndex, row.waveformId),
              )
              .toList(),
        ),
      );
      expect(
        production.container.read(controllerConfigurationReadRefreshProvider),
        1,
      );
    },
  );

  test(
    'controller.catalog-init.fresh-user-database.stale-session-does-not-publish-or-affect-next-user',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storageFixture = resources.own(
        await FakeUserStorage.create(),
        (value) => value.dispose(),
      );
      final resolver = _BlockingBundledAuthorityResolver();
      final productionContainer = resources.providerContainer(
        overrides: [
          storageFixture.providerOverride,
          controllerCatalogInitializationCoordinatorProvider.overrideWith((
            ref,
          ) {
            final storage = ref.watch(userStorageNotifierProvider).requireValue;
            return ControllerCatalogInitializationCoordinator(
              authorityResolver: resolver,
              snapshotValidator: const OfficialCatalogSnapshotValidator(),
              repairCoordinator: ControllerConfigurationRepairCoordinator(
                storage.db.controllerDao,
              ),
              publishReadRefresh: () {
                final version = ref.read(
                  controllerConfigurationReadRefreshProvider.notifier,
                );
                return version.publishCommittedChange();
              },
            );
          }),
        ],
      );
      final storageNotifier = productionContainer.read(
        userStorageNotifierProvider.notifier,
      );
      await storageNotifier.switchUser('old-user');
      final lifecycle = productionContainer.read(sessionLifecycleProvider);
      lifecycle.beginSession(
        'old-user',
        storageEpoch: productionContainer.read(userStorageEpochProvider),
      );

      final initializing = productionContainer.read(
        controllerCatalogInitializationProvider.future,
      );
      await resolver.started.future;
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      resolver.release.complete();
      expect(await initializing, isA<ControllerCatalogInitializationStale>());
      expect(
        productionContainer.read(controllerConfigurationReadRefreshProvider),
        0,
      );
      lifecycle.completeTermination(termination);
      await storageNotifier.switchUser('next-user');
      lifecycle.beginSession(
        'next-user',
        storageEpoch: productionContainer.read(userStorageEpochProvider),
      );
      final nextStorage =
          productionContainer.read(userStorageNotifierProvider).requireValue;
      expect(await nextStorage.db.controllerDao.getAllWaveforms(), isEmpty);
      expect(await nextStorage.db.controllerDao.getAllFavoriteSlots(), isEmpty);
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

class _FreshProductionContext {
  const _FreshProductionContext({
    required this.container,
    required this.storage,
  });

  final ProviderContainer container;
  final UserStorageService storage;
}

class _FailingUserStorageNotifier extends UserStorageNotifier {
  _FailingUserStorageNotifier(this.error);

  final Object error;

  @override
  AsyncValue<UserStorageService> build() => AsyncError(error, StackTrace.empty);
}

class _DeferredFailingUserStorageNotifier extends UserStorageNotifier {
  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();

  void fail(Object error) => state = AsyncError(error, StackTrace.empty);
}

Future<_FreshProductionContext> _openFreshProductionContainer(
  TestResources resources, {
  required String userId,
  List<Override> overrides = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final storageFixture = resources.own(
    await FakeUserStorage.create(),
    (value) => value.dispose(),
  );
  final container = resources.providerContainer(
    overrides: [storageFixture.providerOverride, ...overrides],
  );
  final storageNotifier = container.read(userStorageNotifierProvider.notifier);
  await storageNotifier.switchUser(userId);
  final lifecycle = container.read(sessionLifecycleProvider);
  lifecycle.beginSession(
    userId,
    storageEpoch: container.read(userStorageEpochProvider),
  );
  return _FreshProductionContext(
    container: container,
    storage: container.read(userStorageNotifierProvider).requireValue,
  );
}

Override _coordinatorOverride(
  BundledOfficialCatalogSource bundledSource, {
  bool failPublication = false,
}) => controllerCatalogInitializationCoordinatorProvider.overrideWith((ref) {
  final storage = ref.watch(userStorageNotifierProvider).requireValue;
  return ControllerCatalogInitializationCoordinator(
    authorityResolver: OfficialCatalogAuthorityResolver(
      cacheStore: const _EmptyOfficialCatalogCacheStore(),
      bundledSource: bundledSource,
      supportedCacheSchemaVersion: 1,
    ),
    snapshotValidator: const OfficialCatalogSnapshotValidator(),
    repairCoordinator: ControllerConfigurationRepairCoordinator(
      storage.db.controllerDao,
    ),
    publishReadRefresh: () {
      if (failPublication) throw StateError('publication failed');
      return ref
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
    },
  );
});

class _BlockingBundledAuthorityResolver
    extends OfficialCatalogAuthorityResolver {
  _BlockingBundledAuthorityResolver()
    : super(
        cacheStore: const _EmptyOfficialCatalogCacheStore(),
        bundledSource: _TestBundledOfficialCatalogSource(),
        supportedCacheSchemaVersion: 1,
      );

  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) async {
    started.complete();
    await release.future;
    return super.resolve(request);
  }
}

class _EmptyOfficialCatalogCacheStore implements OfficialCatalogCacheStore {
  const _EmptyOfficialCatalogCacheStore();

  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async => null;
}

class _TestBundledOfficialCatalogSource
    implements BundledOfficialCatalogSource {
  @override
  Future<BundledOfficialCatalogSnapshot> read() =>
      const DefaultBundledOfficialCatalogSource().read();
}

class _ThrowingBundledCatalogSource implements BundledOfficialCatalogSource {
  const _ThrowingBundledCatalogSource();

  @override
  BundledOfficialCatalogSnapshot read() =>
      throw StateError('bundled catalog unavailable');
}

class _MetadataInvalidBundledCatalogSource
    implements BundledOfficialCatalogSource {
  const _MetadataInvalidBundledCatalogSource();

  @override
  BundledOfficialCatalogSnapshot read() => BundledOfficialCatalogSnapshot(
    catalog: BundledOfficialWaveformCatalog.buildAll(),
    catalogRevision: 0,
    catalogHash: BundledOfficialWaveformCatalog.catalogHash,
  );
}

final _legacySyncProvider = Provider<Future<bool>>(
  (ref) => syncWaveformsFromRemote(ref),
);

void _expectBundledDefaultSlotLayout(List<FavoriteSlot> slots) {
  expect(slots, hasLength(_bundledDefaultSlotCount));
  for (final channel in WaveformChannel.values) {
    final channelSlots =
        slots.where((slot) => slot.channel == channel).toList();
    expect(channelSlots, hasLength(12));
    expect(channelSlots.map((slot) => (slot.page, slot.index)), [
      for (var offset = 0; offset < 12; offset++) (offset ~/ 4, offset % 4),
    ]);
  }
}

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

class _ChangedCommitRepository extends ControllerRepositoryImpl {
  _ChangedCommitRepository(TestDatabase database)
    : super(database.controllerDaoFor(), database.db.userDao);

  @override
  Future<FavoriteSlotConfigurationCommitResult> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) async => FavoriteSlotConfigurationCommitResult(
    changedChannels: {WaveformChannel.swing},
  );
}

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
      {
        'waveformName': name,
        'sliderValue': [
          {'value1': 50},
        ],
      },
    ],
  },
};
