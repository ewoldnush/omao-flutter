#!/usr/bin/env bash
# 按 fixture profile 拉取并校验主机侧缓存。
#
# 供 flutter test 前的 CI 步骤使用：普通测试从本地缓存读取真实字节，避免每条
# 用例各自联网。Patrol 不依赖此脚本，仍由设备端 FixtureStore 拉取同一 profile。

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG_FILE="${PATROL_ENV_FILE:-scripts/patrol.env}"
if [[ -f "${CONFIG_FILE}" ]]; then
  # shellcheck source=/dev/null
  source "${CONFIG_FILE}"
fi

FIXTURE_CACHE_DIR="${FIXTURE_CACHE_DIR:-build/test-fixtures}"
# 逗号分隔的本轮必需槽；留空时保持兼容行为，校验 profile 的全部槽。
FIXTURE_SLOTS="${FIXTURE_SLOTS:-}"

if [[ -z "${FIXTURE_BASE_URL:-}" || -z "${FIXTURE_PROFILE:-}" ]]; then
  echo "!! fixture_fetch 需要同时配置 FIXTURE_BASE_URL 和 FIXTURE_PROFILE。" >&2
  exit 2
fi

if [[ ! "${FIXTURE_PROFILE}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "!! FIXTURE_PROFILE 只能包含字母、数字、点、下划线和连字符：${FIXTURE_PROFILE}" >&2
  exit 2
fi

python3 - "${FIXTURE_BASE_URL}" "${FIXTURE_PROFILE}" "${FIXTURE_PROFILE_SHA256:-}" "${FIXTURE_CACHE_DIR}" "${FIXTURE_SLOTS}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path
from urllib.parse import quote
from urllib.request import urlopen

base_url, profile_name, expected_profile_sha, cache_dir, requested_slots = sys.argv[1:]
base_url = base_url.rstrip('/')
root = Path(cache_dir).resolve()

def download(url):
    try:
        with urlopen(url) as response:
            if response.status != 200:
                raise RuntimeError(f'HTTP {response.status}')
            return response.read()
    except Exception as error:
        raise SystemExit(f'!! 下载失败: {url}: {error}')

profile_url = f'{base_url}/profiles/{quote(profile_name, safe="")}.json'
profile_bytes = download(profile_url)
profile_sha = hashlib.sha256(profile_bytes).hexdigest()
if expected_profile_sha and profile_sha != expected_profile_sha:
    raise SystemExit(
        f'!! profile SHA 不匹配：期望 {expected_profile_sha}，实际 {profile_sha}'
    )

try:
    profile = json.loads(profile_bytes.decode('utf-8'))
except (UnicodeDecodeError, json.JSONDecodeError) as error:
    raise SystemExit(f'!! profile 不是有效 UTF-8 JSON: {error}')

if not isinstance(profile, dict) or profile.get('id') != profile_name:
    raise SystemExit('!! profile id 与请求的 FIXTURE_PROFILE 不一致')
if profile.get('schemaVersion') != 1 or not isinstance(profile.get('slots'), dict):
    raise SystemExit('!! profile schemaVersion 或 slots 不合法')

profile_dir = root / profile_name
profile_dir.mkdir(parents=True, exist_ok=True)
(profile_dir / 'profile.json').write_bytes(profile_bytes)

selected_slots = {slot.strip() for slot in requested_slots.split(',') if slot.strip()}
if selected_slots:
    missing = selected_slots.difference(profile['slots'])
    if missing:
        raise SystemExit(f'!! profile 缺少本轮必需槽: {", ".join(sorted(missing))}')
    entries = ((slot, profile['slots'][slot]) for slot in sorted(selected_slots))
    print(f'==> 本轮 fixture 槽: {", ".join(sorted(selected_slots))}')
else:
    entries = profile['slots'].items()

for slot, entry in entries:
    if not isinstance(slot, str) or not isinstance(entry, dict):
        raise SystemExit('!! profile 中存在非法槽配置')
    relative_path = entry.get('path')
    expected_sha = entry.get('sha256')
    if not isinstance(relative_path, str) or not relative_path or relative_path.startswith(('/', '\\')):
        raise SystemExit(f'!! 槽 {slot!r} 的 path 必须是安全相对路径')
    path = Path(relative_path)
    if '.' in path.parts or '..' in path.parts:
        raise SystemExit(f'!! 槽 {slot!r} 的 path 不得包含 . 或 ..')
    if not isinstance(expected_sha, str) or len(expected_sha) != 64 or any(c not in '0123456789abcdef' for c in expected_sha):
        raise SystemExit(f'!! 槽 {slot!r} 的 sha256 不合法')

    target = (profile_dir / 'files' / path).resolve()
    try:
        target.relative_to(profile_dir.resolve())
    except ValueError:
        raise SystemExit(f'!! 槽 {slot!r} 的 path 逃出了缓存目录')

    if target.is_file() and hashlib.sha256(target.read_bytes()).hexdigest() == expected_sha:
        print(f'  ✓ cache {slot}: {relative_path}')
        continue

    encoded = '/'.join(quote(part, safe='') for part in relative_path.split('/'))
    data = download(f'{base_url}/{encoded}')
    actual_sha = hashlib.sha256(data).hexdigest()
    if actual_sha != expected_sha:
        raise SystemExit(
            f'!! 槽 {slot!r} 的 SHA 不匹配：期望 {expected_sha}，实际 {actual_sha}'
        )
    target.parent.mkdir(parents=True, exist_ok=True)
    staging = target.with_name(f'{target.name}.part')
    staging.write_bytes(data)
    staging.replace(target)
    print(f'  ↓ {slot}: {relative_path}')

print(f'==> fixture profile: {profile_name}')
print(f'    profile sha256: {profile_sha}')
print(f'    主机缓存: {profile_dir}')
PY
