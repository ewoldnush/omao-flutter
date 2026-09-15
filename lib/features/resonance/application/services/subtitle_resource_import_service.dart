import 'package:file_picker/file_picker.dart';

import '../../domain/repositories/resonance_repository.dart';
import 'resource_import_file_storage.dart';
import 'resource_replacement_service.dart';
import 'subtitle_service.dart';

class UnsupportedSubtitleImportFormat implements Exception {
  const UnsupportedSubtitleImportFormat(this.extension);

  final String extension;
}

/// Imports a picked subtitle into an existing audio entry.
///
/// Both the player empty state and the resource import sheet use this service
/// so validation, storage and replacement semantics cannot diverge.
class SubtitleResourceImportService {
  SubtitleResourceImportService({
    required ResonanceRepository repository,
    required SubtitleService subtitleService,
    ResourceImportFileStorage? storage,
  }) : _repository = repository,
       _subtitleService = subtitleService,
       _storage = storage ?? ResourceImportFileStorage();

  final ResonanceRepository _repository;
  final SubtitleService _subtitleService;
  final ResourceImportFileStorage _storage;

  Future<void> importPickedFile({
    required int entryId,
    required String importDirectory,
    required Set<String> allowedExtensions,
    required PlatformFile file,
  }) async {
    final extension =
        file.extension?.toLowerCase() ??
        file.name.split('.').last.toLowerCase();
    if (!allowedExtensions.contains(extension)) {
      throw UnsupportedSubtitleImportFormat(extension);
    }

    final destination = await _storage.copyToEntryDirectory(
      importDirectory: importDirectory,
      entryId: entryId,
      resourceType: 'subtitle',
      file: file,
    );
    await ResourceReplacementService(
      repository: _repository,
      subtitleService: _subtitleService,
    ).replaceSubtitle(entryId: entryId, newPath: destination);
  }
}
