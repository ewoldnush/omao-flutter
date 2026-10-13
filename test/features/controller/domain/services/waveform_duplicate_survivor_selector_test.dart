import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_duplicate_survivor_selector.dart';

void main() {
  const selector = WaveformDuplicateSurvivorSelector();

  WaveformDuplicateSurvivorSelection select(
    Iterable<WaveformDuplicateCandidate> candidates,
  ) => selector.select(
    WaveformDuplicateSurvivorSelectionRequest(
      conflictKind: WaveformDuplicateConflictKind.displayName,
      channel: WaveformChannel.swing,
      candidates: candidates,
    ),
  );

  group('controller.waveform-duplicate-survivor', () {
    test('authority-confirmed-candidate-outranks-newer-candidates', () {
      final selection = select([
        _candidate(
          _waveform(id: -1, key: 'official.swing.1', updatedAt: DateTime(1)),
          WaveformDuplicateCandidatePriority.authorityConfirmedOfficial,
        ),
        _candidate(
          _waveform(id: 2, key: 'custom:two', updatedAt: DateTime(2026)),
        ),
      ]);

      expect(selection.survivorId, isNull);
      expect(selection.survivorWaveformKey, 'official.swing.1');
      expect(selection.discardedIds, {2});
      expect(
        selection.reason,
        WaveformDuplicateSurvivorReason.authorityConfirmedOfficial,
      );
    });

    test('preferred-candidate-outranks-newer-normal-candidate', () {
      final selection = select([
        _candidate(
          _waveform(id: 1, key: 'official.swing.1', updatedAt: DateTime(2024)),
          WaveformDuplicateCandidatePriority.preferred,
        ),
        _candidate(
          _waveform(id: 2, key: 'official.swing.2', updatedAt: DateTime(2026)),
        ),
      ]);

      expect(selection.survivorId, 1);
      expect(selection.discardedIds, {2});
      expect(selection.reason, WaveformDuplicateSurvivorReason.preferred);
    });

    test('uses-latest-update-then-largest-id-within-the-same-priority', () {
      final selection = select([
        _candidate(
          _waveform(id: 1, key: 'custom:one', updatedAt: DateTime(2024)),
        ),
        _candidate(
          _waveform(id: 2, key: 'custom:two', updatedAt: DateTime(2025)),
        ),
        _candidate(
          _waveform(id: 3, key: 'custom:three', updatedAt: DateTime(2025)),
        ),
      ]);

      expect(selection.survivorId, 3);
      expect(selection.discardedIds, {1, 2});
      expect(
        selection.reason,
        WaveformDuplicateSurvivorReason.latestUpdatedAtThenLargestId,
      );
    });

    test('prefers-a-non-null-update-time-over-a-null-time', () {
      final selection = select([
        _candidate(_waveform(id: 1, key: 'custom:one')),
        _candidate(
          _waveform(id: 2, key: 'custom:two', updatedAt: DateTime(2025)),
        ),
      ]);

      expect(selection.survivorId, 2);
    });

    test('uses-largest-id-when-all-priority-timestamps-are-null', () {
      final selection = select([
        _candidate(_waveform(id: 1, key: 'custom:one')),
        _candidate(_waveform(id: 2, key: 'custom:two')),
      ]);

      expect(selection.survivorId, 2);
      expect(selection.discardedIds, {1});
    });

    test('keeps-the-persisted-id-of-an-authority-confirmed-survivor', () {
      final selection = select([
        _candidate(
          _waveform(id: 1, key: 'official.swing.1'),
          WaveformDuplicateCandidatePriority.authorityConfirmedOfficial,
        ),
        _candidate(_waveform(id: 2, key: 'custom:two')),
      ]);

      expect(selection.survivorId, 1);
      expect(selection.survivorWaveformKey, 'official.swing.1');
      expect(selection.discardedIds, {2});
    });

    test('trims-the-selected-stable-key-without-mutating-the-candidate', () {
      final waveform = _waveform(id: 1, key: ' custom:one ');
      final selection = select([_candidate(waveform)]);

      expect(selection.survivorWaveformKey, 'custom:one');
      expect(waveform.waveformKey, ' custom:one ');
    });

    test('rejects-an-empty-group', () {
      expect(
        () => WaveformDuplicateSurvivorSelectionRequest(
          conflictKind: WaveformDuplicateConflictKind.waveformKey,
          channel: WaveformChannel.swing,
          candidates: const [],
        ),
        throwsArgumentError,
      );
    });

    test(
      'rejects-cross-channel-blank-key-and-unpersisted-normal-candidates',
      () {
        expect(
          () => select([
            _candidate(
              _waveform(
                id: 1,
                key: 'custom:one',
                channel: WaveformChannel.vibration,
              ),
            ),
          ]),
          throwsArgumentError,
        );
        expect(
          () => select([_candidate(_waveform(id: 1, key: ' '))]),
          throwsArgumentError,
        );
        expect(
          () => select([_candidate(_waveform(id: -1, key: 'custom:draft'))]),
          throwsArgumentError,
        );
      },
    );

    test('rejects-duplicate-ids-and-multiple-authority-candidates', () {
      expect(
        () => select([
          _candidate(_waveform(id: 1, key: 'custom:one')),
          _candidate(_waveform(id: 1, key: 'custom:two')),
        ]),
        throwsArgumentError,
      );
      expect(
        () => select([
          _candidate(
            _waveform(id: -1, key: 'official.swing.1'),
            WaveformDuplicateCandidatePriority.authorityConfirmedOfficial,
          ),
          _candidate(
            _waveform(id: -2, key: 'official.swing.2'),
            WaveformDuplicateCandidatePriority.authorityConfirmedOfficial,
          ),
        ]),
        throwsArgumentError,
      );
    });

    test('snapshots-candidates-and-returns-an-immutable-discard-set', () {
      final candidates = [
        _candidate(_waveform(id: 1, key: 'custom:one')),
        _candidate(_waveform(id: 2, key: 'custom:two')),
      ];
      final request = WaveformDuplicateSurvivorSelectionRequest(
        conflictKind: WaveformDuplicateConflictKind.waveformKey,
        channel: WaveformChannel.swing,
        candidates: candidates,
      );
      candidates.clear();

      final selection = selector.select(request);
      expect(selection.discardedIds, {1});
      expect(() => selection.discardedIds.add(9), throwsUnsupportedError);
    });
  });
}

WaveformDuplicateCandidate _candidate(
  Waveform waveform, [
  WaveformDuplicateCandidatePriority priority =
      WaveformDuplicateCandidatePriority.normal,
]) => WaveformDuplicateCandidate(waveform: waveform, priority: priority);

Waveform _waveform({
  required int id,
  required String key,
  WaveformChannel channel = WaveformChannel.swing,
  DateTime? updatedAt,
}) => Waveform(
  id: id,
  waveformKey: key,
  name: key,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  updatedAt: updatedAt,
);
