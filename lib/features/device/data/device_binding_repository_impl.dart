import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/daos/user_dao.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../domain/models/device_binding.dart';
import '../domain/repositories/device_binding_repository.dart';
import '../application/facts/device_profile_fact_catalog.dart';

/// Device-owned implementation retaining the old transactional replacement
/// and stale-session compensation semantics.
class DeviceBindingRepositoryImpl implements DeviceBindingRepository {
  DeviceBindingRepositoryImpl(
    this._userDao, {
    UserDatabaseWriteCoordinator? writeCoordinator,
  }) : _writeCoordinator = writeCoordinator;

  final UserDao _userDao;
  final UserDatabaseWriteCoordinator? _writeCoordinator;

  Future<T> _runWrite<T>(String operation, Future<T> Function() action) =>
      _writeCoordinator?.run(operation, action) ?? action();

  @override
  Future<DeviceBinding?> getByLogicalDeviceId(String logicalDeviceId) async {
    final row = await _userDao.getDeviceBinding(logicalDeviceId);
    return row == null ? null : _toDomain(row);
  }

  @override
  Future<List<DeviceBinding>> getActiveBindings() async =>
      (await _userDao.getActiveDeviceBindings()).map(_toDomain).toList();

  @override
  Future<BindingWriteReceipt> saveResolved(
    DeviceBinding binding,
  ) => _runWrite('device.binding.save', () async {
    final logicalDeviceId = binding.logicalDeviceId?.trim();
    final profileId = binding.profileId?.trim();
    if (logicalDeviceId == null || logicalDeviceId.isEmpty) {
      throw ArgumentError.value(
        binding.logicalDeviceId,
        'binding.logicalDeviceId',
        'Resolved bindings require a logical device id',
      );
    }
    if (profileId == null || profileId.isEmpty) {
      throw ArgumentError.value(
        binding.profileId,
        'binding.profileId',
        'Resolved bindings require a confirmed BLE profile id',
      );
    }
    if (binding.capabilityVersion == null || binding.capabilityVersion! < 1) {
      throw ArgumentError.value(
        binding.capabilityVersion,
        'binding.capabilityVersion',
        'Resolved bindings require a positive capability version',
      );
    }
    final receipt = BindingWriteReceipt(
      logicalDeviceId: logicalDeviceId,
      writeToken: const Uuid().v4(),
    );
    await _userDao.runInTransaction(() async {
      const facts = DeviceProfileFactCatalog();
      final product =
          facts.resolveBinding(profileId, binding.capabilityVersion)?.product;
      if (product != null) {
        for (final active in await _userDao.getActiveDeviceBindings()) {
          final activeProfileId = active.profileId;
          final activeLogicalDeviceId = active.logicalDeviceId;
          if (activeLogicalDeviceId == logicalDeviceId ||
              active.identityStatus != 'resolved' ||
              activeProfileId == null ||
              facts
                      .resolveBinding(activeProfileId, active.capabilityVersion)
                      ?.product !=
                  product ||
              activeLogicalDeviceId == null) {
            continue;
          }
          await _userDao.deactivateBinding(activeLogicalDeviceId);
        }
      }
      await _userDao.upsertResolvedDeviceBinding(
        db.DeviceBindingsCompanion.insert(
          deviceId: binding.deviceId,
          logicalDeviceId: Value(logicalDeviceId),
          platformDeviceId: Value(binding.platformDeviceId),
          serialNumber: Value(binding.serialNumber),
          profileId: Value(profileId),
          capabilityVersion: Value(binding.capabilityVersion),
          identityStatus: const Value('resolved'),
          writeToken: Value(receipt.writeToken),
          deviceName: binding.deviceName,
          boundAt: Value(binding.boundAt),
          isActive: const Value(true),
        ),
      );
    });
    return receipt;
  });

  @override
  Future<bool> deleteIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  ) => _runWrite(
    'device.binding.delete-if-write-token-matches',
    () =>
        _userDao.deleteBindingIfWriteTokenMatches(logicalDeviceId, writeToken),
  );

  DeviceBinding _toDomain(dynamic row) => DeviceBinding(
    deviceId: row.deviceId as String,
    logicalDeviceId: row.logicalDeviceId as String?,
    platformDeviceId: row.platformDeviceId as String?,
    serialNumber: row.serialNumber as String?,
    profileId: row.profileId as String?,
    capabilityVersion: row.capabilityVersion as int?,
    deviceName: row.deviceName as String,
    boundAt: row.boundAt as DateTime,
    isActive: row.isActive as bool,
    identityStatus:
        row.identityStatus == 'resolved' &&
                (row.logicalDeviceId as String?)?.trim().isNotEmpty == true &&
                (row.profileId as String?)?.trim().isNotEmpty == true &&
                (row.capabilityVersion as int? ?? 0) >= 1
            ? DeviceBindingIdentityStatus.resolved
            : DeviceBindingIdentityStatus.legacy,
    writeToken: row.writeToken as String?,
  );
}
