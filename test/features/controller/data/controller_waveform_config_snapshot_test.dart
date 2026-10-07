import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';
import 'package:omao_app/features/controller/data/controller_waveform_config_codec.dart';

void main() {
  group('controller.config.snapshot', () {
    test('normalizes-equivalent-content', () {
      final local = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: [
          const WaveformConfigSlotSnapshot.official(0, 0, 'swing-01'),
          const WaveformConfigSlotSnapshot.custom(0, 1, 'mine', [
            [1, 2, 0, 0, 0, 0, 0, 0],
          ]),
          const WaveformConfigSlotSnapshot.empty(0, 2),
        ],
      );
      final remote = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: [
          const WaveformConfigSlotSnapshot.official(0, 0, 'swing-01'),
          const WaveformConfigSlotSnapshot.custom(0, 1, 'mine', [
            [1, 2, 0, 0, 0, 0, 0, 0],
          ]),
          const WaveformConfigSlotSnapshot.empty(0, 2),
        ],
      );

      expect(local.hash, remote.hash);
    });

    test('ignores-waveform-identity-and-timestamps-in-hash', () {
      final first = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: [
          WaveformConfigSlotSnapshot.custom(
            0,
            0,
            'mine',
            const [
              [1, 2, 0, 0, 0, 0, 0, 0],
            ],
            waveformKey: 'custom:first',
            createdAt: DateTime.utc(2024, 1, 1),
            updatedAt: DateTime.utc(2024, 1, 2),
          ),
        ],
      );
      final second = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: [
          WaveformConfigSlotSnapshot.custom(
            0,
            0,
            'mine',
            const [
              [1, 2, 0, 0, 0, 0, 0, 0],
            ],
            waveformKey: 'custom:second',
            createdAt: DateTime.utc(2025, 1, 1),
            updatedAt: DateTime.utc(2025, 1, 2),
          ),
        ],
      );

      expect(first.hash, second.hash);
    });

    test('distinguishes-slot-content', () {
      final baseline = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: const [
          WaveformConfigSlotSnapshot.custom(0, 0, 'mine', [
            [1, 0, 0, 0, 0, 0, 0, 0],
          ]),
        ],
      );
      final changedValue = WaveformConfigSnapshot(
        channel: WaveformChannel.swing,
        slots: const [
          WaveformConfigSlotSnapshot.custom(0, 0, 'mine', [
            [2, 0, 0, 0, 0, 0, 0, 0],
          ]),
        ],
      );
      final changedChannel = WaveformConfigSnapshot(
        channel: WaveformChannel.vibration,
        slots: const [
          WaveformConfigSlotSnapshot.custom(0, 0, 'mine', [
            [1, 0, 0, 0, 0, 0, 0, 0],
          ]),
        ],
      );

      expect(changedValue.hash, isNot(baseline.hash));
      expect(changedChannel.hash, isNot(baseline.hash));
    });

    test('round-trips-canonical-json', () {
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.vibration,
        slots: const [
          WaveformConfigSlotSnapshot.empty(0, 0),
          WaveformConfigSlotSnapshot.official(0, 1, 'vibration-01'),
          WaveformConfigSlotSnapshot.custom(0, 2, 'custom', [
            [0, 3, 0, 0, 0, 0, 0, 0],
          ]),
        ],
      );

      final restored = WaveformConfigSnapshot.fromCanonicalJson(
        snapshot.canonicalJson,
      );
      expect(restored.canonicalJson, snapshot.canonicalJson);
      expect(restored.hash, snapshot.hash);
    });

    test('normalizes-legacy-official-name-to-catalog-key', () {
      final remote = ControllerWaveformConfigCodec.snapshotFromRemoteSlots(
        WaveformChannel.swing,
        const [
          DecodedWaveformSlot(
            page: 0,
            index: 0,
            kind: null,
            officialKey: null,
            waveform: Waveform(
              id: 0,
              name: '官方摇摆',
              channel: WaveformChannel.swing,
              kind: WaveformKind.custom,
              isBuiltIn: false,
            ),
          ),
        ],
        keyMode: false,
        officialKeysByName: const {'官方摇摆': 'official.swing.example'},
      );
      const localSlot = WaveformConfigSlotSnapshot.official(
        0,
        0,
        'official.swing.example',
      );

      expect(remote.slots.single.toJson(), localSlot.toJson());
    });
  });
}
