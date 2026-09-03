import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../support/test_database.dart';

void main() {
  late TestDatabase database;
  late ControllerRepositoryImpl repository;

  setUp(() {
    database = TestDatabase();
    repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
  });

  tearDown(() => database.close());

  test('controller.waveform.catalog.type-round-trips', () async {
    final officialId = await repository.saveWaveform(
      Waveform(
        id: 0,
        name: '官方目录项',
        channel: WaveformChannel.swing,
        isBuiltIn: true,
      ),
    );
    final customId = await repository.saveWaveform(
      _customWaveform(name: '用户目录项'),
    );

    expect((await repository.getWaveformById(officialId))!.isBuiltIn, isTrue);
    expect((await repository.getWaveformById(customId))!.isBuiltIn, isFalse);
  });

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
      (await database.db.controllerDao.getWaveformById(id))!.keyframes,
      hasLength(2),
    );
  });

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

    expect(await database.db.controllerDao.getWaveformById(id), isNull);
    final slots = await database.db.controllerDao.getFavoriteSlotsByChannel(
      'vibration',
    );
    expect(slots.where((slot) => slot.waveformId == id), isEmpty);
  });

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
      await database.db.controllerDao.getFavoriteSlotsByChannel('vibration'),
      [
        isA<dynamic>()
            .having((slot) => slot.page, 'page', 2)
            .having((slot) => slot.slotIndex, 'index', 0)
            .having((slot) => slot.waveformId, 'waveform id', secondId),
      ],
    );
  });
}

Waveform _customWaveform({
  int id = 0,
  required String name,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 20),
    WaveformKeyframe(timeMs: 1000, value: 80),
  ],
}) {
  return Waveform(
    id: id,
    name: name,
    channel: WaveformChannel.vibration,
    durationMs: 8000,
    isBuiltIn: false,
    keyframes: keyframes,
  );
}
