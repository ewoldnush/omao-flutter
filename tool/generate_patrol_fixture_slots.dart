import 'dart:convert';
import 'dart:io';

import '../test_support/fixtures/fixture_protocol.dart';

const _outputPath = 'scripts/patrol_fixture_slots.json';

/// 生成执行脚本消费的 fixture case -> slot 映射。
///
/// 场景和槽的唯一事实源仍是 `PatrolFixtureScenario`；执行矩阵只引用 case ID，
/// 不得重复维护 fixtureSlots。
void main(List<String> arguments) {
  final checkOnly = arguments.length == 1 && arguments.single == '--check';
  if (arguments.isNotEmpty && !checkOnly) {
    stderr.writeln(
      '用法：dart run tool/generate_patrol_fixture_slots.dart [--check]',
    );
    exitCode = 64;
    return;
  }

  final cases = <String, List<String>>{};
  for (final scenario in PatrolFixtureScenario.values) {
    final slots = scenario.requiredSlots.map((slot) => slot.name).toList();
    for (final caseId in scenario.caseIds) {
      if (cases.containsKey(caseId)) {
        stderr.writeln('fixture case ID 重复注册：$caseId');
        exitCode = 1;
        return;
      }
      cases[caseId] = slots;
    }
  }

  const encoder = JsonEncoder.withIndent('  ');
  final content = '${encoder.convert({'schemaVersion': 1, 'cases': cases})}\n';
  final output = File(_outputPath);
  if (output.existsSync() && output.readAsStringSync() == content) {
    stdout.writeln('==> Patrol fixture case-to-slot 映射已同步：$_outputPath');
    return;
  }
  if (checkOnly) {
    stderr.writeln(
      '!! Patrol fixture case-to-slot 映射已落后于 Dart 注册表；运行 '
      '`dart run tool/generate_patrol_fixture_slots.dart` 更新。',
    );
    exitCode = 1;
    return;
  }
  output.writeAsStringSync(content);
  stdout.writeln('==> 已从 Dart 注册表生成：$_outputPath');
}
