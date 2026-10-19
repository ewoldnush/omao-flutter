import '../models/controller_catalog_initialization_result.dart';

/// Pure UI-policy input derived from a completed initialization result.
///
/// It does not read storage, start a retry, or execute a reset. Presentation
/// code decides how and when to offer the suggested action.
class ControllerCatalogInitializationRecoveryPolicy {
  const ControllerCatalogInitializationRecoveryPolicy();

  ControllerCatalogInitializationRecoveryAction actionFor(
    ControllerCatalogInitializationResult result,
  ) {
    return switch (result) {
      ControllerCatalogInitializationSucceeded() ||
      ControllerCatalogInitializationStale() =>
        ControllerCatalogInitializationRecoveryAction.none,
      ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode.authorityUnavailable,
      ) ||
      ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode.invalidAuthority,
      ) => ControllerCatalogInitializationRecoveryAction.retryOnly,
      ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode
            .configurationRepairFailed,
      ) =>
        ControllerCatalogInitializationRecoveryAction.retryAndReset,
      ControllerCatalogInitializationFailed(
        code: ControllerCatalogInitializationFailureCode
            .dataVersionPublicationFailed,
      ) =>
        ControllerCatalogInitializationRecoveryAction.refreshReadsOnly,
      ControllerCatalogInitializationFailed() =>
        ControllerCatalogInitializationRecoveryAction.storageRecovery,
    };
  }
}

enum ControllerCatalogInitializationRecoveryAction {
  none,
  retryOnly,
  retryAndReset,
  refreshReadsOnly,
  storageRecovery,
}
