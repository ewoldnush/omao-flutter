import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/database/app_database.dart'
    hide Waveform, WaveformKeyframe, DeviceBinding, FavoriteSlot, UsageLog;
import '../../../core/database/daos/controller_dao.dart';
import '../../../core/database/daos/user_dao.dart';
import '../domain/models/device_binding.dart';
import '../domain/models/favorite_slot.dart';
import '../domain/models/usage_log.dart';
import '../domain/models/waveform.dart';
import '../domain/services/waveform_strength_policy.dart';
import 'controller_debug_waveform_presets.dart';
import 'controller_waveform_config_codec.dart';
import '../domain/repositories/controller_repository.dart';

class ControllerRepositoryImpl implements ControllerRepository {
  final ControllerDao _dao;
  final UserDao _userDao;
  Future<void>? _ensureDebugDataFuture;

  ControllerRepositoryImpl(this._dao, this._userDao);

  FavoriteSlot _mapFavoriteSlot(db.FavoriteSlot row) {
    return FavoriteSlot(
      channel: WaveformChannel.values.byName(row.channel),
      page: row.page,
      index: row.slotIndex,
      waveformId: row.waveformId,
    );
  }

  // --- 波形 CRUD ---

  @override
  Future<List<Waveform>> getAllWaveforms() async {
    await _ensureLocalDebugWaveformData();
    final rows = await _dao.getAllWaveforms();
    return rows.map(_toWaveformDomain).toList();
  }

  @override
  Future<List<Waveform>> getWaveformsByChannel(WaveformChannel channel) async {
    await _ensureLocalDebugWaveformData();
    final rows = await _dao.getWaveformsByChannel(channel.name);
    return rows.map(_toWaveformDomain).toList();
  }

  @override
  Future<Waveform?> getWaveformById(int id) async {
    await _ensureLocalDebugWaveformData();
    final row = await _dao.getWaveformById(id);
    return row != null ? _toWaveformDomain(row) : null;
  }

  @override
  Future<int> saveWaveform(Waveform waveform) async {
    final normalizedKeyframes = _normalizeKeyframes(waveform.keyframes);

    if (waveform.id == 0) {
      final waveformId = await _dao.insertWaveform(
        WaveformsCompanion.insert(
          name: waveform.name,
          channel: waveform.channel.name,
          durationMs: Value(waveform.durationMs),
          signalIntervalMs: Value(waveform.signalIntervalMs),
          signalDelayMs: Value(waveform.signalDelayMs),
          isBuiltIn: Value(waveform.isBuiltIn),
        ),
      );
      if (normalizedKeyframes.isNotEmpty) {
        await _dao.insertKeyframes(
          normalizedKeyframes
              .map(
                (kf) => WaveformKeyframesCompanion.insert(
                  waveformId: waveformId,
                  timeMs: kf.timeMs,
                  value: kf.value,
                ),
              )
              .toList(),
        );
      }
      return waveformId;
    }

    await _dao.updateWaveform(
      WaveformsCompanion(
        id: Value(waveform.id),
        name: Value(waveform.name),
        channel: Value(waveform.channel.name),
        durationMs: Value(waveform.durationMs),
        signalIntervalMs: Value(waveform.signalIntervalMs),
        signalDelayMs: Value(waveform.signalDelayMs),
        isBuiltIn: Value(waveform.isBuiltIn),
      ),
    );

    await _dao.deleteKeyframesForWaveform(waveform.id);
    if (normalizedKeyframes.isNotEmpty) {
      await _dao.insertKeyframes(
        normalizedKeyframes
            .map(
              (kf) => WaveformKeyframesCompanion.insert(
                waveformId: waveform.id,
                timeMs: kf.timeMs,
                value: kf.value,
              ),
            )
            .toList(),
      );
    }
    return waveform.id;
  }

  @override
  Future<void> deleteWaveform(int id) async {
    await _dao.deleteFavoriteSlotsForWaveform(id);
    await _dao.deleteWaveform(id);
  }

  // --- 常用波形配置 ---

  @override
  Future<List<FavoriteSlot>> getAllFavoriteSlots() async {
    await _ensureLocalDebugWaveformData();
    // final rows = await _dao.getAllFavoriteSlots();
    // return rows
    //     .map(
    //       (r) => FavoriteSlot(
    //         channel: r.channel,
    //         page: r.page,
    //         index: r.slotIndex,
    //         waveformId: r.waveformId,
    //       ),
    //     )
    //     .toList();
    final rows = await _dao.getAllFavoriteSlots();
    return rows.map(_mapFavoriteSlot).toList();
  }

  @override
  Future<List<FavoriteSlot>> getFavoriteSlotsByChannel(
    WaveformChannel channel,
  ) async {
    await _ensureLocalDebugWaveformData();
    // final rows = await _dao.getFavoriteSlotsByChannel(channel.name);
    // return rows
    //     .map(
    //       (r) => FavoriteSlot(
    //         channel: r.channel,
    //         page: r.page,
    //         index: r.slotIndex,
    //         waveformId: r.waveformId,
    //       ),
    //     )
    //     .toList();
    final rows = await _dao.getFavoriteSlotsByChannel(channel.name);
    return rows.map(_mapFavoriteSlot).toList();
  }

  @override
  Future<void> setFavoriteSlot(FavoriteSlot slot) => _dao.upsertFavoriteSlot(
    FavoriteSlotsCompanion.insert(
      channel: slot.channel.name,
      page: slot.page,
      slotIndex: slot.index,
      waveformId: slot.waveformId,
    ),
  );

  @override
  Future<void> removeFavoriteSlot({
    required WaveformChannel channel,
    required int page,
    required int index,
  }) async {
    await _dao.deleteFavoriteSlot(channel.name, page, index);

    final remaining = await _dao.getFavoriteSlotsByChannel(channel.name);
    final pageSlots =
        remaining.where((s) => s.page == page).toList()
          ..sort((a, b) => a.slotIndex.compareTo(b.slotIndex));

    final reindexed = <FavoriteSlotsCompanion>[];
    for (var i = 0; i < pageSlots.length; i++) {
      reindexed.add(
        FavoriteSlotsCompanion.insert(
          channel: channel.name,
          page: page,
          slotIndex: i,
          waveformId: pageSlots[i].waveformId,
        ),
      );
    }
    await _dao.updateSlotsOnPage(channel.name, page, reindexed);
  }

  @override
  Future<void> reorderFavoriteSlotsOnPage(
    WaveformChannel channel,
    int page,
    List<FavoriteSlot> slots,
  ) => _dao.updateSlotsOnPage(
    channel.name,
    page,
    slots
        .map(
          (s) => FavoriteSlotsCompanion.insert(
            channel: channel.name,
            page: page,
            slotIndex: s.index,
            waveformId: s.waveformId,
          ),
        )
        .toList(),
  );

  @override
  Future<void> replaceFavoriteSlotsForChannel(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
  ) => _dao.replaceFavoriteSlotsForChannel(
    channel.name,
    slots
        .map(
          (slot) => FavoriteSlotsCompanion.insert(
            channel: channel.name,
            page: slot.page,
            slotIndex: slot.index,
            waveformId: slot.waveformId,
          ),
        )
        .toList(),
  );

  @override
  Future<bool> syncChannelConfigFromRemoteResponse(
    WaveformChannel channel,
    Map<String, dynamic> response,
  ) async {
    final decodedSlots = ControllerWaveformConfigCodec.decodeRemoteSlots(
      channel: channel,
      response: response,
    );
    if (decodedSlots == null) {
      return false;
    }

    final existingWaveforms =
        (await _dao.getWaveformsByChannel(
          channel.name,
        )).map(_toWaveformDomain).toList();
    final existingByName = <String, Waveform>{
      for (final waveform in existingWaveforms) waveform.name.trim(): waveform,
    };

    final favoriteSlots = <FavoriteSlot>[];
    for (final decodedSlot in decodedSlots) {
      if (decodedSlot.isEmpty) {
        continue;
      }

      final waveformName = decodedSlot.waveform.name.trim();
      final existing = existingByName[waveformName];
      final waveformId = await saveWaveform(
        decodedSlot.waveform.copyWith(id: existing?.id ?? 0),
      );
      existingByName[waveformName] = decodedSlot.waveform.copyWith(
        id: waveformId,
      );
      favoriteSlots.add(
        FavoriteSlot(
          channel: channel,
          page: decodedSlot.page,
          index: decodedSlot.index,
          waveformId: waveformId,
        ),
      );
    }

    if (favoriteSlots.isEmpty) {
      final blankMarker = existingByName[''];
      await saveWaveform(
        Waveform(
          id: blankMarker?.id ?? 0,
          name: '',
          channel: channel,
          durationMs: 0,
          signalIntervalMs: 200,
          signalDelayMs: 0,
          isBuiltIn: true,
          keyframes: const [],
        ),
      );
    }

    await replaceFavoriteSlotsForChannel(channel, favoriteSlots);
    return true;
  }

  @override
  Future<void> ensureLocalChannelConfig(WaveformChannel channel) async {
    await _ensureLocalDebugWaveformData();

    final channelSlots = await _dao.getFavoriteSlotsByChannel(channel.name);
    if (channelSlots.isNotEmpty) {
      return;
    }

    final channelWaveforms =
        (await _dao.getWaveformsByChannel(
          channel.name,
        )).map(_toWaveformDomain).toList();
    if (_hasBlankConfigMarker(channel, channelWaveforms)) {
      return;
    }

    await _seedDebugFavoriteSlotsForChannel(channel, channelWaveforms);
  }

  // --- 设备绑定 ---

  @override
  Future<DeviceBinding?> getActiveDeviceBinding() async {
    final row = await _userDao.getActiveDeviceBinding();
    return row != null ? _toDeviceBindingDomain(row) : null;
  }

  @override
  Future<List<DeviceBinding>> getAllDeviceBindings() async {
    final rows = await _userDao.getAllDeviceBindings();
    return rows.map(_toDeviceBindingDomain).toList();
  }

  @override
  Future<void> saveDeviceBinding(DeviceBinding binding) async {
    await _userDao.deactivateAllBindings();
    await _userDao.saveDeviceBinding(
      DeviceBindingsCompanion.insert(
        deviceId: binding.deviceId,
        deviceName: binding.deviceName,
      ),
    );
  }

  @override
  Future<void> deactivateAllBindings() => _userDao.deactivateAllBindings();

  Future<void> _ensureLocalDebugWaveformData() {
    final inFlight = _ensureDebugDataFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _ensureLocalDebugWaveformDataInternal();
    _ensureDebugDataFuture = future.whenComplete(() {
      if (identical(_ensureDebugDataFuture, future)) {
        _ensureDebugDataFuture = null;
      }
    });
    return _ensureDebugDataFuture!;
  }

  Future<void> _ensureLocalDebugWaveformDataInternal() async {
    final swingDebugWaveforms =
        ControllerDebugWaveformPresets.buildSwingWaveforms();
    final vibrationDebugWaveforms =
        ControllerDebugWaveformPresets.buildVibrationWaveforms();

    var allWaveforms =
        (await _dao.getAllWaveforms()).map(_toWaveformDomain).toList();

    await _ensureDebugWaveformsExist(
      existingWaveforms: allWaveforms,
      debugWaveforms: swingDebugWaveforms,
    );
    await _ensureDebugWaveformsExist(
      existingWaveforms: allWaveforms,
      debugWaveforms: vibrationDebugWaveforms,
    );

    allWaveforms =
        (await _dao.getAllWaveforms()).map(_toWaveformDomain).toList();
    final allSlots = await _dao.getAllFavoriteSlots();

    await _ensureDefaultFavoriteSlots(
      channel: WaveformChannel.swing,
      waveforms: allWaveforms,
      existingSlots: allSlots,
      orderedNames:
          swingDebugWaveforms.map((waveform) => waveform.name).toList(),
    );
    await _ensureDefaultFavoriteSlots(
      channel: WaveformChannel.vibration,
      waveforms: allWaveforms,
      existingSlots: allSlots,
      orderedNames:
          vibrationDebugWaveforms.map((waveform) => waveform.name).toList(),
    );
  }

  Future<void> _ensureDebugWaveformsExist({
    required List<Waveform> existingWaveforms,
    required List<Waveform> debugWaveforms,
  }) async {
    final existingByKey = <String, Waveform>{
      for (final waveform in existingWaveforms)
        '${waveform.channel.name}::${waveform.name}': waveform,
    };

    for (final waveform in debugWaveforms) {
      final key = '${waveform.channel.name}::${waveform.name}';
      final existing = existingByKey[key];
      if (existing == null) {
        final waveformId = await saveWaveform(waveform);
        existingByKey[key] = waveform.copyWith(id: waveformId);
        continue;
      }

      if (!_shouldSyncDebugWaveform(existing, waveform)) {
        continue;
      }

      final syncedWaveform = waveform.copyWith(id: existing.id);
      await saveWaveform(syncedWaveform);
      existingByKey[key] = syncedWaveform;
    }
  }

  bool _shouldSyncDebugWaveform(Waveform existing, Waveform desired) {
    if (existing.durationMs != desired.durationMs ||
        existing.signalIntervalMs != desired.signalIntervalMs ||
        existing.signalDelayMs != desired.signalDelayMs ||
        existing.isBuiltIn != desired.isBuiltIn) {
      return true;
    }

    if (existing.keyframes.length != desired.keyframes.length) {
      return true;
    }

    for (var index = 0; index < existing.keyframes.length; index++) {
      final existingKeyframe = existing.keyframes[index];
      final desiredKeyframe = desired.keyframes[index];
      if (existingKeyframe.timeMs != desiredKeyframe.timeMs ||
          existingKeyframe.value != desiredKeyframe.value) {
        return true;
      }
    }

    return false;
  }

  Future<void> _ensureDefaultFavoriteSlots({
    required WaveformChannel channel,
    required List<Waveform> waveforms,
    required List<db.FavoriteSlot> existingSlots,
    required List<String> orderedNames,
  }) async {
    final channelSlots =
        existingSlots.where((slot) => slot.channel == channel.name).toList();
    if (channelSlots.isNotEmpty || _hasBlankConfigMarker(channel, waveforms)) {
      return;
    }

    await _seedDebugFavoriteSlotsForChannel(channel, waveforms, orderedNames);
  }

  Future<void> _seedDebugFavoriteSlotsForChannel(
    WaveformChannel channel, [
    List<Waveform>? allWaveforms,
    List<String>? orderedNames,
  ]) async {
    final waveforms =
        allWaveforms ??
        (await _dao.getAllWaveforms()).map(_toWaveformDomain).toList();
    final channelSlots = await _dao.getFavoriteSlotsByChannel(channel.name);
    if (channelSlots.isNotEmpty || _hasBlankConfigMarker(channel, waveforms)) {
      return;
    }

    final names =
        orderedNames ?? ControllerDebugWaveformPresets.orderedNamesFor(channel);
    final orderedWaveforms = <Waveform>[];
    for (final name in names) {
      for (final waveform in waveforms) {
        if (waveform.channel == channel && waveform.name == name) {
          orderedWaveforms.add(waveform);
          break;
        }
      }
    }

    final favoriteSlots = <FavoriteSlot>[];
    var nextWaveformIndex = 0;
    for (var page = 0; page < 3; page++) {
      for (var index = 0; index < 4; index++) {
        if (nextWaveformIndex >= orderedWaveforms.length) {
          await replaceFavoriteSlotsForChannel(channel, favoriteSlots);
          return;
        }
        favoriteSlots.add(
          FavoriteSlot(
            channel: channel,
            page: page,
            index: index,
            waveformId: orderedWaveforms[nextWaveformIndex++].id,
          ),
        );
      }
    }

    await replaceFavoriteSlotsForChannel(channel, favoriteSlots);
  }

  bool _hasBlankConfigMarker(
    WaveformChannel channel,
    List<Waveform> waveforms,
  ) {
    return waveforms.any(
      (waveform) =>
          waveform.channel == channel &&
          waveform.isBuiltIn &&
          waveform.name.trim().isEmpty,
    );
  }

  List<WaveformKeyframe> _normalizeKeyframes(List<WaveformKeyframe> keyframes) {
    if (keyframes.isEmpty) {
      return const [];
    }

    final deduplicatedByTime = <int, WaveformKeyframe>{};
    for (final keyframe in keyframes) {
      deduplicatedByTime[keyframe.timeMs] = keyframe;
    }

    final normalized =
        deduplicatedByTime.values.toList()
          ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return WaveformStrengthPolicy.normalizeCustomKeyframes(normalized);
  }

  // --- 使用日志 ---

  @override
  Future<void> insertUsageLog(UsageLog log) => _dao.insertUsageLog(
    UsageLogsCompanion.insert(
      startTime: log.startTime,
      signalMode: log.signalMode,
      waveformId: log.waveformId,
      intensityLevel: log.intensityLevel,
      durationMs: log.durationMs,
      deviceModel: Value(log.deviceModel),
      deviceSerial: Value(log.deviceSerial),
    ),
  );

  @override
  Future<List<UsageLog>> getUnsynced() async {
    final rows = await _dao.getUnsyncedLogs();
    return rows
        .map(
          (r) => UsageLog(
            id: r.id,
            startTime: r.startTime,
            signalMode: r.signalMode,
            waveformId: r.waveformId,
            intensityLevel: r.intensityLevel,
            durationMs: r.durationMs,
            deviceModel: r.deviceModel,
            deviceSerial: r.deviceSerial,
          ),
        )
        .toList();
  }

  @override
  Future<void> markSynced(List<int> ids) => _dao.markLogsSynced(ids);

  @override
  Future<void> deleteUsageLogs(List<int> ids) => _dao.deleteUsageLogs(ids);

  // --- 云同步 ---

  @override
  Future<void> syncToCloud() async {
    // TODO: 依赖后端 API 就绪后实现
  }

  @override
  Future<void> syncFromCloud() async {
    // TODO: 依赖后端 API 就绪后实现
  }

  // --- 转换工具 ---

  Waveform _toWaveformDomain(WaveformWithKeyframes row) {
    return Waveform(
      id: row.waveform.id,
      name: row.waveform.name,
      channel: WaveformChannel.values.byName(row.waveform.channel),
      durationMs: row.waveform.durationMs,
      signalIntervalMs: row.waveform.signalIntervalMs,
      signalDelayMs: row.waveform.signalDelayMs,
      isBuiltIn: row.waveform.isBuiltIn,
      keyframes:
          row.keyframes
              .map((kf) => WaveformKeyframe(timeMs: kf.timeMs, value: kf.value))
              .toList(),
    );
  }

  DeviceBinding _toDeviceBindingDomain(dynamic row) {
    return DeviceBinding(
      deviceId: row.deviceId as String,
      deviceName: row.deviceName as String,
      boundAt: row.boundAt as DateTime,
      isActive: row.isActive as bool,
    );
  }
}
