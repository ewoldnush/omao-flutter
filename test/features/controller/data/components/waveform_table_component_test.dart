import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide Waveform, WaveformKeyframe;
import 'package:omao_app/features/controller/data/components/waveform_table_component.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });
  tearDown(() => resources.dispose());

  test(
    'controller.waveform-table.upsert-replaces-keyframes-atomically',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());
      final id = await database.controllerDaoFor().runInTransaction(() async {
        final result = await component.applyInTransaction(
          WaveformTablePlan(
            upserts: [
              WaveformTableUpsert(
                _waveform(keyframes: [_keyframe(20, 20), _keyframe(10, 10)]),
              ),
            ],
          ),
        );
        return result.idsByWaveformKey['official.swing.component']!;
      });

      await database.controllerDaoFor().runInTransaction(() async {
        await component.applyInTransaction(
          WaveformTablePlan(
            upserts: [
              WaveformTableUpsert(
                _waveform(id: id, keyframes: [_keyframe(30, 30)]),
              ),
            ],
          ),
        );
      });

      final stored = await database.controllerDaoFor().getWaveformById(id);
      expect(stored!.keyframes.map((item) => item.timeMs), [30]);
      expect(stored.keyframes.map((item) => item.value), [30]);
    },
  );

  test(
    'controller.waveform-table.duplicate-keyframes-roll-back-the-transaction',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => component.applyInTransaction(
            WaveformTablePlan(
              upserts: [
                WaveformTableUpsert(
                  _waveform(keyframes: [_keyframe(10, 1), _keyframe(10, 2)]),
                ),
              ],
            ),
          ),
        ),
        throwsArgumentError,
      );

      expect(
        await database.controllerDaoFor().getWaveformByKey(
          'official.swing.component',
        ),
        isNull,
      );
    },
  );

  test(
    'controller.waveform-table.delete-preserves-slot-boundary-and-rolls-back',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());
      final id = await database.controllerDaoFor().runInTransaction(() async {
        final result = await component.applyInTransaction(
          WaveformTablePlan(upserts: [WaveformTableUpsert(_waveform())]),
        );
        return result.idsByWaveformKey['official.swing.component']!;
      });
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: id,
        ),
      );

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => component.applyInTransaction(
            WaveformTablePlan(deleteWaveformIds: [id]),
          ),
        ),
        throwsA(isA<Exception>()),
      );

      expect(await database.controllerDaoFor().getWaveformById(id), isNotNull);
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel('swing'),
        hasLength(1),
      );
    },
  );

  test(
    'controller.waveform-table.rejects-blank-waveform-key-before-write',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => component.applyInTransaction(
            WaveformTablePlan(
              upserts: [WaveformTableUpsert(_waveform(waveformKey: '   '))],
            ),
          ),
        ),
        throwsArgumentError,
      );

      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.waveform-table.inserts-keyframes-in-time-order-and-returns-id',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());
      final result = await database.controllerDaoFor().runInTransaction(
        () => component.applyInTransaction(
          WaveformTablePlan(
            upserts: [
              WaveformTableUpsert(
                _waveform(keyframes: [_keyframe(30, 3), _keyframe(10, 1)]),
              ),
            ],
          ),
        ),
      );

      final id = result.idsByWaveformKey['official.swing.component'];
      expect(id, isNotNull);
      final stored = await database.controllerDaoFor().getWaveformById(id!);
      expect(stored!.keyframes.map((item) => item.timeMs), [10, 30]);
    },
  );

  test(
    'controller.waveform-table.updates-missing-waveform-rolls-back',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => component.applyInTransaction(
            WaveformTablePlan(
              upserts: [
                WaveformTableUpsert(
                  _waveform(id: 404, keyframes: [_keyframe(1, 1)]),
                ),
              ],
            ),
          ),
        ),
        throwsA(isA<Exception>()),
      );

      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.waveform-table.delete-unreferenced-waveform-cleans-keyframes',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());
      final id = await database.controllerDaoFor().runInTransaction(() async {
        final result = await component.applyInTransaction(
          WaveformTablePlan(
            upserts: [
              WaveformTableUpsert(_waveform(keyframes: [_keyframe(1, 1)])),
            ],
          ),
        );
        return result.idsByWaveformKey['official.swing.component']!;
      });

      await database.controllerDaoFor().runInTransaction(
        () => component.applyInTransaction(
          WaveformTablePlan(deleteWaveformIds: [id]),
        ),
      );

      expect(await database.controllerDaoFor().getWaveformById(id), isNull);
      expect(
        await database.db
            .customSelect(
              'SELECT id FROM waveform_keyframes WHERE waveform_id = ?',
              variables: [Variable.withInt(id)],
            )
            .get(),
        isEmpty,
      );
    },
  );

  test(
    'controller.waveform-table.multiple-upserts-return-all-key-mappings',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());
      final result = await database.controllerDaoFor().runInTransaction(
        () => component.applyInTransaction(
          WaveformTablePlan(
            upserts: [
              WaveformTableUpsert(_waveform()),
              WaveformTableUpsert(
                _waveform(
                  waveformKey: 'official.swing.component-2',
                  name: '组件波形二',
                ),
              ),
            ],
          ),
        ),
      );

      expect(result.idsByWaveformKey.keys, {
        'official.swing.component',
        'official.swing.component-2',
      });
      expect(result.idsByWaveformKey.values, everyElement(greaterThan(0)));
    },
  );

  test(
    'controller.waveform-table.duplicate-waveform-key-rolls-back-the-plan',
    () async {
      final component = WaveformTableComponent(database.controllerDaoFor());

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => component.applyInTransaction(
            WaveformTablePlan(
              upserts: [
                WaveformTableUpsert(_waveform()),
                WaveformTableUpsert(_waveform(name: '重复 stable key')),
              ],
            ),
          ),
        ),
        throwsA(isA<Exception>()),
      );

      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test('controller.waveform-table.plan-and-result-are-immutable', () async {
    final originalUpserts = [WaveformTableUpsert(_waveform())];
    final plan = WaveformTablePlan(
      upserts: originalUpserts,
      deleteWaveformIds: [1],
    );
    originalUpserts.clear();

    expect(plan.upserts, hasLength(1));
    expect(
      () => plan.upserts.add(WaveformTableUpsert(_waveform())),
      throwsUnsupportedError,
    );
    expect(() => plan.deleteWaveformIds.add(2), throwsUnsupportedError);

    final component = WaveformTableComponent(database.controllerDaoFor());
    final result = await database.controllerDaoFor().runInTransaction(
      () => component.applyInTransaction(plan),
    );
    expect(() => result.idsByWaveformKey['other'] = 42, throwsUnsupportedError);
  });
}

Waveform _waveform({
  int id = 0,
  String waveformKey = 'official.swing.component',
  String name = '组件波形',
  List<WaveformKeyframe> keyframes = const [],
}) => Waveform(
  id: id,
  waveformKey: waveformKey,
  name: name,
  channel: WaveformChannel.swing,
  kind: WaveformKind.official,
  officialKey: waveformKey,
  contentRevision: 1,
  isBuiltIn: true,
  keyframes: keyframes,
);

WaveformKeyframe _keyframe(int timeMs, int value) =>
    WaveformKeyframe(timeMs: timeMs, value: value);
