import '../../../../core/database/app_database.dart' hide FavoriteSlot;
import '../../../../core/database/daos/controller_dao.dart';
import '../../domain/services/favorite_slot_normalizer.dart';

/// Persists already-normalized favorite-slot plans in a caller-owned
/// transaction.
///
/// This component deliberately does not read waveforms or invoke
/// [FavoriteSlotNormalizer]. Cross-table sequencing, including writing slots
/// before deleting referenced waveforms, belongs to the caller.
class FavoriteSlotPlanApplier {
  const FavoriteSlotPlanApplier(this._dao);

  final ControllerDao _dao;

  Future<void> applyInTransaction(FavoriteSlotPlan plan) =>
      applyAllInTransaction([plan]);

  /// Validates the entire batch before replacing any channel.
  Future<void> applyAllInTransaction(Iterable<FavoriteSlotPlan> plans) async {
    final snapshot = List<FavoriteSlotPlan>.unmodifiable(plans);
    _validate(snapshot);
    for (final plan in snapshot) {
      await _dao
          .replaceFavoriteSlotsForChannelInTransaction(plan.channel.name, [
            for (final slot in plan.slots)
              FavoriteSlotsCompanion.insert(
                channel: plan.channel.name,
                page: slot.page,
                slotIndex: slot.index,
                waveformId: slot.waveformId,
              ),
          ]);
    }
  }

  void _validate(List<FavoriteSlotPlan> plans) {
    final channels = <String>{};
    for (final plan in plans) {
      if (plan.outcome != FavoriteSlotPlanOutcome.applied) {
        throw StateError('Only an applied favorite-slot plan may be persisted');
      }
      if (!channels.add(plan.channel.name)) {
        throw ArgumentError.value(
          plan.channel,
          'plans',
          'Only one plan may target each channel',
        );
      }
      if (plan.slots.any((slot) => slot.channel != plan.channel)) {
        throw ArgumentError.value(
          plan.channel,
          'plans',
          'A plan may only contain slots from its own channel',
        );
      }
    }
  }
}
