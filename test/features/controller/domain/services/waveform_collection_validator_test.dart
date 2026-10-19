import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_collection_validator.dart';
import 'package:omao_app/features/controller/domain/services/waveform_content_validator.dart';

void main() {
  const collectionValidator = WaveformCollectionValidator();
  const contentValidator = WaveformContentValidator();

  ValidatedWaveformCandidate valid(Waveform waveform) {
    return ValidatedWaveformCandidate(
      waveform: waveform,
      contentValidation: contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context:
              waveform.waveformKey.trim().isEmpty
                  ? WaveformContentValidationContext.draftCreate
                  : WaveformContentValidationContext.persistedAudit,
          expectedKind: waveform.effectiveKind,
        ),
      ),
    );
  }

  WaveformCollectionValidationResult validate({
    required Waveform candidate,
    Iterable<Waveform> existing = const [],
    WaveformCollectionValidationOperation operation =
        WaveformCollectionValidationOperation.create,
    int? selfId,
    int? customLimit,
  }) => collectionValidator.validate(
    WaveformCollectionValidationRequest(
      candidate: valid(candidate),
      channelWaveforms: existing.map(valid),
      operation: operation,
      selfId: selfId,
      customLimit: customLimit,
    ),
  );

  Set<WaveformCollectionValidationIssueKind> issueKinds(
    WaveformCollectionValidationResult result,
  ) => result.issues.map((issue) => issue.kind).toSet();

  group('controller.waveform-collection', () {
    test('accepts-a-non-conflicting-custom-create', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: 'custom:new', name: 'New'),
        existing: [_official(id: 1, waveformKey: 'official:one', name: 'One')],
        customLimit: 18,
      );

      expect(result.isValid, isTrue);
      expect(result.normalizedName, 'New');
      expect(result.conflictingWaveformIds, isEmpty);
    });

    test('ignores-a-blank-draft-key-for-collection-key-uniqueness', () {
      final result = validate(
        candidate: _custom(id: -1, waveformKey: '', name: 'Draft'),
        existing: [_custom(id: 1, waveformKey: '', name: 'Existing')],
      );

      expect(
        issueKinds(result),
        isNot(
          contains(WaveformCollectionValidationIssueKind.duplicateWaveformKey),
        ),
      );
    });

    test('reports-a-duplicate-nonblank-waveform-key-across-kinds', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: ' stable-key ', name: 'Custom'),
        existing: [
          _official(id: 1, waveformKey: 'stable-key', name: 'Official'),
        ],
      );

      expect(
        issueKinds(result),
        contains(WaveformCollectionValidationIssueKind.duplicateWaveformKey),
      );
      expect(result.conflictingWaveformIds, {1});
    });

    test('ignores-a-blank-existing-key-for-a-nonblank-candidate', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: 'custom:two', name: 'Two'),
        existing: [_custom(id: 1, waveformKey: ' ', name: 'Existing draft')],
      );

      expect(
        issueKinds(result),
        isNot(
          contains(WaveformCollectionValidationIssueKind.duplicateWaveformKey),
        ),
      );
    });

    test('reports-a-custom-name-conflict-with-an-official-display-name', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: 'custom:two', name: '  Same  '),
        existing: [_official(id: 1, waveformKey: 'official:one', name: 'Same')],
      );

      expect(
        issueKinds(result),
        contains(WaveformCollectionValidationIssueKind.duplicateDisplayName),
      );
      expect(result.conflictingWaveformIds, {1});
    });

    test('reports-a-custom-name-conflict-with-another-custom', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: 'custom:two', name: '  Same  '),
        existing: [_custom(id: 1, waveformKey: 'custom:one', name: 'Same')],
      );

      expect(
        issueKinds(result),
        contains(WaveformCollectionValidationIssueKind.duplicateDisplayName),
      );
      expect(result.conflictingWaveformIds, {1});
    });

    test(
      'does-not-apply-custom-display-name-policy-to-official-candidates',
      () {
        final result = validate(
          candidate: _official(
            id: 2,
            waveformKey: 'official:two',
            name: 'Same',
          ),
          existing: [_custom(id: 1, waveformKey: 'custom:one', name: 'Same')],
        );

        expect(
          issueKinds(result),
          isNot(
            contains(
              WaveformCollectionValidationIssueKind.duplicateDisplayName,
            ),
          ),
        );
      },
    );

    test('applies-all-waveform-display-name-policy-to-official-candidates', () {
      final candidate = _official(
        id: 2,
        waveformKey: 'official:two',
        name: 'Same',
      );
      final result = collectionValidator.validate(
        WaveformCollectionValidationRequest(
          candidate: valid(candidate),
          channelWaveforms: [
            valid(_official(id: 1, waveformKey: 'official:one', name: 'Same')),
          ],
          operation: WaveformCollectionValidationOperation.create,
          namePolicy:
              WaveformCollectionNamePolicy
                  .allWaveformsMustHaveUniqueDisplayName,
        ),
      );

      expect(
        issueKinds(result),
        contains(WaveformCollectionValidationIssueKind.duplicateDisplayName),
      );
      expect(result.conflictingWaveformIds, {1});
    });

    test('excludes-self-for-update-and-audit-key-name-and-limit-checks', () {
      for (final operation in const [
        WaveformCollectionValidationOperation.update,
        WaveformCollectionValidationOperation.persistedAudit,
      ]) {
        final current = _custom(
          id: 7,
          waveformKey: 'custom:self',
          name: 'Self',
        );
        final result = validate(
          candidate: current,
          existing: [current],
          operation: operation,
          selfId: 7,
          customLimit: 1,
        );

        expect(result.isValid, isTrue);
      }
    });

    test('enforces-custom-limit-after-including-the-candidate', () {
      final result = validate(
        candidate: _custom(id: 2, waveformKey: 'custom:two', name: 'Two'),
        existing: [_custom(id: 1, waveformKey: 'custom:one', name: 'One')],
        customLimit: 1,
      );

      expect(
        issueKinds(result),
        contains(WaveformCollectionValidationIssueKind.customLimitExceeded),
      );
    });

    test('custom-limit-counts-only-custom-waveforms', () {
      final custom = validate(
        candidate: _custom(id: 3, waveformKey: 'custom:three', name: 'Three'),
        existing: [
          _official(id: 1, waveformKey: 'official:one', name: 'One'),
          _official(id: 2, waveformKey: 'official:two', name: 'Two'),
        ],
        customLimit: 1,
      );
      final official = validate(
        candidate: _official(
          id: 3,
          waveformKey: 'official:three',
          name: 'Three',
        ),
        existing: [_custom(id: 1, waveformKey: 'custom:one', name: 'One')],
        customLimit: 0,
      );

      expect(
        issueKinds(custom),
        isNot(
          contains(WaveformCollectionValidationIssueKind.customLimitExceeded),
        ),
      );
      expect(
        issueKinds(official),
        isNot(
          contains(WaveformCollectionValidationIssueKind.customLimitExceeded),
        ),
      );
    });

    test('skips-custom-limit-when-policy-is-omitted', () {
      final result = validate(
        candidate: _custom(id: 3, waveformKey: 'custom:three', name: 'Three'),
        existing: [
          _custom(id: 1, waveformKey: 'custom:one', name: 'One'),
          _custom(id: 2, waveformKey: 'custom:two', name: 'Two'),
        ],
      );

      expect(
        issueKinds(result),
        isNot(
          contains(WaveformCollectionValidationIssueKind.customLimitExceeded),
        ),
      );
    });

    test('rejects-a-negative-custom-limit-at-request-construction', () {
      expect(
        () => WaveformCollectionValidationRequest(
          candidate: valid(
            _custom(id: 1, waveformKey: 'custom:one', name: 'One'),
          ),
          channelWaveforms: const [],
          operation: WaveformCollectionValidationOperation.create,
          customLimit: -1,
        ),
        throwsArgumentError,
      );
    });

    test(
      'reports-mixed-channel-input-and-excludes-it-from-conflict-checks',
      () {
        final result = validate(
          candidate: _custom(id: 2, waveformKey: 'shared', name: 'Same'),
          existing: [
            _custom(
              id: 1,
              channel: WaveformChannel.vibration,
              waveformKey: 'shared',
              name: 'Same',
            ),
          ],
        );

        expect(
          issueKinds(result),
          contains(WaveformCollectionValidationIssueKind.mixedChannelInput),
        );
        expect(result.conflictingWaveformIds, isEmpty);
      },
    );

    test('collects-independent-issues-and-conflicting-ids', () {
      final result = validate(
        candidate: _custom(id: 3, waveformKey: 'same-key', name: 'Same'),
        existing: [
          _official(id: 1, waveformKey: 'same-key', name: 'Same'),
          _custom(id: 2, waveformKey: 'custom:two', name: 'Other'),
          _custom(
            id: 4,
            channel: WaveformChannel.vibration,
            waveformKey: 'ignored',
            name: 'Ignored',
          ),
        ],
        customLimit: 1,
      );

      expect(
        issueKinds(result),
        containsAll([
          WaveformCollectionValidationIssueKind.duplicateWaveformKey,
          WaveformCollectionValidationIssueKind.duplicateDisplayName,
          WaveformCollectionValidationIssueKind.customLimitExceeded,
          WaveformCollectionValidationIssueKind.mixedChannelInput,
        ]),
      );
      expect(result.conflictingWaveformIds, {1});
    });

    test('reports-all-same-channel-conflicting-ids', () {
      final result = validate(
        candidate: _custom(id: 4, waveformKey: 'same-key', name: 'Same'),
        existing: [
          _official(id: 1, waveformKey: 'same-key', name: 'Official'),
          _custom(id: 2, waveformKey: 'custom:two', name: 'Same'),
          _custom(id: 3, waveformKey: 'same-key', name: 'Same'),
        ],
      );

      expect(
        issueKinds(result),
        containsAll([
          WaveformCollectionValidationIssueKind.duplicateWaveformKey,
          WaveformCollectionValidationIssueKind.duplicateDisplayName,
        ]),
      );
      expect(result.conflictingWaveformIds, {1, 2, 3});
    });

    test('uses-candidate-id-as-self-fallback-for-update-and-audit', () {
      for (final operation in const [
        WaveformCollectionValidationOperation.update,
        WaveformCollectionValidationOperation.persistedAudit,
      ]) {
        final current = _custom(
          id: 7,
          waveformKey: 'custom:self',
          name: 'Self',
        );
        final result = validate(
          candidate: current,
          existing: [current],
          operation: operation,
          customLimit: 1,
        );

        expect(result.isValid, isTrue);
      }
    });

    test('rejects-an-invalid-content-candidate-at-the-boundary', () {
      final invalidContent = contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: _custom(id: 1, waveformKey: 'custom:one', name: ' '),
          context: WaveformContentValidationContext.persistedAudit,
          expectedKind: WaveformKind.custom,
        ),
      );

      expect(
        () => ValidatedWaveformCandidate(
          waveform: _custom(id: 1, waveformKey: 'custom:one', name: ' '),
          contentValidation: invalidContent,
        ),
        throwsArgumentError,
      );
    });

    test('snapshots-input-and-returns-immutable-output', () {
      final existing = [_custom(id: 1, waveformKey: 'custom:one', name: 'One')];
      final request = WaveformCollectionValidationRequest(
        candidate: valid(
          _custom(id: 2, waveformKey: 'custom:two', name: 'Two'),
        ),
        channelWaveforms: existing.map(valid),
        operation: WaveformCollectionValidationOperation.create,
      );
      existing.add(_custom(id: 3, waveformKey: 'custom:three', name: 'Three'));

      final result = collectionValidator.validate(request);
      expect(request.channelWaveforms, hasLength(1));
      expect(
        () => result.issues.add(
          const WaveformCollectionValidationIssue(
            kind: WaveformCollectionValidationIssueKind.duplicateWaveformKey,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => result.conflictingWaveformIds.add(99),
        throwsUnsupportedError,
      );
    });
  });
}

Waveform _custom({
  required int id,
  required String waveformKey,
  required String name,
  WaveformChannel channel = WaveformChannel.swing,
}) => Waveform(
  id: id,
  waveformKey: waveformKey,
  name: name,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

Waveform _official({
  required int id,
  required String waveformKey,
  required String name,
  WaveformChannel channel = WaveformChannel.swing,
}) => Waveform(
  id: id,
  waveformKey: waveformKey,
  name: name,
  channel: channel,
  kind: WaveformKind.official,
  officialKey: 'official.$waveformKey',
  isBuiltIn: true,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);
