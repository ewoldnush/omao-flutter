/// The adapter must prove these identities and observations for the directory.
/// Unknown identity, pool relationship, quota or capacity must be an error.
class ImportVolumeObservation {
  const ImportVolumeObservation({
    required this.volumeKey,
    required this.poolKey,
    required this.availableBytes,
    required this.poolAvailableBytes,
  });

  final String volumeKey;
  final String poolKey;
  final int availableBytes;
  final int poolAvailableBytes;
}

/// Platform boundary for Android/iOS. Implementations must resolve an existing,
/// verified directory and fail closed when capacity or identity is unavailable.
abstract interface class ImportVolumeProbe {
  Future<ImportVolumeObservation> observeDirectory(String directory);
  Future<Map<String, ImportVolumeObservation>> refresh(Set<String> volumeKeys);
}

class ImportInsufficientStorage implements Exception {
  const ImportInsufficientStorage(this.key);
  final String key;
}

class ImportBudgetObservationUnavailable implements Exception {
  const ImportBudgetObservationUnavailable();
}

class ImportBudgetTicketConflict implements Exception {
  const ImportBudgetTicketConflict();
}

class ImportChunkBudgetExceeded implements Exception {
  const ImportChunkBudgetExceeded();
}
