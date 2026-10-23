import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const _input = 'assets/config/controller/official_waveform_catalog.v1.json';
const _output =
    'lib/features/controller/data/generated/controller_official_catalog_migration_index.dart';

Future<void> main() async {
  final root =
      jsonDecode(await File(_input).readAsString()) as Map<String, dynamic>;
  final waveforms = (root['waveforms'] as List).cast<Map<String, dynamic>>();
  final defaults = root['defaultFavoriteSlots'] as Map<String, dynamic>;
  final canonical = <String, Object?>{
    'schemaVersion': root['schemaVersion'],
    'catalogRevision': root['catalogRevision'],
    'waveforms': waveforms
        .map(
          (waveform) => <String, Object?>{
            'officialKey': waveform['officialKey'],
            'channel': waveform['channel'],
            'name': waveform['name'],
            'durationMs': waveform['durationMs'],
            'signalIntervalMs': waveform['signalIntervalMs'],
            'signalDelayMs': waveform['signalDelayMs'],
            'contentRevision': waveform['contentRevision'],
            'keyframes': waveform['keyframes'],
          },
        )
        .toList(growable: false),
    'defaultFavoriteSlots': <String, Object?>{
      'swing': defaults['swing'],
      'vibration': defaults['vibration'],
    },
  };
  final hash = sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
  final buffer = StringBuffer('''// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: $_input

class ControllerOfficialCatalogMigrationIndex {
  const ControllerOfficialCatalogMigrationIndex._();

  static const catalogRevision = ${root['catalogRevision']};
  static const catalogHash = '$hash';

  static const keyByChannelAndLegacyName = <String, String>{
''');
  for (final waveform in waveforms) {
    final channel = waveform['channel'] as String;
    final name = waveform['name'] as String;
    final key = waveform['officialKey'] as String;
    buffer.writeln(
      "    '${_escape('$channel\\u0000$name')}': '${_escape(key)}',",
    );
  }
  buffer.write('''  };

  static const channelByOfficialKey = <String, String>{
''');
  for (final waveform in waveforms) {
    buffer.writeln(
      "    '${_escape(waveform['officialKey'] as String)}': '${_escape(waveform['channel'] as String)}',",
    );
  }
  buffer.write('''  };

  static String? keyForLegacyName(String channel, String name) =>
      keyByChannelAndLegacyName['\$channel\\u0000\$name'];
}
''');
  final output = File(_output);
  await output.parent.create(recursive: true);
  await output.writeAsString(buffer.toString());
}

String _escape(String value) =>
    value.replaceAll(r'\\', r'\\\\').replaceAll("'", r"\\'");
