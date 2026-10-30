import '../../../core/database/app_database.dart' as db;
import '../../../core/database/daos/user_dao.dart';
import '../../../core/devices/models/omao_product_id.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/storage/user_database_write_coordinator.dart';
import '../domain/models/device_product_history.dart';
import '../domain/repositories/device_product_history_repository.dart';

class DeviceProductHistoryRepositoryImpl
    implements DeviceProductHistoryRepository {
  DeviceProductHistoryRepositoryImpl(
    this._userDao, {
    UserDatabaseWriteCoordinator? writeCoordinator,
  }) : _writeCoordinator = writeCoordinator;

  final UserDao _userDao;
  final UserDatabaseWriteCoordinator? _writeCoordinator;

  Future<T> _runWrite<T>(String operation, Future<T> Function() action) =>
      _writeCoordinator?.run(operation, action) ?? action();

  @override
  Future<List<DeviceProductHistory>> getConnectedProductHistories() async {
    final rows = await _userDao.getAllControllerProductHistories();
    return rows
        .map(_toDomainIfValid)
        .whereType<DeviceProductHistory>()
        .toList(growable: false);
  }

  @override
  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  }) => _runWrite(
    'device.product-history.record',
    () => _userDao.upsertControllerProductHistory(
      productCode: product.storageCode,
      connectedAt: connectedAt,
      lastDeviceId: _normalizeOptionalMetadata(deviceId),
      lastDeviceName: _normalizeOptionalMetadata(deviceName),
    ),
  );

  String? _normalizeOptionalMetadata(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  DeviceProductHistory? _toDomainIfValid(db.ControllerProductHistory row) {
    final product = OmaoProductId.tryParseStorageCode(row.productCode);
    if (product == null) {
      AppLogger().warning(
        'Ignoring device product history with unknown code: '
        '${row.productCode}',
      );
      return null;
    }
    return DeviceProductHistory(
      product: product,
      firstConnectedAt: row.firstConnectedAt,
      lastConnectedAt: row.lastConnectedAt,
      lastDeviceId: row.lastDeviceId,
      lastDeviceName: row.lastDeviceName,
    );
  }
}
