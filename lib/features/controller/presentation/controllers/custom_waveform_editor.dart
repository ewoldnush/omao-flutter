import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/waveform.dart';
import '../../domain/services/waveform_collection_validator.dart';
import '../../domain/services/waveform_content_validator.dart';

const _pageCount = 4;
const _pointsPerPage = 8;
const _pageDurationMs = 8000;
const _customWaveformLimit = 18;

enum CustomWaveformEditorMode { create, update }

enum CustomWaveformEditorStatus { uninitialized, ready }

/// Immutable input captured when the custom-waveform editing route opens.
class CustomWaveformEditorSeed {
  CustomWaveformEditorSeed({
    required this.initialName,
    required this.channel,
    required Iterable<Waveform> channelWaveforms,
    this.existingWaveform,
  }) : channelWaveforms = List.unmodifiable(channelWaveforms);

  final String initialName;
  final WaveformChannel channel;
  final List<Waveform> channelWaveforms;
  final Waveform? existingWaveform;
}

/// Immutable draft and diagnostics rendered by [NewWaveformScreen].
///
/// The editor deliberately owns no persistence. The route's current save path
/// still uses the legacy repository bridge until custom-waveform mutation is
/// moved behind [WaveformMutationCoordinator].
class CustomWaveformEditorState {
  CustomWaveformEditorState({
    required this.status,
    required this.mode,
    required this.channel,
    required this.name,
    required Iterable<Iterable<int>> pageValues,
    required Iterable<bool> pageEnabled,
    required this.currentPage,
    required this.candidate,
    required this.contentValidation,
    this.collectionValidation,
    required this.isDirty,
    this.isSaving = false,
    this.isDeleting = false,
    this.hasUnmappableExistingKeyframes = false,
    this.hasHistoricalDuplicateDisplayName = false,
  }) : pageValues = List.unmodifiable(
         pageValues.map((page) => List<int>.unmodifiable(page)),
       ),
       pageEnabled = List<bool>.unmodifiable(pageEnabled);

  factory CustomWaveformEditorState.initial() => CustomWaveformEditorState(
    status: CustomWaveformEditorStatus.uninitialized,
    mode: CustomWaveformEditorMode.create,
    channel: WaveformChannel.swing,
    name: '',
    pageValues: List.generate(
      _pageCount,
      (_) => List<int>.filled(_pointsPerPage, 0),
    ),
    pageEnabled: const [true, false, false, false],
    currentPage: 0,
    candidate: null,
    contentValidation: null,
    isDirty: false,
  );

  final CustomWaveformEditorStatus status;
  final CustomWaveformEditorMode mode;
  final WaveformChannel channel;
  final String name;
  final List<List<int>> pageValues;
  final List<bool> pageEnabled;
  final int currentPage;
  final Waveform? candidate;
  final WaveformContentValidationResult? contentValidation;
  final WaveformCollectionValidationResult? collectionValidation;
  final bool isDirty;
  final bool isSaving;
  final bool isDeleting;
  final bool hasUnmappableExistingKeyframes;

  /// A malformed persisted peer cannot enter collection validation, but its
  /// custom display name remains reserved for safe user editing.
  final bool hasHistoricalDuplicateDisplayName;

  bool get canSave =>
      status == CustomWaveformEditorStatus.ready &&
      candidate != null &&
      !hasUnmappableExistingKeyframes &&
      !hasHistoricalDuplicateDisplayName &&
      (contentValidation?.isValid ?? false) &&
      (collectionValidation?.isValid ?? false) &&
      !isSaving &&
      !isDeleting;

  bool get isCurrentPageEnabled => pageEnabled[currentPage];
}

final customWaveformEditorProvider = AutoDisposeNotifierProvider<
  CustomWaveformEditor,
  CustomWaveformEditorState
>(CustomWaveformEditor.new);

/// Route-scoped in-memory editor for a custom waveform.
///
/// It assembles a candidate and calls both waveform validators after every
/// draft command. No method here reads storage, checks playback state, or
/// persists a waveform.
class CustomWaveformEditor
    extends AutoDisposeNotifier<CustomWaveformEditorState> {
  CustomWaveformEditor({
    WaveformContentValidator contentValidator =
        const WaveformContentValidator(),
    WaveformCollectionValidator collectionValidator =
        const WaveformCollectionValidator(),
  }) : _contentValidator = contentValidator,
       _collectionValidator = collectionValidator;

  final WaveformContentValidator _contentValidator;
  final WaveformCollectionValidator _collectionValidator;

  CustomWaveformEditorSeed? _seed;
  _Draft? _baseline;

  @override
  CustomWaveformEditorState build() => CustomWaveformEditorState.initial();

  void initializeNew(CustomWaveformEditorSeed seed) {
    if (seed.existingWaveform != null) {
      throw ArgumentError('initializeNew cannot receive an existing waveform.');
    }
    _initialize(seed, _Draft.empty(seed.initialName));
  }

  void initializeExisting(CustomWaveformEditorSeed seed) {
    final existing = seed.existingWaveform;
    if (existing == null) {
      throw ArgumentError('initializeExisting requires an existing waveform.');
    }
    if (existing.channel != seed.channel ||
        existing.effectiveKind != WaveformKind.custom) {
      throw ArgumentError(
        'Existing waveform must be custom and match channel.',
      );
    }
    _initialize(
      seed,
      _Draft.fromExisting(existing, fallbackName: seed.initialName),
    );
  }

  void updateName(String value) =>
      _update((draft) => draft.copyWith(name: value));

  /// Rechecks name/key relationships after the route's waveform query changes.
  /// The draft itself is intentionally retained.
  void refreshCollection(Iterable<Waveform> channelWaveforms) {
    final seed = _seed;
    if (seed == null) return;
    final refreshed = List<Waveform>.of(channelWaveforms);
    if (_sameWaveformCollection(seed.channelWaveforms, refreshed)) return;
    _seed = CustomWaveformEditorSeed(
      initialName: seed.initialName,
      channel: seed.channel,
      existingWaveform: seed.existingWaveform,
      channelWaveforms: refreshed,
    );
    _publish(_draftFromState());
  }

  void updateValue({
    required int page,
    required int index,
    required int value,
  }) {
    if (!_isPage(page) || index < 0 || index >= _pointsPerPage) return;
    _update((draft) {
      final pages = _copyPages(draft.pageValues);
      pages[page][index] = value.clamp(0, 100);
      return draft.copyWith(pageValues: pages);
    });
  }

  void togglePage(int page) {
    if (!_isPage(page) || page == 0) return;
    _update((draft) {
      final enabled = List<bool>.of(draft.pageEnabled);
      enabled[page] = !enabled[page];
      return draft.copyWith(pageEnabled: enabled);
    });
  }

  void resetPage(int page) {
    if (!_isPage(page) || !state.pageEnabled[page]) return;
    _update((draft) {
      final pages = _copyPages(draft.pageValues);
      pages[page] = List<int>.filled(_pointsPerPage, 0);
      return draft.copyWith(pageValues: pages);
    });
  }

  void switchPage(int page) {
    if (!_isPage(page)) return;
    _publish(_draftFromState(), currentPage: page);
  }

  /// UI compatibility hook while persistence is still performed by the legacy
  /// screen bridge. It prevents duplicate taps without owning the write.
  void setSaving(bool value) => _publish(_draftFromState(), isSaving: value);

  void setDeleting(bool value) =>
      _publish(_draftFromState(), isDeleting: value);

  void _initialize(CustomWaveformEditorSeed seed, _Draft draft) {
    _seed = seed;
    _baseline = draft;
    _publish(draft, isDirty: false);
  }

  void _update(_Draft Function(_Draft draft) update) {
    if (state.status != CustomWaveformEditorStatus.ready) return;
    final draft = update(_draftFromState());
    _publish(draft);
  }

  void _publish(
    _Draft draft, {
    int? currentPage,
    bool? isDirty,
    bool? isSaving,
    bool? isDeleting,
  }) {
    final seed = _seed;
    if (seed == null) return;
    final candidate = _candidateFor(seed, draft);
    final content = _contentValidator.validate(
      WaveformContentValidationRequest(
        candidate: candidate,
        context:
            seed.existingWaveform == null
                ? WaveformContentValidationContext.draftCreate
                : WaveformContentValidationContext.draftUpdate,
        expectedKind: WaveformKind.custom,
      ),
    );
    final collection =
        content.isValid
            ? _collectionValidation(seed, candidate, content)
            : null;
    final unmappable =
        seed.existingWaveform == null
            ? false
            : _hasUnmappableKeyframes(seed.existingWaveform!);
    final historicalDuplicate = seed.channelWaveforms.any(
      (waveform) =>
          candidate.name.trim().isNotEmpty &&
          waveform.id != seed.existingWaveform?.id &&
          waveform.channel == seed.channel &&
          waveform.name.trim() == candidate.name.trim(),
    );
    state = CustomWaveformEditorState(
      status: CustomWaveformEditorStatus.ready,
      mode:
          seed.existingWaveform == null
              ? CustomWaveformEditorMode.create
              : CustomWaveformEditorMode.update,
      channel: seed.channel,
      name: draft.name,
      pageValues: draft.pageValues,
      pageEnabled: draft.pageEnabled,
      currentPage: currentPage ?? state.currentPage,
      candidate: candidate,
      contentValidation: content,
      collectionValidation: collection,
      isDirty: isDirty ?? !_sameDraft(draft, _baseline),
      isSaving: isSaving ?? state.isSaving,
      isDeleting: isDeleting ?? state.isDeleting,
      hasUnmappableExistingKeyframes: unmappable,
      hasHistoricalDuplicateDisplayName: historicalDuplicate,
    );
  }

  WaveformCollectionValidationResult _collectionValidation(
    CustomWaveformEditorSeed seed,
    Waveform candidate,
    WaveformContentValidationResult candidateContent,
  ) {
    final peers = <ValidatedWaveformCandidate>[];
    for (final waveform in seed.channelWaveforms) {
      final validation = _contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          context: WaveformContentValidationContext.persistedAudit,
        ),
      );
      if (validation.isValid) {
        peers.add(
          ValidatedWaveformCandidate(
            waveform: waveform,
            contentValidation: validation,
          ),
        );
      }
    }
    return _collectionValidator.validate(
      WaveformCollectionValidationRequest(
        candidate: ValidatedWaveformCandidate(
          waveform: candidate,
          contentValidation: candidateContent,
        ),
        channelWaveforms: peers,
        operation:
            seed.existingWaveform == null
                ? WaveformCollectionValidationOperation.create
                : WaveformCollectionValidationOperation.update,
        selfId: seed.existingWaveform?.id,
        customLimit: _customWaveformLimit,
      ),
    );
  }

  Waveform _candidateFor(CustomWaveformEditorSeed seed, _Draft draft) {
    final enabledPages = <int>[
      for (var page = 0; page < _pageCount; page++)
        if (draft.pageEnabled[page]) page,
    ];
    final keyframes = <WaveformKeyframe>[];
    for (var pageIndex = 0; pageIndex < enabledPages.length; pageIndex++) {
      final sourcePage = enabledPages[pageIndex];
      for (var point = 0; point < _pointsPerPage; point++) {
        keyframes.add(
          WaveformKeyframe(
            timeMs: pageIndex * _pageDurationMs + point * 1000,
            value: _normalizeValue(draft.pageValues[sourcePage][point]),
          ),
        );
      }
    }
    final existing = seed.existingWaveform;
    return Waveform(
      id: existing?.id ?? 0,
      waveformKey: existing?.waveformKey ?? '',
      name: draft.name.trim(),
      channel: seed.channel,
      durationMs: enabledPages.length * _pageDurationMs,
      signalIntervalMs: existing?.signalIntervalMs ?? 200,
      signalDelayMs: existing?.signalDelayMs ?? 0,
      kind: WaveformKind.custom,
      officialKey: null,
      isBuiltIn: false,
      createdAt: existing?.createdAt,
      updatedAt: existing?.updatedAt,
      keyframes: keyframes,
    );
  }

  _Draft _draftFromState() => _Draft(
    name: state.name,
    pageValues: state.pageValues,
    pageEnabled: state.pageEnabled,
  );

  bool _hasUnmappableKeyframes(Waveform waveform) {
    if (waveform.durationMs <= 0 ||
        waveform.durationMs > _pageCount * _pageDurationMs ||
        waveform.durationMs % _pageDurationMs != 0) {
      return true;
    }
    final times = <int>{};
    for (final keyframe in waveform.keyframes) {
      if (keyframe.timeMs < 0 ||
          keyframe.timeMs >= _pageCount * _pageDurationMs ||
          keyframe.timeMs % 1000 != 0 ||
          keyframe.value < 0 ||
          keyframe.value > 100 ||
          !times.add(keyframe.timeMs)) {
        return true;
      }
    }
    return false;
  }

  bool _isPage(int page) => page >= 0 && page < _pageCount;
}

class _Draft {
  const _Draft({
    required this.name,
    required this.pageValues,
    required this.pageEnabled,
  });

  factory _Draft.empty(String name) => _Draft(
    name: name,
    pageValues: List.generate(
      _pageCount,
      (_) => List<int>.filled(_pointsPerPage, 0),
    ),
    pageEnabled: const [true, false, false, false],
  );

  factory _Draft.fromExisting(
    Waveform waveform, {
    required String fallbackName,
  }) {
    final pages = List.generate(
      _pageCount,
      (_) => List<int>.filled(_pointsPerPage, 0),
    );
    final enabled = [true, false, false, false];
    final enabledCount = (waveform.durationMs / _pageDurationMs).ceil().clamp(
      1,
      _pageCount,
    );
    for (var page = 0; page < enabledCount; page++) {
      enabled[page] = true;
    }
    for (final keyframe in waveform.keyframes) {
      final page = keyframe.timeMs ~/ _pageDurationMs;
      final point = (keyframe.timeMs % _pageDurationMs) ~/ 1000;
      if (page >= 0 &&
          page < _pageCount &&
          point >= 0 &&
          point < _pointsPerPage) {
        pages[page][point] = keyframe.value.clamp(0, 100);
      }
    }
    return _Draft(
      name: waveform.name.isEmpty ? fallbackName : waveform.name,
      pageValues: pages,
      pageEnabled: enabled,
    );
  }

  final String name;
  final List<List<int>> pageValues;
  final List<bool> pageEnabled;

  _Draft copyWith({
    String? name,
    List<List<int>>? pageValues,
    List<bool>? pageEnabled,
  }) => _Draft(
    name: name ?? this.name,
    pageValues: pageValues ?? this.pageValues,
    pageEnabled: pageEnabled ?? this.pageEnabled,
  );
}

List<List<int>> _copyPages(List<List<int>> pages) => [
  for (final page in pages) List<int>.of(page),
];

int _normalizeValue(int rawValue) {
  final value = rawValue.clamp(0, 100);
  if (value <= 7) return 0;
  if (value <= 15) return 15;
  return value;
}

bool _sameDraft(_Draft left, _Draft? right) {
  if (right == null ||
      left.name != right.name ||
      left.pageEnabled.length != right.pageEnabled.length) {
    return false;
  }
  for (var page = 0; page < left.pageEnabled.length; page++) {
    if (left.pageEnabled[page] != right.pageEnabled[page]) {
      return false;
    }
    for (var point = 0; point < left.pageValues[page].length; point++) {
      if (left.pageValues[page][point] != right.pageValues[page][point]) {
        return false;
      }
    }
  }
  return true;
}

bool _sameWaveformCollection(List<Waveform> left, List<Waveform> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
