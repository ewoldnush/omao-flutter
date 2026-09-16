#!/usr/bin/env bash
# Patrol 冒烟脚本。在项目根目录执行：bash scripts/patrol_test.sh
#
# 不走 `patrol test`，而是自己调度每个用例，原因见 android/app/build.gradle.kts：
# ColorOS 真机上 Android Test Orchestrator 无法接收用例发现结果而永久挂起，
# 但 PatrolAppService 的 Completer 是一次性的，一个应用进程只能跑一个 Dart 用例。
# 所以这里编译安装一次，再为每个用例单独发起一次 instrumentation（天然新进程）。
#
# 配置：分别从 test.env.template 复制 patrol_test.env 与 fixture.env，填写字段后直接跑。
#
#   bash scripts/patrol_test.sh                 # 按 scripts/patrol_test.env 与 scripts/fixture.env

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG_FILE="${PATROL_ENV_FILE:-scripts/patrol_test.env}"
if [[ ! -f "${CONFIG_FILE}" ]]; then
  echo "!! 缺少 ${CONFIG_FILE}。先执行：cp scripts/test.env.template ${CONFIG_FILE}" >&2
  exit 2
fi
# shellcheck source=/dev/null
source "${CONFIG_FILE}"
echo "==> 已加载配置: ${CONFIG_FILE}"

FIXTURE_CONFIG_FILE="${FIXTURE_ENV_FILE:-scripts/fixture.env}"
if [[ ! -f "${FIXTURE_CONFIG_FILE}" ]]; then
  echo "!! 缺少 ${FIXTURE_CONFIG_FILE}。先执行：cp scripts/test.env.template ${FIXTURE_CONFIG_FILE}" >&2
  exit 2
fi
# shellcheck source=/dev/null
source "${FIXTURE_CONFIG_FILE}"
echo "==> 已加载 fixture 配置: ${FIXTURE_CONFIG_FILE}"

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
  PATROL_ROUTE PATROL_ONLY PATROL_TIERS PATROL_FIXTURE PATROL_DEVICE \
  FIXTURE_BASE_URL FIXTURE_CACHE_DIR PATROL_FIXTURE_PROFILE PATROL_FIXTURE_PROFILE_SHA256 \
  PATROL_REQUIRE_PROFILE_SHA256 \
  PATROL_ALLOW_MISSING_FIXTURES PATROL_FIXTURE_PREFLIGHT \
  PATROL_SKIP_BUILD PATROL_SKIP_CLEAN PATROL_SKIP_LOGCAT PATROL_SKIP_SCREENSHOT PATROL_SKIP_ACTIVITY_NUDGE \
  PATROL_CASE_MATRIX_FILE PATROL_CASE_MATRIX_TOOL PATROL_FIXTURE_SLOT_MAP_FILE \
  PATROL_APP_PKG PATROL_TEST_PKG PATROL_RUNNER PATROL_GENERATED_CLASS PATROL_MAIN_ACTIVITY \
  PATROL_ACTIVITY_NUDGE_AFTER PATROL_ACTIVITY_WAIT_SECONDS PATROL_APP_APK PATROL_TEST_APK PATROL_BASE_LOG_DIR
require_nonempty \
  PATROL_ROUTE PATROL_FIXTURE PATROL_DEVICE PATROL_FIXTURE_PROFILE FIXTURE_CACHE_DIR \
  PATROL_ALLOW_MISSING_FIXTURES PATROL_FIXTURE_PREFLIGHT \
  PATROL_SKIP_BUILD PATROL_SKIP_CLEAN PATROL_SKIP_LOGCAT PATROL_SKIP_SCREENSHOT PATROL_SKIP_ACTIVITY_NUDGE \
  PATROL_CASE_MATRIX_FILE PATROL_CASE_MATRIX_TOOL PATROL_FIXTURE_SLOT_MAP_FILE \
  PATROL_APP_PKG PATROL_TEST_PKG PATROL_RUNNER PATROL_GENERATED_CLASS PATROL_MAIN_ACTIVITY \
  PATROL_ACTIVITY_NUDGE_AFTER PATROL_ACTIVITY_WAIT_SECONDS PATROL_APP_APK PATROL_TEST_APK PATROL_BASE_LOG_DIR
require_one_of() {
  local name="$1"
  shift
  local candidate
  for candidate in "$@"; do
    if [[ "${!name}" == "${candidate}" ]]; then
      return 0
    fi
  done
  echo "!! ${CONFIG_FILE} 的 ${name} 必须是以下值之一：$*；实际为 ${!name}" >&2
  exit 2
}

require_one_of PATROL_ROUTE home login register
require_one_of PATROL_FIXTURE any required none
require_one_of PATROL_DEVICE android
require_one_of PATROL_FIXTURE_PREFLIGHT auto always never
for toggle in PATROL_REQUIRE_PROFILE_SHA256 PATROL_ALLOW_MISSING_FIXTURES PATROL_SKIP_BUILD PATROL_SKIP_CLEAN PATROL_SKIP_LOGCAT \
  PATROL_SKIP_SCREENSHOT PATROL_SKIP_ACTIVITY_NUDGE; do
  require_one_of "${toggle}" 0 1
done

if [[ -n "${PATROL_FIXTURE_PROFILE_SHA256}" && ! "${PATROL_FIXTURE_PROFILE_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "!! PATROL_FIXTURE_PROFILE_SHA256 必须是 64 位小写十六进制 SHA-256。" >&2
  exit 2
fi
if [[ "${PATROL_REQUIRE_PROFILE_SHA256}" == "1" && -z "${PATROL_FIXTURE_PROFILE_SHA256}" ]]; then
  echo "!! PATROL_REQUIRE_PROFILE_SHA256=1 时必须配置 PATROL_FIXTURE_PROFILE_SHA256。" >&2
  exit 2
fi

# 环境文件中的 Patrol 配置全部使用 PATROL_ 前缀。以下局部变量仅供本脚本
# 内部复用，避免把实现细节再次暴露成另一套外部环境变量。
ROUTE="${PATROL_ROUTE}"
ONLY="${PATROL_ONLY}"
FIXTURE_BASE_URL="${FIXTURE_BASE_URL}"
FIXTURE_PROFILE="${PATROL_FIXTURE_PROFILE}"
FIXTURE_PROFILE_SHA256="${PATROL_FIXTURE_PROFILE_SHA256}"
FIXTURE_CACHE_DIR="${FIXTURE_CACHE_DIR}"
ALLOW_MISSING_FIXTURES="${PATROL_ALLOW_MISSING_FIXTURES}"
FIXTURE_PREFLIGHT="${PATROL_FIXTURE_PREFLIGHT}"
SKIP_BUILD="${PATROL_SKIP_BUILD}"
SKIP_CLEAN="${PATROL_SKIP_CLEAN}"
SKIP_LOGCAT="${PATROL_SKIP_LOGCAT}"
SKIP_SCREENSHOT="${PATROL_SKIP_SCREENSHOT}"
SKIP_ACTIVITY_NUDGE="${PATROL_SKIP_ACTIVITY_NUDGE}"
APP_PKG="${PATROL_APP_PKG}"
TEST_PKG="${PATROL_TEST_PKG}"
MAIN_ACTIVITY="${PATROL_MAIN_ACTIVITY}"
ACTIVITY_NUDGE_AFTER="${PATROL_ACTIVITY_NUDGE_AFTER}"
ACTIVITY_WAIT_SECONDS="${PATROL_ACTIVITY_WAIT_SECONDS}"
APP_APK="${PATROL_APP_APK}"
TEST_APK="${PATROL_TEST_APK}"
BASE_LOG_DIR="${PATROL_BASE_LOG_DIR}"

# E 阶段执行矩阵。PATROL_TIERS 以逗号选择 tier（smoke、offline-flow、fixture），
# PATROL_FIXTURE 可为 any、required、none；PATROL_ONLY 会缩小构建入口并在运行前复核。
CASE_MATRIX_FILE="${PATROL_CASE_MATRIX_FILE}"
CASE_MATRIX_TOOL="${PATROL_CASE_MATRIX_TOOL}"
FIXTURE_SLOT_MAP_FILE="${PATROL_FIXTURE_SLOT_MAP_FILE}"

# pub global 可执行文件目录（patrol 安装后默认在此）
export PATH="${PATH}:${HOME}/.pub-cache/bin"

RUNNER="${PATROL_RUNNER}"
GENERATED_CLASS="${PATROL_GENERATED_CLASS}"

# 本轮是否已确认该设备会拦截后台启动。首次确认后不再重复等待与提示。
ROM_BLOCKS_BACKGROUND_START=0

# 从精确 case metadata 反查本轮 Patrol Dart 入口。PATROL_ONLY 仍是 Bash ERE：
# 它既缩小构建入口，也会在安装后再次筛选原生方法。不能匹配到 matrix rule 时
# 直接失败，避免误以为本轮构建了目标用例。
select_build_targets() {
  if [[ ! -f "${CASE_MATRIX_FILE}" || ! -f "${CASE_MATRIX_TOOL}" ]]; then
    echo "!! 缺少 Patrol case matrix：${CASE_MATRIX_FILE} 或 ${CASE_MATRIX_TOOL}" >&2
    exit 2
  fi
  if [[ ! -f "${FIXTURE_SLOT_MAP_FILE}" ]]; then
    echo "!! 缺少 Patrol fixture case-to-slot 映射：${FIXTURE_SLOT_MAP_FILE}" >&2
    exit 2
  fi

  local matrix_output
  matrix_output="$(mktemp)"
  if ! python3 "${CASE_MATRIX_TOOL}" \
    --matrix "${CASE_MATRIX_FILE}" \
    --fixture-slots "${FIXTURE_SLOT_MAP_FILE}" \
    --route "${ROUTE}" \
    --tiers "${PATROL_TIERS}" \
    --fixture "${PATROL_FIXTURE}" \
    --device "${PATROL_DEVICE}" \
    --targets-only >"${matrix_output}"; then
    rm -f "${matrix_output}"
    exit 2
  fi

  local row case_id targets methods method target
  local -a rule_methods rule_targets
  local matched=0
  declare -A selected_targets=()
  while IFS= read -r row; do
    [[ -z "${row}" ]] && continue
    IFS=$'\t' read -r case_id targets methods <<<"${row}"
    IFS=',' read -r -a rule_methods <<<"${methods}"
    matched=0
    for method in "${rule_methods[@]}"; do
      # ONLY 是 Bash ERE 正则。右侧不能加引号，否则会退化为字面量匹配。
      if [[ -z "${ONLY}" || "${method}" =~ ${ONLY} ]]; then
        matched=1
        break
      fi
    done
    [[ "${matched}" == "1" ]] || continue

    IFS=',' read -r -a rule_targets <<<"${targets}"
    for target in "${rule_targets[@]}"; do
      selected_targets["${target}"]=1
    done
  done <"${matrix_output}"
  rm -f "${matrix_output}"

  mapfile -t TARGETS < <(printf '%s\n' "${!selected_targets[@]}" | LC_ALL=C sort)
  if [[ ${#TARGETS[@]} -eq 0 ]]; then
    echo '!! 当前 route/tier/fixture/device/ONLY 没有匹配到已登记的 Patrol 构建入口。' >&2
    echo "   PATROL_ROUTE=${ROUTE} PATROL_TIERS=${PATROL_TIERS} PATROL_FIXTURE=${PATROL_FIXTURE} PATROL_DEVICE=${PATROL_DEVICE} PATROL_ONLY=${ONLY}" >&2
    exit 2
  fi
  for target in "${TARGETS[@]}"; do
    if [[ ! -f "${target}" ]]; then
      echo "!! case matrix 指向的 Patrol 构建入口不存在：${target}" >&2
      exit 2
    fi
  done
  echo "==> 按运行矩阵选中 ${#TARGETS[@]} 个 Patrol 构建入口"
  printf '    %s\n' "${TARGETS[@]}"
}

# 一次构建只有一套编译期常量，用例靠 PatrolDartDefines 自行 skip 不匹配的入口。
if [[ "${ROUTE}" == "login" ]]; then
  DART_DEFINES=(
    --dart-define=OMAO_DEBUG_ROUTE=login
  )
elif [[ "${ROUTE}" == "register" ]]; then
  # 路由器的 _resolveDebugLocation 只认一批枚举值，register 不在其中，
  # 但它同时接受任何以 / 开头的原始路径，所以直接给 /register。
  DART_DEFINES=(
    --dart-define=OMAO_DEBUG_ROUTE=/register
  )
else
  DART_DEFINES=(
    --dart-define=OMAO_DEBUG_BYPASS_AUTH=true
    --dart-define=OMAO_DEBUG_ROUTE=home
  )
fi

# 外部素材（带标签的音频、视频等生成不出来的东西）。
#
# FIXTURE_BASE_URL              素材服务地址（Patrol / Flutter 共用）
# PATROL_FIXTURE_PROFILE        profile 名称；与地址一起缺失则依赖素材的用例会失败
# PATROL_FIXTURE_PROFILE_SHA256 可选的 profile 内容校验
# PATROL_REQUIRE_PROFILE_SHA256 CI 置 1 时强制 profile SHA 非空
# PATROL_ALLOW_MISSING_FIXTURES 置 1 时改为跳过它们
#
# 设备自己拉取，不用 adb push：后者只有 Android 有，iOS 没有对应物。
# 应用已全局允许明文（network_security_config.xml），走 HTTP 无需额外配置。
if [[ -n "${FIXTURE_BASE_URL}" ]]; then
  DART_DEFINES+=(--dart-define=OMAO_TEST_FIXTURE_BASE_URL="${FIXTURE_BASE_URL}")
fi
if [[ -n "${FIXTURE_PROFILE}" ]]; then
  DART_DEFINES+=(--dart-define=OMAO_TEST_FIXTURE_PROFILE="${FIXTURE_PROFILE}")
fi
if [[ -n "${FIXTURE_PROFILE_SHA256:-}" ]]; then
  DART_DEFINES+=(--dart-define=OMAO_TEST_FIXTURE_PROFILE_SHA256="${FIXTURE_PROFILE_SHA256}")
fi
if [[ "${ALLOW_MISSING_FIXTURES}" == "1" ]]; then
  DART_DEFINES+=(--dart-define=OMAO_TEST_ALLOW_MISSING_FIXTURES=true)
fi

# orchestrator 相关包已不再使用，残留时一并清掉
STALE_PACKAGES=(
  "${TEST_PKG}"
  "${APP_PKG}"
  androidx.test.orchestrator
  androidx.test.services
)

LOG_DIR="${BASE_LOG_DIR}"

PASSED=()
FAILED=()
SELECTED_ROWS=()
FIXTURE_REQUIRED=0
DEVICE_SERIAL=""
RUN_DIR=""
RUN_STATUS="setup"
SELECTED_FILE=""
PASSED_FILE=""
FAILED_FILE=""
FAILED_ARTIFACTS_FILE=""
SCREENSHOT_DIR=""
FIXTURE_PREFLIGHT_SLOTS=""

ensure_patrol_cli() {
  if ! command -v patrol >/dev/null 2>&1; then
    echo "==> 未找到 patrol CLI，正在安装 patrol_cli..."
    dart pub global activate patrol_cli
    export PATH="${PATH}:${HOME}/.pub-cache/bin"
  fi

  if ! command -v patrol >/dev/null 2>&1; then
    echo "安装后仍找不到 patrol。请将以下行加入 ~/.bashrc 或 ~/.zshrc 后重开终端："
    echo '  export PATH="$PATH:$HOME/.pub-cache/bin"'
    exit 1
  fi

  echo "==> patrol CLI: $(patrol --version 2>&1 | head -1)"
}

check_fixture_protocol_document() {
  echo "==> 校验 fixture Dart 注册表与协议文档同步"
  # 协议未同步时不能继续：profile 必须按生成后的槽/合同准备，不能凭旧文档猜测。
  if ! dart run tool/generate_fixture_protocol.dart --check; then
    cat >&2 <<'EOF'
!! Fixture 协议文档未同步。
请先运行：
  dart run tool/generate_fixture_protocol.dart

生成后请按 docs/测试Fixture协议.md 的“2. patrol 测试”部分，修改
PATROL_FIXTURE_PROFILE 对应的 profile。
EOF
    return 1
  fi
  dart run tool/generate_patrol_fixture_slots.dart
}

check_device() {
  if ! command -v adb >/dev/null 2>&1; then
    echo "!! 未找到 adb，无法继续"
    exit 1
  fi

  local devices
  devices="$(adb devices | awk 'NR>1 && $2=="device" {print $1}')"

  if [[ -z "${devices}" ]]; then
    echo "!! adb 未检测到可用设备。请确认："
    echo "   - 数据线已连接、手机已授权 USB 调试"
    echo "   - adb devices 状态为 device（不是 unauthorized / offline）"
    exit 1
  fi

  DEVICE_SERIAL="${devices%%$'\n'*}"
  echo "==> 已连接设备: ${devices}"
}

clean_stale_packages() {
  if [[ "${SKIP_CLEAN}" == "1" ]]; then
    echo "==> 跳过残留包清理（SKIP_CLEAN=1）"
    return 0
  fi

  # 跳过安装时清理会把待测应用卸掉却不再装回来，用例一个都收集不到。
  if [[ "${SKIP_BUILD}" == "1" ]]; then
    echo "==> 跳过残留包清理（SKIP_BUILD=1 时必须保留设备上已装的包）"
    return 0
  fi

  echo "==> 清理设备上的残留包"
  local pkg
  for pkg in "${STALE_PACKAGES[@]}"; do
    # 包不存在时 adb uninstall 会返回非零，这里不视为错误
    if adb uninstall "${pkg}" >/dev/null 2>&1; then
      echo "    已卸载 ${pkg}"
    fi
  done
}

build_and_install() {
  if [[ "${SKIP_BUILD}" == "1" ]]; then
    # 没装包却跳过安装，会一路走到「收集不到用例」报错。
    local missing=()
    local pkg
    for pkg in "${APP_PKG}" "${TEST_PKG}"; do
      if ! adb shell pm list packages | tr -d '\r' | grep -qx "package:${pkg}"
      then
        missing+=("${pkg}")
      fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
      echo "!! SKIP_BUILD=1，但设备上缺少这些包：" >&2
      printf '     %s\n' "${missing[@]}" >&2
      echo "   去掉 SKIP_BUILD 完整跑一次即可。" >&2
      exit 1
    fi

    echo "==> 跳过编译安装（SKIP_BUILD=1，设备上已有测试包）"
    echo "    注意：测试代码编译在 APK 内，改过用例就必须重新构建"
    return 0
  fi

  local target_args=()
  local t
  for t in "${TARGETS[@]}"; do
    target_args+=(-t "${t}")
  done

  # --emit-test-manifest：编译期发现 Dart 用例并生成静态原生方法，
  # 跳过运行时的发现启动，用例名因此可以静态选中。
  # --no-check-compatibility：该检查会跑 `gradlew :app:dependencies`，
  # 在本项目（Unity AAR + 大量依赖）上耗时十几分钟且没有收益。
  echo "==> 编译 ${#TARGETS[@]} 个选中的 Patrol 入口（首次约 5-15 分钟，700MB+ APK）"
  patrol build android \
    "${target_args[@]}" \
    "${DART_DEFINES[@]}" \
    --emit-test-manifest \
    --no-check-compatibility

  if [[ ! -f "${APP_APK}" || ! -f "${TEST_APK}" ]]; then
    echo "!! 编译产物缺失，期望："
    echo "   ${APP_APK}"
    echo "   ${TEST_APK}"
    exit 1
  fi

  echo "==> 安装被测应用"
  adb install -r -t "${APP_APK}"
  echo "==> 安装测试包"
  adb install -r -t "${TEST_APK}"
}

# 通过 androidx 的用例收集模式列出原生测试方法，输出 "类名#方法名"。
#
# 测试包里有两个等价的类：MainActivityTest 靠运行时发现，
# --emit-test-manifest 生成的 PatrolGeneratedTests 是静态方法。只取后者。
list_tests() {
  local raw
  raw="$(mktemp)"
  # 枚举阶段同样会执行 @BeforeClass 的 setUp()，一样会卡在 Activity 拉不起来，
  # 因此必须走带兜底的统一入口。
  run_instrumentation "${raw}" "-e listTestsForOrchestrator true"

  tr -d '\r' <"${raw}" |
    awk '
      /^INSTRUMENTATION_STATUS: class=/ { cls = substr($0, index($0, "=") + 1) }
      /^INSTRUMENTATION_STATUS: test=/  {
        mtd = substr($0, index($0, "=") + 1)
        if (cls == "'"${GENERATED_CLASS}"'" && mtd != "") print cls "#" mtd
      }
    ' | sort -u

  rm -f "${raw}"
}

dump_logcat() {
  local label="$1"

  if [[ "${SKIP_LOGCAT}" == "1" ]]; then
    return 0
  fi

  mkdir -p "${LOG_DIR}"
  local out="${LOG_DIR}/${label}.log"

  {
    # 每个用例启动前已经执行 adb logcat -c。这里不能再按固定 tag
    # 过滤：Flutter/Dart 的 logger tag 会随设备和引擎版本变化，过滤后会把
    # 业务诊断日志静默丢掉。保留本轮完整 buffer，供失败后按关键字检索。
    echo "===== 本轮完整 logcat（用例启动前已清空） ====="
    adb logcat -d -v threadtime 2>&1
    echo
    echo "===== crash buffer ====="
    adb logcat -b crash -d 2>&1 | tail -100
  } >"${out}" 2>&1 || true

  echo "    日志: ${out}"
}

# 尽力捕获失败现场；设备不支持 screencap 或连接中断时不影响测试结果归档。
capture_failure_screenshot() {
  local label="$1"
  [[ "${SKIP_SCREENSHOT}" == "1" || -z "${SCREENSHOT_DIR}" ]] && return 0
  mkdir -p "${SCREENSHOT_DIR}"
  local out="${SCREENSHOT_DIR}/${label}.png"
  if adb exec-out screencap -p >"${out}" 2>/dev/null && [[ -s "${out}" ]]; then
    echo "    截图: ${out}"
  else
    rm -f "${out}"
    echo "    !! 截图采集失败（设备可能不支持或已断连）" >&2
  fi
}

# Patrol 的 setUp() 用被测应用自己的 context 调 startActivity 来拉起 MainActivity。
# 部分系统会禁止后台启动 Activity 且**静默丢弃**，
# 于是引擎不跑 test_bundle 入口，Dart 侧永远不上报就绪，握手永久阻塞。
#
# adb shell 以 shell 用户执行，不受该限制。这里等一会儿，发现 Activity 没起来
# 就补发一次 am start。已经起来的设备（如 ColorOS）不会进到补发分支。
#
# 这样就不依赖手动开「后台弹出界面」——那个权限每次重装都会被打回默认。
# 所有 am instrument 调用的统一入口：后台执行 + Activity 拉不起来时兜底。
#
# 用例枚举（listTestsForOrchestrator）和单条用例执行都会触发 @BeforeClass 里的
# setUp()，两者都会卡在同一处，因此必须共用这条路径。
#
# $1 = 原始输出落盘路径；其余参数原样拼进 am instrument 的 -e 部分。
run_instrumentation() {
  local raw="$1"
  shift

  # 兜底逻辑靠 logcat 判断 Activity 是否已启动，必须先清干净，
  # 否则会读到上一轮的 onCreate 而误判为已启动。
  adb logcat -c >/dev/null 2>&1 || true

  adb shell "am instrument -w -r $* ${TEST_PKG}/${RUNNER}" >"${raw}" 2>&1 &
  local instr_pid=$!

  nudge_activity_if_blocked

  wait "${instr_pid}" || true
}

nudge_activity_if_blocked() {
  if [[ "${SKIP_ACTIVITY_NUDGE}" == "1" ]]; then
    return 0
  fi

  local waited=0
  local nudged=0

  # 拦截是 ROM 的固定行为：确认这台设备会拦之后，后续每条用例都会拦。
  # 那就不必每次再白等 ACTIVITY_NUDGE_AFTER 秒——24 条各等 6 秒。
  local nudge_after="${ACTIVITY_NUDGE_AFTER}"
  if ((ROM_BLOCKS_BACKGROUND_START == 1)); then
    nudge_after=1
  fi

  while ((waited < ACTIVITY_WAIT_SECONDS)); do
    if adb logcat -d -s MainActivity:V 2>/dev/null | grep -q "onCreate"; then
      return 0
    fi

    if ((waited >= nudge_after)) && ((nudged == 0)); then
      # 只在第一次说明原因，之后每条用例都会走这里，重复打印纯属刷屏。
      # 且必须走 stderr：list_tests 用命令替换收集 stdout 来拼用例清单，
      # 这行提示混进去就会被当成一个测试类名，导致 ClassNotFoundException。
      if ((ROM_BLOCKS_BACKGROUND_START == 0)); then
        echo "     Activity 未自启（ROM 拦截后台启动），本轮改由 adb 侧补发 am start" >&2
        ROM_BLOCKS_BACKGROUND_START=1
      fi
      adb shell "am start -n ${APP_PKG}/${MAIN_ACTIVITY}" >/dev/null 2>&1 || true
      nudged=1
    fi

    sleep 1
    waited=$((waited + 1))
  done

  return 0
}

run_one_test() {
  local spec="$1"

  local out
  local raw
  raw="$(mktemp)"
  # 方法名可能含空格和方括号，必须在设备侧用单引号包住
  run_instrumentation "${raw}" "-e class '${spec}'"
  out="$(tr -d '\r' <"${raw}")"
  rm -f "${raw}"

  if grep -q "^OK (" <<<"${out}"; then
    echo "  ✅ ${spec}"
    PASSED+=("${spec}")
    return 0
  fi

  echo "  ❌ ${spec}"
  # 只打印失败摘要，完整输出留在日志文件里。
  # head 提前关闭管道会让上游收到 EPIPE，在 pipefail 下必须吞掉。
  { sed -n '/INSTRUMENTATION_STATUS: stack=/,/^INSTRUMENTATION_STATUS_CODE/p' <<<"${out}" | head -20; } || true
  { grep -E "shortMsg|Process crashed|FAILURES" <<<"${out}" | head -5; } || true

  # 不能只保留前 60 个字符：同一个 Dart 文件中的 Patrol 生成方法有
  # 相同的长前缀，会彼此覆盖 logcat / instrumentation 日志。保留可读前缀，
  # 再追加稳定哈希以保证每个用例独占日志文件。
  local full_label label_hash label
  full_label="$(tr -cd '[:alnum:]._-' <<<"${spec##*#}")"
  label_hash="$(printf '%s' "${full_label}" | cksum | awk '{print $1}')"
  label="${full_label:0:52}-${label_hash}"
  mkdir -p "${LOG_DIR}"
  printf '%s\n' "${out}" >"${LOG_DIR}/${label}.instrumentation.log"
  dump_logcat "${label}"
  capture_failure_screenshot "${label}"
  printf '%s\t%s\t%s\t%s\t%s\n' \
    "${spec}" \
    "${label}" \
    "${LOG_DIR}/${label}.instrumentation.log" \
    "${LOG_DIR}/${label}.log" \
    "${SCREENSHOT_DIR}/${label}.png" >>"${FAILED_ARTIFACTS_FILE}"

  FAILED+=("${spec}")
  return 0
}

# 尽力而为地给被测包放开「后台弹出界面」。
# 这个 appop 是厂商自定义的，名字各家不同，AOSP 上不存在，
# 所以全部静默失败即可——真正的兜底是 nudge_activity_if_blocked。
grant_background_activity_op() {
  local op
  for op in BACKGROUND_START_ACTIVITY SYSTEM_ALERT_WINDOW; do
    adb shell "appops set ${APP_PKG} ${op} allow" >/dev/null 2>&1 || true
  done
}

# 素材服务指向本机时，把设备的同名端口转发到宿主机。
#
# 设备上的 127.0.0.1 是设备自己，不转发就永远连不到开发机；用局域网 IP 则要求
# 同网段且不被隔离，公司网络常常不满足。adb reverse 绕开了这两件事。
setup_fixture_reverse() {
  local url="${FIXTURE_BASE_URL}"
  if [[ -z "${url}" ]]; then
    return 0
  fi

  if [[ ! "${url}" =~ ^https?://(127\.0\.0\.1|localhost)(:([0-9]+))? ]]; then
    return 0
  fi

  local port="${BASH_REMATCH[3]:-80}"
  if adb reverse "tcp:${port}" "tcp:${port}" >/dev/null 2>&1; then
    echo "==> 素材服务端口转发就绪: 设备 127.0.0.1:${port} -> 本机"
  else
    echo "!! adb reverse tcp:${port} 失败，设备可能取不到素材" >&2
  fi
}

# 将原生生成的测试方法映射到声明式 case metadata。矩阵先按 route/tier/fixture/device
# 筛选，随后仍可用 ONLY 做一次向后兼容的名称正则过滤。
select_by_matrix() {
  if [[ ! -f "${CASE_MATRIX_FILE}" || ! -f "${CASE_MATRIX_TOOL}" ]]; then
    echo "!! 缺少 Patrol case matrix：${CASE_MATRIX_FILE} 或 ${CASE_MATRIX_TOOL}" >&2
    return 1
  fi
  if [[ ! -f "${FIXTURE_SLOT_MAP_FILE}" ]]; then
    echo "!! 缺少 Patrol fixture case-to-slot 映射：${FIXTURE_SLOT_MAP_FILE}" >&2
    return 1
  fi
  if [[ "${PATROL_FIXTURE}" != "any" && \
        "${PATROL_FIXTURE}" != "required" && \
        "${PATROL_FIXTURE}" != "none" ]]; then
    echo "!! PATROL_FIXTURE 只能是 any、required 或 none：${PATROL_FIXTURE}" >&2
    return 1
  fi

  local matrix_output
  matrix_output="$(mktemp)"
  if ! printf '%s\n' "${ALL_TESTS[@]}" | python3 "${CASE_MATRIX_TOOL}" \
    --matrix "${CASE_MATRIX_FILE}" \
    --fixture-slots "${FIXTURE_SLOT_MAP_FILE}" \
    --route "${ROUTE}" \
    --tiers "${PATROL_TIERS}" \
    --fixture "${PATROL_FIXTURE}" \
    --device "${PATROL_DEVICE}" >"${matrix_output}"; then
    rm -f "${matrix_output}"
    return 1
  fi

  local row spec fixture slots
  while IFS= read -r row; do
    [[ -z "${row}" ]] && continue
    IFS=$'\t' read -r spec _ _ fixture _ _ slots <<<"${row}"
    if [[ "${spec}" != "${GENERATED_CLASS}#"* ]]; then
      continue
    fi
    # ONLY 是 Bash ERE 正则。右侧不能加引号，否则会退化为字面量匹配。
    if [[ -n "${ONLY}" && ! "${spec}" =~ ${ONLY} ]]; then
      continue
    fi
    SELECTED_ROWS+=("${row}")
    if [[ "${fixture}" == "required" ]]; then
      FIXTURE_REQUIRED=1
      FIXTURE_PREFLIGHT_SLOTS+="${FIXTURE_PREFLIGHT_SLOTS:+,}${slots}"
    fi
  done <"${matrix_output}"
  rm -f "${matrix_output}"
}

setup_run_archive() {
  local timestamp
  timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
  RUN_DIR="${BASE_LOG_DIR}/run-${timestamp}-$$"
  LOG_DIR="${RUN_DIR}/logs"
  SELECTED_FILE="${RUN_DIR}/selected.tsv"
  PASSED_FILE="${RUN_DIR}/passed.txt"
  FAILED_FILE="${RUN_DIR}/failed.txt"
  FAILED_ARTIFACTS_FILE="${RUN_DIR}/failed-artifacts.tsv"
  SCREENSHOT_DIR="${RUN_DIR}/screenshots"
  mkdir -p "${LOG_DIR}"
  printf '%s\n' "${SELECTED_ROWS[@]}" >"${SELECTED_FILE}"
  : >"${PASSED_FILE}"
  : >"${FAILED_FILE}"
  : >"${FAILED_ARTIFACTS_FILE}"
  echo "==> 本轮归档目录: ${RUN_DIR}"
}

write_run_metadata() {
  [[ -z "${RUN_DIR}" ]] && return 0
  printf '%s\n' "${PASSED[@]}" >"${PASSED_FILE}"
  printf '%s\n' "${FAILED[@]}" >"${FAILED_FILE}"

  local args=(
    --output "${RUN_DIR}/run-metadata.json"
    --status "${RUN_STATUS}"
    --route "${ROUTE}"
    --tiers "${PATROL_TIERS}"
    --fixture-filter "${PATROL_FIXTURE}"
    --device-filter "${PATROL_DEVICE}"
    --only "${ONLY}"
    --selected "${SELECTED_FILE}"
    --passed "${PASSED_FILE}"
    --failed "${FAILED_FILE}"
    --failed-artifacts "${FAILED_ARTIFACTS_FILE}"
    --log-dir "${LOG_DIR}"
    --app-apk "${APP_APK}"
    --test-apk "${TEST_APK}"
    --fixture-cache-dir "${FIXTURE_CACHE_DIR}"
    --fixture-profile "${FIXTURE_PROFILE}"
    --fixture-slots "${FIXTURE_PREFLIGHT_SLOTS}"
    --screenshot-dir "${SCREENSHOT_DIR}"
    --device-serial "${DEVICE_SERIAL}"
  )
  local define
  for define in "${DART_DEFINES[@]}"; do
    args+=(--dart-define "${define}")
  done
  python3 scripts/patrol_run_metadata.py "${args[@]}" || \
    echo "!! 无法写入运行元数据: ${RUN_DIR}/run-metadata.json" >&2
}

on_exit() {
  local exit_code=$?
  if [[ -n "${RUN_DIR}" ]]; then
    if [[ "${RUN_STATUS}" == "running" || "${RUN_STATUS}" == "setup" ]]; then
      RUN_STATUS="interrupted"
    fi
    write_run_metadata
  fi
  trap - EXIT
  exit "${exit_code}"
}

preflight_fixture() {
  case "${FIXTURE_PREFLIGHT}" in
    never)
      echo "==> 跳过 fixture preflight（PATROL_FIXTURE_PREFLIGHT=never）"
      return 0
      ;;
    auto)
      [[ "${FIXTURE_REQUIRED}" == "1" ]] || return 0
      ;;
    always)
      ;;
    *)
      echo "!! PATROL_FIXTURE_PREFLIGHT 只能是 auto、always 或 never：${FIXTURE_PREFLIGHT}" >&2
      return 1
      ;;
  esac

  if [[ -z "${FIXTURE_BASE_URL}" || -z "${FIXTURE_PROFILE}" ]]; then
    if [[ "${FIXTURE_PREFLIGHT}" == "auto" && "${ALLOW_MISSING_FIXTURES}" == "1" ]]; then
      echo "==> 未配置 fixture，且 PATROL_ALLOW_MISSING_FIXTURES=1：跳过 preflight"
      return 0
    fi
    echo "!! fixture preflight 需要 FIXTURE_BASE_URL 与 PATROL_FIXTURE_PROFILE。" >&2
    return 1
  fi

  FIXTURE_PREFLIGHT_SLOTS="$(tr ',' '\n' <<<"${FIXTURE_PREFLIGHT_SLOTS}" | sed '/^$/d' | sort -u | paste -sd, -)"
  echo "==> fixture preflight（profile=${FIXTURE_PROFILE}，槽=${FIXTURE_PREFLIGHT_SLOTS}）"
  if ! FIXTURE_BASE_URL="${FIXTURE_BASE_URL}" \
    FIXTURE_PROFILE="${FIXTURE_PROFILE}" \
    FIXTURE_PROFILE_SHA256="${FIXTURE_PROFILE_SHA256}" \
    FIXTURE_CACHE_DIR="${FIXTURE_CACHE_DIR}" \
    FIXTURE_SLOTS="${FIXTURE_PREFLIGHT_SLOTS}" \
    FIXTURE_ENV_FILE="/dev/null" bash scripts/fixture_fetch.sh; then
    RUN_STATUS="preflight_failed"
    return 1
  fi
}

print_hint() {
  cat <<'EOF'

排查提示：
  - 完整日志在 build/patrol-logs/ 下，按用例名分文件
  - 设备状态：adb devices 应为 device
  - 需开启 USB 安装、USB 调试(安全设置)、关闭权限监控
  - vivo(OriginOS/Funtouch)：还需给被测包开「后台弹出界面」，否则 Patrol
    从后台拉不起 Activity。判据是日志停在 "Waiting for PatrolAppService..."
    且始终没有 "MainActivity: onCreate"
  - 看关键日志：
      adb logcat -d -s TestEnvironment:V MainActivity:V PatrolJUnitRunner:V PatrolServer:V
  - 配置项集中在 scripts/patrol_test.env（从 scripts/test.env.template 复制），
    修改 PATROL_ONLY / PATROL_ROUTE / PATROL_SKIP_BUILD 等参数后再运行脚本
EOF
}

ensure_patrol_cli
check_fixture_protocol_document
select_build_targets
check_device
clean_stale_packages
build_and_install
grant_background_activity_op
setup_fixture_reverse

echo "==> 收集用例"
mapfile -t ALL_TESTS < <(list_tests)

if [[ "${#ALL_TESTS[@]}" -eq 0 ]]; then
  echo "!! 没有收集到任何用例，检查测试包是否安装成功"
  print_hint
  exit 1
fi

select_by_matrix

TESTS=()
for row in "${SELECTED_ROWS[@]}"; do
  IFS=$'\t' read -r spec _ <<<"${row}"
  TESTS+=("${spec}")
done

if [[ "${#TESTS[@]}" -eq 0 ]]; then
  echo "!! 当前矩阵筛选没有匹配到用例。"
  echo "   PATROL_ROUTE=${ROUTE} PATROL_TIERS=${PATROL_TIERS} PATROL_FIXTURE=${PATROL_FIXTURE} PATROL_DEVICE=${PATROL_DEVICE} PATROL_ONLY=${ONLY}"
  echo "   可用用例："
  printf '   %s\n' "${ALL_TESTS[@]}"
  exit 1
fi

setup_run_archive
trap on_exit EXIT
if ! preflight_fixture; then
  RUN_STATUS="preflight_failed"
  exit 1
fi

echo "==> 执行矩阵: route=${ROUTE} tiers=${PATROL_TIERS} fixture=${PATROL_FIXTURE} device=${PATROL_DEVICE} only=${ONLY}"
echo "==> 共 ${#TESTS[@]} 个用例，逐个独立进程执行"
RUN_STATUS="running"
for spec in "${TESTS[@]}"; do
  run_one_test "${spec}"
done

echo
echo "==> 汇总: 通过 ${#PASSED[@]} / 失败 ${#FAILED[@]}"

if [[ "${#FAILED[@]}" -gt 0 ]]; then
  RUN_STATUS="failed"
  printf '    失败: %s\n' "${FAILED[@]}"
  print_hint
  exit 1
fi

RUN_STATUS="passed"
echo "==> 全部通过"
