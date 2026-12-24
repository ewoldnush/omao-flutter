import 'dart:convert';

import 'import_preparation_artifacts.dart';

/// Per-import save callback. The caller owns the batch artifacts and must
/// retain the use lease until saving, publication and error cleanup finish.
class ImportSignalFileSaver {
  ImportSignalFileSaver({
    required this.artifacts,
    required this.itemId,
    required this.entryId,
  }) {
    if (itemId.trim().isEmpty || entryId <= 0) {
      throw ArgumentError('A valid import item and entry are required');
    }
  }

  final ImportPreparationArtifacts artifacts;
  final String itemId;
  final int entryId;

  /// Returns the actual exclusively-created path. A conflicting fixed name
  /// is preserved and the next bounded suffix is attempted.
  Future<String> saveValidatedJson(String jsonString) => artifacts.writeBytes(
    itemId: itemId,
    parent: artifacts.importsRoot,
    nameForAttempt:
        (attempt) =>
            attempt == 0
                ? 'signal_$entryId.json'
                : 'signal_$entryId($attempt).json',
    bytes: utf8.encode(jsonString),
    // The entry has already been persisted. Unknown or partial files must be
    // retained until the coordinated database/reference checks in step 08.
    allowFailureCleanup: false,
  );
}
