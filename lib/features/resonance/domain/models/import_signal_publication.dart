enum ImportSignalPublicationStatus {
  published,
  skipped,
  bindingMismatch,
  notConfirmed,
  outcomeUnknown,
}

class ImportSignalPublicationResult {
  const ImportSignalPublicationResult({
    required this.status,
    this.cause,
    this.stackTrace,
  });

  final ImportSignalPublicationStatus status;
  final Object? cause;
  final StackTrace? stackTrace;
}
