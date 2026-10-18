import 'dart:collection';

import 'waveform.dart';
import '../services/favorite_slot_normalizer.dart';

/// Immutable, page-produced favorite-slot plans awaiting final persistence
/// validation inside the Repository transaction.
class FavoriteSlotConfigurationCommitRequest {
  FavoriteSlotConfigurationCommitRequest({
    required Map<WaveformChannel, FavoriteSlotPlan> plansByChannel,
  }) : plansByChannel = UnmodifiableMapView(Map.of(plansByChannel));

  final Map<WaveformChannel, FavoriteSlotPlan> plansByChannel;
}

/// Channels whose persisted slot layout and durable upload state changed.
class FavoriteSlotConfigurationCommitResult {
  FavoriteSlotConfigurationCommitResult({
    required Iterable<WaveformChannel> changedChannels,
  }) : changedChannels = Set.unmodifiable(changedChannels);

  final Set<WaveformChannel> changedChannels;
}
