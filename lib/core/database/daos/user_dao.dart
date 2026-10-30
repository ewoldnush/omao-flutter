import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/user_tables.dart';

part 'user_dao.g.dart';

@DriftAccessor(
  tables: [
    UserPreferences,
    DeviceBindings,
    ControllerProductHistories,
    CachedPermissions,
  ],
)
class UserDao extends DatabaseAccessor<AppDatabase> with _$UserDaoMixin {
  UserDao(super.db);

  Future<T> runInTransaction<T>(Future<T> Function() action) =>
      transaction(action);

  // --- 设备绑定 ---

  Future<DeviceBinding?> getActiveDeviceBinding() =>
      (select(deviceBindings)
        ..where((t) => t.isActive.equals(true))).getSingleOrNull();

  Future<List<DeviceBinding>> getAllDeviceBindings() =>
      (select(deviceBindings)
        ..orderBy([(t) => OrderingTerm.desc(t.boundAt)])).get();

  Future<void> saveDeviceBinding(DeviceBindingsCompanion binding) async {
    await into(deviceBindings).insertOnConflictUpdate(binding);
  }

  Future<void> deactivateAllBindings() async {
    await update(
      deviceBindings,
    ).write(const DeviceBindingsCompanion(isActive: Value(false)));
  }

  // --- 控制器产品连接历史 ---

  Future<List<ControllerProductHistory>> getAllControllerProductHistories() =>
      select(controllerProductHistories).get();

  /// Atomically records a successful product connection.
  ///
  /// A conflicting product row keeps its original first-connected timestamp
  /// and only updates its latest successful connection metadata.
  Future<void> upsertControllerProductHistory({
    required String productCode,
    required DateTime connectedAt,
    String? lastDeviceId,
    String? lastDeviceName,
  }) async {
    await customInsert(
      '''
INSERT INTO controller_product_histories (
  product_code,
  first_connected_at,
  last_connected_at,
  last_device_id,
  last_device_name
) VALUES (?, ?, ?, ?, ?)
ON CONFLICT(product_code) DO UPDATE SET
  last_connected_at = excluded.last_connected_at,
  last_device_id = excluded.last_device_id,
  last_device_name = excluded.last_device_name
''',
      variables: [
        Variable.withString(productCode),
        Variable.withDateTime(connectedAt),
        Variable.withDateTime(connectedAt),
        Variable<String>(lastDeviceId),
        Variable<String>(lastDeviceName),
      ],
      updates: {controllerProductHistories},
    );
  }

  // --- 用户偏好 ---

  Future<String?> getPreference(String key) async {
    final row =
        await (select(userPreferences)
          ..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setPreference(String key, String value) async {
    final existing =
        await (select(userPreferences)
          ..where((t) => t.key.equals(key))).getSingleOrNull();
    if (existing == null) {
      await into(
        userPreferences,
      ).insert(UserPreferencesCompanion.insert(key: key, value: value));
      return;
    }
    await (update(userPreferences)..where(
      (t) => t.id.equals(existing.id),
    )).write(UserPreferencesCompanion(value: Value(value)));
  }
}
