import '../models/waveform.dart';
import 'waveform_collection_validator.dart';
import 'waveform_content_validator.dart';

enum OfficialCatalogSnapshotIssueKind {
  emptyCatalog,
  missingChannel,
  officialKeyBlank,
  officialKeyDuplicate,
  officialKeyChannelMismatch,
  officialKeyWaveformKeyMismatch,
  nameBlank,
  displayNameDuplicate,
  kindNotOfficial,
  builtInFlagFalse,
  contentRevisionMissing,
  contentRevisionInvalid,
  durationInvalid,
  signalIntervalInvalid,
  signalDelayInvalid,
  keyframesEmpty,
  keyframeFirstTimeNotZero,
  duplicateKeyframeTime,
  keyframeTimeNotStrictlyIncreasing,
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

class _ContentValidCatalogRow {
  const _ContentValidCatalogRow({
    required this.index,
    required this.waveform,
    required this.candidate,
  });

  final int index;
  final Waveform waveform;
  final ValidatedWaveformCandidate candidate;
}

/// Validates a candidate Authority snapshot without reading local storage.
///
/// Shared waveform content and collection rules are delegated to the common
/// validators. Authority-only invariants and canonicalization stay here.
class OfficialCatalogSnapshotValidator {
  const OfficialCatalogSnapshotValidator({
    WaveformContentValidator contentValidator =
        const WaveformContentValidator(),
    WaveformCollectionValidator collectionValidator =
        const WaveformCollectionValidator(),
  }) : _contentValidator = contentValidator,
       _collectionValidator = collectionValidator;

  final WaveformContentValidator _contentValidator;
  final WaveformCollectionValidator _collectionValidator;

  OfficialCatalogSnapshotValidationResult validate(
    Iterable<Waveform> candidate, {
    Set<WaveformChannel> requiredChannels = const {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
  }) {
    if (requiredChannels.isEmpty) {
      throw ArgumentError('At least one required channel is needed');
    }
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
    final contentValidRows = <_ContentValidCatalogRow>[];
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
      if (waveform.contentRevision == null) {
        issue(OfficialCatalogSnapshotIssueKind.contentRevisionMissing);
      } else if (waveform.contentRevision! <= 0) {
        issue(OfficialCatalogSnapshotIssueKind.contentRevisionInvalid);
      }

      final content = _contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context: WaveformContentValidationContext.authorityCandidate,
          expectedKind: WaveformKind.official,
        ),
      );
      for (final contentIssue in content.issues) {
        issue(_mapContentIssue(contentIssue, waveform));
      }
      if (content.isValid && officialKey != null && officialKey.isNotEmpty) {
        final canonical = waveform.copyWith(
          officialKey: officialKey,
          waveformKey: officialKey,
        );
        final canonicalContent = _contentValidator.validate(
          WaveformContentValidationRequest(
            candidate: canonical,
            context: WaveformContentValidationContext.authorityCandidate,
            expectedKind: WaveformKind.official,
          ),
        );
        contentValidRows.add(
          _ContentValidCatalogRow(
            index: index,
            waveform: canonical,
            candidate: ValidatedWaveformCandidate(
              waveform: canonical,
              contentValidation: canonicalContent,
            ),
          ),
        );
      }
    }
    for (final channel in requiredChannels) {
      if (!channels.contains(channel)) {
        issues.add(
          OfficialCatalogSnapshotIssue(
            kind: OfficialCatalogSnapshotIssueKind.missingChannel,
            channel: channel,
          ),
        );
      }
    }
    _appendCollectionIssues(contentValidRows, issues);
    return issues.isEmpty
        ? ValidOfficialCatalogSnapshot(
          OfficialCatalogSnapshot._(
            contentValidRows.map((row) => row.waveform),
          ),
        )
        : InvalidOfficialCatalogSnapshot(issues);
  }

  void _appendCollectionIssues(
    List<_ContentValidCatalogRow> rows,
    List<OfficialCatalogSnapshotIssue> issues,
  ) {
    for (final row in rows) {
      final result = _collectionValidator.validate(
        WaveformCollectionValidationRequest(
          candidate: row.candidate,
          channelWaveforms: [
            for (final peer in rows)
              if (peer.index != row.index &&
                  peer.waveform.channel == row.waveform.channel)
                peer.candidate,
          ],
          operation: WaveformCollectionValidationOperation.create,
          namePolicy:
              WaveformCollectionNamePolicy
                  .allWaveformsMustHaveUniqueDisplayName,
        ),
      );
      for (final issue in result.issues) {
        final kind = switch (issue.kind) {
          WaveformCollectionValidationIssueKind.duplicateWaveformKey =>
            OfficialCatalogSnapshotIssueKind.officialKeyDuplicate,
          WaveformCollectionValidationIssueKind.duplicateDisplayName =>
            OfficialCatalogSnapshotIssueKind.displayNameDuplicate,
          WaveformCollectionValidationIssueKind.customLimitExceeded ||
          WaveformCollectionValidationIssueKind.mixedChannelInput => null,
        };
        if (kind != null) {
          issues.add(
            OfficialCatalogSnapshotIssue(
              kind: kind,
              waveformIndex: row.index,
              officialKey: row.waveform.officialKey,
            ),
          );
        }
      }
    }
  }

  OfficialCatalogSnapshotIssueKind _mapContentIssue(
    WaveformContentValidationIssue issue,
    Waveform waveform,
  ) => switch (issue.kind) {
    WaveformContentValidationIssueKind.nameBlank =>
      OfficialCatalogSnapshotIssueKind.nameBlank,
    WaveformContentValidationIssueKind.kindMismatch =>
      OfficialCatalogSnapshotIssueKind.kindNotOfficial,
    WaveformContentValidationIssueKind.durationInvalid =>
      OfficialCatalogSnapshotIssueKind.durationInvalid,
    WaveformContentValidationIssueKind.signalIntervalInvalid =>
      OfficialCatalogSnapshotIssueKind.signalIntervalInvalid,
    WaveformContentValidationIssueKind.signalDelayInvalid =>
      OfficialCatalogSnapshotIssueKind.signalDelayInvalid,
    WaveformContentValidationIssueKind.keyframesEmpty =>
      OfficialCatalogSnapshotIssueKind.keyframesEmpty,
    WaveformContentValidationIssueKind.keyframeFirstTimeNotZero =>
      OfficialCatalogSnapshotIssueKind.keyframeFirstTimeNotZero,
    WaveformContentValidationIssueKind.keyframeTimeNotStrictlyIncreasing =>
      _isDuplicateTime(waveform, issue.keyframeIndex)
          ? OfficialCatalogSnapshotIssueKind.duplicateKeyframeTime
          : OfficialCatalogSnapshotIssueKind.keyframeTimeNotStrictlyIncreasing,
    WaveformContentValidationIssueKind.keyframeTimeOutOfRange =>
      OfficialCatalogSnapshotIssueKind.keyframeTimeOutOfRange,
    WaveformContentValidationIssueKind.keyframeValueOutOfRange =>
      OfficialCatalogSnapshotIssueKind.keyframeValueOutOfRange,
    WaveformContentValidationIssueKind.officialKeyBlank =>
      OfficialCatalogSnapshotIssueKind.officialKeyBlank,
    WaveformContentValidationIssueKind.officialBuiltInFlagFalse =>
      OfficialCatalogSnapshotIssueKind.builtInFlagFalse,
    WaveformContentValidationIssueKind.waveformKeyBlank ||
    WaveformContentValidationIssueKind.customOfficialKeyPresent ||
    WaveformContentValidationIssueKind.customBuiltInFlagTrue =>
      throw StateError(
        'Unexpected Authority content validation issue: ${issue.kind}',
      ),
  };

  bool _isDuplicateTime(Waveform waveform, int? index) {
    if (index == null || index <= 0 || index >= waveform.keyframes.length) {
      return false;
    }
    return waveform.keyframes[index].timeMs ==
        waveform.keyframes[index - 1].timeMs;
  }
}
