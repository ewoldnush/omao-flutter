import 'dart:convert';

import '../models/waveform.dart';
import '../models/waveform_config_snapshot.dart';

/// Immutable inputs for a semantic comparison of one channel's configuration.
///
/// Both snapshots must already have been decoded and structurally validated by
/// their respective storage/network boundary.
class WaveformConfigSnapshotComparisonRequest {
  const WaveformConfigSnapshotComparisonRequest({
    required this.local,
    required this.remote,
  });

  final WaveformConfigSnapshot local;
  final WaveformConfigSnapshot remote;
}

sealed class WaveformConfigSnapshotComparison {
  const WaveformConfigSnapshotComparison({required this.channel});

  final WaveformChannel channel;
}

class EquivalentWaveformConfigSnapshot
    extends WaveformConfigSnapshotComparison {
  const EquivalentWaveformConfigSnapshot({
    required super.channel,
    required this.canonicalHash,
  });

  final String canonicalHash;
}

class DifferentWaveformConfigSnapshot extends WaveformConfigSnapshotComparison {
  const DifferentWaveformConfigSnapshot({
    required super.channel,
    required this.localHash,
    required this.remoteHash,
    required this.slotLayoutChanged,
    required this.officialReferenceChanged,
    required this.customWaveformChanged,
  });

  final String localHash;
  final String remoteHash;
  final bool slotLayoutChanged;
  final bool officialReferenceChanged;
  final bool customWaveformChanged;
}

/// Compares already-validated local and remote configuration snapshots.
///
/// This is deliberately a pure component: callers construct snapshots at their
/// own boundary and decide whether a difference is persisted, shown to the
/// user, or applied in a transaction.
class WaveformConfigSnapshotComparator {
  const WaveformConfigSnapshotComparator();

  WaveformConfigSnapshotComparison compare(
    WaveformConfigSnapshotComparisonRequest request,
  ) {
    final local = request.local;
    final remote = request.remote;
    if (local.channel != remote.channel) {
      throw ArgumentError.value(
        remote.channel,
        'request.remote.channel',
        'must match request.local.channel (${local.channel.name})',
      );
    }

    final localByPosition = _indexByPosition(local.slots);
    final remoteByPosition = _indexByPosition(remote.slots);
    final localHash = _canonicalHash(local.channel, localByPosition);
    final remoteHash = _canonicalHash(remote.channel, remoteByPosition);
    if (localHash == remoteHash) {
      return EquivalentWaveformConfigSnapshot(
        channel: local.channel,
        canonicalHash: localHash,
      );
    }

    var slotLayoutChanged = false;
    var officialReferenceChanged = false;
    var customWaveformChanged = false;
    final positions = <(int, int)>{
      ...localByPosition.keys,
      ...remoteByPosition.keys,
    };
    for (final position in positions) {
      final localSlot = localByPosition[position];
      final remoteSlot = remoteByPosition[position];
      final localKind = _kindOf(localSlot);
      final remoteKind = _kindOf(remoteSlot);

      if (localKind == _SnapshotSlotKind.empty ||
          remoteKind == _SnapshotSlotKind.empty) {
        if (localKind != remoteKind) slotLayoutChanged = true;
        continue;
      }
      if (localKind == _SnapshotSlotKind.official &&
          remoteKind == _SnapshotSlotKind.official) {
        if (localSlot!.officialKey != remoteSlot!.officialKey) {
          officialReferenceChanged = true;
        }
        continue;
      }
      if (localKind == _SnapshotSlotKind.custom &&
          remoteKind == _SnapshotSlotKind.custom) {
        if (_slotJson(localSlot!) != _slotJson(remoteSlot!)) {
          customWaveformChanged = true;
        }
        continue;
      }

      // An official/custom identity change is always an official-reference
      // change. It is not a layout change because the position stays occupied.
      officialReferenceChanged = true;
    }

    if (_hasMovedStableSlot(localByPosition, remoteByPosition)) {
      slotLayoutChanged = true;
    }
    return DifferentWaveformConfigSnapshot(
      channel: local.channel,
      localHash: localHash,
      remoteHash: remoteHash,
      slotLayoutChanged: slotLayoutChanged,
      officialReferenceChanged: officialReferenceChanged,
      customWaveformChanged: customWaveformChanged,
    );
  }
}

enum _SnapshotSlotKind { empty, official, custom }

Map<(int, int), WaveformConfigSlotSnapshot> _indexByPosition(
  Iterable<WaveformConfigSlotSnapshot> slots,
) {
  final result = <(int, int), WaveformConfigSlotSnapshot>{};
  for (final slot in slots) {
    final position = (slot.page, slot.index);
    if (result.containsKey(position)) {
      throw ArgumentError.value(
        position,
        'snapshot.slots',
        'must not contain duplicate positions',
      );
    }
    result[position] = slot;
  }
  return result;
}

String _canonicalHash(
  WaveformChannel channel,
  Map<(int, int), WaveformConfigSlotSnapshot> slots,
) =>
    WaveformConfigSnapshot(
      channel: channel,
      slots:
          slots.values.toList()..sort((left, right) {
            final page = left.page.compareTo(right.page);
            return page == 0 ? left.index.compareTo(right.index) : page;
          }),
    ).hash;

_SnapshotSlotKind _kindOf(WaveformConfigSlotSnapshot? slot) {
  if (slot == null || (slot.officialKey == null && slot.name == null)) {
    return _SnapshotSlotKind.empty;
  }
  return slot.officialKey != null
      ? _SnapshotSlotKind.official
      : _SnapshotSlotKind.custom;
}

String _slotJson(WaveformConfigSlotSnapshot slot) =>
    WaveformConfigSnapshot(
      channel: WaveformChannel.swing,
      slots: [slot],
    ).canonicalJson;

bool _hasMovedStableSlot(
  Map<(int, int), WaveformConfigSlotSnapshot> local,
  Map<(int, int), WaveformConfigSlotSnapshot> remote,
) {
  final localPositions = _positionsByStableIdentity(local);
  final remotePositions = _positionsByStableIdentity(remote);
  for (final identity in {...localPositions.keys, ...remotePositions.keys}) {
    final localForIdentity = localPositions[identity];
    final remoteForIdentity = remotePositions[identity];
    if (localForIdentity != null &&
        remoteForIdentity != null &&
        !_samePositions(localForIdentity, remoteForIdentity)) {
      return true;
    }
  }
  return false;
}

Map<String, Set<(int, int)>> _positionsByStableIdentity(
  Map<(int, int), WaveformConfigSlotSnapshot> slots,
) {
  final result = <String, Set<(int, int)>>{};
  for (final entry in slots.entries) {
    final slot = entry.value;
    final identity = switch (_kindOf(slot)) {
      _SnapshotSlotKind.empty => null,
      _SnapshotSlotKind.official => 'official:${slot.officialKey}',
      _SnapshotSlotKind.custom => 'custom:${_customContentIdentity(slot)}',
    };
    if (identity != null) (result[identity] ??= <(int, int)>{}).add(entry.key);
  }
  return result;
}

bool _samePositions(Set<(int, int)> left, Set<(int, int)> right) =>
    left.length == right.length && left.containsAll(right);

String _customContentIdentity(WaveformConfigSlotSnapshot slot) =>
    jsonEncode({'name': slot.name, 'sliderValue': slot.sliderValues});
