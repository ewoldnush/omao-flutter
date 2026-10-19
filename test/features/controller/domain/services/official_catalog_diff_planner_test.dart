import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_diff_planner.dart';
import 'package:omao_app/features/controller/domain/services/official_identity_classifier.dart';
import 'package:omao_app/features/controller/domain/services/waveform_duplicate_resolution_planner.dart';
import 'package:omao_app/features/controller/domain/services/waveform_duplicate_survivor_selector.dart';

void main() {
  const planner = OfficialCatalogDiffPlanner();
  final swing = _authority(id: 100, key: 'official.swing.1');
  final vibration = _authority(
    id: 101,
    key: 'official.vibration.1',
    channel: WaveformChannel.vibration,
  );

  group('controller.official-catalog-diff', () {
    test('retains a single content-identical official row', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(swing.copyWith(id: 1))],
        favoriteSlots: const [],
      );

      expect(plan.retainedOfficialIds, {1});
      expect(plan.insertOfficial, isEmpty);
      expect(plan.updateInPlace, isEmpty);
      expect(plan.deleteWaveformIds, isEmpty);
    });

    test('inserts an authority row when its key has no local candidate', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: const [],
        favoriteSlots: const [],
      );

      expect(plan.insertOfficial, [swing]);
      expect(
        plan.diagnostics.single.kind,
        OfficialCatalogDiagnosticKind.insertedMissing,
      );
    });

    test('updates changed content in place without changing its id', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(swing.copyWith(id: 4, name: 'damaged'))],
        favoriteSlots: const [],
      );

      expect(plan.updateInPlace.single.waveformId, 4);
      expect(plan.updateInPlace.single.authorityWaveform, swing);
      expect(plan.deleteWaveformIds, isEmpty);
    });

    test('updates every authoritative content difference in place', () {
      final damagedRows = [
        swing.copyWith(id: 40, waveformKey: 'official.swing.damaged-key'),
        swing.copyWith(id: 41, durationMs: 9000),
        swing.copyWith(id: 42, signalIntervalMs: 201),
        swing.copyWith(id: 43, signalDelayMs: 1),
        swing.copyWith(id: 44, kind: WaveformKind.custom),
        swing.copyWith(id: 45, officialKey: 'official.swing.damaged-key'),
        swing.copyWith(id: 46, contentRevision: 2),
        swing.copyWith(id: 47, isBuiltIn: false),
        swing.copyWith(
          id: 48,
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 21)],
        ),
      ];

      for (final damaged in damagedRows) {
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(
              damaged,
              authorityKey: swing.officialKey,
              reason: OfficialIdentityReason.waveformKeyMatched,
            ),
          ],
          favoriteSlots: const [],
        );
        expect(plan.updateInPlace.single.waveformId, damaged.id);
      }
    });

    test('treats reordered keyframes as identical content', () {
      final authorityWithFrames = swing.copyWith(
        keyframes: const [
          WaveformKeyframe(timeMs: 0, value: 20),
          WaveformKeyframe(timeMs: 200, value: 60),
        ],
      );
      final plan = planner.plan(
        authority: [authorityWithFrames],
        localRows: [
          _row(
            authorityWithFrames.copyWith(
              id: 49,
              keyframes: const [
                WaveformKeyframe(timeMs: 200, value: 60),
                WaveformKeyframe(timeMs: 0, value: 20),
              ],
            ),
          ),
        ],
        favoriteSlots: const [],
      );

      expect(plan.retainedOfficialIds, {49});
      expect(plan.updateInPlace, isEmpty);
    });

    test('prefers an exact content match over a newer damaged duplicate', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: [
          _row(swing.copyWith(id: 5, updatedAt: DateTime(2025))),
          _row(
            swing.copyWith(id: 6, name: 'damaged', updatedAt: DateTime(2026)),
          ),
        ],
        favoriteSlots: const [],
      );

      expect(plan.retainedOfficialIds, {5});
      expect(plan.deleteWaveformIds, {6});
    });

    test(
      'uses latest update then largest id to choose a nonmatching survivor',
      () {
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(
              swing.copyWith(id: 6, name: 'first', updatedAt: DateTime(2025)),
            ),
            _row(
              swing.copyWith(id: 7, name: 'second', updatedAt: DateTime(2025)),
            ),
          ],
          favoriteSlots: const [],
        );

        expect(plan.updateInPlace.single.waveformId, 7);
        expect(plan.deleteWaveformIds, {6});
      },
    );

    test(
      'deletes wrong-channel rows, inserts authority, and drops their slots',
      () {
        final wrongChannel = swing.copyWith(
          id: 8,
          channel: WaveformChannel.vibration,
        );
        final plan = planner.plan(
          authority: [swing],
          localRows: [_row(wrongChannel)],
          favoriteSlots: [_slot(8, WaveformChannel.vibration)],
        );

        expect(plan.insertOfficial, [swing]);
        expect(plan.deleteWaveformIds, {8});
        expect(plan.deleteFavoriteSlotById, {8});
        expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
      },
    );

    test('uses survivor tie breakers when multiple rows exactly match', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: [
          _row(swing.copyWith(id: 70, updatedAt: DateTime(2025))),
          _row(swing.copyWith(id: 71, updatedAt: DateTime(2025))),
        ],
        favoriteSlots: const [],
      );

      expect(plan.retainedOfficialIds, {71});
      expect(plan.deleteWaveformIds, {70});
    });

    test('prefers a non-null latest update over a null timestamp', () {
      final plan = planner.plan(
        authority: [swing],
        localRows: [
          _row(swing.copyWith(id: 72, name: 'null time', updatedAt: null)),
          _row(
            swing.copyWith(id: 73, name: 'dated', updatedAt: DateTime(2025)),
          ),
        ],
        favoriteSlots: const [],
      );

      expect(plan.updateInPlace.single.waveformId, 73);
      expect(plan.deleteWaveformIds, {72});
    });

    test(
      'delegates same-channel candidates to survivor selector with Authority priority',
      () {
        final selector = _RecordingSurvivorSelector();
        final plan = OfficialCatalogDiffPlanner(
          survivorSelector: selector,
        ).plan(
          authority: [swing],
          localRows: [
            _row(swing.copyWith(id: 74)),
            _row(swing.copyWith(id: 75, name: 'damaged')),
          ],
          favoriteSlots: const [],
        );

        final request = selector.request!;
        expect(request.conflictKind, WaveformDuplicateConflictKind.officialKey);
        expect(request.channel, WaveformChannel.swing);
        expect(
          request.candidates.map(
            (candidate) => (candidate.waveform.id, candidate.priority),
          ),
          [
            (74, WaveformDuplicateCandidatePriority.preferred),
            (75, WaveformDuplicateCandidatePriority.normal),
          ],
        );
        expect(plan.retainedOfficialIds, {74});
      },
    );

    test('remaps same-channel duplicate slots to the retained row key', () {
      final retained = swing.copyWith(id: 9);
      final duplicate = swing.copyWith(id: 10, name: 'damaged');
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(retained), _row(duplicate)],
        favoriteSlots: [_slot(10, WaveformChannel.swing)],
      );

      expect(plan.retainedOfficialIds, {9});
      expect(plan.deleteWaveformIds, {10});
      expect(plan.deleteFavoriteSlotById, {10});
      expect(plan.remapFavoriteSlotByKeyNChannel.single.sourceWaveformId, 10);
      expect(
        plan.remapFavoriteSlotByKeyNChannel.single.targetWaveformKey,
        swing.waveformKey,
      );
    });

    test('delegates known candidate cleanup to resolution planner', () {
      final resolutionPlanner = _RecordingResolutionPlanner();
      final plan = OfficialCatalogDiffPlanner(
        duplicateResolutionPlanner: resolutionPlanner,
      ).plan(
        authority: [swing],
        localRows: [
          _row(swing.copyWith(id: 90)),
          _row(swing.copyWith(id: 91, name: 'duplicate')),
          _row(
            swing.copyWith(
              id: 92,
              name: 'wrong channel',
              channel: WaveformChannel.vibration,
            ),
          ),
        ],
        favoriteSlots: [
          _slot(91, WaveformChannel.swing),
          _slot(92, WaveformChannel.vibration),
        ],
      );

      final request = resolutionPlanner.request!;
      expect(request.selection.survivorId, 90);
      expect(request.survivor.id, 90);
      expect(request.discarded.map((waveform) => waveform.id), [91, 92]);
      expect(request.favoriteSlots, hasLength(2));
      expect(plan.deleteWaveformIds, {91, 92});
    });

    test('never makes a cross-channel remap candidate for a wrong row', () {
      final retained = swing.copyWith(id: 16);
      final wrongChannel = swing.copyWith(
        id: 17,
        channel: WaveformChannel.vibration,
      );
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(retained), _row(wrongChannel)],
        favoriteSlots: [_slot(17, WaveformChannel.vibration)],
      );

      expect(plan.retainedOfficialIds, {16});
      expect(plan.deleteWaveformIds, {17});
      expect(plan.deleteFavoriteSlotById, {17});
      expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
    });

    test(
      'uses a virtual Authority target for wrong-channel-only candidates',
      () {
        final resolutionPlanner = _RecordingResolutionPlanner();
        OfficialCatalogDiffPlanner(
          duplicateResolutionPlanner: resolutionPlanner,
        ).plan(
          authority: [swing],
          localRows: [
            _row(swing.copyWith(id: 93, channel: WaveformChannel.vibration)),
          ],
          favoriteSlots: [_slot(93, WaveformChannel.vibration)],
        );

        final request = resolutionPlanner.request!;
        expect(request.selection.survivorId, isNull);
        expect(request.selection.survivorWaveformKey, swing.waveformKey);
        expect(request.survivor.id, -1);
        expect(request.survivor.channel, WaveformChannel.swing);
      },
    );

    test(
      'keeps Authority channels in mixed insert update and remap outputs',
      () {
        final newerVibration = vibration.copyWith(
          id: 80,
          name: 'damaged-newer',
          updatedAt: DateTime(2026),
        );
        final olderVibration = vibration.copyWith(
          id: 79,
          name: 'damaged-older',
          updatedAt: DateTime(2025),
        );
        final plan = planner.plan(
          authority: [swing, vibration],
          localRows: [_row(newerVibration), _row(olderVibration)],
          favoriteSlots: [_slot(79, WaveformChannel.vibration)],
        );

        expect(plan.insertOfficial.single.officialKey, swing.officialKey);
        expect(plan.insertOfficial.single.channel, WaveformChannel.swing);
        expect(plan.updateInPlace.single.waveformId, 80);
        expect(
          plan.updateInPlace.single.authorityWaveform.channel,
          WaveformChannel.vibration,
        );
        expect(plan.deleteWaveformIds, {79});
        expect(
          plan.remapFavoriteSlotByKeyNChannel.single.channel,
          WaveformChannel.vibration,
        );
      },
    );

    test('does not remap a wrong-channel row with a forged target slot', () {
      final wrongChannel = swing.copyWith(
        id: 81,
        channel: WaveformChannel.vibration,
      );
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(wrongChannel)],
        favoriteSlots: [_slot(81, WaveformChannel.swing)],
      );

      expect(plan.insertOfficial.single.channel, WaveformChannel.swing);
      expect(plan.deleteWaveformIds, {81});
      expect(plan.deleteFavoriteSlotById, {81});
      expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
    });

    test('emits one channel-bound remap for multiple slot references', () {
      final retained = swing.copyWith(id: 18);
      final duplicate = swing.copyWith(id: 19, name: 'damaged');
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(retained), _row(duplicate)],
        favoriteSlots: [
          _slot(19, WaveformChannel.swing),
          const FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 1,
            index: 2,
            waveformId: 19,
          ),
        ],
      );

      expect(plan.deleteFavoriteSlotById, {19});
      expect(plan.remapFavoriteSlotByKeyNChannel, hasLength(1));
      expect(
        plan.remapFavoriteSlotByKeyNChannel.single.channel,
        WaveformChannel.swing,
      );
    });

    test(
      'does not plan slot work when a deleted row has no slot reference',
      () {
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(swing.copyWith(id: 20)),
            _row(swing.copyWith(id: 21, name: 'damaged')),
          ],
          favoriteSlots: const [],
        );

        expect(plan.deleteWaveformIds, {21});
        expect(plan.deleteFavoriteSlotById, isEmpty);
        expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
      },
    );

    test('does not include custom rows in official reconciliation', () {
      final custom = swing.copyWith(
        id: 11,
        waveformKey: 'custom:one',
        officialKey: null,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      );
      final plan = planner.plan(
        authority: [swing],
        localRows: [_row(custom, kind: OfficialIdentityKind.custom)],
        favoriteSlots: [_slot(11, WaveformChannel.swing)],
      );

      expect(plan.insertOfficial, [swing]);
      expect(plan.deleteWaveformIds, isEmpty);
      expect(plan.deleteFavoriteSlotById, isEmpty);
    });

    test('deletes unrecognized history and its referenced slots', () {
      final historical = swing.copyWith(
        id: 12,
        officialKey: 'official.swing.retired',
      );
      final plan = planner.plan(
        authority: [swing],
        localRows: [
          OfficialCatalogLocalRow(
            waveform: historical,
            identity: const OfficialIdentityClassification(
              waveformId: 12,
              kind: OfficialIdentityKind.unrecognizedHistoricalOfficial,
              reason: OfficialIdentityReason.officialHistoryEvidence,
            ),
          ),
        ],
        favoriteSlots: [_slot(12, WaveformChannel.swing)],
      );

      expect(plan.insertOfficial, [swing]);
      expect(plan.deleteWaveformIds, {12});
      expect(plan.deleteFavoriteSlotById, {12});
      expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
    });

    test('does not delegate unrecognized history to duplicate components', () {
      final selector = _RecordingSurvivorSelector();
      final resolutionPlanner = _RecordingResolutionPlanner();
      final historical = swing.copyWith(
        id: 94,
        officialKey: 'official.swing.retired',
      );

      final plan = OfficialCatalogDiffPlanner(
        survivorSelector: selector,
        duplicateResolutionPlanner: resolutionPlanner,
      ).plan(
        authority: [swing],
        localRows: [
          OfficialCatalogLocalRow(
            waveform: historical,
            identity: const OfficialIdentityClassification(
              waveformId: 94,
              kind: OfficialIdentityKind.unrecognizedHistoricalOfficial,
              reason: OfficialIdentityReason.officialHistoryEvidence,
            ),
          ),
        ],
        favoriteSlots: [_slot(94, WaveformChannel.swing)],
      );

      expect(selector.request, isNull);
      expect(resolutionPlanner.request, isNull);
      expect(plan.deleteWaveformIds, {94});
      expect(plan.remapFavoriteSlotByKeyNChannel, isEmpty);
    });

    test(
      'deletes ambiguous and Authority-unknown official classifications',
      () {
        final ambiguous = swing.copyWith(id: 22, officialKey: 'unknown');
        final unknownMatch = swing.copyWith(id: 23, officialKey: 'unknown.two');
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(
              ambiguous,
              kind: OfficialIdentityKind.ambiguous,
              authorityKey: null,
              reason: OfficialIdentityReason.insufficientOrConflictingEvidence,
            ),
            _row(unknownMatch, authorityKey: 'official.not-in-authority'),
          ],
          favoriteSlots: const [],
        );

        expect(plan.deleteWaveformIds, {22, 23});
        expect(
          plan.diagnostics
              .where(
                (diagnostic) =>
                    diagnostic.kind ==
                    OfficialCatalogDiagnosticKind.deletedUnrecognized,
              )
              .length,
          2,
        );
      },
    );

    test(
      'accepts classifier aliases by grouping on authority official key',
      () {
        final legacy = swing.copyWith(
          id: 13,
          waveformKey: 'official.swing.retired',
          officialKey: 'official.swing.retired',
        );
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(
              legacy,
              authorityKey: swing.officialKey!,
              reason: OfficialIdentityReason.legacyKeyAliasMatched,
            ),
          ],
          favoriteSlots: const [],
        );

        expect(plan.updateInPlace.single.waveformId, 13);
      },
    );

    test(
      'rejects invalid or duplicate authority rather than planning from it',
      () {
        expect(
          () => planner.plan(
            authority: [swing, swing.copyWith(id: 101)],
            localRows: const [],
            favoriteSlots: const [],
          ),
          throwsArgumentError,
        );
        expect(
          () => planner.plan(
            authority: [swing.copyWith(officialKey: ' ')],
            localRows: const [],
            favoriteSlots: const [],
          ),
          throwsArgumentError,
        );
        expect(
          () => planner.plan(
            authority: [swing.copyWith(waveformKey: ' ')],
            localRows: const [],
            favoriteSlots: const [],
          ),
          throwsArgumentError,
        );
        expect(
          () => planner.plan(
            authority: [
              swing,
              swing.copyWith(id: 102, officialKey: ' ${swing.officialKey} '),
            ],
            localRows: const [],
            favoriteSlots: const [],
          ),
          throwsArgumentError,
        );
      },
    );

    test('emits diagnostics for every repair decision kind', () {
      final plan = planner.plan(
        authority: [swing, vibration],
        localRows: [
          _row(swing.copyWith(id: 24)),
          _row(swing.copyWith(id: 25, name: 'duplicate')),
          _row(swing.copyWith(id: 26, channel: WaveformChannel.vibration)),
          _row(
            swing.copyWith(id: 27, officialKey: 'official.retired'),
            kind: OfficialIdentityKind.unrecognizedHistoricalOfficial,
            authorityKey: null,
            reason: OfficialIdentityReason.officialHistoryEvidence,
          ),
          _row(vibration.copyWith(id: 28, name: 'damaged')),
        ],
        favoriteSlots: const [],
      );

      expect(plan.diagnostics.map((diagnostic) => diagnostic.kind).toSet(), {
        OfficialCatalogDiagnosticKind.retained,
        OfficialCatalogDiagnosticKind.updatedInPlace,
        OfficialCatalogDiagnosticKind.deletedDuplicate,
        OfficialCatalogDiagnosticKind.deletedWrongChannel,
        OfficialCatalogDiagnosticKind.deletedUnrecognized,
      });
      expect(
        plan.diagnostics
            .firstWhere(
              (diagnostic) =>
                  diagnostic.kind == OfficialCatalogDiagnosticKind.retained,
            )
            .waveformId,
        24,
      );
    });

    test('snapshots inputs and returns immutable collections', () {
      final localRows = [_row(swing.copyWith(id: 14))];
      final plan = planner.plan(
        authority: [swing],
        localRows: localRows,
        favoriteSlots: const [],
      );
      localRows.clear();

      expect(plan.retainedOfficialIds, {14});
      expect(() => plan.retainedOfficialIds.add(99), throwsUnsupportedError);
      expect(() => plan.insertOfficial.add(swing), throwsUnsupportedError);
      expect(() => plan.diagnostics.clear(), throwsUnsupportedError);
    });

    test(
      'supports a single-pass favorite-slot iterable during duplicate resolution',
      () {
        final plan = planner.plan(
          authority: [swing],
          localRows: [
            _row(swing.copyWith(id: 95)),
            _row(swing.copyWith(id: 96, name: 'duplicate')),
          ],
          favoriteSlots: _SinglePassIterable([
            _slot(96, WaveformChannel.swing),
          ]),
        );

        expect(plan.deleteFavoriteSlotById, {96});
        expect(plan.remapFavoriteSlotByKeyNChannel, hasLength(1));
        expect(plan.remapFavoriteSlotByKeyNChannel.single.sourceWaveformId, 96);
      },
    );

    test('plans every authority key independently', () {
      final plan = planner.plan(
        authority: [swing, vibration],
        localRows: [_row(swing.copyWith(id: 15))],
        favoriteSlots: const [],
      );

      expect(plan.retainedOfficialIds, {15});
      expect(plan.insertOfficial, [vibration]);
    });
  });
}

OfficialCatalogLocalRow _row(
  Waveform waveform, {
  OfficialIdentityKind kind = OfficialIdentityKind.official,
  String? authorityKey,
  OfficialIdentityReason reason = OfficialIdentityReason.officialKeyMatched,
}) => OfficialCatalogLocalRow(
  waveform: waveform,
  identity: OfficialIdentityClassification(
    waveformId: waveform.id,
    kind: kind,
    reason: reason,
    authorityOfficialKey: authorityKey ?? waveform.officialKey,
  ),
);

Waveform _authority({
  required int id,
  required String key,
  WaveformChannel channel = WaveformChannel.swing,
}) => Waveform(
  id: id,
  waveformKey: key,
  name: key,
  channel: channel,
  officialKey: key,
  contentRevision: 1,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 20)],
  updatedAt: DateTime(2024),
);

FavoriteSlot _slot(int waveformId, WaveformChannel channel) =>
    FavoriteSlot(channel: channel, page: 0, index: 0, waveformId: waveformId);

class _RecordingSurvivorSelector extends WaveformDuplicateSurvivorSelector {
  WaveformDuplicateSurvivorSelectionRequest? request;

  @override
  WaveformDuplicateSurvivorSelection select(
    WaveformDuplicateSurvivorSelectionRequest request,
  ) {
    this.request = request;
    return super.select(request);
  }
}

class _RecordingResolutionPlanner extends WaveformDuplicateResolutionPlanner {
  WaveformDuplicateResolutionRequest? request;

  @override
  WaveformDuplicateResolutionPlan plan(
    WaveformDuplicateResolutionRequest request,
  ) {
    this.request = request;
    return super.plan(request);
  }
}

class _SinglePassIterable<T> extends Iterable<T> {
  _SinglePassIterable(Iterable<T> values) : _remaining = List<T>.of(values);

  List<T>? _remaining;

  @override
  Iterator<T> get iterator {
    final values = _remaining ?? <T>[];
    _remaining = null;
    return values.iterator;
  }
}
