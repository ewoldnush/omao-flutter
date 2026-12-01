import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/daos/controller_dao.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/services/controller_catalog_initialization_coordinator.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_repair_coordinator.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;
  late SessionLifecycle lifecycle;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (item) => item.close());
    lifecycle = SessionLifecycle()..beginSession('user', storageEpoch: 7);
  });
  tearDown(() => resources.dispose());

  test(
    'controller.catalog-initialization.repairs-empty-database-and-publishes-after-commit',
    () async {
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
      ).initialize(_request(lifecycle));
      expect(result, isA<ControllerCatalogInitializationSuccess>());
      final success = result as ControllerCatalogInitializationSuccess;
      expect(success.readRefreshRevision, 1);
      expect(
        success.authoritySource,
        OfficialCatalogAuthoritySource.remoteCache,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
      expect(
        await database.controllerDaoFor().getAllFavoriteSlots(),
        hasLength(2),
      );
    },
  );

  test(
    'controller.catalog-initialization.mio-scope.initializes-vibration-authority',
    () async {
      final catalog = [_catalog().last];
      final result = await _coordinator(
        database,
        catalog,
        () => 1,
        dao: database.controllerDaoFor(ConfigurationScope.omaoMio),
        targetChannels: const {WaveformChannel.vibration},
      ).initialize(_request(lifecycle));

      expect(result, isA<ControllerCatalogInitializationSuccess>());
      expect(
        await database
            .controllerDaoFor(ConfigurationScope.omaoMio)
            .getAllWaveforms(),
        hasLength(1),
      );
      expect(
        await database
            .controllerDaoFor(ConfigurationScope.omaoMio)
            .getFavoriteSlotsByChannel(WaveformChannel.vibration.name),
        hasLength(1),
      );
    },
  );

  test(
    'controller.catalog-initialization.mio-scope.coexists-with-one-authority',
    () async {
      final one = await _coordinator(
        database,
        _catalog(),
        () => 1,
      ).initialize(_request(lifecycle));
      final mio = await _coordinator(
        database,
        [_catalog().last],
        () => 2,
        dao: database.controllerDaoFor(ConfigurationScope.omaoMio),
        targetChannels: const {WaveformChannel.vibration},
      ).initialize(_request(lifecycle));

      expect(one, isA<ControllerCatalogInitializationSuccess>());
      expect(mio, isA<ControllerCatalogInitializationSuccess>());
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
      expect(
        await database
            .controllerDaoFor(ConfigurationScope.omaoMio)
            .getAllWaveforms(),
        hasLength(1),
      );
    },
  );

  test(
    'controller.catalog-initialization.authority-unavailable-does-not-open-repair-or-publish',
    () async {
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        cacheStore: _ThrowingCache(),
        bundledSource: _ThrowingBundled(),
      ).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.authorityUnavailable,
      );
      expect(failure.diagnostics, hasLength(2));
      expect(
        () => failure.diagnostics.add(StateError('mutate')),
        throwsUnsupportedError,
      );
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.falls-back-to-bundled-and-persists-authority-metadata',
    () async {
      final catalog = _catalog();
      final result = await _coordinator(
        database,
        catalog,
        () => 11,
        cacheStore: _NullCache(),
        bundledSource: _Bundled(catalog, revision: 9, hash: 'bundled-hash'),
      ).initialize(_request(lifecycle));

      final success = result as ControllerCatalogInitializationSuccess;
      final state = await database.controllerDaoFor().getOfficialCatalogState();
      expect(success.authoritySource, OfficialCatalogAuthoritySource.bundled);
      expect(success.authorityRevision, 9);
      expect(success.authorityHash, 'bundled-hash');
      expect(state!.source, 'bundled');
      expect(state.catalogRevision, 9);
      expect(state.catalogHash, 'bundled-hash');
    },
  );

  test(
    'controller.catalog-initialization.rejects-invalid-bundled-authority-metadata-before-repair',
    () async {
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        cacheStore: _NullCache(),
        bundledSource: _Bundled(_catalog(), revision: 0, hash: '  '),
      ).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
      expect(failure.diagnostics, {
        ControllerCatalogAuthorityMetadataIssue.nonPositiveRevision,
        ControllerCatalogAuthorityMetadataIssue.blankHash,
      });
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.rejects-invalid-selected-remote-metadata-before-repair',
    () async {
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        authorityResolver: _ResolvedAuthorityResolver(
          catalog: _catalog(),
          source: OfficialCatalogAuthoritySource.remoteCache,
          revision: -1,
          hash: '',
        ),
      ).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
      expect(failure.diagnostics, {
        ControllerCatalogAuthorityMetadataIssue.nonPositiveRevision,
        ControllerCatalogAuthorityMetadataIssue.blankHash,
      });
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.rejects-each-invalid-authority-metadata-field-independently',
    () async {
      final cases = [
        (
          revision: 0,
          hash: 'valid-hash',
          expected: const {
            ControllerCatalogAuthorityMetadataIssue.nonPositiveRevision,
          },
        ),
        (
          revision: 1,
          hash: '  ',
          expected: const {ControllerCatalogAuthorityMetadataIssue.blankHash},
        ),
      ];
      var publishCount = 0;

      for (final testCase in cases) {
        final result = await _coordinator(
          database,
          _catalog(),
          () => ++publishCount,
          authorityResolver: _ResolvedAuthorityResolver(
            catalog: _catalog(),
            source: OfficialCatalogAuthoritySource.remoteCache,
            revision: testCase.revision,
            hash: testCase.hash,
          ),
        ).initialize(_request(lifecycle));

        final failure = result as ControllerCatalogInitializationFailure;
        expect(
          failure.kind,
          ControllerCatalogInitializationFailureKind.invalidAuthority,
        );
        expect(failure.diagnostics, testCase.expected);
      }

      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.metadata-guard-precedes-content-validation',
    () async {
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        authorityResolver: _ResolvedAuthorityResolver(
          catalog: const [
            Waveform(id: 0, name: '', channel: WaveformChannel.swing),
          ],
          source: OfficialCatalogAuthoritySource.bundled,
          revision: 0,
          hash: '',
        ),
      ).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
      expect(failure.diagnostics, {
        ControllerCatalogAuthorityMetadataIssue.nonPositiveRevision,
        ControllerCatalogAuthorityMetadataIssue.blankHash,
      });
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.remote-cache-persists-authority-metadata',
    () async {
      final result = await _coordinator(
        database,
        _catalog(),
        () => 12,
        cacheStore: _Cache(_catalog(), revision: 17, hash: 'remote-hash'),
        bundledSource: _Bundled(_catalog(), revision: 3, hash: 'bundled-hash'),
      ).initialize(_request(lifecycle));

      final success = result as ControllerCatalogInitializationSuccess;
      final state = await database.controllerDaoFor().getOfficialCatalogState();
      expect(
        success.authoritySource,
        OfficialCatalogAuthoritySource.remoteCache,
      );
      expect(success.authorityRevision, 17);
      expect(success.authorityHash, 'remote-hash');
      expect(state!.source, 'remoteCache');
      expect(state.catalogRevision, 17);
      expect(state.catalogHash, 'remote-hash');
    },
  );

  test(
    'controller.catalog-initialization.success-exposes-committed-repair-summary',
    () async {
      final result = await _coordinator(
        database,
        _catalog(),
        () => 1,
      ).initialize(_request(lifecycle));

      final summary =
          (result as ControllerCatalogInitializationSuccess).repairSummary;
      expect(summary.catalogPlan!.insertOfficial, hasLength(2));
      expect(summary.catalogStateWritten, isTrue);
      expect(summary.slotPlansByChannel.keys, WaveformChannel.values.toSet());
      expect(
        () => summary.waveformIdsByKey['other'] = 1,
        throwsUnsupportedError,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );

  test(
    'controller.catalog-initialization.forwards-storage-epoch-to-authority-resolution',
    () async {
      final resolver = _RecordingAuthorityResolver(_catalog());
      await _coordinator(
        database,
        _catalog(),
        () => 1,
        authorityResolver: resolver,
      ).initialize(
        ControllerCatalogInitializationRequest(
          lease: lifecycle.requireActiveLease(),
          storageEpoch: 42,
        ),
      );

      expect(resolver.storageEpoch, 42);
    },
  );

  test(
    'controller.catalog-initialization.invalid-authority-returns-validation-issues-and-does-not-publish',
    () async {
      var publishCount = 0;
      final result = await _coordinator(database, [
        const Waveform(id: 0, name: '', channel: WaveformChannel.swing),
      ], () => ++publishCount).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
      expect(failure.diagnostics, isNotEmpty);
      expect(() => failure.diagnostics.clear(), throwsUnsupportedError);
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.catalog-initialization.empty-channel-restores-authority-default-layout-per-channel',
    () async {
      final catalog = [
        _catalog().first,
        _catalog().first.copyWith(
          waveformKey: 'official.swing.two',
          officialKey: 'official.swing.two',
          name: 'swing two',
        ),
        _catalog().last,
        _catalog().last.copyWith(
          waveformKey: 'official.vibration.two',
          officialKey: 'official.vibration.two',
          name: 'vibration two',
        ),
      ];
      await _coordinator(
        database,
        catalog,
        () => 1,
      ).initialize(_request(lifecycle));

      for (final channel in WaveformChannel.values) {
        final slots = await database
            .controllerDaoFor()
            .getFavoriteSlotsByChannel(channel.name);
        expect(slots, hasLength(2));
        expect(slots.map((slot) => (slot.page, slot.slotIndex)), [
          (0, 0),
          (0, 1),
        ]);
        final keys = [
          for (final slot in slots)
            (await database.controllerDaoFor().getWaveformById(
              slot.waveformId,
            ))!.waveform.waveformKey,
        ];
        expect(keys, [
          'official.${channel.name}.one',
          'official.${channel.name}.two',
        ]);
      }
    },
  );

  test(
    'controller.catalog-initialization.bundled-layout-uses-declared-json-order-not-catalog-order',
    () async {
      final catalog = [
        _catalog().first,
        _catalog().first.copyWith(
          waveformKey: 'official.swing.two',
          officialKey: 'official.swing.two',
          name: 'swing two',
        ),
        _catalog().last,
        _catalog().last.copyWith(
          waveformKey: 'official.vibration.two',
          officialKey: 'official.vibration.two',
          name: 'vibration two',
        ),
      ];
      await _coordinator(
        database,
        catalog,
        () => 1,
        cacheStore: _NullCache(),
        bundledSource: _Bundled(
          catalog,
          defaults: const {
            WaveformChannel.swing: ['official.swing.two', 'official.swing.one'],
            WaveformChannel.vibration: [
              'official.vibration.two',
              'official.vibration.one',
            ],
          },
        ),
      ).initialize(_request(lifecycle));

      for (final channel in WaveformChannel.values) {
        final slots = await database
            .controllerDaoFor()
            .getFavoriteSlotsByChannel(channel.name);
        final keys = [
          for (final slot in slots)
            (await database.controllerDaoFor().getWaveformById(
              slot.waveformId,
            ))!.waveform.waveformKey,
        ];
        expect(keys, [
          'official.${channel.name}.two',
          'official.${channel.name}.one',
        ]);
      }
    },
  );

  test(
    'controller.catalog-initialization.healthy-local-catalog-accepts-no-change-repair-and-publishes',
    () async {
      var publishCount = 0;
      final coordinator = _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
      );
      await coordinator.initialize(_request(lifecycle));
      final before = await database.controllerDaoFor().getAllWaveforms();
      final beforeSlots =
          await database.controllerDaoFor().getAllFavoriteSlots();

      final result = await coordinator.initialize(_request(lifecycle));

      final summary =
          (result as ControllerCatalogInitializationSuccess).repairSummary;
      expect(summary.catalogPlan!.insertOfficial, isEmpty);
      expect(summary.catalogPlan!.updateInPlace, isEmpty);
      expect(summary.catalogPlan!.deleteWaveformIds, isEmpty);
      expect(summary.catalogStateWritten, isFalse);
      expect(
        (await database.controllerDaoFor().getAllWaveforms()).map(
          (item) => item.waveform.id,
        ),
        before.map((item) => item.waveform.id),
      );
      expect(
        (await database.controllerDaoFor().getAllFavoriteSlots()).map(
          (slot) => slot.id,
        ),
        beforeSlots.map((slot) => slot.id),
        reason: '健康频道不得因无变更初始化而整体替换槽位',
      );
      expect(publishCount, 2);
    },
  );

  test(
    'controller.catalog-initialization.storage-failure-rolls-back-and-does-not-publish',
    () async {
      await database.db.customStatement(
        "CREATE TRIGGER fail_initialization_slot BEFORE INSERT ON favorite_slots BEGIN SELECT RAISE(ABORT, 'fail'); END",
      );
      var publishCount = 0;
      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
      ).initialize(_request(lifecycle));

      final failure = result as ControllerCatalogInitializationFailure;
      expect(
        failure.kind,
        ControllerCatalogInitializationFailureKind.storageFailure,
      );
      expect(failure.diagnostics.single, isA<Object>());
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(await database.controllerDaoFor().getAllFavoriteSlots(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.catalog-initialization.publishes-only-after-repair-commit',
    () async {
      var observedCommittedState = false;
      final result = await _coordinator(database, _catalog(), () async {
        observedCommittedState =
            (await database.controllerDaoFor().getAllWaveforms()).length == 2 &&
            (await database.controllerDaoFor().getAllFavoriteSlots()).length ==
                2 &&
            await database.controllerDaoFor().getOfficialCatalogState() != null;
        return 3;
      }).initialize(_request(lifecycle));

      expect(result, isA<ControllerCatalogInitializationSuccess>());
      expect(observedCommittedState, isTrue);
    },
  );

  test(
    'controller.catalog-initialization.invalid-authority-does-not-open-repair-transaction',
    () async {
      final result = await _coordinator(database, [
        const Waveform(id: 0, name: '', channel: WaveformChannel.swing),
      ], () => 1).initialize(_request(lifecycle));
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind.invalidAuthority,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.catalog-initialization.invalid-lease-does-not-read-or-write',
    () async {
      final lease = lifecycle.requireActiveLease();
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      final result = await _coordinator(
        database,
        _catalog(),
        () => 1,
      ).initialize(
        ControllerCatalogInitializationRequest(lease: lease, storageEpoch: 7),
      );
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind.staleSession,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.catalog-initialization.publication-failure-does-not-roll-back-committed-repair',
    () async {
      final result = await _coordinator(
        database,
        _catalog(),
        () => throw StateError('publish'),
      ).initialize(_request(lifecycle));
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind
            .readRefreshPublicationFailure,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );

  test(
    'controller.catalog-initialization.lease-invalidated-after-authority-resolution-stops-before-repair',
    () async {
      final resolver = _BlockingAuthorityResolver(_catalog());
      var publishCount = 0;
      final future = _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        authorityResolver: resolver,
      ).initialize(_request(lifecycle));
      await resolver.resolutionStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      resolver.allowResolution.complete();

      final result = await future;
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind.staleSession,
      );
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.catalog-initialization.lease-invalidated-during-repair-does-not-publish-stale-result',
    () async {
      final repair = _BlockingRepairCoordinator(database.controllerDaoFor());
      var publishCount = 0;
      final future = _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        repairCoordinator: repair,
      ).initialize(_request(lifecycle));
      await repair.repairStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      repair.allowRepair.complete();

      final result = await future;
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind.staleSession,
      );
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );

  test(
    'controller.catalog-initialization.lease-invalidated-during-publication-does-not-return-success',
    () async {
      final publicationStarted = Completer<void>();
      final allowPublication = Completer<void>();
      final future = _coordinator(database, _catalog(), () async {
        publicationStarted.complete();
        await allowPublication.future;
        return 4;
      }).initialize(_request(lifecycle));
      await publicationStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      allowPublication.complete();

      final result = await future;
      expect(
        (result as ControllerCatalogInitializationFailure).kind,
        ControllerCatalogInitializationFailureKind.staleSession,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );
}

ControllerCatalogInitializationCoordinator _coordinator(
  TestDatabase database,
  List<Waveform> catalog,
  ControllerCatalogReadRefreshPublisher publish, {
  OfficialCatalogAuthorityResolver? authorityResolver,
  ControllerConfigurationRepairCoordinator? repairCoordinator,
  OfficialCatalogCacheStore? cacheStore,
  BundledOfficialCatalogSource? bundledSource,
  ControllerDao? dao,
  Set<WaveformChannel> targetChannels = const {
    WaveformChannel.swing,
    WaveformChannel.vibration,
  },
}) => ControllerCatalogInitializationCoordinator(
  authorityResolver:
      authorityResolver ??
      OfficialCatalogAuthorityResolver(
        cacheStore: cacheStore ?? _Cache(catalog),
        bundledSource: bundledSource ?? _Bundled(catalog),
        supportedCacheSchemaVersion: 1,
      ),
  snapshotValidator: const OfficialCatalogSnapshotValidator(),
  repairCoordinator:
      repairCoordinator ??
      ControllerConfigurationRepairCoordinator(
        dao ?? database.controllerDaoFor(),
      ),
  targetChannels: targetChannels,
  publishReadRefresh: publish,
);

ControllerCatalogInitializationRequest _request(SessionLifecycle lifecycle) =>
    ControllerCatalogInitializationRequest(
      lease: lifecycle.requireActiveLease(),
      storageEpoch: 7,
    );

class _Cache implements OfficialCatalogCacheStore {
  _Cache(this.catalog, {this.revision = 2, this.hash = 'h'});
  final List<Waveform> catalog;
  final int revision;
  final String hash;
  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async =>
      OfficialCatalogRemoteCacheRecord(
        catalog: catalog,
        cacheSchemaVersion: 1,
        catalogRevision: revision,
        catalogHash: hash,
        fetchedAt: DateTime.utc(2026),
        isComplete: true,
        isVerified: true,
      );
}

class _Bundled implements BundledOfficialCatalogSource {
  _Bundled(
    this.catalog, {
    this.revision = 1,
    this.hash = 'b',
    this.defaults = const {},
  });
  final List<Waveform> catalog;
  final int revision;
  final String hash;
  final Map<WaveformChannel, Iterable<String>> defaults;
  @override
  BundledOfficialCatalogSnapshot read() => BundledOfficialCatalogSnapshot(
    catalog: catalog,
    catalogRevision: revision,
    catalogHash: hash,
    defaultWaveformKeysByChannel: defaults,
  );
}

class _NullCache implements OfficialCatalogCacheStore {
  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async => null;
}

class _ThrowingCache implements OfficialCatalogCacheStore {
  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() =>
      Future.error(StateError('cache'));
}

class _ThrowingBundled implements BundledOfficialCatalogSource {
  @override
  BundledOfficialCatalogSnapshot read() => throw StateError('bundled');
}

class _RecordingAuthorityResolver extends OfficialCatalogAuthorityResolver {
  _RecordingAuthorityResolver(List<Waveform> catalog)
    : super(
        cacheStore: _Cache(catalog),
        bundledSource: _Bundled(catalog),
        supportedCacheSchemaVersion: 1,
      );

  int? storageEpoch;

  @override
  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) {
    storageEpoch = request.storageEpoch;
    return super.resolve(request);
  }
}

class _ResolvedAuthorityResolver extends OfficialCatalogAuthorityResolver {
  _ResolvedAuthorityResolver({
    required this.catalog,
    required this.source,
    required this.revision,
    required this.hash,
  }) : super(
         cacheStore: _NullCache(),
         bundledSource: _Bundled(catalog),
         supportedCacheSchemaVersion: 1,
       );

  final List<Waveform> catalog;
  final OfficialCatalogAuthoritySource source;
  final int revision;
  final String hash;

  @override
  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) async => ResolvedOfficialCatalogAuthority(
    source: source,
    catalog: catalog,
    catalogRevision: revision,
    catalogHash: hash,
    diagnostics: const [],
  );
}

class _BlockingAuthorityResolver extends OfficialCatalogAuthorityResolver {
  _BlockingAuthorityResolver(List<Waveform> catalog)
    : super(
        cacheStore: _Cache(catalog),
        bundledSource: _Bundled(catalog),
        supportedCacheSchemaVersion: 1,
      );

  final resolutionStarted = Completer<void>();
  final allowResolution = Completer<void>();

  @override
  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) async {
    resolutionStarted.complete();
    await allowResolution.future;
    return super.resolve(request);
  }
}

class _BlockingRepairCoordinator
    extends ControllerConfigurationRepairCoordinator {
  _BlockingRepairCoordinator(super.dao);

  final repairStarted = Completer<void>();
  final allowRepair = Completer<void>();

  @override
  Future<ControllerConfigurationRepairSummary> repairInTransaction(
    ControllerConfigurationRepairRequest request,
  ) async {
    repairStarted.complete();
    await allowRepair.future;
    return super.repairInTransaction(request);
  }
}

List<Waveform> _catalog() => const [
  Waveform(
    id: 0,
    waveformKey: 'official.swing.one',
    officialKey: 'official.swing.one',
    name: 'swing',
    channel: WaveformChannel.swing,
    contentRevision: 1,
    keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
  ),
  Waveform(
    id: 0,
    waveformKey: 'official.vibration.one',
    officialKey: 'official.vibration.one',
    name: 'vibration',
    channel: WaveformChannel.vibration,
    contentRevision: 1,
    keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
  ),
];
