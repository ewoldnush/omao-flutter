import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';
import 'package:omao_app/features/controller/domain/services/waveform_config_snapshot_comparator.dart';

void main() {
  const comparator = WaveformConfigSnapshotComparator();

  group('controller.waveform-config-comparison', () {
    test('accepts-equivalent-semantic-snapshots-in-different-list-orders', () {
      final result = comparator.compare(
        _request(
          local: _snapshot([
            _official(0, 0, 'official.swing.a'),
            _custom(0, 1, 'mine', const [
              [10, 20],
            ]),
          ]),
          remote: _snapshot([
            _custom(0, 1, 'mine', const [
              [10, 20],
            ]),
            _official(0, 0, 'official.swing.a'),
          ]),
        ),
      );

      expect(result, isA<EquivalentWaveformConfigSnapshot>());
      expect(
        (result as EquivalentWaveformConfigSnapshot).canonicalHash,
        isNotEmpty,
      );
    });

    test('preserves-input-channel-in-both-result-types', () {
      final equivalent = comparator.compare(
        _request(
          local: _snapshot(const [], channel: WaveformChannel.vibration),
          remote: _snapshot(const [], channel: WaveformChannel.vibration),
        ),
      );
      final different = comparator.compare(
        _request(
          local: _snapshot([
            _official(0, 0, 'official.vibration.a'),
          ], channel: WaveformChannel.vibration),
          remote: _snapshot(const [], channel: WaveformChannel.vibration),
        ),
      );

      expect(equivalent.channel, WaveformChannel.vibration);
      expect(different.channel, WaveformChannel.vibration);
    });

    test('accepts-two-empty-configurations', () {
      final result = comparator.compare(
        _request(local: _snapshot(const []), remote: _snapshot(const [])),
      );

      expect(result, isA<EquivalentWaveformConfigSnapshot>());
      expect(
        (result as EquivalentWaveformConfigSnapshot).canonicalHash,
        isNotEmpty,
      );
    });

    test('ignores-local-storage-only-custom-metadata', () {
      final result = comparator.compare(
        _request(
          local: _snapshot([
            WaveformConfigSlotSnapshot.custom(
              0,
              0,
              'mine',
              const [
                [10],
              ],
              waveformKey: 'custom.local.id',
              createdAt: DateTime(2025),
              updatedAt: DateTime(2026),
            ),
          ]),
          remote: _snapshot([
            _custom(0, 0, 'mine', const [
              [10],
            ]),
          ]),
        ),
      );

      expect(result, isA<EquivalentWaveformConfigSnapshot>());
    });

    test('does-not-mutate-input-snapshots', () {
      final localSlots = [
        _custom(0, 1, 'second', const [
          [20],
        ]),
        _official(0, 0, 'official.swing.first'),
      ];
      final remoteSlots = [
        _official(0, 0, 'official.swing.first'),
        _custom(0, 1, 'second', const [
          [20],
        ]),
      ];
      final request = _request(
        local: _snapshot(localSlots),
        remote: _snapshot(remoteSlots),
      );

      final first = comparator.compare(request);
      final second = comparator.compare(request);

      expect(localSlots.map((slot) => (slot.page, slot.index)), [
        (0, 1),
        (0, 0),
      ]);
      expect(remoteSlots.map((slot) => (slot.page, slot.index)), [
        (0, 0),
        (0, 1),
      ]);
      expect(first, isA<EquivalentWaveformConfigSnapshot>());
      expect(second, isA<EquivalentWaveformConfigSnapshot>());
      expect(
        (first as EquivalentWaveformConfigSnapshot).canonicalHash,
        (second as EquivalentWaveformConfigSnapshot).canonicalHash,
      );
    });

    test(
      'reports-empty-or-nonempty-and-stable-slot-moves-as-layout-changes',
      () {
        final result = _different(
          comparator.compare(
            _request(
              local: _snapshot([_official(0, 0, 'official.swing.a')]),
              remote: _snapshot([_official(1, 0, 'official.swing.a')]),
            ),
          ),
        );

        expect(result.slotLayoutChanged, isTrue);
        expect(result.officialReferenceChanged, isFalse);
        expect(result.customWaveformChanged, isFalse);
      },
    );

    test(
      'reports-an-official-key-change-without-falsely-calling-it-layout',
      () {
        final result = _different(
          comparator.compare(
            _request(
              local: _snapshot([_official(0, 0, 'official.swing.a')]),
              remote: _snapshot([_official(0, 0, 'official.swing.b')]),
            ),
          ),
        );

        expect(result.slotLayoutChanged, isFalse);
        expect(result.officialReferenceChanged, isTrue);
        expect(result.customWaveformChanged, isFalse);
      },
    );

    test('reports-custom-slot-swaps-as-layout-and-content-changes', () {
      final result = _different(
        comparator.compare(
          _request(
            local: _snapshot([
              _custom(0, 0, 'first', const [
                [10],
              ]),
              _custom(0, 1, 'second', const [
                [20],
              ]),
            ]),
            remote: _snapshot([
              _custom(0, 0, 'second', const [
                [20],
              ]),
              _custom(0, 1, 'first', const [
                [10],
              ]),
            ]),
          ),
        ),
      );

      expect(result.slotLayoutChanged, isTrue);
      expect(result.officialReferenceChanged, isFalse);
      expect(result.customWaveformChanged, isTrue);
    });

    test('reports-custom-stable-move-as-layout-change', () {
      final result = _different(
        comparator.compare(
          _request(
            local: _snapshot([
              _custom(0, 0, 'mine', const [
                [10],
              ]),
            ]),
            remote: _snapshot([
              _custom(1, 0, 'mine', const [
                [10],
              ]),
            ]),
          ),
        ),
      );

      expect(result.slotLayoutChanged, isTrue);
      expect(result.officialReferenceChanged, isFalse);
      expect(result.customWaveformChanged, isFalse);
    });

    test(
      'reports-official-custom-identity-switch-as-official-reference-change',
      () {
        final result = _different(
          comparator.compare(
            _request(
              local: _snapshot([_official(0, 0, 'official.swing.a')]),
              remote: _snapshot([
                _custom(0, 0, 'mine', const [
                  [10],
                ]),
              ]),
            ),
          ),
        );

        expect(result.slotLayoutChanged, isFalse);
        expect(result.officialReferenceChanged, isTrue);
        expect(result.customWaveformChanged, isFalse);
      },
    );

    test('reports-official-custom-identity-switch-in-both-directions', () {
      final official = _snapshot([_official(0, 0, 'official.swing.a')]);
      final custom = _snapshot([
        _custom(0, 0, 'mine', const [
          [10],
        ]),
      ]);

      for (final request in [
        _request(local: official, remote: custom),
        _request(local: custom, remote: official),
      ]) {
        final result = _different(comparator.compare(request));
        expect(result.slotLayoutChanged, isFalse);
        expect(result.officialReferenceChanged, isTrue);
        expect(result.customWaveformChanged, isFalse);
      }
    });

    test('reports-custom-name-change-without-keyframe-change', () {
      final result = _different(
        comparator.compare(
          _request(
            local: _snapshot([
              _custom(0, 0, 'first', const [
                [10],
              ]),
            ]),
            remote: _snapshot([
              _custom(0, 0, 'renamed', const [
                [10],
              ]),
            ]),
          ),
        ),
      );

      expect(result.slotLayoutChanged, isFalse);
      expect(result.officialReferenceChanged, isFalse);
      expect(result.customWaveformChanged, isTrue);
    });

    test('reports-custom-keyframe-change-without-name-change', () {
      final result = _different(
        comparator.compare(
          _request(
            local: _snapshot([
              _custom(0, 0, 'mine', const [
                [10],
              ]),
            ]),
            remote: _snapshot([
              _custom(0, 0, 'mine', const [
                [10, 20],
              ]),
            ]),
          ),
        ),
      );

      expect(result.slotLayoutChanged, isFalse);
      expect(result.officialReferenceChanged, isFalse);
      expect(result.customWaveformChanged, isTrue);
    });

    test(
      'reports-custom-content-changes-without-falsely-calling-them-layout',
      () {
        final result = _different(
          comparator.compare(
            _request(
              local: _snapshot([
                _custom(0, 0, 'mine', const [
                  [10],
                ]),
              ]),
              remote: _snapshot([
                _custom(0, 0, 'renamed', const [
                  [10, 20],
                ]),
              ]),
            ),
          ),
        );

        expect(result.slotLayoutChanged, isFalse);
        expect(result.officialReferenceChanged, isFalse);
        expect(result.customWaveformChanged, isTrue);
      },
    );

    test('reports-independent-difference-categories-together', () {
      final result = _different(
        comparator.compare(
          _request(
            local: _snapshot([
              _official(0, 0, 'official.swing.a'),
              _custom(0, 1, 'mine', const [
                [10],
              ]),
              _official(0, 2, 'official.swing.c'),
            ]),
            remote: _snapshot([
              _official(0, 0, 'official.swing.b'),
              _custom(0, 1, 'mine changed', const [
                [20],
              ]),
            ]),
          ),
        ),
      );

      expect(result.slotLayoutChanged, isTrue);
      expect(result.officialReferenceChanged, isTrue);
      expect(result.customWaveformChanged, isTrue);
      expect(result.localHash, isNot(result.remoteHash));
    });

    test('rejects-cross-channel-input-before-comparing', () {
      expect(
        () => comparator.compare(
          WaveformConfigSnapshotComparisonRequest(
            local: _snapshot(const []),
            remote: _snapshot(const [], channel: WaveformChannel.vibration),
          ),
        ),
        throwsArgumentError,
      );
    });

    test('rejects-duplicate-position-in-each-input-side', () {
      expect(
        () => comparator.compare(
          _request(
            local: _snapshot([
              _official(0, 0, 'official.swing.a'),
              _official(0, 0, 'official.swing.b'),
            ]),
            remote: _snapshot(const []),
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => comparator.compare(
          _request(
            local: _snapshot(const []),
            remote: _snapshot([
              _official(0, 0, 'official.swing.a'),
              _official(0, 0, 'official.swing.b'),
            ]),
          ),
        ),
        throwsArgumentError,
      );
    });
  });
}

WaveformConfigSnapshotComparisonRequest _request({
  required WaveformConfigSnapshot local,
  required WaveformConfigSnapshot remote,
}) => WaveformConfigSnapshotComparisonRequest(local: local, remote: remote);

WaveformConfigSnapshot _snapshot(
  List<WaveformConfigSlotSnapshot> slots, {
  WaveformChannel channel = WaveformChannel.swing,
}) => WaveformConfigSnapshot(channel: channel, slots: slots);

WaveformConfigSlotSnapshot _official(int page, int index, String key) =>
    WaveformConfigSlotSnapshot.official(page, index, key);

WaveformConfigSlotSnapshot _custom(
  int page,
  int index,
  String name,
  List<List<int>> values,
) => WaveformConfigSlotSnapshot.custom(page, index, name, values);

DifferentWaveformConfigSnapshot _different(
  WaveformConfigSnapshotComparison result,
) => result as DifferentWaveformConfigSnapshot;
