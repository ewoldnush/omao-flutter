#!/usr/bin/env bash
# 准备主机侧真实 fixture 后执行带 real-fixture tag 的 Flutter 测试。
#
# 测试筛选配置来自 scripts/flutter_test.env；fixture 数据源来自 scripts/fixture.env
# （可分别通过 TEST_ENV_FILE、FIXTURE_ENV_FILE 覆盖）：
#   FIXTURE_BASE_URL / FLUTTER_FIXTURE_PROFILE / FLUTTER_FIXTURE_PROFILE_SHA256
#   FLUTTER_REQUIRE_PROFILE_SHA256
#   FIXTURE_CACHE_DIR
#   FLUTTER_FIXTURE_TEST_PATHS（逗号分隔的测试文件/目录；留空表示全部 real-fixture 测试）
#   FLUTTER_FIXTURE_TEST_NAME_REGEX（可选；在上述路径内按正则匹配测试名）
#
# 用法：
#   bash scripts/flutter_fixture_test.sh [--reporter expanded|json]
#
# 默认使用 expanded，逐条显示测试 ID；json 供 CI 收集结构化结果。

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG_FILE="${TEST_ENV_FILE:-scripts/flutter_test.env}"
if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "!! 缺少 ${CONFIG_FILE}。先执行：cp scripts/test.env.template ${CONFIG_FILE}" >&2
  exit 2
fi
# shellcheck source=/dev/null
source "$CONFIG_FILE"

FIXTURE_CONFIG_FILE="${FIXTURE_ENV_FILE:-scripts/fixture.env}"
if [[ ! -f "$FIXTURE_CONFIG_FILE" ]]; then
  echo "!! 缺少 ${FIXTURE_CONFIG_FILE}。先执行：cp scripts/test.env.template ${FIXTURE_CONFIG_FILE}" >&2
  exit 2
fi
# shellcheck source=/dev/null
source "$FIXTURE_CONFIG_FILE"

TEST_REPORTER="expanded"
if [[ $# -eq 2 && "${1}" == "--reporter" ]]; then
  TEST_REPORTER="${2}"
elif [[ $# -ne 0 ]]; then
  echo '!! 用法：bash scripts/flutter_fixture_test.sh [--reporter expanded|json]。测试范围请在 env 文件中配置。' >&2
  exit 64
fi
if [[ "${TEST_REPORTER}" != "expanded" && "${TEST_REPORTER}" != "json" ]]; then
  echo '!! --reporter 仅支持 expanded 或 json。' >&2
  exit 64
fi

require_declared() {
  local name
  for name in "$@"; do
    if [[ ! -v "${name}" ]]; then
      echo "!! ${CONFIG_FILE} 缺少必填变量：${name}" >&2
      exit 2
    fi
  done
}

require_nonempty() {
  local name
  for name in "$@"; do
    if [[ -z "${!name}" ]]; then
      echo "!! ${CONFIG_FILE} 的必填变量不能为空：${name}" >&2
      exit 2
    fi
  done
}

require_declared \
  FIXTURE_BASE_URL FIXTURE_CACHE_DIR \
  FLUTTER_FIXTURE_PROFILE FLUTTER_FIXTURE_PROFILE_SHA256 \
  FLUTTER_REQUIRE_PROFILE_SHA256 \
  FLUTTER_FIXTURE_TEST_PATHS
require_nonempty \
  FIXTURE_BASE_URL FIXTURE_CACHE_DIR \
  FLUTTER_FIXTURE_PROFILE

if [[ ! "${FLUTTER_FIXTURE_PROFILE}" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "!! FLUTTER_FIXTURE_PROFILE 只能包含字母、数字、点、下划线和连字符。" >&2
  exit 2
fi
if [[ ! "${FLUTTER_REQUIRE_PROFILE_SHA256}" =~ ^[01]$ ]]; then
  echo "!! FLUTTER_REQUIRE_PROFILE_SHA256 只能为 0 或 1。" >&2
  exit 2
fi
if [[ -n "${FLUTTER_FIXTURE_PROFILE_SHA256}" && ! "${FLUTTER_FIXTURE_PROFILE_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "!! FLUTTER_FIXTURE_PROFILE_SHA256 必须是 64 位小写十六进制 SHA-256。" >&2
  exit 2
fi
if [[ "${FLUTTER_REQUIRE_PROFILE_SHA256}" == "1" && -z "${FLUTTER_FIXTURE_PROFILE_SHA256}" ]]; then
  echo "!! FLUTTER_REQUIRE_PROFILE_SHA256=1 时必须配置 FLUTTER_FIXTURE_PROFILE_SHA256。" >&2
  exit 2
fi

check_fixture_protocol_document() {
  echo "==> 校验 Flutter fixture Dart 注册表与协议文档同步"
  # 协议未同步时不能继续：profile 必须按生成后的 Flutter 槽/合同准备。
  if ! dart run tool/generate_fixture_protocol.dart --check; then
    cat >&2 <<'EOF'
!! Fixture 协议文档未同步。
请先运行：
  dart run tool/generate_fixture_protocol.dart

生成后请按 docs/测试Fixture协议.md 的“3. Flutter 测试”部分，修改
FLUTTER_FIXTURE_PROFILE 对应的 profile。
EOF
    return 1
  fi
}

check_fixture_protocol_document

# Dart 3 的 build hook 可能将进度日志写入 stdout。fixture 工具的 --machine
# 输出带固定分隔符，确保命令替换只取结构化结果，不把日志误当作 slot 名。
run_fixture_selection_tool() {
  local output
  output="$(dart run tool/fixture_scenario_slots.dart "$@" --machine)"
  if [[ "$output" != *'__FIXTURE_RESULT__'* ]]; then
    echo '!! 无法解析 Flutter fixture 场景工具输出。' >&2
    exit 1
  fi
  printf '%s\n' "${output##*__FIXTURE_RESULT__}"
}

TEST_PATHS="${FLUTTER_FIXTURE_TEST_PATHS:-}"
TEST_NAME_REGEX="${FLUTTER_FIXTURE_TEST_NAME_REGEX:-}"
TEST_ARGS=()
if [[ -n "$TEST_PATHS" ]]; then
  IFS=',' read -r -a TEST_ARGS <<<"$TEST_PATHS"
  for index in "${!TEST_ARGS[@]}"; do
    path="${TEST_ARGS[$index]#"${TEST_ARGS[$index]%%[![:space:]]*}"}"
    path="${path%"${path##*[![:space:]]}"}"
    if [[ ! "$path" =~ ^test/ || "$path" == *'/../'* || "$path" == ../* || "$path" == *'/..' || ! -e "$path" ]]; then
      echo "!! FLUTTER_FIXTURE_TEST_PATHS 只能包含项目内已存在的 test/ 路径：${TEST_ARGS[$index]}" >&2
      exit 2
    fi
    TEST_ARGS[$index]="$path"
  done
  SELECTED_TEST_PATHS="$(IFS=,; echo "${TEST_ARGS[*]}")"
  FLUTTER_FIXTURE_SCENARIOS="$(run_fixture_selection_tool --test-paths "$SELECTED_TEST_PATHS" --format scenarios)"
  FIXTURE_SLOTS="$(run_fixture_selection_tool --test-paths "$SELECTED_TEST_PATHS")"
else
  FLUTTER_FIXTURE_SCENARIOS="$(run_fixture_selection_tool --all --format scenarios)"
  FIXTURE_SLOTS="$(run_fixture_selection_tool --all)"
fi
export FLUTTER_FIXTURE_SCENARIOS
echo "==> Flutter 测试路径：${TEST_PATHS:-全部 real-fixture 测试}"
echo "==> Flutter 测试名正则：${TEST_NAME_REGEX:-全部匹配}"
echo "==> Flutter 测试报告格式：${TEST_REPORTER}"
echo "==> Flutter fixture 场景：${FLUTTER_FIXTURE_SCENARIOS}"
echo "==> 必需槽：$FIXTURE_SLOTS"

export FIXTURE_SLOTS
FIXTURE_PROFILE="${FLUTTER_FIXTURE_PROFILE}" \
FIXTURE_PROFILE_SHA256="${FLUTTER_FIXTURE_PROFILE_SHA256}" \
bash scripts/fixture_fetch.sh

export OMAO_REAL_FIXTURES=1
export FIXTURE_CACHE_DIR="${FIXTURE_CACHE_DIR:-build/test-fixtures}"
export FLUTTER_FIXTURE_PROFILE
FLUTTER_TEST_NAME_ARGS=()
if [[ -n "$TEST_NAME_REGEX" ]]; then
  # Flutter test 会先在 TEST_ARGS 限定的文件/目录内发现测试，再用该正则
  # 匹配完整测试名；因此正则不会扩大 FLUTTER_FIXTURE_TEST_PATHS 的范围。
  FLUTTER_TEST_NAME_ARGS+=("--name=$TEST_NAME_REGEX")
fi
flutter test --reporter="$TEST_REPORTER" --tags real-fixture "${FLUTTER_TEST_NAME_ARGS[@]}" "${TEST_ARGS[@]}"
