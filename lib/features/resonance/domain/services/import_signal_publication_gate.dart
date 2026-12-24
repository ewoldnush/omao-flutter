/// A use lease covers the input, generated output and publication cleanup.
abstract interface class ImportSignalUseLease {
  String get itemId;
  bool get isReleased;
  void release();
}

abstract interface class ImportQueuedSignalPublication {}

/// The owner performs all gate decisions synchronously in one isolate.
abstract interface class ImportSignalPublicationGate {
  Object get storageIdentity;
  Object get writeCoordinatorIdentity;

  ImportQueuedSignalPublication? tryQueuePublication({
    required ImportSignalUseLease use,
    required int entryId,
    required String mediaPath,
  });

  /// Rechecked inside every queued action, including retries.
  bool canPublish(ImportQueuedSignalPublication publication);

  void finishPublication(
    ImportQueuedSignalPublication publication, {
    required bool outcomeUnknown,
  });
}
