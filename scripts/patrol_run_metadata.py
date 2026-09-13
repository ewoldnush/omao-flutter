#!/usr/bin/env python3
"""生成 Patrol 运行归档元数据；由 patrol_test.sh 调用。"""

import argparse
import hashlib
import json
import subprocess
from datetime import datetime, timezone
from pathlib import Path


def lines(path: str) -> list[str]:
    file = Path(path)
    if not file.is_file():
        return []
    return [line for line in file.read_text(encoding='utf-8').splitlines() if line]


def sha256(path: str) -> str | None:
    file = Path(path)
    if not file.is_file():
        return None
    digest = hashlib.sha256()
    with file.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def adb_value(serial: str, prop: str) -> str | None:
    if not serial:
        return None
    try:
        return subprocess.check_output(
            ['adb', '-s', serial, 'shell', 'getprop', prop],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip() or None
    except (OSError, subprocess.CalledProcessError):
        return None


def fixture_metadata(cache_dir: str, profile: str) -> dict[str, object] | None:
    profile_file = Path(cache_dir) / profile / 'profile.json'
    if not profile_file.is_file():
        return None
    try:
        source = profile_file.read_bytes()
        parsed = json.loads(source.decode('utf-8'))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return {'cacheProfilePath': str(profile_file), 'readError': True}
    slots = parsed.get('slots', {}) if isinstance(parsed, dict) else {}
    return {
        'id': parsed.get('id') if isinstance(parsed, dict) else None,
        'sha256': hashlib.sha256(source).hexdigest(),
        'cacheProfilePath': str(profile_file),
        'slots': {
            name: {
                'path': entry.get('path'),
                'sha256': entry.get('sha256'),
            }
            for name, entry in slots.items()
            if isinstance(name, str) and isinstance(entry, dict)
        },
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', required=True)
    parser.add_argument('--status', required=True)
    parser.add_argument('--route', required=True)
    parser.add_argument('--tiers', required=True)
    parser.add_argument('--fixture-filter', required=True)
    parser.add_argument('--device-filter', required=True)
    parser.add_argument('--only', required=True)
    parser.add_argument('--dart-define', action='append', default=[])
    parser.add_argument('--selected', required=True)
    parser.add_argument('--passed', required=True)
    parser.add_argument('--failed', required=True)
    parser.add_argument('--failed-artifacts', required=True)
    parser.add_argument('--log-dir', required=True)
    parser.add_argument('--app-apk', required=True)
    parser.add_argument('--test-apk', required=True)
    parser.add_argument('--fixture-cache-dir', required=True)
    parser.add_argument('--fixture-profile', default='')
    parser.add_argument('--fixture-slots', default='')
    parser.add_argument('--screenshot-dir', default='')
    parser.add_argument('--device-serial', default='')
    args = parser.parse_args()

    selected = []
    for row in lines(args.selected):
        columns = row.split('\t')
        selected.append(
            {
                'spec': columns[0],
                'caseId': columns[1] if len(columns) > 1 else None,
                'tiers': columns[2].split(',') if len(columns) > 2 else [],
                'fixture': columns[3] if len(columns) > 3 else None,
                'routes': columns[4].split(',') if len(columns) > 4 else [],
                'devices': columns[5].split(',') if len(columns) > 5 else [],
                'fixtureSlots': columns[6].split(',') if len(columns) > 6 and columns[6] else [],
            }
        )

    selected_by_spec = {entry['spec']: entry for entry in selected}
    failure_artifacts = {}
    for row in lines(args.failed_artifacts):
        columns = row.split('\t')
        if len(columns) != 5:
            raise SystemExit(f'!! failed-artifacts 行格式错误: {row!r}')
        spec, label, instrumentation, logcat, screenshot = columns
        failure_artifacts[spec] = {
            'label': label,
            'instrumentationLog': instrumentation if Path(instrumentation).is_file() else None,
            'logcatLog': logcat if Path(logcat).is_file() else None,
            'screenshot': screenshot if Path(screenshot).is_file() else None,
        }
    failed = lines(args.failed)
    missing_artifacts = [spec for spec in failed if spec not in failure_artifacts]
    if missing_artifacts:
        raise SystemExit(
            '!! 失败用例缺少归档关联: ' + ', '.join(missing_artifacts)
        )

    payload = {
        'schemaVersion': 1,
        'createdAtUtc': datetime.now(timezone.utc).isoformat(),
        'status': args.status,
        'selection': {
            'route': args.route,
            'tiers': [value for value in args.tiers.split(',') if value],
            'fixture': args.fixture_filter,
            'device': args.device_filter,
            'onlyRegex': args.only or None,
            'tests': selected,
        },
        'build': {
            'dartDefines': args.dart_define,
            'appApk': args.app_apk,
            'appApkSha256': sha256(args.app_apk),
            'testApk': args.test_apk,
            'testApkSha256': sha256(args.test_apk),
        },
        'device': {
            'serial': args.device_serial or None,
            'model': adb_value(args.device_serial, 'ro.product.model'),
            'androidRelease': adb_value(args.device_serial, 'ro.build.version.release'),
        },
        'fixture': fixture_metadata(args.fixture_cache_dir, args.fixture_profile)
        if args.fixture_profile
        else None,
        'preflight': {
            'fixtureSlots': [slot for slot in args.fixture_slots.split(',') if slot],
        },
        'artifacts': {
            'logsDirectory': args.log_dir,
            'instrumentationLogs': sorted(str(path) for path in Path(args.log_dir).glob('*.instrumentation.log')),
            'logcatLogs': sorted(str(path) for path in Path(args.log_dir).glob('*.log')),
            'screenshots': sorted(str(path) for path in Path(args.screenshot_dir).glob('*.png'))
            if args.screenshot_dir
            else [],
            'failuresBySpec': {
                spec: {
                    'caseId': selected_by_spec.get(spec, {}).get('caseId'),
                    **failure_artifacts[spec],
                }
                for spec in failed
            },
        },
        'result': {
            'passed': lines(args.passed),
            'failed': failed,
        },
    }
    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
