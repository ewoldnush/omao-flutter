import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide FavoriteSlot, Waveform, WaveformKeyframe;
import 'package:omao_app/core/database/daos/controller_dao.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_repair_coordinator.dart';
import 'package:omao_app/features/controller/application/services/controller_configuration_reset_coordinator.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/configuration_scope_capabilities.dart';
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
    'controller.configuration-reset.rebuilds-all-controller-configuration-from-resolved-authority',
    () async {
      final customId = await _insertCustom(database);
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: customId,
        ),
      );
      await database.controllerDaoFor().upsertWaveformConfigSyncState(
        WaveformConfigSyncStatesCompanion.insert(channel: 'swing'),
      );
      var observedCommit = false;

      final result = await _coordinator(database, _catalog(), () async {
        observedCommit =
            (await database.controllerDaoFor().getAllWaveforms()).length == 2 &&
            (await database.controllerDaoFor().getAllFavoriteSlots()).length ==
                2 &&
            await database.controllerDaoFor().getOfficialCatalogState() != null;
        return 11;
      }).reset(_request(lifecycle));

      final success = result as ControllerConfigurationResetSuccess;
      expect(
        success.authoritySource,
        OfficialCatalogAuthoritySource.remoteCache,
      );
      expect(success.authorityRevision, 2);
      expect(success.authorityHash, 'cache-hash');
      expect(success.readRefreshRevision, 11);
      expect(observedCommit, isTrue);
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState('swing'),
        isNull,
      );
      expect(
        (await database.controllerDaoFor().getAllWaveforms()).map(
          (row) => row.waveform.waveformKey,
        ),
        {'official.swing.one', 'official.vibration.one'},
      );
      expect(
        await database.controllerDaoFor().getAllFavoriteSlots(),
        hasLength(2),
      );
      expect(
        success.repairSummary.usedAuthorityDefaultChannels,
        WaveformChannel.values.toSet(),
      );
    },
  );

  test(
    'controller.configuration-reset.mio-scope.rebuilds-vibration-authority',
    () async {
      final mioDao = database.controllerDaoFor(ConfigurationScope.omaoMio);
      final result = await _coordinator(
        database,
        [_catalog().last],
        () => 1,
        dao: mioDao,
        targetChannels: ConfigurationScope.omaoMio.supportedWaveformChannels,
      ).reset(_request(lifecycle));

      expect(result, isA<ControllerConfigurationResetSuccess>());
      expect(await mioDao.getAllWaveforms(), hasLength(1));
      expect(
        await mioDao.getFavoriteSlotsByChannel(WaveformChannel.vibration.name),
        hasLength(1),
      );
      expect(
        (result as ControllerConfigurationResetSuccess)
            .repairSummary
            .usedAuthorityDefaultChannels,
        {WaveformChannel.vibration},
      );
    },
  );

  test(
    'controller.configuration-reset.authority-unavailable-keeps-existing-configuration',
    () async {
      final customId = await _insertCustom(database);
      var publishCount = 0;

      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        cacheStore: _ThrowingCache(),
        bundledSource: _ThrowingBundled(),
      ).reset(_request(lifecycle));

      final failure = result as ControllerConfigurationResetFailure;
      expect(
        failure.kind,
        ControllerConfigurationResetFailureKind.authorityUnavailable,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
      expect(publishCount, 0);
    },
  );

  test(
    'controller.configuration-reset.invalid-authority-metadata-keeps-existing-configuration',
    () async {
      final customId = await _insertCustom(database);
      final result = await _coordinator(
        database,
        _catalog(),
        () => 1,
        authorityResolver: _ResolvedAuthorityResolver(
          catalog: _catalog(),
          revision: 0,
          hash: ' ',
        ),
      ).reset(_request(lifecycle));

      final failure = result as ControllerConfigurationResetFailure;
      expect(
        failure.kind,
        ControllerConfigurationResetFailureKind.invalidAuthority,
      );
      expect(failure.diagnostics, {
        ControllerConfigurationResetAuthorityMetadataIssue.nonPositiveRevision,
        ControllerConfigurationResetAuthorityMetadataIssue.blankHash,
      });
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
    },
  );

  test(
    'controller.configuration-reset.invalid-authority-content-keeps-existing-configuration',
    () async {
      final customId = await _insertCustom(database);
      final result = await _coordinator(database, const [
        Waveform(id: 0, name: '', channel: WaveformChannel.swing),
      ], () => 1).reset(_request(lifecycle));

      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.invalidAuthority,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
    },
  );

  test(
    'controller.configuration-reset.storage-failure-rolls-back-and-does-not-publish',
    () async {
      final customId = await _insertCustom(database);
      await database.db.customStatement('''
        CREATE TRIGGER abort_reset
        BEFORE INSERT ON waveforms
        WHEN NEW.official_key IS NOT NULL
        BEGIN
          SELECT RAISE(ABORT, 'injected reset failure');
        END
      ''');
      var publishCount = 0;

      final result = await _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
      ).reset(_request(lifecycle));

      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.storageFailure,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
      expect(publishCount, 0);
    },
  );

  test(
    'controller.configuration-reset.publication-failure-keeps-committed-reset',
    () async {
      final result = await _coordinator(
        database,
        _catalog(),
        () => throw StateError('publish'),
      ).reset(_request(lifecycle));

      final committed =
          result as ControllerConfigurationResetCommittedButUnpublished;
      expect(committed.diagnostics.single, isA<StateError>());
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
      expect(
        await database.controllerDaoFor().getAllFavoriteSlots(),
        hasLength(2),
      );
    },
  );

  test(
    'controller.configuration-reset.stale-lease-does-not-read-or-write',
    () async {
      final customId = await _insertCustom(database);
      final lease = lifecycle.requireActiveLease();
      lifecycle.beginTermination(SessionTerminationReason.userLogout);

      final result = await _coordinator(database, _catalog(), () => 1).reset(
        ControllerConfigurationResetRequest(
          lease: lease,
          storageEpoch: 7,
          resetAuthorized: true,
        ),
      );

      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.staleSession,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
    },
  );

  test(
    'controller.configuration-reset.request-requires-explicit-authorization',
    () {
      expect(
        () => ControllerConfigurationResetRequest(
          lease: lifecycle.requireActiveLease(),
          storageEpoch: 7,
          resetAuthorized: false,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.configuration-reset.falls-back-to-bundled-and-persists-applied-identity',
    () async {
      final result = await _coordinator(
        database,
        _catalog(),
        () => 1,
        cacheStore: _NullCache(),
        bundledSource: _Bundled(_catalog(), revision: 9, hash: 'bundled-hash'),
      ).reset(_request(lifecycle));

      final success = result as ControllerConfigurationResetSuccess;
      final state = await database.controllerDaoFor().getOfficialCatalogState();
      expect(success.authoritySource, OfficialCatalogAuthoritySource.bundled);
      expect(success.authorityRevision, 9);
      expect(success.authorityHash, 'bundled-hash');
      expect(state?.source, 'bundled');
      expect(state?.catalogRevision, 9);
      expect(state?.catalogHash, 'bundled-hash');
    },
  );

  test(
    'controller.configuration-reset.forwards-storage-epoch-to-authority-resolution',
    () async {
      final resolver = _RecordingAuthorityResolver(_catalog());

      await _coordinator(
        database,
        _catalog(),
        () => 1,
        authorityResolver: resolver,
      ).reset(
        ControllerConfigurationResetRequest(
          lease: lifecycle.requireActiveLease(),
          storageEpoch: 42,
          resetAuthorized: true,
        ),
      );

      expect(resolver.storageEpoch, 42);
    },
  );

  test(
    'controller.configuration-reset.lease-invalidated-after-authority-resolution-does-not-repair',
    () async {
      final resolver = _BlockingAuthorityResolver(_catalog());
      var publishCount = 0;
      final future = _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        authorityResolver: resolver,
      ).reset(_request(lifecycle));
      await resolver.resolutionStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      resolver.allowResolution.complete();

      final result = await future;
      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.staleSession,
      );
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.configuration-reset.lease-invalidated-during-repair-does-not-publish-stale-result',
    () async {
      final repair = _BlockingRepairCoordinator(database.controllerDaoFor());
      var publishCount = 0;
      final future = _coordinator(
        database,
        _catalog(),
        () => ++publishCount,
        repairCoordinator: repair,
      ).reset(_request(lifecycle));
      await repair.repairStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      repair.allowRepair.complete();

      final result = await future;
      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.staleSession,
      );
      expect(publishCount, 0);
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );

  test(
    'controller.configuration-reset.lease-invalidated-during-publication-does-not-return-success',
    () async {
      final publicationStarted = Completer<void>();
      final allowPublication = Completer<void>();
      final future = _coordinator(database, _catalog(), () async {
        publicationStarted.complete();
        await allowPublication.future;
        return 4;
      }).reset(_request(lifecycle));
      await publicationStarted.future;
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      allowPublication.complete();

      final result = await future;
      expect(
        (result as ControllerConfigurationResetFailure).kind,
        ControllerConfigurationResetFailureKind.staleSession,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), hasLength(2));
    },
  );
}

ControllerConfigurationResetCoordinator _coordinator(
  TestDatabase database,
  List<Waveform> catalog,
  ControllerConfigurationResetReadRefreshPublisher publish, {
  OfficialCatalogAuthorityResolver? authorityResolver,
  ControllerConfigurationRepairCoordinator? repairCoordinator,
  OfficialCatalogCacheStore? cacheStore,
  BundledOfficialCatalogSource? bundledSource,
  ControllerDao? dao,
  Set<WaveformChannel> targetChannels = const {
    WaveformChannel.swing,
    WaveformChannel.vibration,
  },
}) => ControllerConfigurationResetCoordinator(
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

ControllerConfigurationResetRequest _request(SessionLifecycle lifecycle) =>
    ControllerConfigurationResetRequest(
      lease: lifecycle.requireActiveLease(),
      storageEpoch: 7,
      resetAuthorized: true,
    );

Future<int> _insertCustom(TestDatabase database) =>
    database.controllerDaoFor().insertWaveform(
      WaveformsCompanion.insert(
        waveformKey: 'custom:before-reset',
        name: 'before reset',
        channel: 'swing',
        kind: const Value('custom'),
        isBuiltIn: const Value(false),
      ),
    );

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

class _Cache implements OfficialCatalogCacheStore {
  _Cache(this.catalog);

  final List<Waveform> catalog;

  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async =>
      OfficialCatalogRemoteCacheRecord(
        catalog: catalog,
        cacheSchemaVersion: 1,
        catalogRevision: 2,
        catalogHash: 'cache-hash',
        fetchedAt: DateTime.utc(2026),
        isComplete: true,
        isVerified: true,
      );
}

class _Bundled implements BundledOfficialCatalogSource {
  _Bundled(this.catalog, {this.revision = 1, this.hash = 'bundled-hash'});

  final List<Waveform> catalog;
  final int revision;
  final String hash;

  @override
  BundledOfficialCatalogSnapshot read() => BundledOfficialCatalogSnapshot(
    catalog: catalog,
    catalogRevision: revision,
    catalogHash: hash,
  );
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

class _NullCache implements OfficialCatalogCacheStore {
  @override
  Future<OfficialCatalogRemoteCacheRecord?> readLatest() async => null;
}

class _ResolvedAuthorityResolver extends OfficialCatalogAuthorityResolver {
  _ResolvedAuthorityResolver({
    required this.catalog,
    required this.revision,
    required this.hash,
  }) : super(
         cacheStore: _NullCache(),
         bundledSource: _Bundled(catalog),
         supportedCacheSchemaVersion: 1,
       );

  final List<Waveform> catalog;
  final int revision;
  final String hash;

  @override
  Future<OfficialCatalogAuthorityResolution> resolve(
    OfficialCatalogAuthorityResolutionRequest request,
  ) async => ResolvedOfficialCatalogAuthority(
    source: OfficialCatalogAuthoritySource.remoteCache,
    catalog: catalog,
    catalogRevision: revision,
    catalogHash: hash,
    diagnostics: const [],
  );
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
