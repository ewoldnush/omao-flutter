import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
  });

  tearDown(() => resources.dispose());

  test('catalog-state.seeds-bundled-cache-once-without-page-entry-overwrite',
      () async {
    await repository.initializeOfficialCatalog();

    final state = await database.db.controllerDao.getOfficialCatalogState();
    expect(state?.source, 'bundled');
    expect(
      state?.catalogRevision,
      BundledOfficialWaveformCatalog.bundledContentRevision,
    );
    expect(state?.catalogHash, BundledOfficialWaveformCatalog.catalogHash);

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
    expect(afterPageEntry?.durationMs, 1234);
    expect(afterPageEntry?.waveformKey, original.waveformKey);
  });
}
