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
  TextColumn get deviceName => text()();
  DateTimeColumn get boundAt => dateTime().withDefault(currentDateAndTime)();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
}

class CachedPermissions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get permissionCode => text().unique()();
  BoolColumn get isGranted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();
}
