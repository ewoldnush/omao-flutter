#!/usr/bin/env bash
# 管理外部 fixture：写回文件 SHA、校验 profile、提供本地 HTTP 服务。
#
#   bash scripts/fixture.sh                  # hash -> verify -> serve（前台，Ctrl-C 退出）
#   bash scripts/fixture.sh hash              # 只写回当前 profile 的文件 SHA
#   bash scripts/fixture.sh verify            # 只校验当前 profile 与文件
#   bash scripts/fixture.sh serve             # 只校验并起服务，不改写 profile
#   bash scripts/fixture.sh hash profiles/x.json
#
# profile 中的 path 相对于 FIXTURE_DIR。测试二进制不进仓库；profile 选择实际文件、
# SHA-256 与本次数据期望。本脚本是本地开发环境唯一的 fixture 入口。

set -euo pipefail

# =============================================================================
# 运行环境与命令参数
# 读取共享 fixture env（或 FIXTURE_ENV_FILE），并解析本次要操作的 profile。
# =============================================================================
CALLER_DIR="$(pwd -P)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

COMMAND="${1:-start}"
if [[ "$#" -gt 0 ]]; then shift; fi
PROFILE_ARGUMENT="${1:-}"
CONFIG_FILE="${FIXTURE_ENV_FILE:-scripts/fixture.env}"
if [[ -f "${CONFIG_FILE}" ]]; then
  # shellcheck source=/dev/null
  source "${CONFIG_FILE}"
fi

FIXTURE_DIR="${FIXTURE_DIR:-test_fixtures}"
FIXTURE_PROFILE="${FIXTURE_PROFILE:-${FLUTTER_FIXTURE_PROFILE:-flutter-developer-local}}"

# =============================================================================
# 命令与输入预检
# 在进入 Python 处理前，尽早拒绝无效命令、非法 profile 名和缺失目录。
# =============================================================================
usage() {
  cat >&2 <<'EOF'
用法：bash scripts/fixture.sh [start|hash|verify|serve] [profile JSON 路径]

  start   （默认）先计算并写回 SHA，再校验并启动本地 HTTP 服务
  hash    只计算并写回 profile 中每个槽的 sha256
  verify  只校验 profile schema、路径、文件存在性和 sha256
  serve   只校验后启动本地 HTTP 服务，不改写 profile

未指定 profile 路径时，使用 $FIXTURE_DIR/profiles/$FIXTURE_PROFILE.json。
显式指定的相对路径按执行命令时的终端当前目录解析，且文件仍必须位于 FIXTURE_DIR 内。
EOF
}

if [[ "${COMMAND}" != "start" && "${COMMAND}" != "hash" && \
      "${COMMAND}" != "verify" && "${COMMAND}" != "serve" ]] || [[ "$#" -gt 1 ]]; then
  usage
  exit 2
fi

if [[ ! "${FIXTURE_PROFILE}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "!! FIXTURE_PROFILE 只能包含字母、数字、点、下划线和连字符：${FIXTURE_PROFILE}" >&2
  exit 2
fi
if [[ ! -d "${FIXTURE_DIR}" ]]; then
  echo "!! 素材目录不存在: ${FIXTURE_DIR}" >&2
  exit 1
fi
FIXTURE_ROOT="$(cd "${FIXTURE_DIR}" && pwd -P)"
if [[ -z "${PROFILE_ARGUMENT}" ]]; then
  PROFILE_PATH="${FIXTURE_ROOT}/profiles/${FIXTURE_PROFILE}.json"
elif [[ "${PROFILE_ARGUMENT}" = /* ]]; then
  PROFILE_PATH="${PROFILE_ARGUMENT}"
else
  PROFILE_PATH="${CALLER_DIR}/${PROFILE_ARGUMENT}"
fi
if [[ ! -f "${PROFILE_PATH}" ]]; then
  echo "!! 找不到 fixture profile: ${PROFILE_PATH}" >&2
  exit 1
fi
PROFILE_PATH="$(cd "$(dirname "${PROFILE_PATH}")" && pwd -P)/$(basename "${PROFILE_PATH}")"
if [[ "${PROFILE_PATH}" != "${FIXTURE_ROOT}/"* ]]; then
  echo "!! profile 必须位于 FIXTURE_DIR 内: ${FIXTURE_ROOT}" >&2
  echo "   实际路径: ${PROFILE_PATH}" >&2
  exit 2
fi
PROFILE_REL="${PROFILE_PATH#"${FIXTURE_ROOT}/"}"

# =============================================================================
# SHA-256 写回
# `hash` 与默认 `start` 使用：按 profile.slots.*.path 重新计算素材摘要，
# 原子写回同一份 profile，避免一半写入的 JSON 被服务读取。
# =============================================================================
update_hashes() {
  python3 - "${FIXTURE_DIR}" "${PROFILE_REL}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
profile_rel = Path(sys.argv[2])
profile_path = (root / profile_rel).resolve()

def inside_root(path, label):
    try:
        path.relative_to(root)
    except ValueError:
        raise SystemExit(f'!! {label} 路径逃出了 FIXTURE_DIR: {path}')

inside_root(profile_path, 'profile')
if not profile_path.is_file():
    raise SystemExit(f'!! 找不到 profile: {profile_path}')
try:
    profile = json.loads(profile_path.read_text(encoding='utf-8'))
except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
    raise SystemExit(f'!! 无法读取 profile JSON: {error}')
if not isinstance(profile, dict) or not isinstance(profile.get('slots'), dict):
    raise SystemExit('!! profile 必须是包含 slots object 的 JSON。')

def sha256_of(path):
    digest = hashlib.sha256()
    with path.open('rb') as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()

computed = []
for slot, entry in profile['slots'].items():
    if not isinstance(slot, str) or not isinstance(entry, dict):
        raise SystemExit('!! profile.slots 的每项必须是“槽名 -> object”。')
    path = entry.get('path')
    if not isinstance(path, str) or not path or path.startswith(('/', '\\')):
        raise SystemExit(f'!! 槽 {slot!r} 的 path 必须是安全相对路径。')
    if '.' in Path(path).parts or '..' in Path(path).parts:
        raise SystemExit(f'!! 槽 {slot!r} 的 path 不得包含 . 或 ..。')
    target = (root / path).resolve()
    inside_root(target, f'槽 {slot!r} 的文件')
    if not target.is_file():
        raise SystemExit(f'!! 槽 {slot!r} 指向的文件不存在: {path}')
    computed.append((slot, path, sha256_of(target)))

output = dict(profile)
output['slots'] = dict(profile['slots'])
for slot, _, digest in computed:
    entry = dict(output['slots'][slot])
    entry['sha256'] = digest
    output['slots'][slot] = entry
staging = profile_path.with_name(f'{profile_path.name}.part')
try:
    staging.write_text(json.dumps(output, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    staging.replace(profile_path)
except OSError as error:
    raise SystemExit(f'!! 无法写回 profile: {error}')

print(f'==> 已更新 profile: {profile_path}')
for slot, path, digest in computed:
    print(f'  ✓ {slot}: {path}  sha256={digest}')
PY
}

# =============================================================================
# profile 与素材校验
# `verify`、`serve` 与默认 `start` 使用：校验 schema、相对路径、文件存在性
# 与 profile 中记录的 SHA-256 是否一致。
# =============================================================================
verify() {
  python3 - "${FIXTURE_DIR}" "${PROFILE_REL}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
profile_path = (root / Path(sys.argv[2])).resolve()
try:
    profile_path.relative_to(root)
except ValueError:
    raise SystemExit('!! profile 路径逃出了 FIXTURE_DIR')
try:
    profile_bytes = profile_path.read_bytes()
    profile = json.loads(profile_bytes.decode('utf-8'))
except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
    raise SystemExit(f'!! 无法读取 fixture profile: {error}')
if not isinstance(profile, dict) or not isinstance(profile.get('id'), str) or not profile['id']:
    raise SystemExit('!! profile 必须含有非空字符串 id')
if profile.get('schemaVersion') != 1:
    raise SystemExit(f"!! 不支持的 profile schemaVersion: {profile.get('schemaVersion')!r}")
slots = profile.get('slots')
if not isinstance(slots, dict) or not slots:
    raise SystemExit('!! profile.slots 必须是非空 object')

print(f'==> fixture profile: {profile["id"]}')
print(f'    profile sha256: {hashlib.sha256(profile_bytes).hexdigest()}')
for slot, entry in slots.items():
    if not isinstance(slot, str) or not isinstance(entry, dict):
        raise SystemExit('!! profile.slots 中的槽名和槽配置必须有效')
    path, digest = entry.get('path'), entry.get('sha256')
    if not isinstance(path, str) or not path or path.startswith(('/', '\\')) or any(x in ('.', '..') for x in Path(path).parts):
        raise SystemExit(f'!! 槽 {slot!r} 的 path 必须是安全相对路径')
    if not isinstance(digest, str) or len(digest) != 64 or any(c not in '0123456789abcdef' for c in digest):
        raise SystemExit(f'!! 槽 {slot!r} 的 sha256 必须是 64 位小写十六进制')
    target = (root / path).resolve()
    try:
        target.relative_to(root)
    except ValueError:
        raise SystemExit(f'!! 槽 {slot!r} 的 path 逃出了 FIXTURE_DIR')
    if not target.is_file():
        raise SystemExit(f'!! 槽 {slot!r} 指向的文件不存在: {path}')
    actual = hashlib.sha256(target.read_bytes()).hexdigest()
    if actual != digest:
        raise SystemExit(f'!! 槽 {slot!r} 的 SHA 不匹配：期望 {digest}，实际 {actual}')
    print(f'  ✓ {slot}: {path}')
print(f'==> 已校验 {len(slots)} 个数据槽')
PY
}

# =============================================================================
# 本地静态素材服务
# 端口取自 FIXTURE_BASE_URL；指向开发机环回地址时自动建立 adb reverse。
# =============================================================================
serve() {
  local port=8000
  if [[ "${FIXTURE_BASE_URL:-}" =~ ^https?://[^/:]+(:([0-9]+))? ]]; then
    port="${BASH_REMATCH[2]:-80}"
  fi
  if [[ "${FIXTURE_BASE_URL:-}" =~ ^https?://(127\.0\.0\.1|localhost) ]]; then
    if adb reverse "tcp:${port}" "tcp:${port}" >/dev/null 2>&1; then
      echo "==> 端口转发就绪: 设备 127.0.0.1:${port} -> 本机"
    else
      echo "!! adb reverse tcp:${port} 失败（设备没连上？）。设备将取不到素材。" >&2
    fi
  elif [[ -z "${FIXTURE_BASE_URL:-}" ]]; then
    echo "!! ${CONFIG_FILE} 里没配 FIXTURE_BASE_URL，Patrol 测试不会来取。"
  fi
  echo "==> 服务已启动: http://127.0.0.1:${port}/ （Ctrl-C 停止）"
  echo "==> profile 地址: http://127.0.0.1:${port}/${PROFILE_REL}"
  exec python3 -m http.server "${port}" --directory "${FIXTURE_DIR}" --bind 127.0.0.1
}

# =============================================================================
# 命令编排
# start：写 SHA -> 校验 -> 服务；其余子命令只执行声明的最小职责。
# =============================================================================
case "${COMMAND}" in
  hash) update_hashes ;;
  verify) verify ;;
  serve) verify; serve ;;
  start) update_hashes; verify; serve ;;
esac
