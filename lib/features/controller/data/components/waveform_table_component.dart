import 'package:drift/drift.dart';

import '../../../../core/database/app_database.dart'
    hide Waveform, WaveformKeyframe;
import '../../../../core/database/daos/controller_dao.dart';
import '../../domain/models/waveform.dart';

/// A persistence-ready waveform write. New rows use [waveform.id] == 0.
/// The caller must provide a stable, non-empty [Waveform.waveformKey].
class WaveformTableUpsert {
  const WaveformTableUpsert(this.waveform);

  final Waveform waveform;
}

/// A waveform/keyframe-only plan. It deliberately contains no slot operation.
class WaveformTablePlan {
  WaveformTablePlan({
    Iterable<WaveformTableUpsert> upserts = const [],
    Iterable<int> deleteWaveformIds = const [],
  }) : upserts = List.unmodifiable(upserts),
       deleteWaveformIds = Set.unmodifiable(deleteWaveformIds);

  final List<WaveformTableUpsert> upserts;
  final Set<int> deleteWaveformIds;
}

/// Result of applying [WaveformTablePlan] inside a caller-owned transaction.
class WaveformTableWriteResult {
  WaveformTableWriteResult(Map<String, int> idsByWaveformKey)
    : idsByWaveformKey = Map.unmodifiable(idsByWaveformKey);

  final Map<String, int> idsByWaveformKey;
}

/// Writes only `waveforms` and `waveform_keyframes`.
///
/// This component never starts a transaction itself and never reads or writes
/// `favorite_slots`. The cross-table coordinator owns transaction scope and
/// must resolve slot references before requesting a waveform deletion.
class WaveformTableComponent {
  const WaveformTableComponent(this._dao);

  final ControllerDao _dao;

  Future<WaveformTableWriteResult> applyInTransaction(
    WaveformTablePlan plan,
  ) async {
    final idsByWaveformKey = <String, int>{};
    for (final upsert in plan.upserts) {
      final waveform = upsert.waveform;
      if (waveform.waveformKey.trim().isEmpty) {
        throw ArgumentError.value(waveform.waveformKey, 'waveformKey');
      }
      final id = await _upsert(waveform);
      idsByWaveformKey[waveform.waveformKey] = id;
    }
    for (final id in plan.deleteWaveformIds) {
      await _dao.deleteWaveformTablesInTransaction(id);
    }
    return WaveformTableWriteResult(idsByWaveformKey);
  }

  Future<int> _upsert(Waveform waveform) async {
    final keyframes = _sortedDistinctKeyframes(waveform.keyframes);
    final now = DateTime.now();
    final kind = waveform.effectiveKind;
    final fields = WaveformsCompanion(
      waveformKey: Value(waveform.waveformKey),
      name: Value(waveform.name),
      channel: Value(waveform.channel.name),
      durationMs: Value(waveform.durationMs),
      signalIntervalMs: Value(waveform.signalIntervalMs),
      signalDelayMs: Value(waveform.signalDelayMs),
      kind: Value(kind.name),
      officialKey: Value(waveform.officialKey),
      contentRevision: Value(waveform.contentRevision),
      isBuiltIn: Value(waveform.isBuiltIn),
      createdAt: Value(waveform.createdAt ?? now),
      updatedAt: Value(waveform.updatedAt ?? now),
    );
    final id =
        waveform.id == 0
            ? await _dao.insertWaveform(
              WaveformsCompanion.insert(
                waveformKey: waveform.waveformKey,
                name: waveform.name,
                channel: waveform.channel.name,
                durationMs: Value(waveform.durationMs),
                signalIntervalMs: Value(waveform.signalIntervalMs),
                signalDelayMs: Value(waveform.signalDelayMs),
                kind: Value(kind.name),
                officialKey: Value(waveform.officialKey),
                contentRevision: Value(waveform.contentRevision),
                isBuiltIn: Value(waveform.isBuiltIn),
                createdAt: Value(waveform.createdAt ?? now),
                updatedAt: Value(waveform.updatedAt ?? now),
              ),
            )
            : waveform.id;
    if (waveform.id != 0) {
      await _dao.updateWaveform(fields.copyWith(id: Value(waveform.id)));
    }
    await _dao.deleteKeyframesForWaveform(id);
    await _dao.insertKeyframes([
      for (final keyframe in keyframes)
        WaveformKeyframesCompanion.insert(
          waveformId: id,
          timeMs: keyframe.timeMs,
          value: keyframe.value,
        ),
    ]);
    return id;
  }

  List<WaveformKeyframe> _sortedDistinctKeyframes(
    Iterable<WaveformKeyframe> keyframes,
  ) {
    final byTime = <int, WaveformKeyframe>{};
    for (final keyframe in keyframes) {
      if (byTime.containsKey(keyframe.timeMs)) {
        throw ArgumentError('Duplicate keyframe time');
      }
      byTime[keyframe.timeMs] = keyframe;
    }
    return byTime.values.toList()..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  }
}
