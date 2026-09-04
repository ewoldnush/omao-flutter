import '../../domain/models/official_waveform_change.dart';
import '../../domain/repositories/controller_repository.dart';

/// Applies already-validated catalog changes from a future official endpoint.
/// Network transport and endpoint shape deliberately stay outside this class.
class OfficialWaveformSyncService {
  const OfficialWaveformSyncService(this._repository);

  final ControllerRepository _repository;

  Future<void> applyChanges(List<OfficialWaveformChange> changes) =>
      _repository.applyOfficialCatalogChanges(changes);
}
