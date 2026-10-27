import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/favorite_slot.dart';
import '../../domain/models/favorite_slot_configuration_commit.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/favorite_slot_normalizer.dart';
import '../../domain/services/waveform_content_validator.dart';

/// Immutable input captured when the favorite-slot editing route opens.
class FavoriteSlotConfigurationEditorSeed {
  FavoriteSlotConfigurationEditorSeed({
    required Iterable<Waveform> waveforms,
    required Iterable<FavoriteSlot> favoriteSlots,
    Iterable<WaveformChannel> channels = WaveformChannel.values,
  }) : waveforms = List.unmodifiable(waveforms),
       favoriteSlots = List.unmodifiable(favoriteSlots),
       channels = Set.unmodifiable(channels);

  final List<Waveform> waveforms;
  final List<FavoriteSlot> favoriteSlots;
  final Set<WaveformChannel> channels;
}

enum FavoriteSlotEditorLoadStatus {
  uninitialized,
  initializing,
  ready,
  refreshing,
  failed,
}

/// A rejected page-level edit that did not change the in-memory draft.
class FavoriteSlotConfigurationEditorRejection {
  const FavoriteSlotConfigurationEditorRejection._({
    this.slotPlan,
    this.contentValidation,
  });

  factory FavoriteSlotConfigurationEditorRejection.slotPlan(
    FavoriteSlotPlan plan,
  ) => FavoriteSlotConfigurationEditorRejection._(slotPlan: plan);

  factory FavoriteSlotConfigurationEditorRejection.content(
    WaveformContentValidationResult validation,
  ) =>
      FavoriteSlotConfigurationEditorRejection._(contentValidation: validation);

  final FavoriteSlotPlan? slotPlan;
  final WaveformContentValidationResult? contentValidation;
}

/// Immutable state published to the favorite-slot configuration page.
class FavoriteSlotConfigurationEditorState {
  FavoriteSlotConfigurationEditorState({
    required this.status,
    required Map<WaveformChannel, FavoriteSlotPlan> plansByChannel,
    required Map<WaveformChannel, List<Waveform>> eligibleWaveformsByChannel,
    required Map<int, Waveform> waveformsById,
    required Map<int, WaveformContentValidationResult> diagnosticsByWaveformId,
    required Map<WaveformChannel, Set<int>> unavailableDraftWaveformIds,
    required this.isDirty,
    this.lastRejection,
  }) : plansByChannel = UnmodifiableMapView(Map.of(plansByChannel)),
       eligibleWaveformsByChannel = UnmodifiableMapView({
         for (final entry in eligibleWaveformsByChannel.entries)
           entry.key: List.unmodifiable(entry.value),
       }),
       waveformsById = UnmodifiableMapView(Map.of(waveformsById)),
       diagnosticsByWaveformId = UnmodifiableMapView(
         Map.of(diagnosticsByWaveformId),
       ),
       unavailableDraftWaveformIds = UnmodifiableMapView({
         for (final entry in unavailableDraftWaveformIds.entries)
           entry.key: Set.unmodifiable(entry.value),
       });

  factory FavoriteSlotConfigurationEditorState.initial() =>
      FavoriteSlotConfigurationEditorState(
        status: FavoriteSlotEditorLoadStatus.uninitialized,
        plansByChannel: const {},
        eligibleWaveformsByChannel: const {},
        waveformsById: const {},
        diagnosticsByWaveformId: const {},
        unavailableDraftWaveformIds: const {},
        isDirty: false,
      );

  final FavoriteSlotEditorLoadStatus status;
  final Map<WaveformChannel, FavoriteSlotPlan> plansByChannel;
  final Map<WaveformChannel, List<Waveform>> eligibleWaveformsByChannel;
  final Map<int, Waveform> waveformsById;
  final Map<int, WaveformContentValidationResult> diagnosticsByWaveformId;
  final Map<WaveformChannel, Set<int>> unavailableDraftWaveformIds;
  final bool isDirty;
  final FavoriteSlotConfigurationEditorRejection? lastRejection;

  FavoriteSlotPlan? planFor(WaveformChannel channel) => plansByChannel[channel];
}

final favoriteSlotConfigurationEditorProvider = AutoDisposeNotifierProvider<
  FavoriteSlotConfigurationEditor,
  FavoriteSlotConfigurationEditorState
>(FavoriteSlotConfigurationEditor.new);

/// Route-scoped editor for favorite-slot drafts.
///
/// It only adapts page commands into pure validation/normalization calls. It
/// neither reads nor writes storage and is deliberately not coupled to a
/// Repository or a remote-sync service.
class FavoriteSlotConfigurationEditor
    extends AutoDisposeNotifier<FavoriteSlotConfigurationEditorState> {
  FavoriteSlotConfigurationEditor({
    WaveformContentValidator contentValidator =
        const WaveformContentValidator(),
    FavoriteSlotNormalizer normalizer = const FavoriteSlotNormalizer(),
  }) : _contentValidator = contentValidator,
       _normalizer = normalizer;

  final WaveformContentValidator _contentValidator;
  final FavoriteSlotNormalizer _normalizer;
  Map<WaveformChannel, FavoriteSlotPlan> _baselinePlans = const {};

  @override
  FavoriteSlotConfigurationEditorState build() =>
      FavoriteSlotConfigurationEditorState.initial();

  void initialize(FavoriteSlotConfigurationEditorSeed seed) {
    final candidateData = _candidateData(seed.waveforms);
    final plans = <WaveformChannel, FavoriteSlotPlan>{
      for (final channel in seed.channels)
        channel: _normalizer.plan(
          FavoriteSlotReconciliationRequest(
            channel: channel,
            eligibleWaveforms: _eligibleFor(channel, candidateData.eligible),
            candidateSlots: seed.favoriteSlots.where(
              (slot) => slot.channel == channel,
            ),
            emptyResolution: const FavoriteSlotFailWhenEmpty(),
          ),
        ),
    };
    _baselinePlans = Map.unmodifiable(plans);
    state = _stateFrom(
      status: FavoriteSlotEditorLoadStatus.ready,
      plans: plans,
      candidateData: candidateData,
      isDirty: false,
    );
  }

  /// Revalidates the candidate catalog without overwriting the current draft.
  void refreshCandidates(Iterable<Waveform> waveforms) {
    if (state.status == FavoriteSlotEditorLoadStatus.uninitialized) return;
    final candidateData = _candidateData(waveforms);
    state = _stateFrom(
      status: FavoriteSlotEditorLoadStatus.ready,
      plans: state.plansByChannel,
      candidateData: candidateData,
      isDirty: _isDirty(state.plansByChannel),
    );
  }

  void add({
    required WaveformChannel channel,
    required int waveformId,
    required int page,
  }) {
    _edit(
      channel: channel,
      waveformId: waveformId,
      validatesTarget: true,
      change: FavoriteSlotAddToPage(waveformId: waveformId, page: page),
    );
  }

  void remove({
    required WaveformChannel channel,
    required int page,
    required int index,
  }) {
    _edit(
      channel: channel,
      change: FavoriteSlotRemoveAt(page: page, index: index),
    );
  }

  void replace({
    required WaveformChannel channel,
    required int page,
    required int index,
    required int waveformId,
  }) {
    _edit(
      channel: channel,
      waveformId: waveformId,
      validatesTarget: true,
      change: FavoriteSlotReplaceAt(
        page: page,
        index: index,
        waveformId: waveformId,
      ),
    );
  }

  /// Whether the current draft has an eligible waveform that can be added to
  /// [page]. This is a presentation affordance only; [add] always re-plans
  /// and remains the authoritative edit path.
  bool canAddToPage({required WaveformChannel channel, required int page}) {
    final currentPlan = state.planFor(channel);
    if (state.status != FavoriteSlotEditorLoadStatus.ready ||
        currentPlan == null) {
      return false;
    }
    final configuredIds =
        currentPlan.slots.map((slot) => slot.waveformId).toSet();
    final candidate =
        (state.eligibleWaveformsByChannel[channel] ?? const <Waveform>[])
            .where((waveform) => !configuredIds.contains(waveform.id))
            .firstOrNull;
    if (candidate == null) return false;

    return _normalizer
            .plan(
              FavoriteSlotEditRequest(
                channel: channel,
                eligibleWaveforms: _eligibleFor(
                  channel,
                  state.eligibleWaveformsByChannel,
                ),
                currentSlots: currentPlan.slots,
                change: FavoriteSlotAddToPage(
                  waveformId: candidate.id,
                  page: page,
                ),
              ),
            )
            .outcome ==
        FavoriteSlotPlanOutcome.applied;
  }

  FavoriteSlotConfigurationCommitRequest buildCommitRequest() {
    if (state.status != FavoriteSlotEditorLoadStatus.ready ||
        state.plansByChannel.isEmpty) {
      throw StateError('Favorite-slot editor has not been initialized.');
    }
    if (state.unavailableDraftWaveformIds.values.any(
      (waveformIds) => waveformIds.isNotEmpty,
    )) {
      throw StateError('Favorite-slot draft contains unavailable waveforms.');
    }
    if (state.plansByChannel.values.any(
      (plan) => plan.outcome != FavoriteSlotPlanOutcome.applied,
    )) {
      throw StateError('Favorite-slot draft is not eligible for commit.');
    }
    return FavoriteSlotConfigurationCommitRequest(
      plansByChannel: state.plansByChannel,
    );
  }

  void _edit({
    required WaveformChannel channel,
    required FavoriteSlotEditChange change,
    int? waveformId,
    bool validatesTarget = false,
  }) {
    final currentPlan = state.planFor(channel);
    if (state.status != FavoriteSlotEditorLoadStatus.ready ||
        currentPlan == null) {
      return;
    }

    if (validatesTarget) {
      final waveform = state.waveformsById[waveformId];
      final validation = waveform == null ? null : _validateWaveform(waveform);
      if (validation != null && !validation.isEligibleForFavoriteSlot) {
        _publishRejection(
          FavoriteSlotConfigurationEditorRejection.content(validation),
        );
        return;
      }
    }

    final plan = _normalizer.plan(
      FavoriteSlotEditRequest(
        channel: channel,
        eligibleWaveforms: _eligibleFor(
          channel,
          state.eligibleWaveformsByChannel,
        ),
        currentSlots: currentPlan.slots,
        change: change,
      ),
    );
    if (plan.outcome != FavoriteSlotPlanOutcome.applied) {
      _publishRejection(
        FavoriteSlotConfigurationEditorRejection.slotPlan(plan),
      );
      return;
    }

    final plans = Map<WaveformChannel, FavoriteSlotPlan>.of(
      state.plansByChannel,
    )..[channel] = plan;
    state = _stateFrom(
      status: FavoriteSlotEditorLoadStatus.ready,
      plans: plans,
      candidateData: _CandidateData(
        waveformsById: state.waveformsById,
        eligible: state.eligibleWaveformsByChannel,
        diagnosticsByWaveformId: state.diagnosticsByWaveformId,
      ),
      isDirty: _isDirty(plans),
    );
  }

  void _publishRejection(FavoriteSlotConfigurationEditorRejection rejection) {
    state = FavoriteSlotConfigurationEditorState(
      status: state.status,
      plansByChannel: state.plansByChannel,
      eligibleWaveformsByChannel: state.eligibleWaveformsByChannel,
      waveformsById: state.waveformsById,
      diagnosticsByWaveformId: state.diagnosticsByWaveformId,
      unavailableDraftWaveformIds: state.unavailableDraftWaveformIds,
      isDirty: state.isDirty,
      lastRejection: rejection,
    );
  }

  FavoriteSlotConfigurationEditorState _stateFrom({
    required FavoriteSlotEditorLoadStatus status,
    required Map<WaveformChannel, FavoriteSlotPlan> plans,
    required _CandidateData candidateData,
    required bool isDirty,
  }) => FavoriteSlotConfigurationEditorState(
    status: status,
    plansByChannel: plans,
    eligibleWaveformsByChannel: candidateData.eligible,
    waveformsById: candidateData.waveformsById,
    diagnosticsByWaveformId: candidateData.diagnosticsByWaveformId,
    unavailableDraftWaveformIds: {
      for (final entry in plans.entries)
        entry.key: {
          for (final slot in entry.value.slots)
            if (!candidateData.eligible[entry.key]!.any(
              (waveform) => waveform.id == slot.waveformId,
            ))
              slot.waveformId,
        },
    },
    isDirty: isDirty,
  );

  _CandidateData _candidateData(Iterable<Waveform> waveforms) {
    final waveformsById = <int, Waveform>{};
    final eligible = <WaveformChannel, List<Waveform>>{
      for (final channel in WaveformChannel.values) channel: <Waveform>[],
    };
    final diagnostics = <int, WaveformContentValidationResult>{};
    for (final waveform in waveforms) {
      waveformsById[waveform.id] = waveform;
      final validation = _validateWaveform(waveform);
      if (validation.isEligibleForFavoriteSlot) {
        eligible[waveform.channel]!.add(waveform);
      } else {
        diagnostics[waveform.id] = validation;
      }
    }
    return _CandidateData(
      waveformsById: waveformsById,
      eligible: eligible,
      diagnosticsByWaveformId: diagnostics,
    );
  }

  WaveformContentValidationResult _validateWaveform(Waveform waveform) =>
      _contentValidator.validate(
        WaveformContentValidationRequest(
          candidate: waveform,
          // Official catalog entries use the Authority timing contract, which
          // permits legacy non-zero first keyframes. Custom rows retain the
          // stricter persisted user-data audit shape.
          context:
              waveform.effectiveKind == WaveformKind.official
                  ? WaveformContentValidationContext.authorityCandidate
                  : WaveformContentValidationContext.persistedAudit,
          expectedKind: waveform.effectiveKind,
        ),
      );

  Iterable<FavoriteSlotEligibleWaveform> _eligibleFor(
    WaveformChannel channel,
    Map<WaveformChannel, List<Waveform>> waveforms,
  ) => [
    for (final waveform in waveforms[channel] ?? const <Waveform>[])
      FavoriteSlotEligibleWaveform(
        id: waveform.id,
        waveformKey: waveform.waveformKey,
        channel: waveform.channel,
      ),
  ];

  bool _isDirty(Map<WaveformChannel, FavoriteSlotPlan> plans) {
    if (plans.length != _baselinePlans.length) return true;
    for (final entry in plans.entries) {
      final baseline = _baselinePlans[entry.key];
      if (baseline == null || !_sameSlots(entry.value.slots, baseline.slots)) {
        return true;
      }
    }
    return false;
  }

  bool _sameSlots(List<FavoriteSlot> left, List<FavoriteSlot> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}

class _CandidateData {
  const _CandidateData({
    required this.waveformsById,
    required this.eligible,
    required this.diagnosticsByWaveformId,
  });

  final Map<int, Waveform> waveformsById;
  final Map<WaveformChannel, List<Waveform>> eligible;
  final Map<int, WaveformContentValidationResult> diagnosticsByWaveformId;
}
