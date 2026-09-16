#!/usr/bin/env python3
"""按声明式 Patrol case matrix 筛选原生生成的测试方法。

输入为一行一个 ``类名#方法名``；输出为 tab 分隔：
``spec, caseId, tiers, fixture, routes, devices, fixtureSlots``。

矩阵只接受原生生成方法的精确名称（rules[].methods）。这样同一 Dart
文件新增 Patrol 用例后，必须显式登记 metadata，不能自动继承文件级规则。
"""

import argparse
import json
import sys
from pathlib import Path


def comma_values(value: str) -> set[str]:
    return {part.strip() for part in value.split(',') if part.strip()}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument('--matrix', required=True)
    parser.add_argument('--fixture-slots', required=True)
    parser.add_argument('--route', required=True)
    parser.add_argument('--tiers', default='')
    parser.add_argument('--fixture', choices=('any', 'required', 'none'), default='any')
    parser.add_argument('--device', default='android')
    parser.add_argument(
        '--targets-only',
        action='store_true',
        help=(
            '输出满足 route/tier/fixture/device 条件的规则（case ID、Dart 构建入口、'
            '原生方法名），不读取 stdin。调用方可继续按 Bash ERE 筛选方法名。'
        ),
    )
    return parser.parse_args()


def matches_filters(rule: dict[str, object], args: argparse.Namespace) -> bool:
    tiers = set(rule['tiers'])
    requested_tiers = comma_values(args.tiers)
    if args.route not in rule['routes']:
        return False
    if requested_tiers and not requested_tiers.intersection(tiers):
        return False
    if args.fixture != 'any' and rule['fixture'] != args.fixture:
        return False
    return args.device in rule['devices']


def validate_rule(rule: object) -> dict[str, object]:
    if not isinstance(rule, dict):
        raise SystemExit(f'!! Patrol case matrix 规则必须为 object: {rule!r}')
    required = ('id', 'methods', 'targets', 'tiers', 'fixture', 'routes', 'devices')
    if any(key not in rule for key in required):
        raise SystemExit(f'!! Patrol case matrix 规则字段不完整: {rule!r}')
    if (
        not isinstance(rule['id'], str)
        or not isinstance(rule['methods'], list)
        or not rule['methods']
        or not all(isinstance(method, str) and method for method in rule['methods'])
        or not isinstance(rule['targets'], list)
        or not rule['targets']
        or not all(
            isinstance(target, str)
            and target.startswith('patrol_test/')
            and target.endswith('_test.dart')
            and '..' not in Path(target).parts
            for target in rule['targets']
        )
        or not isinstance(rule['tiers'], list)
        or not isinstance(rule['routes'], list)
        or not isinstance(rule['devices'], list)
    ):
        raise SystemExit(f'!! Patrol case matrix 规则字段格式不合法: {rule!r}')
    return rule


def main() -> None:
    args = parse_args()
    try:
        matrix = json.loads(Path(args.matrix).read_text(encoding='utf-8'))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f'!! 无法读取 Patrol case matrix: {error}')

    if matrix.get('schemaVersion') != 2 or not isinstance(matrix.get('rules'), list):
        raise SystemExit('!! Patrol case matrix schemaVersion 或 rules 不合法')
    try:
        fixture_slots = json.loads(Path(args.fixture_slots).read_text(encoding='utf-8'))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f'!! 无法读取 fixture case-to-slot 映射: {error}')
    if fixture_slots.get('schemaVersion') != 1 or not isinstance(
        fixture_slots.get('cases'), dict
    ):
        raise SystemExit('!! fixture case-to-slot 映射 schemaVersion 或 cases 不合法')

    rules = [validate_rule(rule) for rule in matrix['rules']]
    if args.targets_only:
        for rule in rules:
            if not matches_filters(rule, args):
                continue
            print(
                '\t'.join(
                    (
                        rule['id'],
                        ','.join(rule['targets']),
                        ','.join(rule['methods']),
                    )
                )
            )
        return

    for spec in (line.strip() for line in sys.stdin):
        if not spec:
            continue
        method = spec.rpartition('#')[2]
        matching_rules = [rule for rule in rules if method in rule['methods']]
        if not matching_rules:
            raise SystemExit(f'!! case matrix 未匹配测试方法: {spec}')
        if len(matching_rules) != 1:
            raise SystemExit(f'!! case matrix 测试方法重复登记: {spec}')
        rule = matching_rules[0]
        slots = fixture_slots['cases'].get(rule['id'], [])
        if not isinstance(slots, list) or any(not isinstance(slot, str) for slot in slots):
            raise SystemExit(f'!! fixture case-to-slot 映射不合法: {rule["id"]!r}')
        if rule['fixture'] == 'required' and not slots:
            raise SystemExit(f'!! fixture 用例必须声明 fixtureSlots: {rule!r}')
        if not matches_filters(rule, args):
            continue

        print(
            '\t'.join(
                (
                    spec,
                    rule['id'],
                    ','.join(rule['tiers']),
                    rule['fixture'],
                    ','.join(rule['routes']),
                    ','.join(rule['devices']),
                    ','.join(slots),
                )
            )
        )


if __name__ == '__main__':
    main()
