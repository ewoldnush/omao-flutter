import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_content_validator.dart';

void main() {
  const validator = WaveformContentValidator();

  WaveformContentValidationResult validate(
    Waveform waveform, {
    WaveformContentValidationContext context =
        WaveformContentValidationContext.persistedAudit,
    WaveformKind? expectedKind = WaveformKind.custom,
  }) => validator.validate(
    WaveformContentValidationRequest(
      candidate: waveform,
      context: context,
      expectedKind: expectedKind,
    ),
  );

  Set<WaveformContentValidationIssueKind> issueKinds(
    WaveformContentValidationResult result,
  ) => result.issues.map((issue) => issue.kind).toSet();

  group('controller.waveform-content', () {
    test('accepts-a-playable-persisted-custom-waveform', () {
      final result = validate(_custom());

      expect(result.isValid, isTrue);
      expect(result.isEligibleForFavoriteSlot, isTrue);
      expect(result.normalizedName, 'custom waveform');
      expect(result.issues, isEmpty);
    });

    test('draft-create-allows-an-unassigned-waveform-key', () {
      final result = validate(
        _custom(waveformKey: ''),
        context: WaveformContentValidationContext.draftCreate,
      );

      expect(result.isValid, isTrue);
    });

    test('authority-candidate-allows-a-raw-blank-waveform-key', () {
      final result = validate(
        _official(waveformKey: '', officialKey: 'official.any.key'),
        context: WaveformContentValidationContext.authorityCandidate,
        expectedKind: WaveformKind.official,
      );

      expect(result.isValid, isTrue);
    });

    test('draft-update-and-persisted-audit-require-a-stable-waveform-key', () {
      for (final context in const [
        WaveformContentValidationContext.draftUpdate,
        WaveformContentValidationContext.persistedAudit,
      ]) {
        final result = validate(_custom(waveformKey: '  '), context: context);
        expect(
          issueKinds(result),
          contains(WaveformContentValidationIssueKind.waveformKeyBlank),
        );
      }
    });

    test('reports-basic-timing-and-blank-name-issues-together', () {
      final result = validate(
        _custom(
          name: '  ',
          durationMs: 0,
          signalIntervalMs: 0,
          signalDelayMs: -1,
        ),
      );

      expect(
        issueKinds(result),
        containsAll([
          WaveformContentValidationIssueKind.nameBlank,
          WaveformContentValidationIssueKind.durationInvalid,
          WaveformContentValidationIssueKind.signalIntervalInvalid,
          WaveformContentValidationIssueKind.signalDelayInvalid,
        ]),
      );
      expect(result.normalizedName, isEmpty);
      expect(result.isEligibleForFavoriteSlot, isFalse);
    });

    test('reports-empty-keyframes', () {
      final result = validate(_custom(keyframes: const []));

      expect(
        issueKinds(result),
        contains(WaveformContentValidationIssueKind.keyframesEmpty),
      );
    });

    test('reports-keyframe-timeline-and-value-issues-with-locations', () {
      final result = validate(
        _custom(
          keyframes: const [
            WaveformKeyframe(timeMs: 100, value: -1),
            WaveformKeyframe(timeMs: 100, value: 101),
            WaveformKeyframe(timeMs: 9000, value: 50),
          ],
        ),
      );

      expect(
        issueKinds(result),
        containsAll([
          WaveformContentValidationIssueKind.keyframeFirstTimeNotZero,
          WaveformContentValidationIssueKind.keyframeTimeNotStrictlyIncreasing,
          WaveformContentValidationIssueKind.keyframeTimeOutOfRange,
          WaveformContentValidationIssueKind.keyframeValueOutOfRange,
        ]),
      );
      expect(
        result.issues
            .where(
              (issue) =>
                  issue.kind ==
                  WaveformContentValidationIssueKind
                      .keyframeTimeNotStrictlyIncreasing,
            )
            .single
            .keyframeIndex,
        1,
      );
    });

    test('accepts-keyframe-boundaries-with-a-strictly-increasing-timeline', () {
      final result = validate(
        _custom(
          keyframes: const [
            WaveformKeyframe(timeMs: 0, value: 0),
            WaveformKeyframe(timeMs: 8000, value: 100),
          ],
        ),
      );

      expect(result.isValid, isTrue);
    });

    test('reports-custom-identity-shape-issues', () {
      final result = validate(
        _custom(officialKey: 'official.swing.one', isBuiltIn: true),
      );

      expect(
        issueKinds(result),
        containsAll([
          WaveformContentValidationIssueKind.customOfficialKeyPresent,
          WaveformContentValidationIssueKind.customBuiltInFlagTrue,
        ]),
      );
    });

    test(
      'reports-an-expected-kind-mismatch-and-validates-the-requested-shape',
      () {
        final result = validate(
          _official(isBuiltIn: true, officialKey: 'official.swing.one'),
          expectedKind: WaveformKind.custom,
        );

        expect(
          issueKinds(result),
          containsAll([
            WaveformContentValidationIssueKind.kindMismatch,
            WaveformContentValidationIssueKind.customBuiltInFlagTrue,
          ]),
        );
      },
    );

    test('validates-an-official-identity-shape-without-authority-matching', () {
      final invalid = validate(
        _official(officialKey: ' ', isBuiltIn: false),
        expectedKind: WaveformKind.official,
      );
      final valid = validate(
        _official(officialKey: 'official.any.key'),
        expectedKind: WaveformKind.official,
      );

      expect(
        issueKinds(invalid),
        containsAll([
          WaveformContentValidationIssueKind.officialKeyBlank,
          WaveformContentValidationIssueKind.officialBuiltInFlagFalse,
        ]),
      );
      expect(valid.isValid, isTrue);
    });

    test('infers-identity-shape-when-expected-kind-is-omitted', () {
      final custom = validate(
        _custom(officialKey: 'official.swing.one', isBuiltIn: true),
        expectedKind: null,
      );
      final official = validate(
        _official(officialKey: null, isBuiltIn: false),
        expectedKind: null,
      );

      expect(
        issueKinds(custom),
        containsAll([
          WaveformContentValidationIssueKind.customOfficialKeyPresent,
          WaveformContentValidationIssueKind.customBuiltInFlagTrue,
        ]),
      );
      expect(
        issueKinds(official),
        containsAll([
          WaveformContentValidationIssueKind.officialKeyBlank,
          WaveformContentValidationIssueKind.officialBuiltInFlagFalse,
        ]),
      );
    });

    test('reports-reverse-expected-kind-mismatch', () {
      final result = validate(_custom(), expectedKind: WaveformKind.official);

      expect(
        issueKinds(result),
        containsAll([
          WaveformContentValidationIssueKind.kindMismatch,
          WaveformContentValidationIssueKind.officialKeyBlank,
          WaveformContentValidationIssueKind.officialBuiltInFlagFalse,
        ]),
      );
    });

    test('rejects-negative-and-decreasing-keyframe-times', () {
      final negative = validate(
        _custom(keyframes: const [WaveformKeyframe(timeMs: -1, value: 50)]),
      );
      final decreasing = validate(
        _custom(
          keyframes: const [
            WaveformKeyframe(timeMs: 0, value: 50),
            WaveformKeyframe(timeMs: 200, value: 50),
            WaveformKeyframe(timeMs: 100, value: 50),
          ],
        ),
      );

      expect(
        issueKinds(negative),
        contains(WaveformContentValidationIssueKind.keyframeTimeOutOfRange),
      );
      expect(
        issueKinds(decreasing),
        contains(
          WaveformContentValidationIssueKind.keyframeTimeNotStrictlyIncreasing,
        ),
      );
      expect(
        decreasing.issues
            .where(
              (issue) =>
                  issue.kind ==
                  WaveformContentValidationIssueKind
                      .keyframeTimeNotStrictlyIncreasing,
            )
            .single
            .keyframeIndex,
        2,
      );
    });

    test('reports-keyframe-and-waveform-diagnostic-locations', () {
      final result = validate(
        _custom(
          name: ' ',
          keyframes: const [WaveformKeyframe(timeMs: 1, value: 50)],
        ),
      );

      expect(
        result.issues
            .singleWhere(
              (issue) =>
                  issue.kind == WaveformContentValidationIssueKind.nameBlank,
            )
            .keyframeIndex,
        isNull,
      );
      expect(
        result.issues
            .singleWhere(
              (issue) =>
                  issue.kind ==
                  WaveformContentValidationIssueKind.keyframeFirstTimeNotZero,
            )
            .keyframeIndex,
        0,
      );
    });

    test('collects-independent-content-and-identity-issues', () {
      final result = validate(
        _custom(
          waveformKey: '',
          name: ' ',
          durationMs: 0,
          signalIntervalMs: 0,
          signalDelayMs: -1,
          officialKey: 'official.swing.one',
          isBuiltIn: true,
          keyframes: const [WaveformKeyframe(timeMs: 1, value: 101)],
        ),
      );

      expect(
        issueKinds(result),
        unorderedEquals([
          WaveformContentValidationIssueKind.waveformKeyBlank,
          WaveformContentValidationIssueKind.nameBlank,
          WaveformContentValidationIssueKind.durationInvalid,
          WaveformContentValidationIssueKind.signalIntervalInvalid,
          WaveformContentValidationIssueKind.signalDelayInvalid,
          WaveformContentValidationIssueKind.keyframeFirstTimeNotZero,
          WaveformContentValidationIssueKind.keyframeTimeOutOfRange,
          WaveformContentValidationIssueKind.keyframeValueOutOfRange,
          WaveformContentValidationIssueKind.customOfficialKeyPresent,
          WaveformContentValidationIssueKind.customBuiltInFlagTrue,
        ]),
      );
    });

    test('snapshots-keyframes-and-returns-immutable-issues', () {
      final frames = [const WaveformKeyframe(timeMs: 0, value: 50)];
      final request = WaveformContentValidationRequest(
        candidate: _custom(keyframes: frames),
        context: WaveformContentValidationContext.persistedAudit,
        expectedKind: WaveformKind.custom,
      );
      frames.add(const WaveformKeyframe(timeMs: 1, value: 50));

      final result = validator.validate(request);
      expect(request.candidate.keyframes, hasLength(1));
      expect(
        () => result.issues.add(
          const WaveformContentValidationIssue(
            kind: WaveformContentValidationIssueKind.nameBlank,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}

Waveform _custom({
  String waveformKey = 'custom:one',
  String name = ' custom waveform ',
  int durationMs = 8000,
  int signalIntervalMs = 200,
  int signalDelayMs = 0,
  String? officialKey,
  bool isBuiltIn = false,
  List<WaveformKeyframe> keyframes = const [
    WaveformKeyframe(timeMs: 0, value: 50),
  ],
}) => Waveform(
  id: 1,
  waveformKey: waveformKey,
  name: name,
  channel: WaveformChannel.swing,
  durationMs: durationMs,
  signalIntervalMs: signalIntervalMs,
  signalDelayMs: signalDelayMs,
  kind: WaveformKind.custom,
  officialKey: officialKey,
  isBuiltIn: isBuiltIn,
  keyframes: keyframes,
);

Waveform _official({
  String waveformKey = 'official.any.key',
  String? officialKey,
  bool isBuiltIn = true,
}) => Waveform(
  id: 1,
  waveformKey: waveformKey,
  name: 'official waveform',
  channel: WaveformChannel.swing,
  kind: WaveformKind.official,
  officialKey: officialKey,
  isBuiltIn: isBuiltIn,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);
