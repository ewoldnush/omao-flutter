import '../models/waveform.dart';

enum OfficialCatalogSnapshotIssueKind {
  emptyCatalog,
  missingChannel,
  officialKeyBlank,
  officialKeyDuplicate,
  officialKeyChannelMismatch,
  officialKeyWaveformKeyMismatch,
  nameBlank,
  kindNotOfficial,
  builtInFlagFalse,
  contentRevisionMissing,
  contentRevisionInvalid,
  durationInvalid,
  signalIntervalInvalid,
  signalDelayInvalid,
  keyframesEmpty,
  duplicateKeyframeTime,
  keyframeTimeOutOfRange,
  keyframeValueOutOfRange,
}

class OfficialCatalogSnapshotIssue {
  const OfficialCatalogSnapshotIssue({
    required this.kind,
    this.waveformIndex,
    this.officialKey,
    this.channel,
  });

  final OfficialCatalogSnapshotIssueKind kind;
  final int? waveformIndex;
  final String? officialKey;
  final WaveformChannel? channel;
}

/// A validated immutable Authority candidate, ready to be indexed by key.
class OfficialCatalogSnapshot {
  OfficialCatalogSnapshot._(Iterable<Waveform> waveforms)
    : waveforms = List.unmodifiable(waveforms),
      authorityByKey = Map.unmodifiable({
        for (final waveform in waveforms)
          waveform.officialKey!.trim(): waveform,
      });

  final List<Waveform> waveforms;
  final Map<String, Waveform> authorityByKey;
}

sealed class OfficialCatalogSnapshotValidationResult {
  const OfficialCatalogSnapshotValidationResult();
}

class ValidOfficialCatalogSnapshot
    extends OfficialCatalogSnapshotValidationResult {
  const ValidOfficialCatalogSnapshot(this.snapshot);

  final OfficialCatalogSnapshot snapshot;
}

class InvalidOfficialCatalogSnapshot
    extends OfficialCatalogSnapshotValidationResult {
  InvalidOfficialCatalogSnapshot(Iterable<OfficialCatalogSnapshotIssue> issues)
    : issues = List.unmodifiable(issues);

  final List<OfficialCatalogSnapshotIssue> issues;
}

/// Validates a candidate Authority snapshot without reading local storage.
class OfficialCatalogSnapshotValidator {
  const OfficialCatalogSnapshotValidator();

  OfficialCatalogSnapshotValidationResult validate(
    Iterable<Waveform> candidate,
  ) {
    final waveforms = List<Waveform>.unmodifiable(candidate);
    final issues = <OfficialCatalogSnapshotIssue>[];
    if (waveforms.isEmpty) {
      return InvalidOfficialCatalogSnapshot([
        const OfficialCatalogSnapshotIssue(
          kind: OfficialCatalogSnapshotIssueKind.emptyCatalog,
        ),
      ]);
    }

    final officialKeys = <String>{};
    final channels = <WaveformChannel>{};
    for (var index = 0; index < waveforms.length; index++) {
      final waveform = waveforms[index];
      channels.add(waveform.channel);
      final officialKey = waveform.officialKey?.trim();
      final waveformKey = waveform.waveformKey.trim();
      void issue(OfficialCatalogSnapshotIssueKind kind) => issues.add(
        OfficialCatalogSnapshotIssue(
          kind: kind,
          waveformIndex: index,
          officialKey: officialKey,
        ),
      );

      if (officialKey == null || officialKey.isEmpty) {
        issue(OfficialCatalogSnapshotIssueKind.officialKeyBlank);
      } else {
        if (!officialKeys.add(officialKey)) {
          issue(OfficialCatalogSnapshotIssueKind.officialKeyDuplicate);
        }
        final expectedPrefix = 'official.${waveform.channel.name}.';
        if (!officialKey.startsWith(expectedPrefix) ||
            officialKey.length == expectedPrefix.length) {
          issue(OfficialCatalogSnapshotIssueKind.officialKeyChannelMismatch);
        }
      }
      if (officialKey != null &&
          officialKey.isNotEmpty &&
          waveformKey.isNotEmpty &&
          officialKey != waveformKey) {
        issue(OfficialCatalogSnapshotIssueKind.officialKeyWaveformKeyMismatch);
      }
      if (waveform.name.trim().isEmpty) {
        issue(OfficialCatalogSnapshotIssueKind.nameBlank);
      }
      if (waveform.effectiveKind != WaveformKind.official) {
        issue(OfficialCatalogSnapshotIssueKind.kindNotOfficial);
      }
      if (!waveform.isBuiltIn) {
        issue(OfficialCatalogSnapshotIssueKind.builtInFlagFalse);
      }
      if (waveform.contentRevision == null) {
        issue(OfficialCatalogSnapshotIssueKind.contentRevisionMissing);
      } else if (waveform.contentRevision! <= 0) {
        issue(OfficialCatalogSnapshotIssueKind.contentRevisionInvalid);
      }
      if (waveform.durationMs <= 0) {
        issue(OfficialCatalogSnapshotIssueKind.durationInvalid);
      }
      if (waveform.signalIntervalMs <= 0) {
        issue(OfficialCatalogSnapshotIssueKind.signalIntervalInvalid);
      }
      if (waveform.signalDelayMs < 0) {
        issue(OfficialCatalogSnapshotIssueKind.signalDelayInvalid);
      }
      if (waveform.keyframes.isEmpty) {
        issue(OfficialCatalogSnapshotIssueKind.keyframesEmpty);
      }
      final keyframeTimes = <int>{};
      for (final keyframe in waveform.keyframes) {
        if (!keyframeTimes.add(keyframe.timeMs)) {
          issue(OfficialCatalogSnapshotIssueKind.duplicateKeyframeTime);
        }
        if (keyframe.timeMs < 0 || keyframe.timeMs > waveform.durationMs) {
          issue(OfficialCatalogSnapshotIssueKind.keyframeTimeOutOfRange);
        }
        if (keyframe.value < 0 || keyframe.value > 100) {
          issue(OfficialCatalogSnapshotIssueKind.keyframeValueOutOfRange);
        }
      }
    }
    for (final channel in WaveformChannel.values) {
      if (!channels.contains(channel)) {
        issues.add(
          OfficialCatalogSnapshotIssue(
            kind: OfficialCatalogSnapshotIssueKind.missingChannel,
            channel: channel,
          ),
        );
      }
    }
    return issues.isEmpty
        ? ValidOfficialCatalogSnapshot(
          OfficialCatalogSnapshot._([
            for (final waveform in waveforms)
              waveform.copyWith(
                officialKey: waveform.officialKey!.trim(),
                waveformKey: waveform.officialKey!.trim(),
              ),
          ]),
        )
        : InvalidOfficialCatalogSnapshot(issues);
  }
}
