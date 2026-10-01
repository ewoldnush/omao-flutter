import '../domain/models/waveform.dart';
import '../domain/models/favorite_slot.dart';
import '../domain/models/waveform_config_snapshot.dart';

class ControllerWaveformConfigCodec {
  static const int totalPages = 3;
  static const int slotsPerPage = 4;
  static const int totalSlots = totalPages * slotsPerPage;
  static const int sliderRowsPerWaveform = 4;
  static const int valuesPerSliderRow = 8;
  static const int sliderStepMs = 1000;
  static const int sliderRowDurationMs = valuesPerSliderRow * sliderStepMs;

  static Map<String, dynamic> buildSavePayload(List<List<Waveform>> pages) {
    final flatWaveforms = <Waveform>[];
    for (var pageIndex = 0; pageIndex < totalPages; pageIndex++) {
      final page =
          pageIndex < pages.length ? pages[pageIndex] : const <Waveform>[];
      for (var itemIndex = 0; itemIndex < slotsPerPage; itemIndex++) {
        if (itemIndex < page.length) {
          flatWaveforms.add(page[itemIndex]);
          continue;
        }
        flatWaveforms.add(
          const Waveform(id: 0, name: '', channel: WaveformChannel.swing),
        );
      }
    }

    final payload = <String, dynamic>{};
    for (var index = 0; index < totalSlots; index++) {
      final waveform = flatWaveforms[index];
      payload['waveform${index + 1}'] = waveform.name.trim();
    }

    payload['optionalWaveformsData'] = List.generate(
      totalSlots,
      (index) => _buildOptionalWaveformData(flatWaveforms[index]),
    );
    return payload;
  }

  static List<DecodedWaveformSlot>? decodeRemoteSlots({
    required WaveformChannel channel,
    required Map<String, dynamic> response,
  }) {
    final code = response['code'] as int?;
    if (code != null && code != 200 && code != 0) {
      return null;
    }

    final data = _asStringMap(response['data']);
    if (data == null) {
      return null;
    }

    final optionalWaveformsData = data['optionalWaveformsData'];
    if (optionalWaveformsData is! List) {
      return null;
    }
    if (optionalWaveformsData.length > totalSlots) {
      return null;
    }

    var nonEmptyCount = 0;
    var keyedCount = 0;
    for (final raw in optionalWaveformsData.take(totalSlots)) {
      final item = _asStringMap(raw);
      if (item == null) return null;
      final name = (item['waveformName'] as String? ?? '').trim();
      final officialKey = (item['officialKey'] as String?)?.trim();
      final waveformKey = (item['waveformKey'] as String?)?.trim();
      final isNonEmpty =
          name.isNotEmpty ||
          (officialKey != null && officialKey.isNotEmpty) ||
          (waveformKey != null && waveformKey.isNotEmpty);
      if (!isNonEmpty) continue;
      nonEmptyCount++;
      if (waveformKey != null && waveformKey.isNotEmpty) keyedCount++;
      final kind = item['kind'];
      if (kind != null && kind != 'official' && kind != 'custom') return null;
      if (kind == 'official' &&
          (officialKey == null || officialKey.isEmpty) &&
          (waveformKey == null || waveformKey.isEmpty)) {
        return null;
      }
      if (kind == 'custom' && name.isEmpty) return null;
      if (!_isValidTimestamp(item['createdAt']) ||
          !_isValidTimestamp(item['updatedAt'])) {
        return null;
      }
    }
    if (nonEmptyCount == 0 || keyedCount != 0 && keyedCount != nonEmptyCount) {
      return null;
    }

    return List.generate(totalSlots, (flatIndex) {
      final page = flatIndex ~/ slotsPerPage;
      final index = flatIndex % slotsPerPage;
      final rawItem =
          flatIndex < optionalWaveformsData.length
              ? _asStringMap(optionalWaveformsData[flatIndex])
              : null;
      final name = (rawItem?['waveformName'] as String? ?? '').trim();
      final waveformKey = (rawItem?['waveformKey'] as String?)?.trim();
      final createdAt = _decodeTimestamp(rawItem?['createdAt']);
      final updatedAt = _decodeTimestamp(rawItem?['updatedAt']);
      final officialKey = (rawItem?['officialKey'] as String?)?.trim();
      final sliderValues = _decodeSliderValues(rawItem?['sliderValue']);
      final keyframes = _buildKeyframes(sliderValues);
      final durationMs = keyframes.isEmpty ? 0 : keyframes.last.timeMs;

      return DecodedWaveformSlot(
        page: page,
        index: index,
        kind: switch (rawItem?['kind']) {
          'official' => WaveformKind.official,
          'custom' => WaveformKind.custom,
          _ => null,
        },
        officialKey:
            officialKey == null || officialKey.isEmpty ? null : officialKey,
        waveform: Waveform(
          id: 0,
          waveformKey: waveformKey ?? '',
          name: name,
          channel: channel,
          durationMs: durationMs,
          signalIntervalMs: 200,
          signalDelayMs: 0,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          createdAt: createdAt,
          updatedAt: updatedAt,
          keyframes: keyframes,
        ),
      );
    });
  }

  static WaveformConfigSnapshot snapshotFromRemoteSlots(
    WaveformChannel channel,
    List<DecodedWaveformSlot> slots, {
    required bool keyMode,
    Map<String, String> officialKeysByWaveformKey = const {},
    Map<String, String> officialKeysByName = const {},
  }) => WaveformConfigSnapshot(
    channel: channel,
    slots: slots
        .map((slot) {
          // A complete-key response is resolved only by its stable identity.
          // Name matching is reserved for an entirely keyless legacy payload.
          final officialKey =
              keyMode
                  ? officialKeysByWaveformKey[slot.waveform.waveformKey]
                  : slot.officialKey ??
                      officialKeysByName[slot.waveform.name.trim()];
          return officialKey != null
              ? WaveformConfigSlotSnapshot.official(
                slot.page,
                slot.index,
                officialKey,
              )
              : slot.waveform.name.trim().isEmpty
              ? WaveformConfigSlotSnapshot.empty(slot.page, slot.index)
              : WaveformConfigSlotSnapshot.custom(
                slot.page,
                slot.index,
                slot.waveform.name.trim(),
                _sliderValues(slot.waveform),
                waveformKey:
                    slot.waveform.waveformKey.isEmpty
                        ? null
                        : slot.waveform.waveformKey,
                createdAt: slot.waveform.createdAt,
                updatedAt: slot.waveform.updatedAt,
              );
        })
        .toList(growable: false),
  );

  static WaveformConfigSnapshot snapshotFromLocal(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
    List<Waveform> waveforms,
  ) {
    final byId = {for (final waveform in waveforms) waveform.id: waveform};
    final byPosition = {
      for (final slot in slots)
        if (slot.channel == channel) (slot.page, slot.index): slot,
    };
    return WaveformConfigSnapshot(
      channel: channel,
      slots: List.generate(12, (flatIndex) {
        final page = flatIndex ~/ slotsPerPage;
        final index = flatIndex % slotsPerPage;
        final waveform = byId[byPosition[(page, index)]?.waveformId];
        if (waveform == null || waveform.name.trim().isEmpty) {
          return WaveformConfigSlotSnapshot.empty(page, index);
        }
        if (waveform.effectiveKind == WaveformKind.official &&
            waveform.officialKey != null) {
          return WaveformConfigSlotSnapshot.official(
            page,
            index,
            waveform.officialKey!,
          );
        }
        return WaveformConfigSlotSnapshot.custom(
          page,
          index,
          waveform.name.trim(),
          _sliderValues(waveform),
          waveformKey: waveform.waveformKey,
          createdAt: waveform.createdAt,
          updatedAt: waveform.updatedAt,
        );
      }),
    );
  }

  static List<List<int>> _sliderValues(Waveform waveform) {
    final values = List.generate(4, (_) => List<int>.filled(8, 0));
    for (final keyframe in waveform.keyframes) {
      if (keyframe.timeMs <= 0 || keyframe.timeMs > 32000) continue;
      final flatIndex = (keyframe.timeMs - 1) ~/ sliderStepMs;
      values[flatIndex ~/ 8][flatIndex % 8] = keyframe.value;
    }
    while (values.isNotEmpty && values.last.every((value) => value == 0)) {
      values.removeLast();
    }
    return values;
  }

  static Map<String, dynamic> _buildOptionalWaveformData(Waveform waveform) {
    final name = waveform.name.trim();
    if (name.isEmpty) {
      return {'waveformName': '', 'sliderValue': []};
    }

    final sliderValue =
        List.generate(
          sliderRowsPerWaveform,
          (pageIndex) => _buildSliderPageData(waveform, pageIndex),
        ).where((page) => page.isNotEmpty).toList();

    return {
      'waveformName': name,
      'kind': waveform.effectiveKind.name,
      if (waveform.effectiveKind == WaveformKind.official &&
          waveform.officialKey != null)
        'officialKey': waveform.officialKey,
      if (waveform.waveformKey.isNotEmpty) 'waveformKey': waveform.waveformKey,
      if (waveform.createdAt != null)
        'createdAt': waveform.createdAt!.toIso8601String(),
      if (waveform.updatedAt != null)
        'updatedAt': waveform.updatedAt!.toIso8601String(),
      if (sliderValue.isNotEmpty) 'sliderValue': sliderValue,
    };
  }

  static Map<String, dynamic> _buildSliderPageData(
    Waveform waveform,
    int pageIndex,
  ) {
    final enabledPages = ((waveform.durationMs + sliderRowDurationMs - 1) ~/
            sliderRowDurationMs)
        .clamp(1, sliderRowsPerWaveform);
    if (pageIndex >= enabledPages) {
      return {};
    }

    final pageStartMs = pageIndex * sliderRowDurationMs;
    final pageEndMs = pageStartMs + sliderRowDurationMs;
    final values = List<int>.filled(valuesPerSliderRow, 0);
    var hasValue = false;

    final pageKeyframes =
        waveform.keyframes
            .where(
              (keyframe) =>
                  keyframe.timeMs > pageStartMs && keyframe.timeMs <= pageEndMs,
            )
            .toList()
          ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    for (final keyframe in pageKeyframes) {
      final relativeMs = keyframe.timeMs - pageStartMs;
      final valueIndex = ((relativeMs - 1) ~/ sliderStepMs).clamp(
        0,
        values.length - 1,
      );
      values[valueIndex] = keyframe.value;
      hasValue = true;
    }

    if (!hasValue) {
      return {};
    }

    return {
      'value1': values[0],
      'value2': values[1],
      'value3': values[2],
      'value4': values[3],
      'value5': values[4],
      'value6': values[5],
      'value7': values[6],
      'value8': values[7],
    };
  }

  static List<List<int>> _decodeSliderValues(Object? rawSliderValue) {
    if (rawSliderValue is! List) {
      return const [];
    }

    return rawSliderValue.map((row) {
      final rowMap = _asStringMap(row);
      return List<int>.generate(valuesPerSliderRow, (index) {
        final value = rowMap?['value${index + 1}'];
        if (value is int) {
          return value;
        }
        if (value is num) {
          return value.toInt();
        }
        return 0;
      });
    }).toList();
  }

  static List<WaveformKeyframe> _buildKeyframes(List<List<int>> sliderValues) {
    final keyframes = <WaveformKeyframe>[];
    var timeMs = sliderStepMs;

    for (final row in sliderValues) {
      for (final value in row) {
        keyframes.add(WaveformKeyframe(timeMs: timeMs, value: value));
        timeMs += sliderStepMs;
      }
    }

    return keyframes;
  }

  static Map<String, dynamic>? _asStringMap(Object? value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map((key, mapValue) => MapEntry(key.toString(), mapValue));
    }
    return null;
  }

  static DateTime? _decodeTimestamp(Object? value) {
    if (value == null) return null;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  static bool _isValidTimestamp(Object? value) =>
      value == null || _decodeTimestamp(value) != null;
}

class DecodedWaveformSlot {
  const DecodedWaveformSlot({
    required this.page,
    required this.index,
    required this.kind,
    required this.officialKey,
    required this.waveform,
  });

  final int page;
  final int index;
  final WaveformKind? kind;
  final String? officialKey;
  final Waveform waveform;

  bool get isEmpty =>
      officialKey == null &&
      waveform.waveformKey.isEmpty &&
      waveform.name.trim().isEmpty;
}
