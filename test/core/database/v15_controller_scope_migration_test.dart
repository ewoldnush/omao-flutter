import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  test('controller.config.prerelease-v15.assigns-legacy-data-to-one', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-v15-scope-');
    final file = File('${directory.path}/app.db');
    final initial = AppDatabase(NativeDatabase(file));
    await initial.customSelect('SELECT 1').get();
    await initial.customStatement(
      "INSERT INTO waveforms (id, waveform_key, name, channel, kind, is_built_in) VALUES (10, 'custom:test', 'Saved', 'swing', 'custom', 0)",
    );
    await initial.customStatement(
      "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 0, 10)",
    );
    await initial.customStatement(
      "INSERT INTO waveform_config_sync_states (channel, pending_local_upload_snapshot, pending_local_upload_hash) VALUES ('swing', 'pending', 'hash')",
    );
    await initial.customStatement(
      "INSERT INTO official_catalog_state (id, source) VALUES (1, 'bundled')",
    );
    await initial.close();
    final legacy = sqlite3.open(file.path);
    try {
      for (final table in [
        'waveforms',
        'favorite_slots',
        'waveform_config_sync_states',
        'official_catalog_state',
      ]) {
        legacy.execute('ALTER TABLE $table DROP COLUMN configuration_scope');
      }
    } finally {
      legacy.dispose();
    }
    final database = AppDatabase(NativeDatabase(file));
    addTearDown(database.close);
    final waveform = (await database.select(database.waveforms).get()).single;
    final slot = (await database.select(database.favoriteSlots).get()).single;
    final sync = (await database.select(database.waveformConfigSyncStates).get()).single;
    final catalog = (await database.select(database.officialCatalogState).get()).single;
    expect(waveform.configurationScope, 'omao_one');
    expect(waveform.waveformKey, 'custom:test');
    expect(slot.configurationScope, 'omao_one');
    expect(slot.waveformId, waveform.id);
    expect(sync.configurationScope, 'omao_one');
    expect(sync.pendingLocalUploadSnapshot, 'pending');
    expect(sync.pendingLocalUploadHash, 'hash');
    expect(catalog.configurationScope, 'omao_one');
    expect(catalog.source, 'bundled');
  });
}
