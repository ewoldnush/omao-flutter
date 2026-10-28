import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';
import 'package:omao_app/features/controller/domain/services/waveform_content_validator.dart';
import 'package:omao_app/features/controller/presentation/controllers/favorite_slot_configuration_editor.dart';

void main() {
  group('controller.favorite-slot-editor', () {
    late ProviderContainer container;
    late ProviderSubscription<FavoriteSlotConfigurationEditorState> listener;

    setUp(() {
      container = ProviderContainer();
      listener = container.listen(
        favoriteSlotConfigurationEditorProvider,
        (_, _) {},
        fireImmediately: true,
      );
    });

    tearDown(() {
      listener.close();
      container.dispose();
    });

    FavoriteSlotConfigurationEditor editor() =>
        container.read(favoriteSlotConfigurationEditorProvider.notifier);

    FavoriteSlotConfigurationEditorState state() =>
        container.read(favoriteSlotConfigurationEditorProvider);

    test('starts-uninitialized-without-any-draft-or-candidates', () {
      final current = state();

      expect(current.status, FavoriteSlotEditorLoadStatus.uninitialized);
      expect(current.plansByChannel, isEmpty);
      expect(current.eligibleWaveformsByChannel, isEmpty);
      expect(current.isDirty, isFalse);
    });

    test('ignores-edit-commands-before-initialization', () {
      editor().add(channel: WaveformChannel.swing, waveformId: 1, page: 0);
      editor().remove(channel: WaveformChannel.swing, page: 0, index: 0);
      editor().replace(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 1,
      );
      editor().refreshCandidates(const []);

      expect(state().status, FavoriteSlotEditorLoadStatus.uninitialized);
      expect(state().plansByChannel, isEmpty);
      expect(state().lastRejection, isNull);
    });

    test('freezes-seed-input-and-published-state-collections', () {
      final waveforms = [
        _waveform(1, WaveformChannel.swing),
        _waveform(2, WaveformChannel.swing),
        _waveform(3, WaveformChannel.vibration),
      ];
      final slots = [
        _slot(WaveformChannel.swing, 1),
        _slot(WaveformChannel.vibration, 3),
      ];
      final seed = FavoriteSlotConfigurationEditorSeed(
        waveforms: waveforms,
        favoriteSlots: slots,
      );
      waveforms.clear();
      slots.clear();

      editor().initialize(seed);

      final current = state();
      expect(
        current.eligibleWaveformsByChannel[WaveformChannel.swing]?.map(
          (waveform) => waveform.id,
        ),
        [1, 2],
      );
      expect(
        () =>
            current.plansByChannel[WaveformChannel.swing] =
                current.planFor(WaveformChannel.swing)!,
        throwsUnsupportedError,
      );
      expect(
        () => current.eligibleWaveformsByChannel[WaveformChannel.swing]!.add(
          _waveform(99, WaveformChannel.swing),
        ),
        throwsUnsupportedError,
      );
      expect(
        () =>
            current.unavailableDraftWaveformIds[WaveformChannel.swing]!.add(99),
        throwsUnsupportedError,
      );
    });

    test('initializes-normalized-drafts-and-filters-invalid-candidates', () {
      editor().initialize(
        FavoriteSlotConfigurationEditorSeed(
          waveforms: [
            _waveform(1, WaveformChannel.swing),
            _waveform(2, WaveformChannel.swing),
            _waveform(3, WaveformChannel.vibration),
            _waveform(4, WaveformChannel.vibration, keyframes: const []),
          ],
          favoriteSlots: [
            _slot(WaveformChannel.swing, 2, page: 1, index: 3),
            _slot(WaveformChannel.swing, 1, page: 0, index: 2),
            _slot(WaveformChannel.vibration, 3, page: 0, index: 3),
            _slot(WaveformChannel.vibration, 4, page: 0, index: 1),
          ],
        ),
      );

      final current = state();
      expect(current.status, FavoriteSlotEditorLoadStatus.ready);
      expect(
        current.eligibleWaveformsByChannel[WaveformChannel.swing]?.map(
          (waveform) => waveform.id,
        ),
        [1, 2],
      );
      expect(
        current.eligibleWaveformsByChannel[WaveformChannel.vibration]?.map(
          (waveform) => waveform.id,
        ),
        [3],
      );
      expect(
        current.diagnosticsByWaveformId[4]?.issues.map((issue) => issue.kind),
        contains(WaveformContentValidationIssueKind.keyframesEmpty),
      );
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
        _slot(WaveformChannel.swing, 2, page: 1),
      ]);
      expect(current.planFor(WaveformChannel.vibration)?.slots, [
        _slot(WaveformChannel.vibration, 3),
      ]);
      expect(current.isDirty, isFalse);
    });

    test(
      'initializes-authority-official-waveforms-with-legacy-nonzero-first-keyframe',
      () {
        final swing = _officialWaveform(
          1,
          WaveformChannel.swing,
          keyframes: const [WaveformKeyframe(timeMs: 1000, value: 50)],
        );
        final vibration = _officialWaveform(
          2,
          WaveformChannel.vibration,
          keyframes: const [WaveformKeyframe(timeMs: 1000, value: 50)],
        );

        editor().initialize(
          FavoriteSlotConfigurationEditorSeed(
            waveforms: [swing, vibration],
            favoriteSlots: [
              _slot(WaveformChannel.swing, swing.id),
              _slot(WaveformChannel.vibration, vibration.id),
            ],
          ),
        );

        final current = state();
        expect(current.eligibleWaveformsByChannel[WaveformChannel.swing], [
          swing,
        ]);
        expect(current.eligibleWaveformsByChannel[WaveformChannel.vibration], [
          vibration,
        ]);
        expect(current.planFor(WaveformChannel.swing)?.slots, [
          _slot(WaveformChannel.swing, swing.id),
        ]);
        expect(current.planFor(WaveformChannel.vibration)?.slots, [
          _slot(WaveformChannel.vibration, vibration.id),
        ]);
        expect(current.diagnosticsByWaveformId, isEmpty);
      },
    );

    test('add-validates-the-target-then-updates-only-the-memory-draft', () {
      editor().initialize(_seed());

      editor().add(channel: WaveformChannel.swing, waveformId: 2, page: 1);

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
        _slot(WaveformChannel.swing, 2, page: 1),
      ]);
      expect(current.planFor(WaveformChannel.vibration)?.slots, [
        _slot(WaveformChannel.vibration, 3),
      ]);
      expect(current.isDirty, isTrue);
      expect(current.lastRejection, isNull);
    });

    test(
      'can-add-to-page-probes-the-normalizer-without-mutating-the-draft',
      () {
        expect(
          editor().canAddToPage(channel: WaveformChannel.swing, page: 0),
          isFalse,
        );
        editor().initialize(
          FavoriteSlotConfigurationEditorSeed(
            waveforms: [
              for (var id = 1; id <= 5; id++)
                _waveform(id, WaveformChannel.swing),
              _waveform(6, WaveformChannel.vibration),
            ],
            favoriteSlots: [
              for (var index = 0; index < 4; index++)
                _slot(WaveformChannel.swing, index + 1, index: index),
              _slot(WaveformChannel.vibration, 6),
            ],
          ),
        );
        final before = state().planFor(WaveformChannel.swing)?.slots;

        expect(
          editor().canAddToPage(channel: WaveformChannel.swing, page: 0),
          isFalse,
        );
        expect(
          editor().canAddToPage(channel: WaveformChannel.swing, page: 1),
          isTrue,
        );
        expect(
          editor().canAddToPage(channel: WaveformChannel.swing, page: -1),
          isFalse,
        );
        expect(state().planFor(WaveformChannel.swing)?.slots, before);
        expect(state().isDirty, isFalse);

        editor().initialize(
          FavoriteSlotConfigurationEditorSeed(
            waveforms: [
              for (var id = 1; id <= 4; id++)
                _waveform(id, WaveformChannel.swing),
              _waveform(6, WaveformChannel.vibration),
            ],
            favoriteSlots: [
              for (var index = 0; index < 4; index++)
                _slot(WaveformChannel.swing, index + 1, index: index),
              _slot(WaveformChannel.vibration, 6),
            ],
          ),
        );
        expect(
          editor().canAddToPage(channel: WaveformChannel.swing, page: 1),
          isFalse,
        );
      },
    );

    test('add-delegates-normalizer-rejections-without-changing-the-draft', () {
      editor().initialize(_seed());
      final baseline = state().planFor(WaveformChannel.swing)?.slots;

      editor().add(channel: WaveformChannel.swing, waveformId: 2, page: -1);
      expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
      expect(
        state().lastRejection?.slotPlan?.editRejection,
        FavoriteSlotEditRejection.invalidPage,
      );

      editor().add(channel: WaveformChannel.swing, waveformId: 1, page: 0);
      expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
      expect(
        state().lastRejection?.slotPlan?.editRejection,
        FavoriteSlotEditRejection.waveformAlreadyConfigured,
      );

      editor().initialize(
        FavoriteSlotConfigurationEditorSeed(
          waveforms: [
            for (var id = 1; id <= 5; id++)
              _waveform(id, WaveformChannel.swing),
            _waveform(6, WaveformChannel.vibration),
          ],
          favoriteSlots: [
            for (var index = 0; index < 4; index++)
              _slot(WaveformChannel.swing, index + 1, index: index),
            _slot(WaveformChannel.vibration, 6),
          ],
        ),
      );
      final fullPageDraft = state().planFor(WaveformChannel.swing)?.slots;

      editor().add(channel: WaveformChannel.swing, waveformId: 5, page: 0);
      expect(state().planFor(WaveformChannel.swing)?.slots, fullPageDraft);
      expect(
        state().lastRejection?.slotPlan?.editRejection,
        FavoriteSlotEditRejection.pageFull,
      );
    });

    test('add-rejects-content-invalid-waveform-without-changing-draft', () {
      editor().initialize(
        _seed(
          extraWaveforms: [
            _waveform(4, WaveformChannel.swing, keyframes: const []),
          ],
        ),
      );
      final before = state().planFor(WaveformChannel.swing)?.slots;

      editor().add(channel: WaveformChannel.swing, waveformId: 4, page: 0);

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, before);
      expect(current.isDirty, isFalse);
      expect(
        current.lastRejection?.contentValidation?.issues.map(
          (issue) => issue.kind,
        ),
        contains(WaveformContentValidationIssueKind.keyframesEmpty),
      );
      expect(current.lastRejection?.slotPlan, isNull);
    });

    test('remove-delegates-minimum-slot-rejection-to-normalizer', () {
      editor().initialize(_seed());

      editor().remove(channel: WaveformChannel.swing, page: 0, index: 0);

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
      ]);
      expect(current.isDirty, isFalse);
      expect(
        current.lastRejection?.slotPlan?.outcome,
        FavoriteSlotPlanOutcome.lastSlotRemovalRejected,
      );
    });

    test(
      'remove-delegates-invalid-or-missing-position-rejections-without-changing-the-draft',
      () {
        editor().initialize(_seed());
        final baseline = state().planFor(WaveformChannel.swing)?.slots;

        editor().remove(channel: WaveformChannel.swing, page: -1, index: 0);
        expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
        expect(
          state().lastRejection?.slotPlan?.editRejection,
          FavoriteSlotEditRejection.invalidPage,
        );

        editor().remove(channel: WaveformChannel.swing, page: 0, index: 1);
        expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
        expect(
          state().lastRejection?.slotPlan?.editRejection,
          FavoriteSlotEditRejection.slotNotFound,
        );
      },
    );

    test('remove-compacts-a-nonfinal-slot-in-the-draft', () {
      editor().initialize(
        FavoriteSlotConfigurationEditorSeed(
          waveforms: [
            _waveform(1, WaveformChannel.swing),
            _waveform(2, WaveformChannel.swing),
            _waveform(3, WaveformChannel.vibration),
          ],
          favoriteSlots: [
            _slot(WaveformChannel.swing, 1),
            _slot(WaveformChannel.swing, 2, index: 1),
            _slot(WaveformChannel.vibration, 3),
          ],
        ),
      );

      editor().remove(channel: WaveformChannel.swing, page: 0, index: 0);

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 2),
      ]);
      expect(current.isDirty, isTrue);
      expect(current.lastRejection, isNull);
    });

    test('replace-updates-a-valid-same-channel-target-in-the-draft', () {
      editor().initialize(_seed());

      editor().replace(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 2,
      );

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 2),
      ]);
      expect(current.isDirty, isTrue);
      expect(current.lastRejection, isNull);
    });

    test('replace-rejects-a-waveform-from-the-other-channel', () {
      editor().initialize(_seed());

      editor().replace(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 3,
      );

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
      ]);
      expect(
        current.lastRejection?.slotPlan?.editRejection,
        FavoriteSlotEditRejection.waveformUnavailable,
      );
    });

    test(
      'replace-delegates-duplicate-or-missing-position-rejections-without-changing-the-draft',
      () {
        editor().initialize(
          FavoriteSlotConfigurationEditorSeed(
            waveforms: [
              _waveform(1, WaveformChannel.swing),
              _waveform(2, WaveformChannel.swing),
              _waveform(3, WaveformChannel.swing),
              _waveform(4, WaveformChannel.vibration),
            ],
            favoriteSlots: [
              _slot(WaveformChannel.swing, 1),
              _slot(WaveformChannel.swing, 2, index: 1),
              _slot(WaveformChannel.vibration, 4),
            ],
          ),
        );
        final baseline = state().planFor(WaveformChannel.swing)?.slots;

        editor().replace(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 2,
        );
        expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
        expect(
          state().lastRejection?.slotPlan?.editRejection,
          FavoriteSlotEditRejection.waveformAlreadyConfigured,
        );

        editor().replace(
          channel: WaveformChannel.swing,
          page: 0,
          index: 3,
          waveformId: 3,
        );
        expect(state().planFor(WaveformChannel.swing)?.slots, baseline);
        expect(
          state().lastRejection?.slotPlan?.editRejection,
          FavoriteSlotEditRejection.slotNotFound,
        );
      },
    );

    test('replace-rejects-content-invalid-target-without-changing-draft', () {
      editor().initialize(
        _seed(
          extraWaveforms: [
            _waveform(4, WaveformChannel.swing, keyframes: const []),
          ],
        ),
      );

      editor().replace(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: 4,
      );

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
      ]);
      expect(
        current.lastRejection?.contentValidation?.issues.map(
          (issue) => issue.kind,
        ),
        contains(WaveformContentValidationIssueKind.keyframesEmpty),
      );
      expect(current.lastRejection?.slotPlan, isNull);
    });

    test('add-delegates-an-unknown-waveform-to-normalizer', () {
      editor().initialize(_seed());

      editor().add(channel: WaveformChannel.swing, waveformId: 99, page: 0);

      final current = state();
      expect(current.planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
      ]);
      expect(
        current.lastRejection?.slotPlan?.editRejection,
        FavoriteSlotEditRejection.waveformUnavailable,
      );
      expect(current.lastRejection?.contentValidation, isNull);
    });

    test('successful-edit-clears-the-previous-rejection', () {
      editor().initialize(_seed());
      editor().remove(channel: WaveformChannel.swing, page: 0, index: 0);
      expect(state().lastRejection, isNotNull);

      editor().add(channel: WaveformChannel.swing, waveformId: 2, page: 0);

      expect(state().lastRejection, isNull);
      expect(state().isDirty, isTrue);
    });

    test('reinitializing-discards-the-old-draft-and-rejection', () {
      editor().initialize(_seed());
      editor().add(channel: WaveformChannel.swing, waveformId: 2, page: 1);
      editor().remove(channel: WaveformChannel.swing, page: 0, index: 9);
      expect(state().isDirty, isTrue);
      expect(state().lastRejection, isNotNull);

      editor().initialize(_seed());

      expect(state().planFor(WaveformChannel.swing)?.slots, [
        _slot(WaveformChannel.swing, 1),
      ]);
      expect(state().isDirty, isFalse);
      expect(state().lastRejection, isNull);
    });

    test(
      'refresh-candidates-keeps-a-dirty-draft-and-marks-lost-references',
      () {
        editor().initialize(_seed());
        editor().add(channel: WaveformChannel.swing, waveformId: 2, page: 0);

        editor().refreshCandidates([
          _waveform(1, WaveformChannel.swing),
          _waveform(3, WaveformChannel.vibration),
        ]);

        final current = state();
        expect(current.isDirty, isTrue);
        expect(
          current
              .planFor(WaveformChannel.swing)
              ?.slots
              .map((slot) => slot.waveformId),
          [1, 2],
        );
        expect(current.unavailableDraftWaveformIds[WaveformChannel.swing], {2});
        expect(() => editor().buildCommitRequest(), throwsA(isA<StateError>()));
      },
    );

    test(
      'restoring-the-baseline-makes-the-draft-clean-and-builds-a-request',
      () {
        editor().initialize(_seed());
        editor().add(channel: WaveformChannel.swing, waveformId: 2, page: 0);
        editor().remove(channel: WaveformChannel.swing, page: 0, index: 1);

        final current = state();
        final request = editor().buildCommitRequest();
        expect(current.isDirty, isFalse);
        expect(request.plansByChannel.keys, {
          WaveformChannel.swing,
          WaveformChannel.vibration,
        });
        expect(
          () =>
              request.plansByChannel[WaveformChannel.swing] =
                  current.planFor(WaveformChannel.swing)!,
          throwsUnsupportedError,
        );
      },
    );

    test('build-request-rejects-uninitialized-and-unresolved-drafts', () {
      expect(() => editor().buildCommitRequest(), throwsA(isA<StateError>()));

      editor().initialize(
        FavoriteSlotConfigurationEditorSeed(
          waveforms: [_waveform(1, WaveformChannel.swing)],
          favoriteSlots: [_slot(WaveformChannel.swing, 1)],
        ),
      );

      expect(
        state().planFor(WaveformChannel.vibration)?.outcome,
        FavoriteSlotPlanOutcome.minimumSlotUnresolved,
      );
      expect(() => editor().buildCommitRequest(), throwsA(isA<StateError>()));
    });

    test('add-repairs-an-unresolved-empty-channel-and-enables-commit', () {
      editor().initialize(
        FavoriteSlotConfigurationEditorSeed(
          waveforms: [
            _waveform(1, WaveformChannel.swing),
            _waveform(2, WaveformChannel.vibration),
          ],
          favoriteSlots: [_slot(WaveformChannel.swing, 1)],
        ),
      );

      expect(
        state().planFor(WaveformChannel.vibration)?.outcome,
        FavoriteSlotPlanOutcome.minimumSlotUnresolved,
      );
      expect(
        editor().canAddToPage(channel: WaveformChannel.vibration, page: 2),
        isTrue,
      );

      editor().add(channel: WaveformChannel.vibration, waveformId: 2, page: 2);

      expect(
        state().planFor(WaveformChannel.vibration)?.outcome,
        FavoriteSlotPlanOutcome.applied,
      );
      expect(state().planFor(WaveformChannel.vibration)?.slots, [
        _slot(WaveformChannel.vibration, 2, page: 2),
      ]);
      expect(editor().buildCommitRequest().plansByChannel.keys, {
        WaveformChannel.swing,
        WaveformChannel.vibration,
      });
    });
  });
}

FavoriteSlotConfigurationEditorSeed _seed({
  Iterable<Waveform> extraWaveforms = const [],
}) => FavoriteSlotConfigurationEditorSeed(
  waveforms: [
    _waveform(1, WaveformChannel.swing),
    _waveform(2, WaveformChannel.swing),
    _waveform(3, WaveformChannel.vibration),
    ...extraWaveforms,
  ],
  favoriteSlots: [
    _slot(WaveformChannel.swing, 1),
    _slot(WaveformChannel.vibration, 3),
  ],
);

Waveform _waveform(
  int id,
  WaveformChannel channel, {
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 50),
  ],
}) => Waveform(
  id: id,
  waveformKey: 'custom:$id',
  name: 'waveform-$id',
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: keyframes,
);

Waveform _officialWaveform(
  int id,
  WaveformChannel channel, {
  required List<WaveformKeyframe> keyframes,
}) => Waveform(
  id: id,
  waveformKey: 'official:$id',
  officialKey: 'official.$id',
  name: 'official-$id',
  channel: channel,
  kind: WaveformKind.official,
  isBuiltIn: true,
  keyframes: keyframes,
);

FavoriteSlot _slot(
  WaveformChannel channel,
  int waveformId, {
  int page = 0,
  int index = 0,
}) => FavoriteSlot(
  channel: channel,
  page: page,
  index: index,
  waveformId: waveformId,
);
