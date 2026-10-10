import '../models/waveform.dart';

/// Identity assigned to one local waveform while reconciling an official
/// catalog. This is a pure classification: it must not read or write storage.
enum OfficialIdentityKind {
  official,
  custom,
  unrecognizedHistoricalOfficial,
  ambiguous,
}

/// The evidence used by [OfficialIdentityClassifier].
enum OfficialIdentityReason {
  officialKeyMatched,
  waveformKeyMatched,
  legacyKeyAliasMatched,
  officialHistoryEvidence,
  explicitCustom,
  insufficientOrConflictingEvidence,
}

/// Pure result consumed later by the catalog diff planner.
class OfficialIdentityClassification {
  const OfficialIdentityClassification({
    required this.waveformId,
    required this.kind,
    required this.reason,
    this.authorityOfficialKey,
  });

  final int waveformId;
  final OfficialIdentityKind kind;
  final OfficialIdentityReason reason;

  /// The exact Authority key this row matched, when [kind] is official.
  final String? authorityOfficialKey;

  bool get hasAuthorityMatch => authorityOfficialKey != null;
}

/// Classifies local waveform identity against an already validated Authority.
///
/// [authorityByKey] must contain only validated, unique official keys.
/// [legacyOfficialKeyAliases] maps a retired persisted key to a current
/// Authority key. Alias targets that are absent from [authorityByKey] are
/// ignored rather than treated as a match.
class OfficialIdentityClassifier {
  const OfficialIdentityClassifier();

  OfficialIdentityClassification classify({
    required Waveform waveform,
    required Map<String, Waveform> authorityByKey,
    Map<String, String> legacyOfficialKeyAliases = const {},
  }) {
    final officialKey = _nonEmpty(waveform.officialKey);
    final waveformKey = _nonEmpty(waveform.waveformKey);

    if (officialKey != null && authorityByKey.containsKey(officialKey)) {
      return _official(
        waveform,
        authorityOfficialKey: officialKey,
        reason: OfficialIdentityReason.officialKeyMatched,
      );
    }
    if (waveformKey != null && authorityByKey.containsKey(waveformKey)) {
      return _official(
        waveform,
        authorityOfficialKey: waveformKey,
        reason: OfficialIdentityReason.waveformKeyMatched,
      );
    }

    for (final persistedKey in [officialKey, waveformKey].nonNulls) {
      final authorityKey = legacyOfficialKeyAliases[persistedKey];
      if (authorityKey != null && authorityByKey.containsKey(authorityKey)) {
        return _official(
          waveform,
          authorityOfficialKey: authorityKey,
          reason: OfficialIdentityReason.legacyKeyAliasMatched,
        );
      }
    }

    if (_hasOfficialHistoryEvidence(waveform, officialKey, waveformKey)) {
      return OfficialIdentityClassification(
        waveformId: waveform.id,
        kind: OfficialIdentityKind.unrecognizedHistoricalOfficial,
        reason: OfficialIdentityReason.officialHistoryEvidence,
      );
    }

    if (waveform.effectiveKind == WaveformKind.custom && officialKey == null) {
      return OfficialIdentityClassification(
        waveformId: waveform.id,
        kind: OfficialIdentityKind.custom,
        reason: OfficialIdentityReason.explicitCustom,
      );
    }

    return OfficialIdentityClassification(
      waveformId: waveform.id,
      kind: OfficialIdentityKind.ambiguous,
      reason: OfficialIdentityReason.insufficientOrConflictingEvidence,
    );
  }

  OfficialIdentityClassification _official(
    Waveform waveform, {
    required String authorityOfficialKey,
    required OfficialIdentityReason reason,
  }) => OfficialIdentityClassification(
    waveformId: waveform.id,
    kind: OfficialIdentityKind.official,
    reason: reason,
    authorityOfficialKey: authorityOfficialKey,
  );

  bool _hasOfficialHistoryEvidence(
    Waveform waveform,
    String? officialKey,
    String? waveformKey,
  ) =>
      waveform.effectiveKind == WaveformKind.official ||
      _isOfficialNamespace(officialKey) ||
      _isOfficialNamespace(waveformKey);

  bool _isOfficialNamespace(String? key) =>
      key?.startsWith('official.') ?? false;

  String? _nonEmpty(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }
}
