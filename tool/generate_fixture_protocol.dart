import 'dart:io';

import '../test_support/fixtures/fixture_protocol.dart';

const _startMarker = '<!-- GENERATED: fixture-protocol:start -->';
const _endMarker = '<!-- GENERATED: fixture-protocol:end -->';
const _defaultOutput = 'docs/测试Fixture协议.md';

void main(List<String> arguments) {
  final checkOnly = arguments.contains('--check');
  final unsupported = arguments.where((argument) => argument != '--check');
  if (unsupported.isNotEmpty) {
    stderr.writeln('用法：dart run tool/generate_fixture_protocol.dart [--check]');
    exitCode = 64;
    return;
  }

  final output = File(_defaultOutput);
  if (!output.existsSync()) {
    stderr.writeln('找不到协议文档：$_defaultOutput');
    exitCode = 1;
    return;
  }
  final source = output.readAsStringSync();
  final start = source.indexOf(_startMarker);
  final end = source.indexOf(_endMarker);
  if (start < 0 || end < 0 || end <= start) {
    stderr.writeln('协议文档缺少或错误排列自动生成边界标记。');
    exitCode = 1;
    return;
  }

  final generated = _renderGeneratedSection();
  final updated =
      '${source.substring(0, start + _startMarker.length)}\n'
      '$generated\n'
      '${source.substring(end)}';
  if (updated == source) {
    stdout.writeln('==> fixture 协议文档已同步：$_defaultOutput');
    return;
  }
  if (checkOnly) {
    stderr.writeln(
      '!! fixture 协议文档已落后于 Dart 注册表；运行 '
      '`dart run tool/generate_fixture_protocol.dart` 更新。',
    );
    exitCode = 1;
    return;
  }
  output.writeAsStringSync(updated);
  stdout.writeln('==> 已从 Dart 注册表生成：$_defaultOutput');
}

String _renderGeneratedSection() {
  final scenarioRows = FixtureScenario.values
      .map((scenario) {
        final caseIds = scenario.caseIds.map(_code).join('、');
        final slots = scenario.requiredSlots
            .map((slot) => _code(slot.name))
            .join('、');
        return '| ${_code(scenario.name)} | $caseIds | ${scenario.dataShape} | '
            '$slots | ${scenario.purpose}。 |';
      })
      .join('\n');
  final slotRows = FixtureSlot.values
      .map((slot) {
        final contract = fixtureContracts[slot]!;
        final extensions = contract.extensions.map(_code).join('、');
        final expected = contract.expectedFields
            .map(
              (field) =>
                  '${_code(field.name)}（${field.required ? '必填' : '可选'}，'
                  '${field.description}）',
            )
            .join('<br>');
        return '| ${_code(slot.name)} | ${contract.fileCount} | $extensions；'
            '${contract.description}。 | $expected |';
      })
      .join('\n');

  return '''> 此区块由 `test_support/fixtures/` 中的 Dart 注册表自动生成；请勿手改。\n> 更新命令：`dart run tool/generate_fixture_protocol.dart`；CI 校验：加 `--check`。\n\n## 2. 已开放场景\n\n| 场景 ID | 测试用例 | 类型 | 必需数据槽 | 目的 |\n|---|---|---|---|---|\n$scenarioRows\n\n## 3. 数据槽合同\n\n| 槽 ID | 文件数 | 文件要求 | profile `expected` 字段 |\n|---|---:|---|---|\n$slotRows\n\n数据槽不以“可复用媒体能力”命名，也不预留没有测试用例归属的通用槽。新增测试能力时，先在 Dart 注册表中新增最小槽和场景，再生成本文档，最后准备 profile。''';
}

String _code(String value) => '`$value`';
