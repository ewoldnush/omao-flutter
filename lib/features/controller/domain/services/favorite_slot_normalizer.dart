import '../models/favorite_slot.dart';
import '../models/waveform.dart';
import 'favorite_slot_remap_candidate.dart';
import 'favorite_slot_validator.dart';

export 'favorite_slot_validator.dart' show FavoriteSlotEligibleWaveform;

/// A mutually-exclusive request to modify or reconcile one channel's slots.
sealed class FavoriteSlotRequest {
  FavoriteSlotRequest({
    required this.channel,
    required Iterable<FavoriteSlotEligibleWaveform> eligibleWaveforms,
  }) : eligibleWaveforms = _indexEligibleWaveforms(eligibleWaveforms);

  final WaveformChannel channel;

  /// Waveforms allowed to be referenced after this operation completes.
  final Map<int, FavoriteSlotEligibleWaveform> eligibleWaveforms;
}

/// A user edit. It always preserves at least one valid slot.
class FavoriteSlotEditRequest extends FavoriteSlotRequest {
  FavoriteSlotEditRequest({
    required super.channel,
    required super.eligibleWaveforms,
    required Iterable<FavoriteSlot> currentSlots,
    required this.change,
  }) : currentSlots = List.unmodifiable(currentSlots);

  final List<FavoriteSlot> currentSlots;
  final FavoriteSlotEditChange change;
}

sealed class FavoriteSlotEditChange {
  const FavoriteSlotEditChange();
}

class FavoriteSlotAddToPage extends FavoriteSlotEditChange {
  const FavoriteSlotAddToPage({required this.waveformId, required this.page});

  final int waveformId;
  final int page;
}

class FavoriteSlotRemoveAt extends FavoriteSlotEditChange {
  const FavoriteSlotRemoveAt({required this.page, required this.index});

  final int page;
  final int index;
}

class FavoriteSlotReplaceAt extends FavoriteSlotEditChange {
  const FavoriteSlotReplaceAt({
    required this.page,
    required this.index,
    required this.waveformId,
  });

  final int page;
  final int index;
  final int waveformId;
}

/// A full candidate snapshot from initialization, remote configuration, or a
/// reset. Its empty-channel behavior is explicit and cannot be combined with
/// an edit request.
class FavoriteSlotReconciliationRequest extends FavoriteSlotRequest {
  FavoriteSlotReconciliationRequest({
    required super.channel,
    required super.eligibleWaveforms,
    required Iterable<FavoriteSlot> candidateSlots,
    required this.emptyResolution,
    Iterable<int> invalidatedWaveformIds = const [],
    Iterable<FavoriteSlotRemapCandidate> remapCandidates = const [],
  }) : candidateSlots = List.unmodifiable(candidateSlots),
       invalidatedWaveformIds = Set.unmodifiable(invalidatedWaveformIds),
       remapCandidates = List.unmodifiable(remapCandidates) {
    final remapTargets = <int, String>{};
    for (final candidate in this.remapCandidates) {
      if (candidate.channel != channel) continue;
      final previous = remapTargets[candidate.sourceWaveformId];
      if (previous != null && previous != candidate.targetWaveformKey) {
        throw ArgumentError.value(
          candidate.sourceWaveformId,
          'remapCandidates',
          'A source waveform may have only one target per channel.',
        );
      }
      remapTargets[candidate.sourceWaveformId] = candidate.targetWaveformKey;
    }
  }

  final List<FavoriteSlot> candidateSlots;
  final FavoriteSlotEmptyResolution emptyResolution;
  final Set<int> invalidatedWaveformIds;
  final List<FavoriteSlotRemapCandidate> remapCandidates;
}

sealed class FavoriteSlotEmptyResolution {
  const FavoriteSlotEmptyResolution();
}

/// Restores a channel's default layout when reconciliation leaves it empty.
///
/// IDs are ordered by the already-validated Authority catalog. The normalizer
/// maps at most its capacity into continuous page/index positions.
class FavoriteSlotRestoreAuthorityDefaults extends FavoriteSlotEmptyResolution {
  FavoriteSlotRestoreAuthorityDefaults(Iterable<int> waveformIds)
    : waveformIds = List.unmodifiable(waveformIds);

  final List<int> waveformIds;
}

class FavoriteSlotFailWhenEmpty extends FavoriteSlotEmptyResolution {
  const FavoriteSlotFailWhenEmpty();
}

enum FavoriteSlotPlanOutcome {
  applied,
  lastSlotRemovalRejected,
  editRejected,
  minimumSlotUnresolved,
}

enum FavoriteSlotEditRejection {
  invalidPage,
  pageFull,
  waveformUnavailable,
  waveformAlreadyConfigured,
  slotNotFound,
}

enum FavoriteSlotDiscardReason {
  slotChannelMismatch,
  pageOutOfRange,
  indexOutOfRange,
  waveformMissing,
  waveformChannelMismatch,
  duplicateWaveform,
  waveformInvalidated,
}

/// An input slot omitted from the normalized plan, with its deterministic
/// reason. This is diagnostic data only and is never persisted directly.
class FavoriteSlotDiscardedCandidate {
  const FavoriteSlotDiscardedCandidate({
    required this.slot,
    required this.reason,
  });

  final FavoriteSlot slot;
  final FavoriteSlotDiscardReason reason;
}

/// A pure plan for the common persistence layer to write in its transaction.
class FavoriteSlotPlan {
  FavoriteSlotPlan({
    required this.channel,
    required Iterable<FavoriteSlot> slots,
    required this.outcome,
    this.editRejection,
    this.usedAuthorityDefaults = false,
    Iterable<FavoriteSlotDiscardedCandidate> discardedCandidates = const [],
  }) : slots = List.unmodifiable(slots),
       discardedCandidates = List.unmodifiable(discardedCandidates);

  /// The only channel this plan may replace, including when [slots] is empty.
  final WaveformChannel channel;
  final List<FavoriteSlot> slots;
  final FavoriteSlotPlanOutcome outcome;
  final FavoriteSlotEditRejection? editRejection;
  final bool usedAuthorityDefaults;
  final List<FavoriteSlotDiscardedCandidate> discardedCandidates;
}

/// Applies shared favorite-slot invariants for exactly one channel.
///
/// This class never reads or writes a database and does not mutate its inputs.
class FavoriteSlotNormalizer {
  const FavoriteSlotNormalizer({this.pageCount = 3, this.slotsPerPage = 4})
    : assert(pageCount > 0),
      assert(slotsPerPage > 0);

  final int pageCount;
  final int slotsPerPage;

  FavoriteSlotPlan plan(FavoriteSlotRequest request) => switch (request) {
    FavoriteSlotEditRequest() => _planEdit(request),
    FavoriteSlotReconciliationRequest() => _planReconciliation(request),
  };

  FavoriteSlotPlan _planEdit(FavoriteSlotEditRequest request) {
    final normalizedCurrent = _normalizeSlots(request, request.currentSlots);
    final current = normalizedCurrent.slots;
    final change = request.change;
    if (change is FavoriteSlotAddToPage) {
      if (!_isValidPage(change.page)) {
        return _editRejected(
          request.channel,
          current,
          FavoriteSlotEditRejection.invalidPage,
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      if (!_isEligibleForRequest(request, change.waveformId)) {
        return _editRejected(
          request.channel,
          current,
          FavoriteSlotEditRejection.waveformUnavailable,
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      // Reconciliation may have removed every invalid historical reference.
      // A user-selected, eligible waveform is sufficient to repair that
      // in-memory empty draft; it is never an inferred default. Preserve the
      // page the user selected, just as a normal add does.
      if (current.isEmpty) {
        return _applied(
          request.channel,
          [
            FavoriteSlot(
              channel: request.channel,
              page: change.page,
              index: 0,
              waveformId: change.waveformId,
            ),
          ],
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      if (current.any((slot) => slot.waveformId == change.waveformId)) {
        return _editRejected(
          request.channel,
          current,
          FavoriteSlotEditRejection.waveformAlreadyConfigured,
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      final pageSlots = current.where((slot) => slot.page == change.page);
      if (pageSlots.length >= slotsPerPage) {
        return _editRejected(
          request.channel,
          current,
          FavoriteSlotEditRejection.pageFull,
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      return _applied(
        request.channel,
        _normalizeSlots(request, [
          ...current,
          FavoriteSlot(
            channel: request.channel,
            page: change.page,
            index: pageSlots.length,
            waveformId: change.waveformId,
          ),
        ]).slots,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }

    if (current.isEmpty) {
      return _minimumSlotUnresolved(
        request.channel,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }

    final page = switch (change) {
      FavoriteSlotRemoveAt(:final page) => page,
      FavoriteSlotReplaceAt(:final page) => page,
      _ => throw StateError('Unsupported edit change'),
    };
    final index = switch (change) {
      FavoriteSlotRemoveAt(:final index) => index,
      FavoriteSlotReplaceAt(:final index) => index,
      _ => throw StateError('Unsupported edit change'),
    };
    if (!_isValidPage(page)) {
      return _editRejected(
        request.channel,
        current,
        FavoriteSlotEditRejection.invalidPage,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }
    final target =
        current
            .where((slot) => slot.page == page && slot.index == index)
            .firstOrNull;
    if (target == null) {
      return _editRejected(
        request.channel,
        current,
        FavoriteSlotEditRejection.slotNotFound,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }

    if (change is FavoriteSlotRemoveAt) {
      if (current.length == 1) {
        return FavoriteSlotPlan(
          channel: request.channel,
          slots: current,
          outcome: FavoriteSlotPlanOutcome.lastSlotRemovalRejected,
          discardedCandidates: normalizedCurrent.discardedCandidates,
        );
      }
      return _applied(
        request.channel,
        _normalizeSlots(request, current.where((slot) => slot != target)).slots,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }

    final replacement = change as FavoriteSlotReplaceAt;
    if (!_isEligibleForRequest(request, replacement.waveformId)) {
      return _editRejected(
        request.channel,
        current,
        FavoriteSlotEditRejection.waveformUnavailable,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }
    if (replacement.waveformId != target.waveformId &&
        current.any((slot) => slot.waveformId == replacement.waveformId)) {
      return _editRejected(
        request.channel,
        current,
        FavoriteSlotEditRejection.waveformAlreadyConfigured,
        discardedCandidates: normalizedCurrent.discardedCandidates,
      );
    }
    return _applied(
      request.channel,
      _normalizeSlots(
        request,
        current.map(
          (slot) =>
              slot == target
                  ? FavoriteSlot(
                    channel: request.channel,
                    page: page,
                    index: index,
                    waveformId: replacement.waveformId,
                  )
                  : slot,
        ),
      ).slots,
      discardedCandidates: normalizedCurrent.discardedCandidates,
    );
  }

  FavoriteSlotPlan _planReconciliation(
    FavoriteSlotReconciliationRequest request,
  ) {
    final impacted = _applySlotImpacts(request);
    final normalized = _normalizeSlots(request, impacted.slots);
    final discardedCandidates = [
      ...impacted.discardedCandidates,
      ...normalized.discardedCandidates,
    ];
    if (normalized.slots.isNotEmpty) {
      return _applied(
        request.channel,
        normalized.slots,
        discardedCandidates: discardedCandidates,
      );
    }

    return switch (request.emptyResolution) {
      FavoriteSlotRestoreAuthorityDefaults(:final waveformIds)
          when _areAuthorityDefaultsEligible(request, waveformIds) =>
        _applied(
          request.channel,
          _authorityDefaultSlots(request.channel, waveformIds),
          usedAuthorityDefaults: true,
          discardedCandidates: discardedCandidates,
        ),
      _ => _minimumSlotUnresolved(
        request.channel,
        discardedCandidates: discardedCandidates,
      ),
    };
  }

  _NormalizedSlots _applySlotImpacts(
    FavoriteSlotReconciliationRequest request,
  ) {
    final remaps = <(int, WaveformChannel), FavoriteSlotRemapCandidate>{
      for (final candidate in request.remapCandidates)
        (candidate.sourceWaveformId, candidate.channel): candidate,
    };
    final targetIdByKey = <String, int>{
      for (final waveform in request.eligibleWaveforms.values)
        if (waveform.channel == request.channel)
          waveform.waveformKey: waveform.id,
    };
    final slots = <FavoriteSlot>[];
    final discarded = <FavoriteSlotDiscardedCandidate>[];
    for (final slot in request.candidateSlots) {
      final remap = remaps[(slot.waveformId, slot.channel)];
      if (remap != null) {
        final targetId = targetIdByKey[remap.targetWaveformKey];
        if (targetId != null && remap.channel == slot.channel) {
          slots.add(slot.copyWith(waveformId: targetId));
          continue;
        }
      }
      if (request.invalidatedWaveformIds.contains(slot.waveformId)) {
        discarded.add(
          FavoriteSlotDiscardedCandidate(
            slot: slot,
            reason: FavoriteSlotDiscardReason.waveformInvalidated,
          ),
        );
        continue;
      }
      slots.add(slot);
    }
    return _NormalizedSlots(slots: slots, discardedCandidates: discarded);
  }

  FavoriteSlotPlan _applied(
    WaveformChannel channel,
    Iterable<FavoriteSlot> slots, {
    bool usedAuthorityDefaults = false,
    Iterable<FavoriteSlotDiscardedCandidate> discardedCandidates = const [],
  }) => FavoriteSlotPlan(
    channel: channel,
    slots: slots,
    outcome: FavoriteSlotPlanOutcome.applied,
    usedAuthorityDefaults: usedAuthorityDefaults,
    discardedCandidates: discardedCandidates,
  );

  FavoriteSlotPlan _editRejected(
    WaveformChannel channel,
    Iterable<FavoriteSlot> slots,
    FavoriteSlotEditRejection rejection, {
    Iterable<FavoriteSlotDiscardedCandidate> discardedCandidates = const [],
  }) => FavoriteSlotPlan(
    channel: channel,
    slots: slots,
    outcome: FavoriteSlotPlanOutcome.editRejected,
    editRejection: rejection,
    discardedCandidates: discardedCandidates,
  );

  FavoriteSlotPlan _minimumSlotUnresolved(
    WaveformChannel channel, {
    Iterable<FavoriteSlotDiscardedCandidate> discardedCandidates = const [],
  }) => FavoriteSlotPlan(
    channel: channel,
    slots: const <FavoriteSlot>[],
    outcome: FavoriteSlotPlanOutcome.minimumSlotUnresolved,
    discardedCandidates: discardedCandidates,
  );

  bool _isValidPage(int page) => page >= 0 && page < pageCount;

  bool _isEligibleForRequest(FavoriteSlotRequest request, int waveformId) =>
      request.eligibleWaveforms[waveformId]?.channel == request.channel;

  bool _areAuthorityDefaultsEligible(
    FavoriteSlotRequest request,
    List<int> waveformIds,
  ) {
    if (waveformIds.isEmpty) return false;
    final selected = waveformIds.take(pageCount * slotsPerPage).toList();
    return selected.toSet().length == selected.length &&
        selected.every((id) => _isEligibleForRequest(request, id));
  }

  List<FavoriteSlot> _authorityDefaultSlots(
    WaveformChannel channel,
    List<int> waveformIds,
  ) => [
    for (final (offset, waveformId)
        in waveformIds.take(pageCount * slotsPerPage).indexed)
      FavoriteSlot(
        channel: channel,
        page: offset ~/ slotsPerPage,
        index: offset % slotsPerPage,
        waveformId: waveformId,
      ),
  ];

  _NormalizedSlots _normalizeSlots(
    FavoriteSlotRequest request,
    Iterable<FavoriteSlot> slots,
  ) {
    final ordered =
        slots.toList()..sort((left, right) {
          final page = left.page.compareTo(right.page);
          if (page != 0) return page;
          final index = left.index.compareTo(right.index);
          return index != 0
              ? index
              : left.waveformId.compareTo(right.waveformId);
        });
    final seenWaveformIds = <int>{};
    final retainedByPage = <int, List<FavoriteSlot>>{};
    final discarded = <FavoriteSlotDiscardedCandidate>[];
    for (final slot in ordered) {
      final reason =
          slot.channel != request.channel
              ? FavoriteSlotDiscardReason.slotChannelMismatch
              : !_isValidPage(slot.page)
              ? FavoriteSlotDiscardReason.pageOutOfRange
              : slot.index < 0 || slot.index >= slotsPerPage
              ? FavoriteSlotDiscardReason.indexOutOfRange
              : request.eligibleWaveforms[slot.waveformId] == null
              ? FavoriteSlotDiscardReason.waveformMissing
              : !_isEligibleForRequest(request, slot.waveformId)
              ? FavoriteSlotDiscardReason.waveformChannelMismatch
              : !seenWaveformIds.add(slot.waveformId)
              ? FavoriteSlotDiscardReason.duplicateWaveform
              : null;
      if (reason != null) {
        discarded.add(
          FavoriteSlotDiscardedCandidate(slot: slot, reason: reason),
        );
        continue;
      }
      retainedByPage.putIfAbsent(slot.page, () => []).add(slot);
    }
    return _NormalizedSlots(
      slots: [
        for (var page = 0; page < pageCount; page++)
          for (
            var index = 0;
            index < (retainedByPage[page]?.length ?? 0);
            index++
          )
            FavoriteSlot(
              channel: request.channel,
              page: page,
              index: index,
              waveformId: retainedByPage[page]![index].waveformId,
            ),
      ],
      discardedCandidates: discarded,
    );
  }
}

class _NormalizedSlots {
  _NormalizedSlots({
    required Iterable<FavoriteSlot> slots,
    required Iterable<FavoriteSlotDiscardedCandidate> discardedCandidates,
  }) : slots = List.unmodifiable(slots),
       discardedCandidates = List.unmodifiable(discardedCandidates);

  final List<FavoriteSlot> slots;
  final List<FavoriteSlotDiscardedCandidate> discardedCandidates;
}

Map<int, FavoriteSlotEligibleWaveform> _indexEligibleWaveforms(
  Iterable<FavoriteSlotEligibleWaveform> waveforms,
) {
  final indexed = <int, FavoriteSlotEligibleWaveform>{};
  for (final waveform in waveforms) {
    if (indexed.containsKey(waveform.id)) {
      throw ArgumentError.value(
        waveform.id,
        'eligibleWaveforms',
        'Duplicate id',
      );
    }
    indexed[waveform.id] = waveform;
  }
  return Map.unmodifiable(indexed);
}
