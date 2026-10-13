import '../models/waveform.dart';

enum WaveformContentValidationContext {
  draftCreate,
  draftUpdate,
  persistedAudit,
  authorityCandidate,
}

enum WaveformContentValidationIssueKind {
  nameBlank,
  waveformKeyBlank,
  kindMismatch,
  durationInvalid,
  signalIntervalInvalid,
  signalDelayInvalid,
  keyframesEmpty,
  keyframeFirstTimeNotZero,
  keyframeTimeNotStrictlyIncreasing,
  keyframeTimeOutOfRange,
  keyframeValueOutOfRange,
  customOfficialKeyPresent,
  customBuiltInFlagTrue,
  officialKeyBlank,
  officialBuiltInFlagFalse,
}

class WaveformContentValidationIssue {
  const WaveformContentValidationIssue({
    required this.kind,
    this.keyframeIndex,
  });

  final WaveformContentValidationIssueKind kind;
  final int? keyframeIndex;
}

class WaveformContentValidationRequest {
  WaveformContentValidationRequest({
    required Waveform candidate,
    required this.context,
    this.expectedKind,
  }) : candidate = candidate.copyWith(
         keyframes: List<WaveformKeyframe>.unmodifiable(candidate.keyframes),
       );

  final Waveform candidate;
  final WaveformContentValidationContext context;
  final WaveformKind? expectedKind;
}

class WaveformContentValidationResult {
  WaveformContentValidationResult({
    required Iterable<WaveformContentValidationIssue> issues,
    required this.normalizedName,
  }) : issues = List.unmodifiable(issues);

  final List<WaveformContentValidationIssue> issues;
  final String normalizedName;

  bool get isValid => issues.isEmpty;
  bool get isEligibleForFavoriteSlot => isValid;
}

/// Validates one waveform's intrinsic content and identity shape.
///
/// This class deliberately has no collection or slot knowledge. Callers must
/// use [WaveformCollectionValidator] and the favorite-slot services for those
/// separate concerns.
class WaveformContentValidator {
  const WaveformContentValidator();

  WaveformContentValidationResult validate(
    WaveformContentValidationRequest request,
  ) {
    final waveform = request.candidate;
    final issues = <WaveformContentValidationIssue>[];
    void issue(WaveformContentValidationIssueKind kind, {int? keyframeIndex}) {
      issues.add(
        WaveformContentValidationIssue(
          kind: kind,
          keyframeIndex: keyframeIndex,
        ),
      );
    }

    final normalizedName = waveform.name.trim();
    if (normalizedName.isEmpty) {
      issue(WaveformContentValidationIssueKind.nameBlank);
    }
    if (request.context != WaveformContentValidationContext.draftCreate &&
        request.context !=
            WaveformContentValidationContext.authorityCandidate &&
        waveform.waveformKey.trim().isEmpty) {
      issue(WaveformContentValidationIssueKind.waveformKeyBlank);
    }
    if (request.expectedKind != null &&
        waveform.effectiveKind != request.expectedKind) {
      issue(WaveformContentValidationIssueKind.kindMismatch);
    }
    if (waveform.durationMs <= 0) {
      issue(WaveformContentValidationIssueKind.durationInvalid);
    }
    if (waveform.signalIntervalMs <= 0) {
      issue(WaveformContentValidationIssueKind.signalIntervalInvalid);
    }
    if (waveform.signalDelayMs < 0) {
      issue(WaveformContentValidationIssueKind.signalDelayInvalid);
    }
    if (waveform.keyframes.isEmpty) {
      issue(WaveformContentValidationIssueKind.keyframesEmpty);
    }

    var previousTimeMs = -1;
    for (var index = 0; index < waveform.keyframes.length; index++) {
      final keyframe = waveform.keyframes[index];
      if (index == 0 &&
          request.context !=
              WaveformContentValidationContext.authorityCandidate &&
          keyframe.timeMs != 0) {
        issue(
          WaveformContentValidationIssueKind.keyframeFirstTimeNotZero,
          keyframeIndex: index,
        );
      }
      if (index > 0 && keyframe.timeMs <= previousTimeMs) {
        issue(
          WaveformContentValidationIssueKind.keyframeTimeNotStrictlyIncreasing,
          keyframeIndex: index,
        );
      }
      if (keyframe.timeMs < 0 || keyframe.timeMs > waveform.durationMs) {
        issue(
          WaveformContentValidationIssueKind.keyframeTimeOutOfRange,
          keyframeIndex: index,
        );
      }
      if (keyframe.value < 0 || keyframe.value > 100) {
        issue(
          WaveformContentValidationIssueKind.keyframeValueOutOfRange,
          keyframeIndex: index,
        );
      }
      previousTimeMs = keyframe.timeMs;
    }

    final kindToValidate = request.expectedKind ?? waveform.effectiveKind;
    switch (kindToValidate) {
      case WaveformKind.custom:
        if (waveform.officialKey != null) {
          issue(WaveformContentValidationIssueKind.customOfficialKeyPresent);
        }
        if (waveform.isBuiltIn) {
          issue(WaveformContentValidationIssueKind.customBuiltInFlagTrue);
        }
      case WaveformKind.official:
        if (waveform.officialKey?.trim().isEmpty ?? true) {
          issue(WaveformContentValidationIssueKind.officialKeyBlank);
        }
        if (!waveform.isBuiltIn) {
          issue(WaveformContentValidationIssueKind.officialBuiltInFlagFalse);
        }
    }

    return WaveformContentValidationResult(
      issues: issues,
      normalizedName: normalizedName,
    );
  }
}
