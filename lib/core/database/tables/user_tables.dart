import 'package:drift/drift.dart';

class UserPreferences extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get key => text().unique()();
  TextColumn get value => text()();
}

class DeviceBindings extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Legacy platform device id retained for existing bindings and callers.
  TextColumn get deviceId => text()();

  /// Runtime Registry identity used for scoped BLE actions.
  TextColumn get logicalDeviceId => text().nullable()();

  /// Android MAC / iOS BLE identifier used by the platform connection.
  TextColumn get platformDeviceId => text().nullable()();

  /// Confirmed Device Information serial number (`2A25`) when available.
  TextColumn get serialNumber => text().nullable()();

  /// Confirmed BLE profile. Product identity is resolved in application code.
  TextColumn get profileId => text().nullable()();

  /// Business capability definition confirmed when this binding was written.
  IntColumn get capabilityVersion => integer().nullable()();

  /// `legacy` rows have no reliable logical identity and must not be merged
  /// with a newly connected device automatically.
  TextColumn get identityStatus =>
      text()
          .customConstraint(
            "CHECK (identity_status IN ('resolved', 'legacy'))",
          )
          .withDefault(const Constant('legacy'))();

  /// Token of the write that last activated this binding.
  TextColumn get writeToken => text().nullable()();
  TextColumn get deviceName => text()();
  DateTimeColumn get boundAt => dateTime().withDefault(currentDateAndTime)();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
}

/// Products that the current user has successfully connected at least once.
///
/// This is deliberately product-scoped rather than device-scoped: the
/// controller entry only needs to know whether OMAO-ONE and/or OMAO-MIO have
/// been connected before. [DeviceBindings] continues to represent the active
/// local device bindings and may contain one active row per product.
class ControllerProductHistories extends Table {
  TextColumn get productCode =>
      text().customConstraint(
        "CHECK (product_code IN ('omao_one', 'omao_mio'))",
      )();
  DateTimeColumn get firstConnectedAt => dateTime()();
  DateTimeColumn get lastConnectedAt => dateTime()();
  TextColumn get lastDeviceId => text().nullable()();
  TextColumn get lastDeviceName => text().nullable()();

  @override
  String get tableName => 'controller_product_histories';

  @override
  Set<Column> get primaryKey => {productCode};
}

class CachedPermissions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get permissionCode => text().unique()();
  BoolColumn get isGranted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();
}
