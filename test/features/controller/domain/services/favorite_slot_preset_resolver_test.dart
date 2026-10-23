import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_preset_resolver.dart';

void main() {
  const resolver = FavoriteSlotPresetResolver();

  test('controller.preset-resolver.empty-input-yields-empty-channels', () {
    final result = resolver.resolve(waveforms: const [], slots: const []);

    expect(result.swingSlots, isEmpty);
    expect(result.vibrationSlots, isEmpty);
    expect(result.forChannel(WaveformChannel.swing), isEmpty);
    expect(result.forChannel(WaveformChannel.vibration), isEmpty);
  });

  test('controller.preset-resolver.orders-candidates-by-favorite-slot', () {
    final first = _custom(id: 1, name: 'first');
    final second = _custom(id: 2, name: 'second');

    final result = resolver.resolve(
      waveforms: [first, second],
      slots: [
        _slot(waveformId: second.id, page: 1, index: 0),
        _slot(waveformId: first.id, page: 0, index: 3),
      ],
    );

    expect(result.swing, [first, second]);
    expect(result.swingSlots.map((preset) => preset.slot.index), [3, 0]);
    expect(result.swingSlots.map((preset) => preset.slot.page), [0, 1]);
    expect(result.vibration, isEmpty);
  });

  test(
    'controller.preset-resolver.preserves-slot-waveform-pairs-for-official-and-custom',
    () {
      final official = _official(
        id: 1,
        name: 'official',
        keyframes: const [WaveformKeyframe(timeMs: 1000, value: 50)],
      );
      final custom = _custom(id: 2, name: 'custom');
      final officialSlot = _slot(waveformId: official.id, page: 0, index: 2);
      final customSlot = _slot(waveformId: custom.id, page: 1, index: 0);

      final result = resolver.resolve(
        waveforms: [custom, official],
        slots: [customSlot, officialSlot],
      );

      expect(result.swing, [official, custom]);
      expect(result.resolvedForChannel(WaveformChannel.swing), hasLength(2));
      expect(result.swingSlots.first.slot, officialSlot);
      expect(result.swingSlots.first.waveform, official);
      expect(result.swingSlots.last.slot, customSlot);
      expect(result.swingSlots.last.waveform, custom);
    },
  );

  test('controller.preset-resolver.keeps-channels-independent', () {
    final swing = _custom(id: 1, name: 'swing');
    final vibration = _custom(
      id: 2,
      name: 'vibration',
      channel: WaveformChannel.vibration,
    );

    final result = resolver.resolve(
      waveforms: [swing, vibration],
      slots: [
        _slot(waveformId: swing.id),
        _slot(waveformId: vibration.id, channel: WaveformChannel.vibration),
      ],
    );

    expect(result.swing, [swing]);
    expect(result.vibration, [vibration]);
  });

  test(
    'controller.preset-resolver.ignores-missing-cross-channel-and-blank-name-references',
    () {
      final swing = _custom(id: 1, name: 'swing');
      final blank = _custom(id: 2, name: '  ');
      final vibration = _custom(
        id: 3,
        name: 'vibration',
        channel: WaveformChannel.vibration,
      );

      final result = resolver.resolve(
        waveforms: [swing, blank, vibration],
        slots: [
          _slot(waveformId: 999),
          _slot(waveformId: blank.id),
          _slot(waveformId: vibration.id),
          _slot(waveformId: swing.id),
        ],
      );

      expect(result.swing, [swing]);
      expect(result.vibration, isEmpty);
    },
  );

  test(
    'controller.preset-resolver.ignores-content-invalid-and-duplicate-references',
    () {
      final valid = _custom(id: 1, name: 'valid');
      final invalid = _custom(id: 2, name: 'invalid', keyframes: const []);

      final result = resolver.resolve(
        waveforms: [valid, invalid],
        slots: [
          _slot(waveformId: valid.id, index: 0),
          _slot(waveformId: valid.id, index: 1),
          _slot(waveformId: invalid.id, index: 2),
        ],
      );

      expect(result.swing, [valid]);
      expect(result.swingSlots.single.slot.index, 0);
    },
  );
}

Waveform _official({
  required int id,
  required String name,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 50),
  ],
}) => Waveform(
  id: id,
  waveformKey: 'official:$id',
  officialKey: 'official:$id',
  name: name,
  channel: WaveformChannel.swing,
  kind: WaveformKind.official,
  isBuiltIn: true,
  durationMs: 8000,
  keyframes: keyframes,
);

Waveform _custom({
  required int id,
  required String name,
  WaveformChannel channel = WaveformChannel.swing,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 50),
  ],
}) => Waveform(
  id: id,
  waveformKey: 'custom:$id',
  name: name,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  durationMs: 8000,
  keyframes: keyframes,
);

FavoriteSlot _slot({
  required int waveformId,
  WaveformChannel channel = WaveformChannel.swing,
  int page = 0,
  int index = 0,
}) => FavoriteSlot(
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);
