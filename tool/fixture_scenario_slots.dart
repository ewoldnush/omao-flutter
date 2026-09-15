import 'dart:io';

import '../test_support/fixtures/flutter_fixture_protocol.dart';

/// 输出所选 fixture 场景的去重数据槽，供主机侧测试脚本调用。
void main(List<String> arguments) {
  String? scenarios;
  String? testPaths;
  var format = _OutputFormat.slots;
  var machine = false;
  for (var index = 0; index < arguments.length; index++) {
    switch (arguments[index]) {
      case '--scenarios':
        if (index + 1 == arguments.length) _usageAndExit();
        scenarios = arguments[++index];
      case '--test-paths':
        if (index + 1 == arguments.length) _usageAndExit();
        testPaths = arguments[++index];
      case '--all':
        scenarios = null;
      case '--format':
        if (index + 1 == arguments.length) _usageAndExit();
        format = _OutputFormat.parse(arguments[++index]);
      case '--machine':
        machine = true;
      default:
        _usageAndExit();
    }
  }

  if (scenarios != null && testPaths != null) _usageAndExit();
  final selected =
      testPaths != null
          ? _selectByTestPaths(testPaths)
          : scenarios == null
          ? FlutterFixtureScenario.values
          : _parseScenarios(scenarios);
  if (format == _OutputFormat.scenarios) {
    _writeResult(selected.map((scenario) => scenario.name).join(','), machine);
    return;
  }
  final slots = <FlutterFixtureSlot>[];
  for (final scenario in selected) {
    for (final slot in scenario.requiredSlots) {
      if (!slots.contains(slot)) slots.add(slot);
    }
  }
  _writeResult(slots.map((slot) => slot.name).join(','), machine);
}

void _writeResult(String result, bool machine) {
  stdout.writeln(machine ? '__FIXTURE_RESULT__$result' : result);
}

List<FlutterFixtureScenario> _selectByTestPaths(String raw) {
  final requested =
      raw
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList();
  if (requested.isEmpty) _usageAndExit();

  final selected = <FlutterFixtureScenario>[];
  for (final path in requested) {
    final matches = FlutterFixtureScenario.values.where(
      (scenario) => scenario.testPaths.any(
        (registered) => _pathsOverlap(path, registered),
      ),
    );
    if (matches.isEmpty) {
      stderr.writeln('测试路径未关联任何 Flutter fixture 场景：$path。');
      _usageAndExit();
    }
    for (final scenario in matches) {
      if (!selected.contains(scenario)) selected.add(scenario);
    }
  }
  return selected;
}

bool _pathsOverlap(String first, String second) =>
    first == second ||
    first.startsWith('$second/') ||
    second.startsWith('$first/');

List<FlutterFixtureScenario> _parseScenarios(String raw) {
  final names = raw
      .split(',')
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty);
  final selected = <FlutterFixtureScenario>[];
  for (final name in names) {
    final scenario = FlutterFixtureScenario.values.where(
      (value) => value.name == name,
    );
    if (scenario.isEmpty) {
      stderr.writeln('未知 fixture 场景：$name。');
      _usageAndExit();
    }
    selected.add(scenario.single);
  }
  if (selected.isEmpty) _usageAndExit();
  return selected;
}

Never _usageAndExit() {
  stderr.writeln(
    '用法：dart run tool/fixture_scenario_slots.dart '
    '[--all | --scenarios scenarioA,scenarioB | '
    '--test-paths test/real_fixtures/example] [--format slots|scenarios] '
    '[--machine]',
  );
  exit(64);
}

enum _OutputFormat {
  slots,
  scenarios;

  static _OutputFormat parse(String value) => switch (value) {
    'slots' => slots,
    'scenarios' => scenarios,
    _ => _usageAndExit(),
  };
}
