import 'package:drift/drift.dart';

class Waveforms extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get configurationScope =>
      text().withDefault(const Constant('omao_one'))();
  TextColumn get waveformKey => text()();
  TextColumn get name => text()();
  TextColumn get channel =>
      text().customConstraint("CHECK (channel IN ('swing', 'vibration'))")();
  IntColumn get durationMs => integer().withDefault(const Constant(8000))();
  IntColumn get signalIntervalMs =>
      integer().withDefault(const Constant(200))();
  IntColumn get signalDelayMs => integer().withDefault(const Constant(0))();
  TextColumn get kind =>
      text()
          .withDefault(const Constant('official'))
          .customConstraint(
            "NOT NULL DEFAULT 'official' CHECK (kind IN ('official', 'custom'))",
          )();
  TextColumn get officialKey => text().nullable()();
  IntColumn get contentRevision => integer().nullable()();
  // Kept temporarily so existing on-device rows can migrate safely.
  BoolColumn get isBuiltIn => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<String> get customConstraints => [
    '''
      CHECK (
        (
          kind = 'official'
          AND waveform_key GLOB 'official.?*'
          AND official_key IS NOT NULL
          AND official_key = waveform_key
          AND content_revision IS NOT NULL
          AND is_built_in = 1
        )
        OR
        (
          kind = 'custom'
          AND waveform_key GLOB 'custom:?*'
          AND official_key IS NULL
          AND content_revision IS NULL
          AND is_built_in = 0
        )
      )
    ''',
  ];

  @override
  List<Set<Column>> get uniqueKeys => [
    {configurationScope, waveformKey},
  ];
}

/// Per-user cached metadata for the official catalog. The catalog itself stays
/// in [Waveforms]; this table only records which verified source is present.
class OfficialCatalogState extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get configurationScope =>
      text().withDefault(const Constant('omao_one'))();
  TextColumn get source => text().nullable()();
  IntColumn get catalogRevision => integer().nullable()();
  TextColumn get catalogHash => text().nullable()();
  DateTimeColumn get lastSuccessfulRefreshAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();

  @override
  String get tableName => 'official_catalog_state';

  @override
  Set<Column> get primaryKey => {configurationScope};

  @override
  List<String> get customConstraints => ['CHECK (id = 1)'];
}

/// Versioned catalog identity per device configuration scope.
class ScopedOfficialCatalogStates extends Table {
  TextColumn get configurationScope => text()();
  TextColumn get source => text()();
  IntColumn get catalogRevision => integer()();
  TextColumn get catalogHash => text()();
  TextColumn get hashScheme => text()();

  @override
  Set<Column> get primaryKey => {configurationScope};
}

class WaveformKeyframes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get waveformId => integer().references(Waveforms, #id)();
  IntColumn get timeMs => integer()();
  IntColumn get value =>
      integer().customConstraint('NOT NULL CHECK (value BETWEEN 0 AND 100)')();

  @override
  List<Set<Column>> get uniqueKeys => [
    {waveformId, timeMs},
  ];
}

class FavoriteSlots extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get configurationScope =>
      text().withDefault(const Constant('omao_one'))();
  TextColumn get channel =>
      text().customConstraint("CHECK (channel IN ('swing', 'vibration'))")();
  IntColumn get page => integer()(); // 0-2
  IntColumn get slotIndex => integer()(); // 0-3
  IntColumn get waveformId =>
      integer().references(Waveforms, #id, onDelete: KeyAction.restrict)();

  @override
  List<Set<Column>> get uniqueKeys => [
    {configurationScope, channel, page, slotIndex},
    {waveformId},
  ];
}

class UsageLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get startTime => dateTime()();
  TextColumn get signalMode => text()();
  TextColumn get waveformId => text()();
  IntColumn get intensityLevel => integer()();
  IntColumn get durationMs => integer()();
  TextColumn get deviceModel => text().nullable()();
  TextColumn get deviceSerial => text().nullable()();
  BoolColumn get isSynced => boolean().withDefault(const Constant(false))();
}

class WaveformConfigSyncStates extends Table {
  TextColumn get configurationScope =>
      text().withDefault(const Constant('omao_one'))();
  TextColumn get channel => text()();
  TextColumn get lastSeenRemoteHash => text().nullable()();
  DateTimeColumn get lastSuccessfulCheckAt => dateTime().nullable()();
  TextColumn get pendingRemoteHash => text().nullable()();
  TextColumn get pendingRemoteSnapshot => text().nullable()();
  DateTimeColumn get pendingRemoteFetchedAt => dateTime().nullable()();
  BoolColumn get pendingNeedsReconciliation =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lastSyncError => text().nullable()();
  IntColumn get localRevision => integer().withDefault(const Constant(0))();
  TextColumn get pendingLocalUploadSnapshot => text().nullable()();
  TextColumn get pendingLocalUploadHash => text().nullable()();
  IntColumn get pendingLocalUploadRevision => integer().nullable()();

  @override
  Set<Column> get primaryKey => {configurationScope, channel};
}
