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

  /// Compatibility read for legacy callers. New code must select a binding by
  /// logical device or product instead of relying on recency.
  Future<DeviceBinding?> getActiveDeviceBinding() =>
      (select(deviceBindings)
          ..where((t) => t.isActive.equals(true))
          ..where((t) => t.identityStatus.equals('resolved'))
          ..orderBy([(t) => OrderingTerm.desc(t.boundAt)])
          ..limit(1))
      .getSingleOrNull();

  Future<DeviceBinding?> getDeviceBinding(String logicalDeviceId) =>
      (select(deviceBindings)
            ..where((t) => t.logicalDeviceId.equals(logicalDeviceId))
            ..where((t) => t.isActive.equals(true)))
          .getSingleOrNull();

  Future<List<DeviceBinding>> getActiveDeviceBindings() {
    final query = select(deviceBindings)
      ..where((t) => t.isActive.equals(true))
      ..orderBy([(t) => OrderingTerm.desc(t.boundAt)]);
    return query.get();
  }

  Future<List<DeviceBinding>> getLegacyDeviceBindings() {
    final query = select(deviceBindings)
      ..where((t) => t.identityStatus.equals('legacy'))
      ..orderBy([(t) => OrderingTerm.desc(t.boundAt)]);
    return query.get();
  }

  Future<List<DeviceBinding>> getAllDeviceBindings() =>
      (select(deviceBindings)
        ..orderBy([(t) => OrderingTerm.desc(t.boundAt)])).get();

  Future<void> saveDeviceBinding(DeviceBindingsCompanion binding) async {
    // This compatibility API still accepts companions created by legacy
    // callers. `insertOnConflictUpdate` must not persist an absent new
    // identity field as null, because the v15 row mapper treats it as
    // non-null. New resolved writes use `upsertResolvedDeviceBinding`.
    await into(deviceBindings).insertOnConflictUpdate(
      binding.copyWith(
        identityStatus:
            binding.identityStatus.present
                ? binding.identityStatus
                : const Value('legacy'),
      ),
    );
  }

  /// Updates the row for [binding.logicalDeviceId], including an inactive row,
  /// or inserts it when no such row exists. The partial unique index installed
  /// in v15 is the database-level guard for this contract.
  Future<void> upsertResolvedDeviceBinding(
    DeviceBindingsCompanion binding,
  ) async {
    final logicalDeviceId = binding.logicalDeviceId.value;
    if (logicalDeviceId == null || logicalDeviceId.isEmpty) {
      throw ArgumentError.value(
        logicalDeviceId,
        'binding.logicalDeviceId',
        'A resolved binding requires a logical device id',
      );
    }
    final existing = await (select(deviceBindings)
          ..where((t) => t.logicalDeviceId.equals(logicalDeviceId)))
        .getSingleOrNull();
    if (existing == null) {
      await into(deviceBindings).insert(binding);
      return;
    }
    await update(deviceBindings).replace(
      binding.copyWith(id: Value(existing.id)),
    );
  }

  Future<void> deactivateBinding(String logicalDeviceId) async {
    await (update(deviceBindings)
          ..where((t) => t.logicalDeviceId.equals(logicalDeviceId)))
        .write(const DeviceBindingsCompanion(isActive: Value(false)));
  }

  Future<void> deleteBinding(String logicalDeviceId) async {
    await (delete(deviceBindings)
          ..where((t) => t.logicalDeviceId.equals(logicalDeviceId)))
        .go();
  }

  Future<bool> deleteBindingIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  ) async {
    final deleted = await (delete(deviceBindings)
          ..where((t) => t.logicalDeviceId.equals(logicalDeviceId))
          ..where((t) => t.writeToken.equals(writeToken)))
        .go();
    return deleted > 0;
  }

  @Deprecated('Only account-storage teardown may clear all bindings.')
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
