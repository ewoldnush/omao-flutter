import '../../../core/database/app_database.dart';
import '../../../core/database/daos/controller_dao.dart';
import '../../../core/devices/models/configuration_scope.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../domain/services/scoped_official_catalog_source.dart';

/// Scope-keyed metadata committed atomically with the catalog application.
class ScopedOfficialCatalogIdentityStore {
  const ScopedOfficialCatalogIdentityStore(
    this._dao, {
    UserDatabaseWriteCoordinator? writeCoordinator,
  }) : _writeCoordinator = writeCoordinator;

  final ControllerDao _dao;
  final UserDatabaseWriteCoordinator? _writeCoordinator;

  Future<ScopedOfficialCatalogState?> read(ConfigurationScope scope) =>
      _dao.getScopedOfficialCatalogState(scope);

  Future<void> applyAndSave({
    required ScopedOfficialCatalogSnapshot snapshot,
    required String source,
    required Future<void> Function() applyCatalog,
  }) {
    final normalizedSource = source.trim();
    if (normalizedSource.isEmpty ||
        snapshot.revision <= 0 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(snapshot.contentHash)) {
      throw ArgumentError('Invalid scoped catalog identity');
    }
    Future<void> write() => _dao.runInTransaction(() async {
      await applyCatalog();
      await _dao.upsertScopedOfficialCatalogState(
        ScopedOfficialCatalogStatesCompanion.insert(
          configurationScope: snapshot.scope.storageCode,
          source: normalizedSource,
          catalogRevision: snapshot.revision,
          catalogHash: snapshot.contentHash,
          hashScheme: 'scoped-v1',
        ),
      );
    });
    return _writeCoordinator?.run(
          'controller.scoped-catalog.identity',
          write,
        ) ??
        write();
  }
}
