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

/// Result of one atomic custom-waveform persistence operation.
class CustomWaveformConfigurationCommitResult {
  CustomWaveformConfigurationCommitResult({
    required this.waveformId,
    required Iterable<WaveformChannel> changedConfigurationChannels,
  }) : changedConfigurationChannels = Set.unmodifiable(
         changedConfigurationChannels,
       );

  final int waveformId;
  final Set<WaveformChannel> changedConfigurationChannels;
}

/// A recoverable business rejection discovered while the Repository is
/// rebuilding a custom-waveform configuration transaction.
enum CustomWaveformConfigurationRejection {
  invalidContent,
  invalidCollection,
  minimumFavoriteSlotUnresolved,
  targetMissingOrChanged,
}

class CustomWaveformConfigurationRejected implements Exception {
  const CustomWaveformConfigurationRejected(this.reason);

  final CustomWaveformConfigurationRejection reason;
}
