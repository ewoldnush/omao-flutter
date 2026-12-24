import '../models/import_signal_publication.dart';
import '../services/import_signal_publication_gate.dart';

/// Database-only publication; the caller owns all file and use lifetimes.
abstract interface class ImportSignalPublisher {
  Future<ImportSignalPublicationResult> publish({
    required ImportSignalPublicationGate gate,
    required ImportSignalUseLease use,
    required int entryId,
    required String mediaPath,
    required String signalPath,
  });
}
