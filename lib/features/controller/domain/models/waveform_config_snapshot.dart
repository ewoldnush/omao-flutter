import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'waveform.dart';

class WaveformConfigSlotSnapshot {
  const WaveformConfigSlotSnapshot.empty(this.page, this.index)
    : waveformKey = null,
      officialKey = null,
      name = null,
      sliderValues = const [],
      createdAt = null,
      updatedAt = null;

  const WaveformConfigSlotSnapshot.official(
    this.page,
    this.index,
    this.officialKey,
  ) : waveformKey = officialKey,
      name = null,
      sliderValues = const [],
      createdAt = null,
      updatedAt = null;

  const WaveformConfigSlotSnapshot.custom(
    this.page,
    this.index,
    this.name,
    this.sliderValues, {
    this.waveformKey,
    this.createdAt,
    this.updatedAt,
  }) : officialKey = null;

  final int page;
  final int index;
  final String? waveformKey;
  final String? officialKey;
  final String? name;
  final List<List<int>> sliderValues;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Map<String, Object> toJson() => {
    'page': page,
    'index': index,
    if (officialKey != null) ...{
      'kind': 'official',
      'waveformKey': waveformKey!,
      'officialKey': officialKey!,
    } else if (name != null) ...{
      'kind': 'custom',
      if (waveformKey != null) 'waveformKey': waveformKey!,
      'name': name!,
      'sliderValue': sliderValues,
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
    } else ...{
      'kind': 'empty',
    },
  };
}

class WaveformConfigSnapshot {
  const WaveformConfigSnapshot({required this.channel, required this.slots});

  final WaveformChannel channel;
  final List<WaveformConfigSlotSnapshot> slots;

  Map<String, Object> toJson() => {
    'channel': channel.name,
    'slots': slots.map((slot) => slot.toJson()).toList(growable: false),
  };

  String get canonicalJson => jsonEncode(toJson());
  String get hash => sha256.convert(utf8.encode(canonicalJson)).toString();

  factory WaveformConfigSnapshot.fromCanonicalJson(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    final channel = WaveformChannel.values.byName(json['channel'] as String);
    final slots = (json['slots'] as List<dynamic>)
        .map((value) {
          final slot = value as Map<String, dynamic>;
          final page = slot['page'] as int;
          final index = slot['index'] as int;
          return switch (slot['kind']) {
            'official' => WaveformConfigSlotSnapshot.official(
              page,
              index,
              slot['officialKey'] as String,
            ),
            'custom' => WaveformConfigSlotSnapshot.custom(
              page,
              index,
              slot['name'] as String,
              (slot['sliderValue'] as List<dynamic>)
                  .map((row) => (row as List<dynamic>).cast<int>())
                  .toList(),
              waveformKey: slot['waveformKey'] as String?,
              createdAt: _parseTimestamp(slot['createdAt']),
              updatedAt: _parseTimestamp(slot['updatedAt']),
            ),
            _ => WaveformConfigSlotSnapshot.empty(page, index),
          };
        })
        .toList(growable: false);
    return WaveformConfigSnapshot(channel: channel, slots: slots);
  }

  static DateTime? _parseTimestamp(Object? value) {
    if (value == null) return null;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value);
    throw const FormatException('Unsupported waveform timestamp');
  }

  Map<String, dynamic> toRemoteResponse() => {
    'code': 200,
    'data': {
      'optionalWaveformsData':
          slots.map((slot) {
            if (slot.officialKey != null) {
              return {
                'waveformName': '',
                'kind': 'official',
                'waveformKey': slot.waveformKey,
                'officialKey': slot.officialKey,
              };
            }
            if (slot.name == null) {
              return {'waveformName': '', 'sliderValue': []};
            }
            return {
              'waveformName': slot.name,
              'kind': 'custom',
              if (slot.waveformKey != null) 'waveformKey': slot.waveformKey,
              'sliderValue':
                  slot.sliderValues
                      .map(
                        (row) => {
                          for (var index = 0; index < row.length; index++)
                            'value${index + 1}': row[index],
                        },
                      )
                      .toList(),
              if (slot.createdAt != null)
                'createdAt': slot.createdAt!.toIso8601String(),
              if (slot.updatedAt != null)
                'updatedAt': slot.updatedAt!.toIso8601String(),
            };
          }).toList(),
    },
  };
}

class PendingWaveformConfigUpload {
  const PendingWaveformConfigUpload({
    required this.snapshot,
    required this.revision,
  });

  final WaveformConfigSnapshot snapshot;
  final int revision;
}

/// The local content/version observed when a remote-conflict dialog is shown.
/// Both fields are checked again inside the cloud-apply transaction: the hash
/// protects content while the revision catches a distinct local save that
/// happens to restore the same content.
class WaveformConfigLocalGuard {
  const WaveformConfigLocalGuard({
    required this.channel,
    required this.hash,
    required this.revision,
  });

  final WaveformChannel channel;
  final String hash;
  final int revision;
}

enum WaveformConfigCloudApplyOutcome {
  /// The remote slots were atomically applied to local storage.
  applied,

  /// Local data already equals the fresh remote snapshot; no slot write ran.
  alreadyMatched,

  /// Local data changed after the dialog was shown, so it was preserved and
  /// queued for upload instead of being overwritten by the remote result.
  localChanged,

  /// The remote snapshot failed validation before any write.
  invalid,
}
