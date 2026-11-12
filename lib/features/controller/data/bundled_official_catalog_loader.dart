import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../domain/models/waveform.dart';
import '../domain/services/official_catalog_authority_resolver.dart';

/// Decodes the App-packaged official waveform catalog.
///
/// This component deliberately does not access the user database or select an
/// Authority. Its output remains a candidate and is validated by the
/// initialization flow before it can be applied.
class BundledOfficialCatalogLoader {
  const BundledOfficialCatalogLoader({
    AssetBundle? bundle,
    this.catalogAssetPath = assetPath,
    this.requiredChannels = const {
      WaveformChannel.swing,
      WaveformChannel.vibration,
    },
  }) : _bundle = bundle;

  static const assetPath =
      'assets/config/controller/official_waveform_catalog.v1.json';
  static const mioAssetPath =
      'assets/config/controller/official_mio_waveform_catalog.v1.json';
  static const supportedSchemaVersion = 1;

  final AssetBundle? _bundle;
  final String catalogAssetPath;
  final Set<WaveformChannel> requiredChannels;

  Future<BundledOfficialCatalogSnapshot> load() async {
    if (requiredChannels.isEmpty) {
      throw ArgumentError('At least one required channel is needed');
    }
    final raw = await (_bundle ?? rootBundle).loadString(catalogAssetPath);
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Bundled catalog root must be an object.');
    }

    final schemaVersion = _requiredInt(decoded, 'schemaVersion');
    if (schemaVersion != supportedSchemaVersion) {
      throw FormatException(
        'Unsupported bundled catalog schema: $schemaVersion',
      );
    }
    final catalogRevision = _requiredInt(decoded, 'catalogRevision');
    if (catalogRevision <= 0) {
      throw const FormatException('catalogRevision must be positive.');
    }
    final rawWaveforms = _requiredList(decoded, 'waveforms');
    final catalog = <Waveform>[];
    final keys = <String>{};
    for (final rawWaveform in rawWaveforms) {
      if (rawWaveform is! Map<String, Object?>) {
        throw const FormatException('waveforms entries must be objects.');
      }
      final channelName = rawWaveform['channel'];
      final channel = switch (channelName) {
        'swing' => WaveformChannel.swing,
        'vibration' => WaveformChannel.vibration,
        _ => null,
      };
      if (channel != null && !requiredChannels.contains(channel)) continue;
      final waveform = _decodeWaveform(rawWaveform);
      final key = waveform.officialKey!;
      if (!keys.add(key)) {
        throw FormatException('Duplicate officialKey: $key');
      }
      catalog.add(waveform);
    }
    final defaultKeys = _decodeDefaultFavoriteSlots(decoded, catalog);
    final canonical = <String, Object?>{
      'schemaVersion': schemaVersion,
      'catalogRevision': catalogRevision,
      'waveforms': catalog.map(_canonicalWaveform).toList(growable: false),
      'defaultFavoriteSlots': {
        for (final channel in WaveformChannel.values.where(
          requiredChannels.contains,
        ))
          channel.name: defaultKeys[channel]!,
      },
    };
    return BundledOfficialCatalogSnapshot(
      schemaVersion: schemaVersion,
      catalog: catalog,
      catalogRevision: catalogRevision,
      catalogHash:
          sha256.convert(utf8.encode(jsonEncode(canonical))).toString(),
      defaultWaveformKeysByChannel: defaultKeys,
    );
  }

  Waveform _decodeWaveform(Map<String, Object?> raw) {
    final channelName = _requiredString(raw, 'channel');
    final channel = switch (channelName) {
      'swing' => WaveformChannel.swing,
      'vibration' => WaveformChannel.vibration,
      _ => throw FormatException('Unknown waveform channel: $channelName'),
    };
    final officialKey = _requiredString(raw, 'officialKey');
    if (officialKey.trim().isEmpty) {
      throw const FormatException('officialKey must not be empty.');
    }
    final frames = <WaveformKeyframe>[];
    for (final item in _requiredList(raw, 'keyframes')) {
      if (item is! List<Object?> || item.length != 2) {
        throw const FormatException(
          'keyframes entries must be [timeMs, value].',
        );
      }
      final timeMs = item[0];
      final value = item[1];
      if (timeMs is! int || value is! int) {
        throw const FormatException('keyframe values must be integers.');
      }
      frames.add(WaveformKeyframe(timeMs: timeMs, value: value));
    }
    return Waveform(
      id: 0,
      waveformKey: officialKey,
      officialKey: officialKey,
      kind: WaveformKind.official,
      isBuiltIn: true,
      name: _requiredString(raw, 'name'),
      channel: channel,
      durationMs: _requiredInt(raw, 'durationMs'),
      signalIntervalMs: _requiredInt(raw, 'signalIntervalMs'),
      signalDelayMs: _requiredInt(raw, 'signalDelayMs'),
      contentRevision: _requiredInt(raw, 'contentRevision'),
      keyframes: frames,
    );
  }

  Map<WaveformChannel, List<String>> _decodeDefaultFavoriteSlots(
    Map<String, Object?> root,
    List<Waveform> catalog,
  ) {
    final raw = root['defaultFavoriteSlots'];
    if (raw is! Map<String, Object?>) {
      throw const FormatException('defaultFavoriteSlots must be an object.');
    }
    final byKey = {
      for (final waveform in catalog) waveform.officialKey!: waveform,
    };
    return {
      for (final channel in WaveformChannel.values.where(
        requiredChannels.contains,
      ))
        channel: _decodeChannelDefaults(raw, channel, byKey),
    };
  }

  List<String> _decodeChannelDefaults(
    Map<String, Object?> raw,
    WaveformChannel channel,
    Map<String, Waveform> byKey,
  ) {
    final values = _requiredList(raw, channel.name);
    if (values.length > 12) {
      throw FormatException('${channel.name} defaults exceed 12 slots.');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final value in values) {
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('${channel.name} defaults must contain keys.');
      }
      final waveform = byKey[value];
      if (waveform == null || waveform.channel != channel || !seen.add(value)) {
        throw FormatException('Invalid ${channel.name} default key: $value');
      }
      result.add(value);
    }
    return List.unmodifiable(result);
  }

  static Map<String, Object?> _canonicalWaveform(Waveform waveform) => {
    'officialKey': waveform.officialKey,
    'channel': waveform.channel.name,
    'name': waveform.name,
    'durationMs': waveform.durationMs,
    'signalIntervalMs': waveform.signalIntervalMs,
    'signalDelayMs': waveform.signalDelayMs,
    'contentRevision': waveform.contentRevision,
    'keyframes': waveform.keyframes
        .map((frame) => [frame.timeMs, frame.value])
        .toList(growable: false),
  };

  static int _requiredInt(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is! int) throw FormatException('$key must be an integer.');
    return value;
  }

  static String _requiredString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is! String) throw FormatException('$key must be a string.');
    return value;
  }

  static List<Object?> _requiredList(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is! List<Object?>) throw FormatException('$key must be a list.');
    return value;
  }
}
