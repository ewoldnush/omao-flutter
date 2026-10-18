import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_collection_validator.dart';
import 'package:omao_app/features/controller/presentation/controllers/custom_waveform_editor.dart';

void main() {
  group('CustomWaveformEditor', () {
    test(
      'create initialization copies the seed into a valid independent draft',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);

        editor.initializeNew(_seed());

        final state = container.read(customWaveformEditorProvider);
        expect(state.status, CustomWaveformEditorStatus.ready);
        expect(state.mode, CustomWaveformEditorMode.create);
        expect(state.name, ' 新波形 ');
        expect(state.pageEnabled, [true, false, false, false]);
        expect(state.candidate!.name, '新波形');
        expect(state.candidate!.keyframes, hasLength(8));
        expect(state.candidate!.durationMs, 8000);
        expect(state.contentValidation!.isValid, isTrue);
        expect(state.collectionValidation!.isValid, isTrue);
        expect(state.canSave, isTrue);
        expect(state.isDirty, isFalse);
      },
    );

    test(
      'commands only change in-memory draft and compact enabled-page timeline',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed());

        editor.updateValue(page: 0, index: 0, value: 8);
        editor.togglePage(1);
        editor.updateValue(page: 1, index: 0, value: 12);
        editor.togglePage(2);
        editor.updateValue(page: 2, index: 0, value: 101);
        editor.togglePage(1);

        final state = container.read(customWaveformEditorProvider);
        expect(state.isDirty, isTrue);
        expect(state.candidate!.durationMs, 16000);
        expect(
          state.candidate!.keyframes[0],
          const WaveformKeyframe(timeMs: 0, value: 15),
        );
        expect(
          state.candidate!.keyframes[8],
          const WaveformKeyframe(timeMs: 8000, value: 100),
        );
        expect(state.pageValues[1][0], 12);
      },
    );

    test('first page cannot be disabled and disabled page cannot be reset', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final editor = container.read(customWaveformEditorProvider.notifier);
      editor.initializeNew(_seed());

      editor.togglePage(0);
      editor.updateValue(page: 1, index: 0, value: 90);
      editor.resetPage(1);

      final state = container.read(customWaveformEditorProvider);
      expect(state.pageEnabled.first, isTrue);
      expect(state.pageValues[1][0], 90);
    });

    test('empty name exposes content diagnostics and cannot save', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final editor = container.read(customWaveformEditorProvider.notifier);
      editor.initializeNew(_seed());

      editor.updateName('  ');

      final state = container.read(customWaveformEditorProvider);
      expect(state.contentValidation!.isValid, isFalse);
      expect(state.collectionValidation, isNull);
      expect(state.canSave, isFalse);
    });

    test(
      'duplicate display name is rejected against the current channel collection',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final existing = _custom(id: 1, name: '重复名', waveformKey: 'custom:1');
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed(channelWaveforms: [existing]));
        editor.updateName(' 重复名 ');

        final state = container.read(customWaveformEditorProvider);
        expect(
          state.collectionValidation!.issues.single.kind,
          WaveformCollectionValidationIssueKind.duplicateDisplayName,
        );
        expect(state.canSave, isFalse);
      },
    );

    test(
      'update excludes itself from duplicate and custom-limit validation',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final existing = _custom(id: 7, name: '旧名称', waveformKey: 'custom:7');
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeExisting(
          _seed(existingWaveform: existing, channelWaveforms: [existing]),
        );

        final state = container.read(customWaveformEditorProvider);
        expect(state.mode, CustomWaveformEditorMode.update);
        expect(state.candidate!.waveformKey, 'custom:7');
        expect(state.collectionValidation!.isValid, isTrue);
        expect(state.canSave, isTrue);
      },
    );

    test(
      'create is rejected when it would exceed the custom waveform limit',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final waveforms = List.generate(
          18,
          (index) => _custom(
            id: index + 1,
            name: '已有$index',
            waveformKey: 'custom:$index',
          ),
        );
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed(channelWaveforms: waveforms));

        final state = container.read(customWaveformEditorProvider);
        expect(
          state.collectionValidation!.issues.single.kind,
          WaveformCollectionValidationIssueKind.customLimitExceeded,
        );
        expect(state.canSave, isFalse);
      },
    );

    test('unmappable historical keyframe is surfaced and blocks save', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final existing = _custom(
        id: 7,
        name: '历史数据',
        waveformKey: 'custom:7',
        keyframes: const [WaveformKeyframe(timeMs: 250, value: 50)],
      );
      final editor = container.read(customWaveformEditorProvider.notifier);
      editor.initializeExisting(
        _seed(existingWaveform: existing, channelWaveforms: [existing]),
      );

      final state = container.read(customWaveformEditorProvider);
      expect(state.hasUnmappableExistingKeyframes, isTrue);
      expect(state.canSave, isFalse);
    });

    test(
      'operation flags prevent duplicate save actions without mutating draft',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed());
        editor.setSaving(true);
        expect(container.read(customWaveformEditorProvider).canSave, isFalse);
        editor.setSaving(false);
        expect(container.read(customWaveformEditorProvider).canSave, isTrue);
        editor.setDeleting(true);
        expect(container.read(customWaveformEditorProvider).canSave, isFalse);
        editor.setDeleting(false);
        expect(container.read(customWaveformEditorProvider).canSave, isTrue);
      },
    );

    test(
      'invalid ready-state page and point commands leave the draft unchanged',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed());
        final before = container.read(customWaveformEditorProvider);

        editor.updateValue(page: -1, index: 0, value: 99);
        editor.updateValue(page: 4, index: 0, value: 99);
        editor.updateValue(page: 0, index: -1, value: 99);
        editor.updateValue(page: 0, index: 8, value: 99);
        editor.togglePage(-1);
        editor.togglePage(4);
        editor.resetPage(-1);
        editor.resetPage(4);
        editor.switchPage(-1);
        editor.switchPage(4);

        final after = container.read(customWaveformEditorProvider);
        expect(after.currentPage, before.currentPage);
        expect(after.pageValues, before.pageValues);
        expect(after.pageEnabled, before.pageEnabled);
        expect(after.isDirty, isFalse);
      },
    );

    test(
      'guards initialization contracts and ignores draft commands before initialization',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);

        editor.updateName('不得写入');
        editor.updateValue(page: 0, index: 0, value: 99);
        editor.togglePage(1);
        editor.resetPage(0);
        editor.switchPage(2);
        expect(
          container.read(customWaveformEditorProvider).status,
          CustomWaveformEditorStatus.uninitialized,
        );
        expect(
          () => editor.initializeNew(
            _seed(existingWaveform: _custom(id: 1, name: 'existing')),
          ),
          throwsArgumentError,
        );
        expect(() => editor.initializeExisting(_seed()), throwsArgumentError);
        expect(
          () => editor.initializeExisting(
            _seed(
              existingWaveform: const Waveform(
                id: 1,
                name: '官方',
                channel: WaveformChannel.swing,
              ),
            ),
          ),
          throwsArgumentError,
        );
      },
    );

    test('seed and published state deep-copy mutable inputs', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final source = <Waveform>[
        _custom(id: 1, name: '来源', waveformKey: 'custom:1'),
      ];
      final seed = CustomWaveformEditorSeed(
        initialName: '可变输入',
        channel: WaveformChannel.swing,
        channelWaveforms: source,
      );
      final editor = container.read(customWaveformEditorProvider.notifier);
      editor.initializeNew(seed);
      source.clear();

      final state = container.read(customWaveformEditorProvider);
      editor.updateName('来源');
      expect(
        container
            .read(customWaveformEditorProvider)
            .hasHistoricalDuplicateDisplayName,
        isTrue,
      );
      expect(() => state.pageValues[0].add(1), throwsUnsupportedError);
      expect(() => state.pageEnabled.add(true), throwsUnsupportedError);
    });

    test(
      'refresh collection preserves a dirty draft and recomputes name validation',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed());
        editor.updateName('草稿名称');
        editor.updateValue(page: 0, index: 3, value: 66);

        editor.refreshCollection([
          _custom(id: 1, name: '草稿名称', waveformKey: 'custom:1'),
        ]);
        var state = container.read(customWaveformEditorProvider);
        expect(state.name, '草稿名称');
        expect(state.pageValues[0][3], 66);
        expect(state.isDirty, isTrue);
        expect(state.canSave, isFalse);

        editor.refreshCollection(const <Waveform>[]);
        state = container.read(customWaveformEditorProvider);
        expect(state.isDirty, isTrue);
        expect(state.canSave, isTrue);
      },
    );

    test('update rejects another row with the same stable waveform key', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final existing = _custom(id: 1, name: '编辑项', waveformKey: 'custom:same');
      final peer = _custom(id: 2, name: '其他项', waveformKey: 'custom:same');
      final editor = container.read(customWaveformEditorProvider.notifier);
      editor.initializeExisting(
        _seed(existingWaveform: existing, channelWaveforms: [existing, peer]),
      );

      final state = container.read(customWaveformEditorProvider);
      expect(
        state.collectionValidation!.issues.single.kind,
        WaveformCollectionValidationIssueKind.duplicateWaveformKey,
      );
      expect(state.canSave, isFalse);
    });

    test(
      'mixed-channel collection input is rejected instead of silently ignored',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final foreign = _custom(
          id: 2,
          name: '另一频道',
          waveformKey: 'custom:foreign',
        ).copyWith(channel: WaveformChannel.vibration);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeNew(_seed(channelWaveforms: [foreign]));

        final state = container.read(customWaveformEditorProvider);
        expect(
          state.collectionValidation!.issues.single.kind,
          WaveformCollectionValidationIssueKind.mixedChannelInput,
        );
        expect(state.canSave, isFalse);
      },
    );

    test(
      'valid existing waveform restores pages and draft can become clean again',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final existing = _custom(
          id: 1,
          name: '两页波形',
          waveformKey: 'custom:two-pages',
          keyframes: List.generate(
            16,
            (index) => WaveformKeyframe(timeMs: index * 1000, value: index),
          ),
        ).copyWith(durationMs: 16000);
        final editor = container.read(customWaveformEditorProvider.notifier);
        editor.initializeExisting(
          _seed(existingWaveform: existing, channelWaveforms: [existing]),
        );

        editor.switchPage(1);
        var state = container.read(customWaveformEditorProvider);
        expect(state.currentPage, 1);
        expect(state.pageEnabled, [true, true, false, false]);
        expect(state.pageValues[1][0], 8);
        editor.updateName('临时名称');
        editor.updateName('两页波形');
        state = container.read(customWaveformEditorProvider);
        expect(state.isDirty, isFalse);
        expect(
          state.candidate!.keyframes[8],
          const WaveformKeyframe(timeMs: 8000, value: 15),
        );
      },
    );

    for (final invalidExisting in <Waveform>[
      _custom(
        id: 1,
        name: '非整页时长',
        waveformKey: 'custom:duration',
      ).copyWith(durationMs: 9000),
      _custom(
        id: 2,
        name: '越界强度',
        waveformKey: 'custom:value',
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 101)],
      ),
      _custom(
        id: 3,
        name: '重复时间',
        waveformKey: 'custom:time',
        keyframes: const [
          WaveformKeyframe(timeMs: 0, value: 10),
          WaveformKeyframe(timeMs: 0, value: 20),
        ],
      ),
      _custom(
        id: 4,
        name: '超出四页',
        waveformKey: 'custom:range',
        keyframes: const [WaveformKeyframe(timeMs: 32000, value: 20)],
      ),
    ]) {
      test(
        'invalid historical mapping ${invalidExisting.name} blocks save',
        () {
          final container = ProviderContainer();
          addTearDown(container.dispose);
          final editor = container.read(customWaveformEditorProvider.notifier);
          editor.initializeExisting(
            _seed(
              existingWaveform: invalidExisting,
              channelWaveforms: [invalidExisting],
            ),
          );

          final state = container.read(customWaveformEditorProvider);
          expect(state.hasUnmappableExistingKeyframes, isTrue);
          expect(state.canSave, isFalse);
        },
      );
    }
  });
}

CustomWaveformEditorSeed _seed({
  Waveform? existingWaveform,
  Iterable<Waveform> channelWaveforms = const [],
}) => CustomWaveformEditorSeed(
  initialName: ' 新波形 ',
  channel: WaveformChannel.swing,
  existingWaveform: existingWaveform,
  channelWaveforms: channelWaveforms,
);

Waveform _custom({
  required int id,
  required String name,
  String waveformKey = '',
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 0),
  ],
}) => Waveform(
  id: id,
  waveformKey: waveformKey,
  name: name,
  channel: WaveformChannel.swing,
  durationMs: 8000,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: keyframes,
);
