import '../models/waveform.dart';
import '../models/official_waveform_change.dart';
import '../models/favorite_slot.dart';
import '../models/favorite_slot_configuration_commit.dart';
import '../models/device_binding.dart';
import '../models/usage_log.dart';
import '../models/waveform_config_snapshot.dart';
import '../../../../core/devices/models/configuration_scope.dart';

abstract class ControllerRepository {
  /// Product ownership of every controller configuration exposed by this
  /// repository instance. A repository is bound to one scope for its entire
  /// lifetime; callers must select the scope before reading or writing.
  ConfigurationScope get configurationScope;

  // --- 波形 CRUD ---
  Future<List<Waveform>> getAllWaveforms();
  Future<List<Waveform>> getWaveformsByChannel(WaveformChannel channel);
  Future<Waveform?> getWaveformById(int id);
  Future<int> saveWaveform(Waveform waveform);
  Future<void> deleteWaveform(int id);
  Future<CustomWaveformConfigurationCommitResult>
  commitCustomWaveformConfiguration(Waveform waveform);
  Future<CustomWaveformConfigurationCommitResult>
  deleteCustomWaveformConfiguration(Waveform waveform);

  Future<void> resetWaveformConfigurationToOfficialDefaults();
  Future<void> applyOfficialCatalogChanges(
    List<OfficialWaveformChange> changes,
  );

  // --- 常用波形配置（每通道 12 槽位）---
  Future<List<FavoriteSlot>> getAllFavoriteSlots();
  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(WaveformChannel channel);
  Future<void> setFavoriteSlot(FavoriteSlot slot);
  Future<void> removeFavoriteSlot({
    required WaveformChannel channel,
    required int page,
    required int index,
  });
  Future<void> reorderFavoriteSlotsOnPage(
    WaveformChannel channel,
    int page,
    List<FavoriteSlot> slots,
  );
  Future<void> replaceFavoriteSlotsForChannel(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  );
  Future<void> replaceFavoriteSlotsForChannels(
    Map<WaveformChannel, List<FavoriteSlot>> slotsByChannel,
  );
  Future<FavoriteSlotConfigurationCommitResult> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  );
  Future<bool> syncChannelConfigFromRemoteResponse(
    WaveformChannel channel,
    Map<String, dynamic> response,
  );
  Future<void> ensureLocalChannelConfig(WaveformChannel channel);
  Future<WaveformConfigSnapshot> getLocalChannelConfigSnapshot(
    WaveformChannel channel,
  );
  Future<WaveformConfigLocalGuard> getLocalChannelConfigGuard(
    WaveformChannel channel,
  );
  Future<WaveformConfigSnapshot?> decodeRemoteChannelConfigSnapshot(
    WaveformChannel channel,
    Map<String, dynamic> response,
  );
  Future<void> recordRemoteChannelCheck({
    required WaveformChannel channel,
    required WaveformConfigSnapshot remoteSnapshot,
    required String localHash,
  });
  Future<void> recordRemoteChannelCheckFailure(
    WaveformChannel channel,
    Object error,
  );

  /// Stores a remote snapshot obtained while local editing is active. Its
  /// final local-vs-remote decision must be deferred until editing ends.
  Future<void> recordDeferredRemoteChannelCheck({
    required WaveformChannel channel,
    required WaveformConfigSnapshot remoteSnapshot,
  });

  /// Discards remote-check data inherited from a previous authenticated
  /// session. Local slots and the local-upload outbox must remain intact.
  Future<void> clearRemoteChannelCheckCache(WaveformChannel channel);
  Future<Map<String, dynamic>> buildLocalChannelConfigSavePayload(
    WaveformChannel channel,
  );
  Future<PendingWaveformConfigUpload> enqueueLatestLocalUpload(
    WaveformChannel channel,
  );
  Future<PendingWaveformConfigUpload?> getPendingLocalUpload(
    WaveformChannel channel,
  );
  Future<void> completePendingLocalUpload(
    WaveformChannel channel, {
    required int revision,
    required String hash,
  });
  Future<WaveformConfigSnapshot?> getPendingRemoteChannelConfig(
    WaveformChannel channel,
  );
  Future<void> clearPendingRemoteChannelConfig(WaveformChannel channel);
  Future<bool> applyPendingRemoteChannelConfig(WaveformConfigSnapshot snapshot);
  Future<WaveformConfigCloudApplyOutcome> applyLatestRemoteChannelConfig({
    required WaveformConfigSnapshot snapshot,
    required WaveformConfigLocalGuard expectedLocal,
  });

  // --- 设备绑定 ---
  @Deprecated('Select a binding by logical device or product explicitly.')
  Future<DeviceBinding?> getActiveDeviceBinding();
  Future<DeviceBinding?> getDeviceBinding(String logicalDeviceId);
  Future<List<DeviceBinding>> getActiveDeviceBindings();
  Future<List<DeviceBinding>> getLegacyDeviceBindings();
  Future<List<DeviceBinding>> getAllDeviceBindings();
  Future<BindingWriteReceipt> saveDeviceBinding(DeviceBinding binding);
  Future<void> deactivateBinding(String logicalDeviceId);
  Future<void> deleteBinding(String logicalDeviceId);
  Future<bool> deleteBindingIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  );
  @Deprecated('Only account-storage teardown may clear all bindings.')
  Future<void> deactivateAllBindings();

  // --- 使用日志 ---
  Future<void> insertUsageLog(UsageLog log);
  Future<List<UsageLog>> getUnsynced();
  Future<void> markSynced(List<int> ids);
  Future<void> deleteUsageLogs(List<int> ids);

  // --- 云同步 ---
  Future<void> syncToCloud();
  Future<void> syncFromCloud();
}
