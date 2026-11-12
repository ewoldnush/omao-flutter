import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/bundled_official_waveform_catalog.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot_configuration_commit.dart';
import 'package:omao_app/features/controller/domain/models/official_waveform_change.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';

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

  test('controller.repository.scope.is-exposed-to-callers', () {
    expect(repository.configurationScope, ConfigurationScope.omaoOne);
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    expect(mioRepository.configurationScope, ConfigurationScope.omaoMio);
  });

  test('controller.waveform.catalog.type-round-trips', () async {
    await repository.applyOfficialCatalogChanges([
      OfficialWaveformChange.upsert(
        const Waveform(
          id: 0,
          name: '官方目录项',
          channel: WaveformChannel.swing,
          kind: WaveformKind.official,
          officialKey: 'official.swing.test',
          isBuiltIn: true,
        ),
      ),
    ]);
    final official = (await repository.getWaveformsByChannel(
      WaveformChannel.swing,
    )).singleWhere((waveform) => waveform.officialKey == 'official.swing.test');
    final customId = await repository.saveWaveform(
      _customWaveform(name: '用户目录项'),
    );

    expect(official.kind, WaveformKind.official);
    expect(official.isBuiltIn, isTrue);
    expect(official.officialKey, 'official.swing.test');
    expect(
      (await repository.getWaveformById(customId))!.kind,
      WaveformKind.custom,
    );
    expect((await repository.getWaveformById(customId))!.isBuiltIn, isFalse);
  });

  test(
    'controller.catalog-init.blank-custom-row-does-not-block-default-slots',
    () async {
      await database.db.customStatement('''
        INSERT INTO waveforms (
          waveform_key, name, channel, kind, is_built_in, created_at, updated_at
        ) VALUES ('custom:legacy-empty-name', '', 'swing', 'custom', 0, 1, 1)
      ''');

      await repository.initializeOfficialCatalog();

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
    'controller.catalog-init.default-slots-are-isolated-per-channel',
    () async {
      await repository.initializeOfficialCatalog();
      final originalSwingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      await repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.vibration,
        const [],
      );

      final reopenedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      await reopenedRepository.initializeOfficialCatalog();

      expect(
        await reopenedRepository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        originalSwingSlots,
      );
      expect(
        await reopenedRepository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        isNotEmpty,
      );
    },
  );

  test(
    'controller.catalog-init.reseeds-only-channel-without-official-waveforms',
    () async {
      await repository.initializeOfficialCatalog();
      final originalSwingWaveforms = await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      );
      final originalSwingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );

      await database.db.transaction(() async {
        await database.db.customStatement(
          "DELETE FROM favorite_slots WHERE channel = 'vibration'",
        );
        await database.db.customStatement(
          '''DELETE FROM waveform_keyframes WHERE waveform_id IN
          (SELECT id FROM waveforms WHERE channel = 'vibration')''',
        );
        await database.db.customStatement(
          "DELETE FROM waveforms WHERE channel = 'vibration'",
        );
      });

      final reopenedRepository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      await reopenedRepository.initializeOfficialCatalog();

      expect(
        await reopenedRepository.getWaveformsByChannel(WaveformChannel.swing),
        originalSwingWaveforms,
      );
      expect(
        await reopenedRepository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        originalSwingSlots,
      );
      expect(
        (await reopenedRepository.getWaveformsByChannel(
          WaveformChannel.vibration,
        )).map((waveform) => waveform.officialKey),
        BundledOfficialWaveformCatalog.buildForChannel(
          WaveformChannel.vibration,
        ).map((waveform) => waveform.officialKey),
      );
      expect(
        await reopenedRepository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        isNotEmpty,
      );
    },
  );

  /*
   * Removed v14 runtime-catalog-repair tests. v15 performs identity repair
   * during database migration, and page initialization must not accept or
   * repair keyless/invalid official rows in a healthy current schema.
   */
  /* test(
    'controller.waveform.catalog.initialize-rebuilds-legacy-official-and-remaps-slot',
    () async {
      const legacyName = '丝绸摩挲';
      const legacyChannel = WaveformChannel.swing;
      final catalogItem = BundledOfficialWaveformCatalog.buildForChannel(
        legacyChannel,
      ).singleWhere((waveform) => waveform.name == legacyName);
      await database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, official_key, is_built_in) "
        "VALUES ('$legacyName', '${legacyChannel.name}', 'official', NULL, 1)",
      );
      final legacy =
          (await repository.getWaveformsByChannel(legacyChannel)).single;
      const slot = FavoriteSlot(
        channel: legacyChannel,
        page: 1,
        index: 2,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(slot.copyWith(waveformId: legacy.id));

      await repository.initializeOfficialCatalog();

      expect(await repository.getWaveformById(legacy.id), isNull);
      final migrated = (await repository.getWaveformsByChannel(
        legacyChannel,
      )).singleWhere(
        (waveform) => waveform.officialKey == catalogItem.officialKey,
      );
      expect(migrated.kind, WaveformKind.official);
      expect(migrated.officialKey, catalogItem.officialKey);
      expect(migrated.contentRevision, catalogItem.contentRevision);
      expect(migrated.durationMs, catalogItem.durationMs);
      expect(migrated.signalIntervalMs, catalogItem.signalIntervalMs);
      expect(migrated.signalDelayMs, catalogItem.signalDelayMs);
      expect(migrated.keyframes, catalogItem.keyframes);
      expect(
        (await repository.getWaveformsByChannel(
          legacyChannel,
        )).where((waveform) => waveform.name == legacyName),
        hasLength(1),
      );
      expect(await repository.getFavoriteSlotsByChannel(legacyChannel), [
        slot.copyWith(index: 0, waveformId: migrated.id),
      ]);
    },
  );

  test(
    'controller.waveform.catalog.initialize-rebuilds-keyed-invalid-official',
    () async {
      final bundled =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.swing,
          ).first;
      await database.db.customStatement('PRAGMA ignore_check_constraints = ON');
      try {
        await database.db.customStatement(
          "INSERT INTO waveforms "
          "(name, channel, kind, official_key, is_built_in) VALUES "
          "('损坏官方预设', 'invalid-channel', 'invalid-kind', "
          "'${bundled.officialKey}', 1)",
        );
      } finally {
        await database.db.customStatement(
          'PRAGMA ignore_check_constraints = OFF',
        );
      }
      final row =
          await database.db
              .customSelect(
                "SELECT id FROM waveforms WHERE official_key = '${bundled.officialKey}'",
              )
              .getSingle();
      final id = row.read<int>('id');

      await repository.initializeOfficialCatalog();

      expect(await repository.getWaveformById(id), isNull);
      final repaired = (await repository.getWaveformsByChannel(
        bundled.channel,
      )).singleWhere((waveform) => waveform.officialKey == bundled.officialKey);
      expect(repaired.id, isNot(id));
      expect(repaired.channel, bundled.channel);
      expect(repaired.kind, WaveformKind.official);
      expect(repaired.officialKey, bundled.officialKey);
      expect(repaired.contentRevision, bundled.contentRevision);
      expect(repaired.keyframes, bundled.keyframes);
    },
  );

  test('controller.waveform.catalog.initialize-skips-invalid-custom', () async {
    await database.db.customStatement('PRAGMA ignore_check_constraints = ON');
    try {
      await database.db.customStatement(
        "INSERT INTO waveforms "
        "(name, channel, kind, is_built_in) VALUES "
        "('损坏自定义波形', 'invalid-channel', 'invalid-kind', 0)",
      );
    } finally {
      await database.db.customStatement(
        'PRAGMA ignore_check_constraints = OFF',
      );
    }
    final row =
        await database.db
            .customSelect("SELECT id FROM waveforms WHERE name = '损坏自定义波形'")
            .getSingle();
    final id = row.read<int>('id');

    await repository.initializeOfficialCatalog();

    expect(await repository.getWaveformById(id), isNull);
    expect(
      await repository.getAllWaveforms(),
      isNot(
        contains(isA<Waveform>().having((waveform) => waveform.id, 'id', id)),
      ),
    );
    expect(
      await database.db
          .customSelect('SELECT id FROM waveforms WHERE id = $id')
          .get(),
      hasLength(1),
    );
  });

  test(
    'controller.waveform.catalog.initialize-key-wins-over-legacy-name',
    () async {
      final bundled = BundledOfficialWaveformCatalog.buildForChannel(
        WaveformChannel.swing,
      );
      final keyedTarget = bundled[0];
      final nameTarget = bundled[1];
      await database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, official_key, is_built_in) "
        "VALUES ('${nameTarget.name}', 'swing', 'official', "
        "'${keyedTarget.officialKey}', 1)",
      );
      final id = (await database.db
              .customSelect(
                "SELECT id FROM waveforms WHERE official_key = '${keyedTarget.officialKey}'",
              )
              .getSingle())
          .read<int>('id');
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: id,
        ),
      );

      await repository.initializeOfficialCatalog();

      final keyedRebuilt = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere(
        (waveform) => waveform.officialKey == keyedTarget.officialKey,
      );
      expect(await repository.getWaveformById(id), isNull);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: keyedRebuilt.id,
          ),
        ],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: vibrationId,
          ),
        ],
      );
    },
  );

  test(
    'controller.waveform.catalog.initialize-normalizes-unknown-key-custom',
    () async {
      await database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, official_key, "
        "content_revision, is_built_in) VALUES "
        "('带未知 key 的历史自定义', 'vibration', 'official', "
        "'official.removed.unknown', 99, 0)",
      );
      final id = (await database.db
              .customSelect(
                "SELECT id FROM waveforms WHERE name = '带未知 key 的历史自定义'",
              )
              .getSingle())
          .read<int>('id');
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 1,
          index: 2,
          waveformId: id,
        ),
      );

      await repository.initializeOfficialCatalog();

      final normalized = await repository.getWaveformById(id);
      expect(normalized, isNotNull);
      expect(normalized!.effectiveKind, WaveformKind.custom);
      expect(normalized.officialKey, isNull);
      expect(normalized.contentRevision, isNull);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 0,
            waveformId: id,
          ),
        ],
      );
    },
  );

  test('controller.waveform.custom.startup-deduplicates-and-enforces-name-index', () async {
    await database.db.customStatement(
      "INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at) "
      "VALUES (101, '重复自定义', 'swing', 'custom', 0, 1, 1)",
    );
    await database.db.customStatement(
      "INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at) "
      "VALUES (102, '重复自定义', 'swing', 'custom', 0, 2, 2)",
    );
    await database.db.customStatement(
      'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) VALUES (101, 1, 11)',
    );
    await database.db.customStatement(
      'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) VALUES (102, 1, 22)',
    );
    await database.db.customStatement(
      "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 0, 101)",
    );
    await database.db.customStatement(
      "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 1, 102)",
    );

    await repository.initializeOfficialCatalog();

    expect(await repository.getWaveformById(101), isNull);
    expect(await repository.getWaveformById(102), isNotNull);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
      containsAll([
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 102,
        ),
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: 102,
        ),
      ]),
    );
    await expectLater(
      database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, is_built_in) VALUES ('重复自定义', 'swing', 'custom', 0)",
      ),
      throwsA(isA<SqliteException>()),
    );
  });

  test('controller.favorite-slot.read-skips-invalid-channel', () async {
    await repository.initializeOfficialCatalog();
    final waveform =
        (await repository.getWaveformsByChannel(WaveformChannel.swing)).first;
    await database.db.customStatement('PRAGMA ignore_check_constraints = ON');
    try {
      await database.db.customStatement(
        "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) "
        "VALUES ('invalid-channel', 0, 0, ${waveform.id})",
      );
    } finally {
      await database.db.customStatement(
        'PRAGMA ignore_check_constraints = OFF',
      );
    }

    final slots = await repository.getAllFavoriteSlots();

    expect(slots, isNotEmpty);
    expect(
      slots,
      isNot(
        contains(
          isA<FavoriteSlot>().having(
            (slot) => slot.channel.name,
            'channel',
            'invalid-channel',
          ),
        ),
      ),
    );
  });

  test(
    'controller.waveform.catalog.initialize-removes-unmatched-legacy-and-keeps-custom',
    () async {
      final swingCatalog = BundledOfficialWaveformCatalog.buildForChannel(
        WaveformChannel.swing,
      );
      final vibrationNames =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.vibration,
          ).map((waveform) => waveform.name).toSet();
      final target = swingCatalog.firstWhere(
        (waveform) => !vibrationNames.contains(waveform.name),
      );
      const renamedLegacyName = '历史改名官方波形';

      // A keyed record makes the legacy compatibility pass eligible without
      // sharing an identity with any bundled item under test.
      await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '保留的官方锚点',
          officialKey: 'official.swing.legacy-compatibility-anchor',
          channel: WaveformChannel.swing,
        ),
      );
      await database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, official_key, is_built_in) "
        "VALUES ('$renamedLegacyName', 'swing', 'official', NULL, 1)",
      );
      await database.db.customStatement(
        "INSERT INTO waveforms (name, channel, kind, official_key, is_built_in) "
        "VALUES ('${target.name}', 'vibration', 'official', NULL, 1)",
      );
      await database.db.customStatement(
        '''INSERT INTO waveforms (name, channel, kind, official_key, is_built_in)
VALUES ('历史官方分类但未标内置', 'swing', 'official', NULL, 0)''',
      );
      final customId = await repository.saveWaveform(
        _customWaveform(name: target.name, channel: WaveformChannel.swing),
      );
      final renamedLegacy = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.name == renamedLegacyName);
      final wrongChannelLegacy = (await repository.getWaveformsByChannel(
        WaveformChannel.vibration,
      )).singleWhere((waveform) => waveform.name == target.name);
      final unmarkedOfficial = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.name == '历史官方分类但未标内置');
      final customBefore = await repository.getWaveformById(customId);
      expect(customBefore, isNotNull);

      await repository.initializeOfficialCatalog();

      final renamedAfter = await repository.getWaveformById(renamedLegacy.id);
      final wrongChannelAfter = await repository.getWaveformById(
        wrongChannelLegacy.id,
      );
      final customAfter = await repository.getWaveformById(customId);
      expect(renamedAfter, isNull);
      expect(wrongChannelAfter, isNull);
      final unmarkedAfter = await repository.getWaveformById(
        unmarkedOfficial.id,
      );
      expect(unmarkedAfter, isNotNull);
      expect(unmarkedAfter!.effectiveKind, WaveformKind.custom);
      expect(unmarkedAfter.officialKey, isNull);
      expect(unmarkedAfter.contentRevision, isNull);
      expect(customAfter, isNotNull);
      expect(customAfter, customBefore);
      expect(customAfter!.effectiveKind, WaveformKind.custom);

      final bundledAfter = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.officialKey == target.officialKey);
      expect(bundledAfter.id, isNot(customId));
      expect(bundledAfter.name, target.name);
    },
  );

  test(
    'controller.waveform.catalog.initialize-rebuilds-stale-official-and-remaps-slots',
    () async {
      final bundled =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.swing,
          ).first;
      await repository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(
          bundled.copyWith(
            name: '${bundled.name}（旧版）',
            durationMs: bundled.durationMs + 1000,
            signalIntervalMs: bundled.signalIntervalMs + 10,
            signalDelayMs: bundled.signalDelayMs + 10,
            contentRevision: bundled.contentRevision! - 1,
            keyframes: const [WaveformKeyframe(timeMs: 1000, value: 1)],
          ),
        ),
      ]);
      final stale = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.officialKey == bundled.officialKey);
      const slot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(slot.copyWith(waveformId: stale.id));

      await repository.initializeOfficialCatalog();

      expect(await repository.getWaveformById(stale.id), isNull);
      final upgraded = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.officialKey == bundled.officialKey);
      expect(upgraded.id, isNot(stale.id));
      expect(upgraded.name, bundled.name);
      expect(upgraded.channel, bundled.channel);
      expect(upgraded.durationMs, bundled.durationMs);
      expect(upgraded.signalIntervalMs, bundled.signalIntervalMs);
      expect(upgraded.signalDelayMs, bundled.signalDelayMs);
      expect(upgraded.officialKey, bundled.officialKey);
      expect(upgraded.contentRevision, bundled.contentRevision);
      expect(upgraded.keyframes, bundled.keyframes);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [slot.copyWith(waveformId: upgraded.id)],
      );
    },
  );

  test(
    'controller.waveform.catalog.initialize-rebuilds-all-stale-officials',
    () async {
      final bundled = BundledOfficialWaveformCatalog.buildAll();
      await repository.applyOfficialCatalogChanges([
        for (final waveform in bundled)
          OfficialWaveformChange.upsert(
            waveform.copyWith(
              contentRevision: waveform.contentRevision! - 1,
              keyframes: const [WaveformKeyframe(timeMs: 1, value: 1)],
            ),
          ),
      ]);

      await repository.initializeOfficialCatalog();

      final actual = [
        ...await repository.getWaveformsByChannel(WaveformChannel.swing),
        ...await repository.getWaveformsByChannel(WaveformChannel.vibration),
      ];
      expect(actual, hasLength(bundled.length));
      expect(
        actual.map((waveform) => waveform.officialKey).toSet(),
        hasLength(bundled.length),
      );
      for (final expected in bundled) {
        final upgraded = actual.singleWhere(
          (waveform) => waveform.officialKey == expected.officialKey,
        );
        expect(upgraded.name, expected.name);
        expect(upgraded.durationMs, expected.durationMs);
        expect(upgraded.signalIntervalMs, expected.signalIntervalMs);
        expect(upgraded.signalDelayMs, expected.signalDelayMs);
        expect(upgraded.contentRevision, expected.contentRevision);
        expect(upgraded.keyframes, expected.keyframes);
      }
    },
  );

  test(
    'controller.waveform.catalog.initialize-rebuilds-keyed-channel-mismatch-and-remaps-slot',
    () async {
      final bundled =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.swing,
          ).first;
      final mismatched = await _saveOfficialWaveform(
        repository,
        bundled.copyWith(
          channel: WaveformChannel.vibration,
          contentRevision: null,
          keyframes: const [WaveformKeyframe(timeMs: 777, value: 8)],
        ),
      );
      const slot = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 1,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(
        slot.copyWith(waveformId: mismatched.id),
      );
      final legacyBundled = BundledOfficialWaveformCatalog.buildForChannel(
        WaveformChannel.swing,
      ).firstWhere((waveform) => waveform.officialKey != bundled.officialKey);
      await database.db.customStatement(
        'INSERT INTO waveforms (name, channel, kind, official_key, is_built_in) '
        'VALUES (\'${legacyBundled.name}\', \'swing\', \'official\', NULL, 1)',
      );
      final legacyBefore = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.name == legacyBundled.name);

      await repository.initializeOfficialCatalog();

      expect(await repository.getWaveformById(mismatched.id), isNull);
      final after = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere((waveform) => waveform.officialKey == bundled.officialKey);
      expect(after.id, isNot(mismatched.id));
      expect(after.name, bundled.name);
      expect(after.channel, WaveformChannel.swing);
      expect(after.durationMs, bundled.durationMs);
      expect(after.signalIntervalMs, bundled.signalIntervalMs);
      expect(after.signalDelayMs, bundled.signalDelayMs);
      expect(after.kind, WaveformKind.official);
      expect(after.officialKey, bundled.officialKey);
      expect(after.contentRevision, bundled.contentRevision);
      expect(after.keyframes, bundled.keyframes);
      expect(
        await repository.getWaveformById(legacyBefore.id),
        isNull,
        reason: '无 stable officialKey 的历史内置波形必须随旧官方集合删除',
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        contains(
          slot.copyWith(
            channel: WaveformChannel.swing,
            index: 0,
            waveformId: after.id,
          ),
        ),
      );
    },
  );

  test(
    'controller.waveform.catalog.initialize-compacts-recovered-slots-within-page',
    () async {
      await repository.initializeOfficialCatalog();
      await database.db.customStatement('DELETE FROM favorite_slots');
      final knownOfficial =
          (await repository.getWaveformsByChannel(WaveformChannel.swing)).first;
      await database.db.customStatement(
        '''INSERT INTO waveforms (name, channel, kind, official_key, is_built_in)
VALUES ('应删除的未知官方项', 'swing', 'official', 'official.swing.removed', 1)''',
      );
      final unknownOfficialId = (await database.db
              .customSelect(
                'SELECT id FROM waveforms WHERE official_key = \'official.swing.removed\'',
              )
              .getSingle())
          .read<int>('id');
      final customA = await repository.saveWaveform(
        _customWaveform(name: '保留自定义 A', channel: WaveformChannel.swing),
      );
      final customB = await repository.saveWaveform(
        _customWaveform(name: '保留自定义 B', channel: WaveformChannel.swing),
      );
      final customC = await repository.saveWaveform(
        _customWaveform(name: '保留自定义 C', channel: WaveformChannel.swing),
      );
      await repository.setFavoriteSlot(
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 0,
        ).copyWith(waveformId: unknownOfficialId),
      );
      await repository.setFavoriteSlot(
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: 0,
        ).copyWith(waveformId: customA),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 2,
          waveformId: knownOfficial.id,
        ),
      );
      await repository.setFavoriteSlot(
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 3,
          waveformId: 0,
        ).copyWith(waveformId: customB),
      );
      await repository.setFavoriteSlot(
        const FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 1,
          index: 2,
          waveformId: 0,
        ).copyWith(waveformId: customC),
      );

      await repository.initializeOfficialCatalog();

      expect(await repository.getWaveformById(unknownOfficialId), isNull);
      expect(await repository.getWaveformById(knownOfficial.id), isNull);
      final rebuiltOfficial = (await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      )).singleWhere(
        (waveform) => waveform.officialKey == knownOfficial.officialKey,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: customA,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 1,
            waveformId: rebuiltOfficial.id,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 2,
            waveformId: customB,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 1,
            index: 0,
            waveformId: customC,
          ),
        ],
      );
    },
  );

  test(
    'controller.waveform.catalog.initialize-adds-missing-official-with-existing-catalog',
    () async {
      final bundled = BundledOfficialWaveformCatalog.buildAll();
      final retainedBundled = bundled.first;
      await repository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(retainedBundled),
      ]);
      final retained =
          (await repository.getWaveformsByChannel(
            retainedBundled.channel,
          )).single;
      const slot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 2,
        index: 3,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(slot.copyWith(waveformId: retained.id));

      await repository.initializeOfficialCatalog();

      final actual = [
        ...await repository.getWaveformsByChannel(WaveformChannel.swing),
        ...await repository.getWaveformsByChannel(WaveformChannel.vibration),
      ];
      expect(actual, hasLength(bundled.length));
      final retainedAfter = actual.singleWhere(
        (waveform) => waveform.officialKey == retainedBundled.officialKey,
      );
      expect(retainedAfter.id, retained.id);
      expect(retainedAfter.keyframes, retainedBundled.keyframes);
      expect(
        actual.singleWhere(
          (waveform) => waveform.officialKey == bundled.last.officialKey,
        ),
        isNotNull,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        contains(slot.copyWith(waveformId: retained.id)),
      );
    },
  );

  test('controller.waveform.catalog.initialize-is-idempotent', () async {
    await Future.wait([
      repository.initializeOfficialCatalog(),
      repository.initializeOfficialCatalog(),
    ]);
    final firstWaveforms = [
      ...await repository.getWaveformsByChannel(WaveformChannel.swing),
      ...await repository.getWaveformsByChannel(WaveformChannel.vibration),
    ];
    final firstSlots = await repository.getAllFavoriteSlots();

    await repository.initializeOfficialCatalog();

    final secondWaveforms = [
      ...await repository.getWaveformsByChannel(WaveformChannel.swing),
      ...await repository.getWaveformsByChannel(WaveformChannel.vibration),
    ];
    expect(
      secondWaveforms.map((waveform) => waveform.officialKey).toSet(),
      firstWaveforms.map((waveform) => waveform.officialKey).toSet(),
    );
    for (final before in firstWaveforms) {
      final after = secondWaveforms.singleWhere(
        (waveform) => waveform.officialKey == before.officialKey,
      );
      expect(after.id, before.id);
      expect(after.contentRevision, before.contentRevision);
      expect(after.keyframes, before.keyframes);
    }
    expect(await repository.getAllFavoriteSlots(), firstSlots);
  });

  test(
    'controller.waveform.catalog.initialize-rebuilds-higher-local-official-content',
    () async {
      final bundled =
          BundledOfficialWaveformCatalog.buildForChannel(
            WaveformChannel.vibration,
          ).first;
      final remoteNewer = bundled.copyWith(
        contentRevision: bundled.contentRevision! + 1,
        keyframes: const [WaveformKeyframe(timeMs: 1000, value: 99)],
      );
      await repository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(remoteNewer),
      ]);

      await repository.initializeOfficialCatalog();

      final actual = (await repository.getWaveformsByChannel(
        WaveformChannel.vibration,
      )).singleWhere((waveform) => waveform.officialKey == bundled.officialKey);
      expect(actual.contentRevision, bundled.contentRevision);
      expect(actual.keyframes, bundled.keyframes);
    },
  );

  */
  test('controller.waveform.official.normal-crud-rejects', () async {
    final official = await _saveOfficialWaveform(
      repository,
      _officialWaveform(
        name: '不可普通修改',
        officialKey: 'official.vibration.crud-rejects',
      ),
    );

    await expectLater(
      repository.saveWaveform(official.copyWith(name: '不应写入')),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      repository.deleteWaveform(official.id),
      throwsA(isA<ArgumentError>()),
    );

    expect((await repository.getWaveformById(official.id))!.name, '不可普通修改');
  });

  test(
    'controller.waveform.official.upsert-preserves-id-and-favorite-slot',
    () async {
      final original = await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '官方旧内容',
          officialKey: 'official.swing.stable-identity',
          channel: WaveformChannel.swing,
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 20)],
        ),
      );
      const slot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 1,
        index: 2,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(slot.copyWith(waveformId: original.id));

      await repository.applyOfficialCatalogChanges([
        OfficialWaveformChange.upsert(
          _officialWaveform(
            name: '官方新内容',
            officialKey: 'official.swing.stable-identity',
            channel: WaveformChannel.swing,
            keyframes: const [WaveformKeyframe(timeMs: 1000, value: 80)],
          ),
        ),
      ]);

      final updated = await repository.getWaveformById(original.id);
      expect(updated, isNotNull);
      expect(updated!.id, original.id);
      expect(updated.name, '官方新内容');
      expect(updated.officialKey, 'official.swing.stable-identity');
      expect(updated.keyframes, const [
        WaveformKeyframe(timeMs: 1000, value: 80),
      ]);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [slot.copyWith(waveformId: original.id)],
      );
    },
  );

  test('controller.waveform.official.delete-cleans-favorite-slots', () async {
    final official = await _saveOfficialWaveform(
      repository,
      _officialWaveform(
        name: '待下架官方项',
        officialKey: 'official.vibration.retired',
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: official.id,
      ),
    );

    await repository.applyOfficialCatalogChanges(const [
      OfficialWaveformChange.delete('official.vibration.retired'),
    ]);

    expect(await repository.getWaveformById(official.id), isNull);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      isEmpty,
    );
  });

  test('controller.waveform.custom.name-duplicate.rejects', () async {
    await repository.saveWaveform(_customWaveform(name: '重复名称'));

    await expectLater(
      repository.saveWaveform(_customWaveform(name: '重复名称')),
      throwsA(isA<StateError>()),
    );
  });

  test('controller.waveform.custom.update-missing-id.rejects', () async {
    await expectLater(
      repository.saveWaveform(
        _customWaveform(id: 999999, name: '不存在的波形', keyframes: const []),
      ),
      throwsA(anything),
    );
  });

  test('controller.waveform.custom.save-failure.rolls-back', () async {
    final id = await repository.saveWaveform(
      _customWaveform(
        name: '回滚前',
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 30)],
      ),
    );
    await database.db.customStatement('''
      CREATE TRIGGER reject_test_keyframe
      BEFORE INSERT ON waveform_keyframes
      WHEN NEW.value = 99
      BEGIN
        SELECT RAISE(ABORT, 'test keyframe write failure');
      END;
    ''');

    await expectLater(
      repository.saveWaveform(
        _customWaveform(
          id: id,
          name: '不应保存的新名称',
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 99)],
        ),
      ),
      throwsA(anything),
    );

    final restored = await database.controllerDaoFor().getWaveformById(id);
    expect(restored!.waveform.name, '回滚前');
    expect(restored.keyframes.map((keyframe) => keyframe.value), [30]);
  });

  test(
    'controller.waveform.custom.save-success.completes-before-return',
    () async {
      final id = await repository.saveWaveform(
        _customWaveform(
          name: '立即读回',
          keyframes: const [
            WaveformKeyframe(timeMs: 0, value: 25),
            WaveformKeyframe(timeMs: 1000, value: 80),
          ],
        ),
      );

      final saved = await database.controllerDaoFor().getWaveformById(id);
      expect(saved, isNotNull);
      expect(saved!.waveform.name, '立即读回');
      expect(
        saved.keyframes.map((keyframe) => [keyframe.timeMs, keyframe.value]),
        [
          [0, 25],
          [1000, 80],
        ],
      );
    },
  );

  test('controller.waveform.custom.save-persists', () async {
    final waveform = _customWaveform(
      name: '晚风',
      keyframes: const [
        WaveformKeyframe(timeMs: 0, value: 5),
        WaveformKeyframe(timeMs: 1000, value: 58),
        WaveformKeyframe(timeMs: 2000, value: 12),
      ],
    );

    final id = await repository.saveWaveform(waveform);
    final restored = await repository.getWaveformById(id);

    expect(restored, isNotNull);
    expect(restored!.id, id);
    expect(restored.name, '晚风');
    expect(restored.channel, WaveformChannel.vibration);
    expect(restored.durationMs, 8000);
    expect(restored.isBuiltIn, isFalse);
    expect(restored.keyframes, const [
      WaveformKeyframe(timeMs: 0, value: 0),
      WaveformKeyframe(timeMs: 1000, value: 58),
      WaveformKeyframe(timeMs: 2000, value: 15),
    ]);
  });

  test('controller.waveform.custom.update-replaces-keyframes', () async {
    final id = await repository.saveWaveform(
      _customWaveform(
        name: '旧波形',
        keyframes: const [
          WaveformKeyframe(timeMs: 0, value: 25),
          WaveformKeyframe(timeMs: 1000, value: 50),
        ],
      ),
    );

    final returnedId = await repository.saveWaveform(
      _customWaveform(
        id: id,
        name: '新波形',
        keyframes: const [
          WaveformKeyframe(timeMs: 2000, value: 95),
          WaveformKeyframe(timeMs: 0, value: 10),
          WaveformKeyframe(timeMs: 0, value: 40),
        ],
      ),
    );
    final restored = await repository.getWaveformById(id);

    expect(returnedId, id);
    expect(restored!.name, '新波形');
    expect(restored.keyframes, const [
      WaveformKeyframe(timeMs: 0, value: 40),
      WaveformKeyframe(timeMs: 2000, value: 95),
    ]);
    expect(
      (await database.controllerDaoFor().getWaveformById(id))!.keyframes,
      hasLength(2),
    );
  });

  test('controller.waveform.custom.update-preserves-waveform-key', () async {
    final id = await repository.saveWaveform(
      _customWaveform(
        name: '编辑前身份稳定',
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 20)],
      ),
    );
    final before = (await repository.getWaveformById(id))!;

    await repository.saveWaveform(
      before.copyWith(
        name: '编辑后身份稳定',
        keyframes: const [WaveformKeyframe(timeMs: 1000, value: 80)],
      ),
    );

    final after = await repository.getWaveformById(id);
    expect(after?.id, id);
    expect(after?.waveformKey, before.waveformKey);
    expect(after?.name, '编辑后身份稳定');
    expect(after?.keyframes, const [WaveformKeyframe(timeMs: 1000, value: 80)]);
  });

  test('controller.waveform.custom.slot-move-preserves-waveform-key', () async {
    final id = await repository.saveWaveform(_customWaveform(name: '移动身份稳定'));
    final waveformKey = (await repository.getWaveformById(id))!.waveformKey;
    await repository.replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: id,
      ),
    ]);

    await repository.replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 3,
        waveformId: id,
      ),
    ]);

    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      [
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 3,
          waveformId: id,
        ),
      ],
    );
    expect((await repository.getWaveformById(id))?.waveformKey, waveformKey);
  });

  test(
    'controller.waveform.custom.delete-recreate-same-name-generates-new-key',
    () async {
      final firstId = await repository.saveWaveform(
        _customWaveform(name: '可重建同名'),
      );
      final firstKey = (await repository.getWaveformById(firstId))!.waveformKey;
      await repository.deleteWaveform(firstId);

      final recreatedId = await repository.saveWaveform(
        _customWaveform(name: '可重建同名'),
      );
      final recreated = (await repository.getWaveformById(recreatedId))!;

      expect(recreated.id, isNot(firstId));
      expect(recreated.waveformKey, isNot(firstKey));
      expect(recreated.waveformKey, startsWith('custom:'));
    },
  );

  test('controller.waveform.custom.delete-cleans-slots', () async {
    final id = await repository.saveWaveform(_customWaveform(name: '待删除'));
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 1,
        index: 2,
        waveformId: id,
      ),
    );

    await repository.deleteWaveform(id);

    expect(await database.controllerDaoFor().getWaveformById(id), isNull);
    final slots = await database.controllerDaoFor().getFavoriteSlotsByChannel(
      'vibration',
    );
    expect(slots.where((slot) => slot.waveformId == id), isEmpty);
  });

  test('controller.waveform.custom.delete-failure-rolls-back-slots', () async {
    final id = await repository.saveWaveform(_customWaveform(name: '不可部分删除'));
    final slot = FavoriteSlot(
      channel: WaveformChannel.vibration,
      page: 1,
      index: 2,
      waveformId: id,
    );
    await repository.setFavoriteSlot(slot);
    await database.db.customStatement('''
      CREATE TRIGGER abort_waveform_delete
      BEFORE DELETE ON waveforms
      WHEN OLD.id = $id
      BEGIN
        SELECT RAISE(ABORT, 'injected waveform delete failure');
      END
    ''');

    await expectLater(repository.deleteWaveform(id), throwsA(anything));

    expect(await repository.getWaveformById(id), isNotNull);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      [slot],
    );
  });

  test(
    'controller.config.remote-custom-response-persists-slots-and-waveform',
    () async {
      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: '远程摇摆',
          values: const [20, 30, 40, 50, 60, 70, 80, 90],
        ),
      );

      expect(synced, isTrue);
      final waveform =
          (await repository.getWaveformsByChannel(
            WaveformChannel.swing,
          )).single;
      expect(waveform.name, '远程摇摆');
      expect(waveform.durationMs, 8000);
      expect(waveform.keyframes, const [
        WaveformKeyframe(timeMs: 1000, value: 20),
        WaveformKeyframe(timeMs: 2000, value: 30),
        WaveformKeyframe(timeMs: 3000, value: 40),
        WaveformKeyframe(timeMs: 4000, value: 50),
        WaveformKeyframe(timeMs: 5000, value: 60),
        WaveformKeyframe(timeMs: 6000, value: 70),
        WaveformKeyframe(timeMs: 7000, value: 80),
        WaveformKeyframe(timeMs: 8000, value: 90),
      ]);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: waveform.id,
          ),
        ],
      );
    },
  );

  test(
    'controller.config.remote-custom-response-failure-rolls-back-waveform-and-slots',
    () async {
      await database.db.customStatement('''
        CREATE TRIGGER abort_remote_slot_insert
        BEFORE INSERT ON favorite_slots
        WHEN NEW.channel = 'swing'
        BEGIN
          SELECT RAISE(ABORT, 'injected remote slot failure');
        END
      ''');

      await expectLater(
        repository.syncChannelConfigFromRemoteResponse(
          WaveformChannel.swing,
          _remoteResponse(
            name: '不会部分保存的远端波形',
            values: const [20, 30, 40, 50, 60, 70, 80, 90],
          ),
        ),
        throwsA(anything),
      );

      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.remote-invalid-response-keeps-local-config',
    () async {
      final waveformId = await repository.saveWaveform(
        _customWaveform(name: '本地保留项'),
      );
      const localSlot = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 1,
        index: 2,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(
        localSlot.copyWith(waveformId: waveformId),
      );

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.vibration,
        const {'code': 500, 'data': {}},
      );

      expect(synced, isFalse);
      expect((await repository.getWaveformById(waveformId))!.name, '本地保留项');
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [localSlot.copyWith(waveformId: waveformId)],
      );
    },
  );

  test(
    'controller.config.remote-official-key-resolves-catalog-waveform',
    () async {
      final official = await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '官方原名称',
          channel: WaveformChannel.swing,
          officialKey: 'official.swing.remote-reference',
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 20)],
        ),
      );

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: '远端过期显示名称',
          officialKey: official.officialKey,
          values: const [99, 99, 99, 99, 99, 99, 99, 99],
        ),
      );

      expect(synced, isTrue);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: official.id,
          ),
        ],
      );
      expect(await repository.getWaveformById(official.id), official);
    },
  );

  test(
    'controller.config.remote-missing-official-key-falls-back-to-local-name',
    () async {
      final official = await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '名称不可作为身份',
          channel: WaveformChannel.swing,
          officialKey: 'official.swing.name-is-not-identity',
        ),
      );
      final localCustomId = await repository.saveWaveform(
        _customWaveform(name: '本地配置', channel: WaveformChannel.swing),
      );
      final originalSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localCustomId,
      );
      await repository.setFavoriteSlot(originalSlot);

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: official.name,
          values: const [20, 30, 40, 50, 60, 70, 80, 90],
        ),
      );

      expect(synced, isTrue);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: official.id,
          ),
        ],
      );
      expect(await repository.getWaveformById(official.id), official);
    },
  );

  test(
    'controller.config.remote-existing-custom-keeps-local-content',
    () async {
      final local = await repository.saveWaveform(
        _customWaveform(
          name: '同名自定义',
          channel: WaveformChannel.swing,
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 20)],
        ),
      );

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: '同名自定义',
          values: const [99, 99, 99, 99, 99, 99, 99, 99],
        ),
      );

      expect(synced, isTrue);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: local,
          ),
        ],
      );
      expect((await repository.getWaveformById(local))!.keyframes, const [
        WaveformKeyframe(timeMs: 0, value: 20),
      ]);
    },
  );

  test(
    'controller.config.remote-mixed-official-and-custom-resolves-each',
    () async {
      final official = await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '官方混合项',
          channel: WaveformChannel.swing,
          officialKey: 'official.swing.mixed',
        ),
      );

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteEntriesResponse([
          {
            'waveformName': '远端名称不覆盖官方',
            'officialKey': official.officialKey,
            'sliderValue': const [],
          },
          {
            'waveformName': '远端自定义混合项',
            'sliderValue': _sliderValues(const [
              20,
              30,
              40,
              50,
              60,
              70,
              80,
              90,
            ]),
          },
        ]),
      );

      expect(synced, isTrue);
      final slots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      expect(slots.first.waveformId, official.id);
      final custom = (await repository.getWaveformById(slots[1].waveformId))!;
      expect(custom.name, '远端自定义混合项');
      expect(custom.effectiveKind, WaveformKind.custom);
    },
  );

  test(
    'controller.config.remote-unresolved-item-does-not-partially-write',
    () async {
      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteEntriesResponse([
          {
            'waveformName': '不应部分写入的自定义项',
            'sliderValue': _sliderValues(const [
              20,
              30,
              40,
              50,
              60,
              70,
              80,
              90,
            ]),
          },
          {
            'waveformName': '不存在的官方项',
            'officialKey': 'official.swing.not-found',
            'sliderValue': const [],
          },
        ]),
      );

      expect(synced, isFalse);
      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isEmpty,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.remote-unknown-official-key-keeps-local-config',
    () async {
      final localCustomId = await repository.saveWaveform(
        _customWaveform(name: '本地配置', channel: WaveformChannel.swing),
      );
      final originalSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localCustomId,
      );
      await repository.setFavoriteSlot(originalSlot);

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: '未知官方',
          officialKey: 'official.swing.unknown',
          values: const [],
        ),
      );

      expect(synced, isFalse);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [originalSlot],
      );
    },
  );

  test(
    'controller.config.remote-official-key-rejects-channel-mismatch',
    () async {
      await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '震动官方项',
          channel: WaveformChannel.vibration,
          officialKey: 'official.vibration.channel-mismatch',
        ),
      );

      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.swing,
        _remoteResponse(
          name: '震动官方项',
          officialKey: 'official.vibration.channel-mismatch',
          values: const [],
        ),
      );

      expect(synced, isFalse);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        isEmpty,
      );
    },
  );

  test(
    'controller.config.remote-empty-response-is-rejected-with-local-config-kept',
    () async {
      await repository.initializeOfficialCatalog();
      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.vibration,
        const {
          'code': 200,
          'data': {'optionalWaveformsData': []},
        },
      );

      expect(synced, isFalse);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isNotEmpty,
      );
    },
  );

  test(
    'controller.config.remote-explicit-twelve-empty-slots-is-rejected',
    () async {
      await repository.initializeOfficialCatalog();
      final originalSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.vibration,
      );
      final synced = await repository.syncChannelConfigFromRemoteResponse(
        WaveformChannel.vibration,
        {
          'code': 200,
          'data': {
            'optionalWaveformsData': List<Map<String, dynamic>>.generate(
              12,
              (_) => const {},
            ),
          },
        },
      );

      expect(synced, isFalse);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        originalSlots,
      );
    },
  );

  test('controller.favorite-slot.save-persists', () async {
    final firstId = await repository.saveWaveform(_customWaveform(name: '甲'));
    final secondId = await repository.saveWaveform(_customWaveform(name: '乙'));
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 0,
        waveformId: firstId,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 1,
        waveformId: secondId,
      ),
    );

    await repository.removeFavoriteSlot(
      channel: WaveformChannel.vibration,
      page: 2,
      index: 0,
    );

    expect(
      await database.controllerDaoFor().getFavoriteSlotsByChannel('vibration'),
      [
        isA<dynamic>()
            .having((slot) => slot.page, 'page', 2)
            .having((slot) => slot.slotIndex, 'index', 0)
            .having((slot) => slot.waveformId, 'waveform id', secondId),
      ],
    );
  });

  test(
    'controller.favorite-slot.remove-compacts-page-and-keeps-other-channel',
    () async {
      final firstId = await repository.saveWaveform(
        _customWaveform(name: '震动甲'),
      );
      final secondId = await repository.saveWaveform(
        _customWaveform(name: '震动乙'),
      );
      final thirdId = await repository.saveWaveform(
        _customWaveform(name: '震动丙'),
      );
      final swingId = await repository.saveWaveform(
        _customWaveform(name: '摇摆甲', channel: WaveformChannel.swing),
      );
      await repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 0,
              waveformId: firstId,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 1,
              waveformId: secondId,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 2,
              waveformId: thirdId,
            ),
          ]);
      const swingSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 0,
      );
      await repository.setFavoriteSlot(swingSlot.copyWith(waveformId: swingId));

      await repository.removeFavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 1,
        index: 1,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 0,
            waveformId: firstId,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 1,
            waveformId: thirdId,
          ),
        ],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [swingSlot.copyWith(waveformId: swingId)],
      );
    },
  );

  test('controller.favorite-slot.remove-failure-rolls-back-page', () async {
    final firstId = await repository.saveWaveform(_customWaveform(name: '回滚甲'));
    final secondId = await repository.saveWaveform(
      _customWaveform(name: '回滚乙'),
    );
    final originalSlots = [
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: firstId,
      ),
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 1,
        waveformId: secondId,
      ),
    ];
    await repository.replaceFavoriteSlotsForChannel(
      WaveformChannel.vibration,
      originalSlots,
    );
    await database.db.customStatement('''
      CREATE TRIGGER abort_slot_compaction
      BEFORE INSERT ON favorite_slots
      WHEN NEW.channel = 'vibration' AND NEW.page = 0
      BEGIN
        SELECT RAISE(ABORT, 'injected slot compaction failure');
      END
    ''');

    await expectLater(
      repository.removeFavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
      ),
      throwsA(anything),
    );

    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      originalSlots,
    );
  });

  test(
    'controller.favorite-slot.replace-channels.rolls-back-on-second-channel-failure',
    () async {
      final swingOriginalId = await repository.saveWaveform(
        _customWaveform(name: '摇摆原配置', channel: WaveformChannel.swing),
      );
      final swingReplacementId = await repository.saveWaveform(
        _customWaveform(name: '摇摆替换项', channel: WaveformChannel.swing),
      );
      final vibrationOriginalId = await repository.saveWaveform(
        _customWaveform(name: '震动原配置'),
      );
      final vibrationReplacementId = await repository.saveWaveform(
        _customWaveform(name: '震动替换项'),
      );
      final swingOriginal = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: swingOriginalId,
      );
      final vibrationOriginal = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: vibrationOriginalId,
      );
      await repository.replaceFavoriteSlotsForChannels({
        WaveformChannel.swing: [swingOriginal],
        WaveformChannel.vibration: [vibrationOriginal],
      });
      await database.db.customStatement('''
        CREATE TRIGGER abort_second_channel_replacement
        BEFORE INSERT ON favorite_slots
        WHEN NEW.channel = 'vibration' AND NEW.waveform_id = $vibrationReplacementId
        BEGIN
          SELECT RAISE(ABORT, 'injected second channel replacement failure');
        END
      ''');

      await expectLater(
        repository.replaceFavoriteSlotsForChannels({
          WaveformChannel.swing: [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: swingReplacementId,
            ),
          ],
          WaveformChannel.vibration: [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: 0,
              waveformId: vibrationReplacementId,
            ),
          ],
        }),
        throwsA(anything),
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [swingOriginal],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [vibrationOriginal],
      );
    },
  );

  test('controller.favorite-slot.reorder-persists-page-order', () async {
    final firstId = await repository.saveWaveform(_customWaveform(name: '甲'));
    final secondId = await repository.saveWaveform(_customWaveform(name: '乙'));
    final thirdId = await repository.saveWaveform(_customWaveform(name: '丙'));

    await repository.reorderFavoriteSlotsOnPage(WaveformChannel.vibration, 2, [
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 0,
        waveformId: thirdId,
      ),
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 1,
        waveformId: firstId,
      ),
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 2,
        index: 2,
        waveformId: secondId,
      ),
    ]);

    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      [
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 0,
          waveformId: thirdId,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 1,
          waveformId: firstId,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 2,
          waveformId: secondId,
        ),
      ],
    );
  });

  test(
    'controller.favorite-slot.reorder-page-preserves-other-pages-through-channel-plan',
    () async {
      final firstId = await repository.saveWaveform(_customWaveform(name: '甲'));
      final secondId = await repository.saveWaveform(
        _customWaveform(name: '乙'),
      );
      final thirdId = await repository.saveWaveform(_customWaveform(name: '丙'));

      await repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: 0,
              waveformId: firstId,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 0,
              waveformId: secondId,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 1,
              waveformId: thirdId,
            ),
          ]);

      await repository
          .reorderFavoriteSlotsOnPage(WaveformChannel.vibration, 1, [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 0,
              waveformId: thirdId,
            ),
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: 1,
              waveformId: secondId,
            ),
          ]);

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: firstId,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 0,
            waveformId: thirdId,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 1,
            waveformId: secondId,
          ),
        ],
      );
    },
  );

  test(
    'controller.favorite-slot.replace-channel-rejects-cross-channel-plan-without-writing',
    () async {
      final vibrationId = await repository.saveWaveform(
        _customWaveform(name: '震动原配置'),
      );
      final original = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: vibrationId,
      );
      await repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.vibration,
        [original],
      );

      await expectLater(
        repository.replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: vibrationId,
          ),
        ]),
        throwsArgumentError,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [original],
      );
    },
  );

  test(
    'controller.favorite-slot.commit-persists-changed-plans-and-durable-outbox',
    () async {
      final swingId = await repository.saveWaveform(
        _customWaveform(name: '摇摆提交项', channel: WaveformChannel.swing),
      );
      final vibrationId = await repository.saveWaveform(
        _customWaveform(name: '震动提交项'),
      );

      final result = await repository.commitFavoriteSlotConfiguration(
        FavoriteSlotConfigurationCommitRequest(
          plansByChannel: {
            WaveformChannel
                .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: swingId,
              ),
            ]),
            WaveformChannel.vibration:
                _appliedFavoriteSlotPlan(WaveformChannel.vibration, [
                  FavoriteSlot(
                    channel: WaveformChannel.vibration,
                    page: 0,
                    index: 0,
                    waveformId: vibrationId,
                  ),
                ]),
          },
        ),
      );

      expect(result.changedChannels, {
        WaveformChannel.swing,
        WaveformChannel.vibration,
      });
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: swingId,
          ),
        ],
      );
      final swingState = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.swing.name);
      final vibrationState = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.vibration.name);
      expect(swingState?.localRevision, 1);
      expect(swingState?.pendingLocalUploadSnapshot, isNotEmpty);
      expect(swingState?.pendingLocalUploadHash, isNotEmpty);
      expect(swingState?.pendingLocalUploadRevision, 1);
      expect(vibrationState?.localRevision, 1);
      expect(vibrationState?.pendingLocalUploadSnapshot, isNotEmpty);
      expect(vibrationState?.pendingLocalUploadHash, isNotEmpty);
      expect(vibrationState?.pendingLocalUploadRevision, 1);
    },
  );

  test(
    'controller.favorite-slot.commit-no-logical-change-does-not-increment-revision-or-requeue',
    () async {
      final waveformId = await repository.saveWaveform(
        _customWaveform(name: '无变化提交项', channel: WaveformChannel.swing),
      );
      final request = FavoriteSlotConfigurationCommitRequest(
        plansByChannel: {
          WaveformChannel
              .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: waveformId,
            ),
          ]),
        },
      );
      await repository.commitFavoriteSlotConfiguration(request);
      final stateAfterFirstSave = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.swing.name);

      final result = await repository.commitFavoriteSlotConfiguration(request);
      final stateAfterSecondSave = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.swing.name);

      expect(result.changedChannels, isEmpty);
      expect(
        stateAfterSecondSave?.localRevision,
        stateAfterFirstSave?.localRevision,
      );
      expect(
        stateAfterSecondSave?.pendingLocalUploadRevision,
        stateAfterFirstSave?.pendingLocalUploadRevision,
      );
      expect(
        stateAfterSecondSave?.pendingLocalUploadHash,
        stateAfterFirstSave?.pendingLocalUploadHash,
      );
    },
  );

  test(
    'controller.favorite-slot.commit-accepts-unchanged-bundled-official-slots',
    () async {
      await repository.initializeOfficialCatalog();
      final swingSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      final vibrationSlots = await repository.getFavoriteSlotsByChannel(
        WaveformChannel.vibration,
      );

      final result = await repository.commitFavoriteSlotConfiguration(
        FavoriteSlotConfigurationCommitRequest(
          plansByChannel: {
            WaveformChannel.swing: _appliedFavoriteSlotPlan(
              WaveformChannel.swing,
              swingSlots,
            ),
            WaveformChannel.vibration: _appliedFavoriteSlotPlan(
              WaveformChannel.vibration,
              vibrationSlots,
            ),
          },
        ),
      );

      expect(result.changedChannels, isEmpty);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        swingSlots,
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        vibrationSlots,
      );
    },
  );

  test(
    'controller.favorite-slot.commit-final-validation-failure-rolls-back-all-channels',
    () async {
      final originalSwingId = await repository.saveWaveform(
        _customWaveform(name: '原摇摆', channel: WaveformChannel.swing),
      );
      final replacementSwingId = await repository.saveWaveform(
        _customWaveform(name: '新摇摆', channel: WaveformChannel.swing),
      );
      final vibrationId = await repository.saveWaveform(
        _customWaveform(name: '原震动'),
      );
      final originalSwingSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: originalSwingId,
      );
      await repository.replaceFavoriteSlotsForChannels({
        WaveformChannel.swing: [originalSwingSlot],
        WaveformChannel.vibration: [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: vibrationId,
          ),
        ],
      });

      await expectLater(
        repository.commitFavoriteSlotConfiguration(
          FavoriteSlotConfigurationCommitRequest(
            plansByChannel: {
              WaveformChannel
                  .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
                FavoriteSlot(
                  channel: WaveformChannel.swing,
                  page: 0,
                  index: 0,
                  waveformId: replacementSwingId,
                ),
              ]),
              WaveformChannel.vibration:
                  _appliedFavoriteSlotPlan(WaveformChannel.vibration, [
                    FavoriteSlot(
                      channel: WaveformChannel.vibration,
                      page: 0,
                      index: 0,
                      waveformId: replacementSwingId,
                    ),
                  ]),
            },
          ),
        ),
        throwsStateError,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [originalSwingSlot],
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.vibration.name,
        ),
        isNull,
      );
    },
  );

  test(
    'controller.favorite-slot.commit-rechecks-waveform-content-inside-transaction',
    () async {
      final originalId = await repository.saveWaveform(
        _customWaveform(name: '当前可用波形', channel: WaveformChannel.swing),
      );
      final invalidatedId = await repository.saveWaveform(
        _customWaveform(name: '编辑期间损坏波形', channel: WaveformChannel.swing),
      );
      final originalSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: originalId,
      );
      await repository.replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
        originalSlot,
      ]);
      await database.controllerDaoFor().deleteKeyframesForWaveform(
        invalidatedId,
      );

      await expectLater(
        repository.commitFavoriteSlotConfiguration(
          FavoriteSlotConfigurationCommitRequest(
            plansByChannel: {
              WaveformChannel
                  .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
                FavoriteSlot(
                  channel: WaveformChannel.swing,
                  page: 0,
                  index: 0,
                  waveformId: invalidatedId,
                ),
              ]),
            },
          ),
        ),
        throwsStateError,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [originalSlot],
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNull,
      );
    },
  );

  test(
    'controller.favorite-slot.commit-clears-only-changed-channel-remote-pending',
    () async {
      final swingOriginalId = await repository.saveWaveform(
        _customWaveform(name: '摇摆原项', channel: WaveformChannel.swing),
      );
      final swingReplacementId = await repository.saveWaveform(
        _customWaveform(name: '摇摆新项', channel: WaveformChannel.swing),
      );
      final vibrationId = await repository.saveWaveform(
        _customWaveform(name: '震动原项'),
      );
      await repository.replaceFavoriteSlotsForChannels({
        WaveformChannel.swing: [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: swingOriginalId,
          ),
        ],
        WaveformChannel.vibration: [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: vibrationId,
          ),
        ],
      });
      final pendingSwing = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      final pendingVibration = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.vibration,
      );
      await repository.recordDeferredRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: pendingSwing,
      );
      await repository.recordDeferredRemoteChannelCheck(
        channel: WaveformChannel.vibration,
        remoteSnapshot: pendingVibration,
      );

      await repository.commitFavoriteSlotConfiguration(
        FavoriteSlotConfigurationCommitRequest(
          plansByChannel: {
            WaveformChannel
                .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: swingReplacementId,
              ),
            ]),
          },
        ),
      );

      final swingState = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.swing.name);
      final vibrationState = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.vibration.name);
      expect(swingState?.lastSeenRemoteHash, pendingSwing.hash);
      expect(swingState?.pendingRemoteHash, isNull);
      expect(swingState?.pendingRemoteSnapshot, isNull);
      expect(swingState?.pendingRemoteFetchedAt, isNull);
      expect(swingState?.pendingNeedsReconciliation, isFalse);
      expect(vibrationState?.pendingRemoteHash, pendingVibration.hash);
      expect(
        vibrationState?.pendingRemoteSnapshot,
        pendingVibration.canonicalJson,
      );
      expect(vibrationState?.pendingNeedsReconciliation, isTrue);
    },
  );

  test(
    'controller.favorite-slot.commit-storage-failure-rolls-back-slots-and-outbox',
    () async {
      final swingOriginalId = await repository.saveWaveform(
        _customWaveform(name: '摇摆原保存项', channel: WaveformChannel.swing),
      );
      final swingReplacementId = await repository.saveWaveform(
        _customWaveform(name: '摇摆新保存项', channel: WaveformChannel.swing),
      );
      final vibrationOriginalId = await repository.saveWaveform(
        _customWaveform(name: '震动原保存项'),
      );
      final vibrationReplacementId = await repository.saveWaveform(
        _customWaveform(name: '震动新保存项'),
      );
      final swingOriginal = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: swingOriginalId,
      );
      final vibrationOriginal = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: vibrationOriginalId,
      );
      await repository.replaceFavoriteSlotsForChannels({
        WaveformChannel.swing: [swingOriginal],
        WaveformChannel.vibration: [vibrationOriginal],
      });
      await database.db.customStatement('''
        CREATE TRIGGER abort_commit_vibration_slot
        BEFORE INSERT ON favorite_slots
        WHEN NEW.channel = 'vibration' AND NEW.waveform_id = $vibrationReplacementId
        BEGIN
          SELECT RAISE(ABORT, 'injected favorite-slot commit failure');
        END
      ''');

      await expectLater(
        repository.commitFavoriteSlotConfiguration(
          FavoriteSlotConfigurationCommitRequest(
            plansByChannel: {
              WaveformChannel
                  .swing: _appliedFavoriteSlotPlan(WaveformChannel.swing, [
                FavoriteSlot(
                  channel: WaveformChannel.swing,
                  page: 0,
                  index: 0,
                  waveformId: swingReplacementId,
                ),
              ]),
              WaveformChannel.vibration:
                  _appliedFavoriteSlotPlan(WaveformChannel.vibration, [
                    FavoriteSlot(
                      channel: WaveformChannel.vibration,
                      page: 0,
                      index: 0,
                      waveformId: vibrationReplacementId,
                    ),
                  ]),
            },
          ),
        ),
        throwsA(anything),
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [swingOriginal],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [vibrationOriginal],
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.vibration.name,
        ),
        isNull,
      );
    },
  );

  test(
    'controller.repository.custom-config.save-referenced-waveform-atomically-updates-sync-state',
    () async {
      final waveformId = await repository.saveWaveform(
        _customWaveform(name: '提交前内容', channel: WaveformChannel.swing),
      );
      await repository.replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: waveformId,
        ),
      ]);
      final before = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.swing,
      );
      await repository.recordDeferredRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: before,
      );
      final existing = (await repository.getWaveformById(waveformId))!;

      final result = await repository.commitCustomWaveformConfiguration(
        existing.copyWith(name: '提交后内容'),
      );

      expect(result.changedConfigurationChannels, {WaveformChannel.swing});
      expect((await repository.getWaveformById(waveformId))!.name, '提交后内容');
      final state = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.swing.name);
      expect(state?.localRevision, 1);
      expect(state?.pendingLocalUploadSnapshot, isNotNull);
      expect(state?.pendingRemoteHash, isNull);
      expect(state?.pendingNeedsReconciliation, isFalse);
    },
  );

  test(
    'controller.repository.custom-config.save-revalidates-content-and-collection-in-transaction',
    () async {
      final official = await _saveOfficialWaveform(
        repository,
        _officialWaveform(
          name: '不可重名官方项',
          officialKey: 'official.swing.no-duplicate',
          channel: WaveformChannel.swing,
        ),
      );
      final invalidContent = _customWaveform(
        name: '非法内容',
        channel: WaveformChannel.swing,
        keyframes: const [],
      );
      await expectLater(
        repository.commitCustomWaveformConfiguration(invalidContent),
        throwsA(
          isA<CustomWaveformConfigurationRejected>().having(
            (error) => error.reason,
            'reason',
            CustomWaveformConfigurationRejection.invalidContent,
          ),
        ),
      );
      await expectLater(
        repository.commitCustomWaveformConfiguration(
          _customWaveform(name: official.name, channel: WaveformChannel.swing),
        ),
        throwsA(
          isA<CustomWaveformConfigurationRejected>().having(
            (error) => error.reason,
            'reason',
            CustomWaveformConfigurationRejection.invalidCollection,
          ),
        ),
      );
      expect(await repository.getWaveformsByChannel(WaveformChannel.swing), [
        official,
      ]);
    },
  );

  test(
    'controller.repository.custom-config.delete-referenced-waveform-normalizes-slots-before-delete',
    () async {
      final deletedId = await repository.saveWaveform(
        _customWaveform(name: '待删除', channel: WaveformChannel.swing),
      );
      final survivorId = await repository.saveWaveform(
        _customWaveform(name: '保留项', channel: WaveformChannel.swing),
      );
      await repository.replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: deletedId,
        ),
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: survivorId,
        ),
      ]);
      final vibrationId = await repository.saveWaveform(
        _customWaveform(name: '另一频道保留项'),
      );
      await repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.vibration, [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: 0,
              waveformId: vibrationId,
            ),
          ]);
      final vibrationSnapshot = await repository.getLocalChannelConfigSnapshot(
        WaveformChannel.vibration,
      );
      await repository.recordDeferredRemoteChannelCheck(
        channel: WaveformChannel.vibration,
        remoteSnapshot: vibrationSnapshot,
      );
      final target = (await repository.getWaveformById(deletedId))!;

      final result = await repository.deleteCustomWaveformConfiguration(target);

      expect(result.changedConfigurationChannels, {WaveformChannel.swing});
      expect(await repository.getWaveformById(deletedId), isNull);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: survivorId,
          ),
        ],
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNotNull,
      );
      final vibrationState = await database
          .controllerDaoFor()
          .getWaveformConfigSyncState(WaveformChannel.vibration.name);
      expect(vibrationState?.pendingRemoteHash, vibrationSnapshot.hash);
      expect(
        vibrationState?.pendingRemoteSnapshot,
        vibrationSnapshot.canonicalJson,
      );
    },
  );

  test(
    'controller.repository.custom-config.delete-last-effective-slot-is-rejected-without-partial-write',
    () async {
      final waveformId = await repository.saveWaveform(
        _customWaveform(name: '唯一常用项', channel: WaveformChannel.swing),
      );
      final originalSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveformId,
      );
      await repository.replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
        originalSlot,
      ]);

      await expectLater(
        repository.deleteCustomWaveformConfiguration(
          (await repository.getWaveformById(waveformId))!,
        ),
        throwsA(
          isA<CustomWaveformConfigurationRejected>().having(
            (error) => error.reason,
            'reason',
            CustomWaveformConfigurationRejection.minimumFavoriteSlotUnresolved,
          ),
        ),
      );

      expect(await repository.getWaveformById(waveformId), isNotNull);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [originalSlot],
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNull,
      );
    },
  );

  test(
    'controller.repository.custom-config.create-rejects-the-nineteenth-custom-but-allows-historical-overlimit-update',
    () async {
      for (var index = 0; index < 18; index++) {
        await repository.saveWaveform(
          _customWaveform(
            name: '已有 custom $index',
            channel: WaveformChannel.swing,
          ),
        );
      }
      await expectLater(
        repository.commitCustomWaveformConfiguration(
          _customWaveform(name: '第十九条', channel: WaveformChannel.swing),
        ),
        throwsA(
          isA<CustomWaveformConfigurationRejected>().having(
            (error) => error.reason,
            'reason',
            CustomWaveformConfigurationRejection.invalidCollection,
          ),
        ),
      );
      final existing =
          (await repository.getWaveformsByChannel(WaveformChannel.swing)).first;
      await repository.commitCustomWaveformConfiguration(
        existing.copyWith(name: '超限历史项仍可编辑'),
      );
      expect(
        (await repository.getWaveformById(existing.id))!.name,
        '超限历史项仍可编辑',
      );
    },
  );

  test(
    'controller.repository.custom-config.save-unreferenced-waveform-does-not-create-configuration-upload',
    () async {
      final waveformId = await repository.saveWaveform(
        _customWaveform(name: '未引用项', channel: WaveformChannel.vibration),
      );
      final existing = (await repository.getWaveformById(waveformId))!;

      final result = await repository.commitCustomWaveformConfiguration(
        existing.copyWith(name: '未引用项已更新'),
      );

      expect(result.changedConfigurationChannels, isEmpty);
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.vibration.name,
        ),
        isNull,
      );
    },
  );

  test(
    'controller.repository.custom-config.transaction-write-failure-rolls-back-waveform-slots-and-sync-state',
    () async {
      final deletedId = await repository.saveWaveform(
        _customWaveform(name: '回滚删除项', channel: WaveformChannel.swing),
      );
      final survivorId = await repository.saveWaveform(
        _customWaveform(name: '回滚保留项', channel: WaveformChannel.swing),
      );
      final originalSlots = [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: deletedId,
        ),
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: survivorId,
        ),
      ];
      await repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.swing,
        originalSlots,
      );
      await database.db.customStatement('''
        CREATE TRIGGER abort_custom_configuration_delete
        BEFORE DELETE ON waveforms
        WHEN OLD.id = $deletedId
        BEGIN
          SELECT RAISE(ABORT, 'injected custom configuration delete failure');
        END
      ''');

      await expectLater(
        repository.deleteCustomWaveformConfiguration(
          (await repository.getWaveformById(deletedId))!,
        ),
        throwsA(anything),
      );

      expect(await repository.getWaveformById(deletedId), isNotNull);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        originalSlots,
      );
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState(
          WaveformChannel.swing.name,
        ),
        isNull,
      );
    },
  );
}

FavoriteSlotPlan _appliedFavoriteSlotPlan(
  WaveformChannel channel,
  List<FavoriteSlot> slots,
) => FavoriteSlotPlan(
  channel: channel,
  slots: slots,
  outcome: FavoriteSlotPlanOutcome.applied,
);

Waveform _customWaveform({
  int id = 0,
  required String name,
  WaveformChannel channel = WaveformChannel.vibration,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 20),
    WaveformKeyframe(timeMs: 1000, value: 80),
  ],
}) {
  return Waveform(
    id: id,
    name: name,
    channel: channel,
    durationMs: 8000,
    kind: WaveformKind.custom,
    isBuiltIn: false,
    keyframes: keyframes,
  );
}

Future<Waveform> _saveOfficialWaveform(
  ControllerRepositoryImpl repository,
  Waveform waveform,
) async {
  await repository.applyOfficialCatalogChanges([
    OfficialWaveformChange.upsert(waveform),
  ]);
  return (await repository.getWaveformsByChannel(
    waveform.channel,
  )).singleWhere((item) => item.officialKey == waveform.officialKey);
}

Waveform _officialWaveform({
  required String name,
  required String officialKey,
  WaveformChannel channel = WaveformChannel.vibration,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 20),
  ],
}) {
  return Waveform(
    id: 0,
    name: name,
    channel: channel,
    durationMs: 8000,
    kind: WaveformKind.official,
    officialKey: officialKey,
    isBuiltIn: true,
    keyframes: keyframes,
  );
}

Map<String, dynamic> _remoteResponse({
  required String name,
  String? officialKey,
  required List<int> values,
}) {
  assert(values.isEmpty || values.length == 8);
  return _remoteEntriesResponse([
    {
      'waveformName': name,
      if (officialKey != null) 'officialKey': officialKey,
      'sliderValue': _sliderValues(values),
    },
  ]);
}

Map<String, dynamic> _remoteEntriesResponse(
  List<Map<String, dynamic>> entries,
) {
  return {
    'code': 200,
    'data': {'optionalWaveformsData': entries},
  };
}

List<Map<String, int>> _sliderValues(List<int> values) =>
    values.isEmpty
        ? const []
        : [
          {
            for (var index = 0; index < values.length; index++)
              'value${index + 1}': values[index],
          },
        ];
