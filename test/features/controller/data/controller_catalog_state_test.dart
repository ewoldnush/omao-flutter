import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/data/generated/controller_official_catalog_migration_index.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestDatabase database;
  late final controllerDao = database.controllerDaoFor();
  late ControllerRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = ControllerRepositoryImpl(controllerDao, database.db.userDao);
  });

  tearDown(() => resources.dispose());

  test(
    'catalog-state.reconciles-bundled-catalog-on-each-initialization',
    () async {
      await repository.initializeOfficialCatalog();

      final state = await controllerDao.getOfficialCatalogState();
      expect(state?.source, 'bundled');
      expect(
        state?.catalogRevision,
        ControllerOfficialCatalogMigrationIndex.catalogRevision,
      );
      expect(
        state?.catalogHash,
        ControllerOfficialCatalogMigrationIndex.catalogHash,
      );

      final original = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).firstWhere((waveform) => waveform.officialKey == 'official.swing.1');
      await repository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(
          original.copyWith(
            durationMs: 1234,
            contentRevision: (original.contentRevision ?? 0) + 1,
          ),
        ),
      ]);

      await repository.initializeOfficialCatalog();

      final afterPageEntry = await repository.getWaveformById(original.id);
      expect(afterPageEntry?.durationMs, original.durationMs);
      expect(afterPageEntry?.waveformKey, original.waveformKey);
    },
  );
}
