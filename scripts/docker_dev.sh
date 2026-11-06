#!/usr/bin/env bash
# Flutter 测试容器入口；在任意目录调用，源码与本机生成文件隔离。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

usage() {
  cat <<'EOF'
用法：bash scripts/docker_dev.sh [--env-file <项目配置路径>] <命令> [参数]
--env-file 可重复指定；默认不传入任何项目配置，也可用 OMAO_ENV_FILE 指定一份。

【镜像与管理：不会启动常驻容器】
  help       显示本说明
  init       创建本地输出目录，检查 Docker / Compose
  build      仅构建工具链镜像，不运行项目测试
  status     仅查看常驻容器状态，不启动容器

【一次性任务：不需要 up；每次创建容器，成功/失败退出后自动删除】
  doctor     显示容器 Flutter/Dart/SQLite 环境
  lock       生成或更新 pubspec.lock，并导出到仓库（需审查 diff）
  codegen    在隔离工作区验证代码生成
  analyze    代码生成后运行 flutter analyze
  test       代码生成后运行普通测试，可追加测试路径、--name 等
  check      依次分析、普通测试；分析失败后仍执行测试

【常驻模式：容器保持运行，直到显式 down】
  up         启动常驻开发容器，同步源码并准备依赖和生成文件
  shell      先 up；同步源码并进入终端，exit 只退出终端，不停止容器
  sync       先 up；同步最新源码，保留构建缓存，结束后容器继续运行
  exec <命令> [参数]  先 up；在常驻容器执行命令，成功/失败均保留容器
  dev <doctor|lock|codegen|analyze|test|check> [参数]
             先 up；复用常驻容器执行任务，成功/失败均保留容器
  down       停止并删除常驻容器，保留缓存和报告

示例：test 为一次性测试；up → dev test → down 为常驻测试。
up 后执行 test/check 仍会创建一次性容器；复用常驻容器必须加 dev。
shell/sync/exec/dev 不会自动启动容器，未 up 时会报错。
详细命令表：docs/Docker测试环境使用.md
普通测试固定排除 real-fixture；素材测试与 Patrol 在后续阶段接入。
测试计数颜色：OMAO_TEST_COLOR=auto（默认）/ always / never；auto 尊重 NO_COLOR。
项目配置：仅传显式指定的整份敏感文件，放入只读私有 tmpfs，不写入工作区 volume。
EOF
}

CONFIG_FILES=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --env-file)
      if [[ $# -lt 2 || -z "$2" ]]; then echo '--env-file 需要配置路径。' >&2; exit 64; fi
      CONFIG_FILES+=("$2")
      shift 2
      ;;
    --env-file=*) CONFIG_FILES+=("${1#--env-file=}"); shift ;;
    *) break ;;
  esac
done
# Bash 3.2 (macOS /bin/bash) treats empty arrays as unset under set -u.
if [[ -z "${CONFIG_FILES[*]+set}" && -n "${OMAO_ENV_FILE:-}" ]]; then
  CONFIG_FILES+=("${OMAO_ENV_FILE}")
fi
TASK="${1:-help}"
if [[ $# -gt 0 ]]; then shift; fi
MODE=once
OPEN_SHELL=0
START_DEV=0
if [[ "${TASK}" == dev ]]; then
  MODE=dev
  TASK="${1:-help}"
  if [[ $# -gt 0 ]]; then shift; fi
  case "${TASK}" in
    doctor|lock|codegen|analyze|test|check) ;;
    *) usage >&2; exit 64 ;;
  esac
fi
case "${TASK}" in
  help|-h|--help) usage; exit 0 ;;
  init|build|doctor|lock|codegen|analyze|test|check|up|shell|sync|exec|status|down) ;;
  *) usage >&2; exit 64 ;;
esac
if [[ "${TASK}" != test && "${TASK}" != exec && $# -gt 0 ]]; then
  echo '只有 test 和 exec 支持追加参数。' >&2
  exit 64
fi
if [[ "${TASK}" == exec && $# -eq 0 ]]; then
  echo 'exec 需要指定命令。' >&2
  exit 64
fi

COLOR_ENABLED=0
case "${OMAO_TEST_COLOR:-auto}" in
  always) COLOR_ENABLED=1 ;;
  never) ;;
  auto)
    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != dumb ]]; then
      COLOR_ENABLED=1
    fi
    ;;
  *) echo 'OMAO_TEST_COLOR 仅支持 auto、always、never。' >&2; exit 64 ;;
esac

# Compose 仅使用工具链清单；业务 .env 单独同步，由业务脚本按用途读取。
# Keep the root as project directory so moving Compose does not rename cache volumes.
COMPOSE=(docker compose --project-directory "${ROOT}" --env-file docker/toolchain.env -f docker/compose.yaml --profile dev)
docker compose version >/dev/null
docker version --format '{{.Server.Version}}' >/dev/null
mkdir -p build_output/docker/source build_output/docker/results
export OMAO_OUTPUT_UID="$(id -u)" OMAO_OUTPUT_GID="$(id -g)"
case "${TASK}" in
  status) "${COMPOSE[@]}" ps --all flutter-dev; exit 0 ;;
  down)
    "${COMPOSE[@]}" stop flutter-dev
    "${COMPOSE[@]}" rm -f flutter-dev
    exit 0
    ;;
  up) MODE=dev; START_DEV=1; TASK=codegen ;;
  shell) MODE=dev; OPEN_SHELL=1; TASK=sync ;;
  sync|exec) MODE=dev ;;
esac
if [[ "${TASK}" == init ]]; then
  if [[ "$(uname -s)" == Darwin ]]; then
    echo "macOS $(uname -m)：使用 linux/amd64 镜像；M 系列由 Docker Desktop 仿真运行。"
    echo 'Apple Silicon 设置与验收步骤：docs/Docker测试环境使用.md（Mac M 系列仿真运行）。'
  fi
  echo 'Docker / Compose 可用。下一步：build → lock（首次）→ check。'
  exit 0
fi
if [[ "${TASK}" == build ]]; then
  "${COMPOSE[@]}" build flutter-test
  exit 0
fi

if [[ ( "${TASK}" == codegen || "${TASK}" == analyze || "${TASK}" == test || "${TASK}" == check ) && ! -f pubspec.lock ]]; then
  echo '缺少 pubspec.lock，请先运行 bash scripts/docker_dev.sh lock 并审查依赖版本。' >&2
  exit 2
fi

SELECTED_CONFIGS=()
for config_file in ${CONFIG_FILES[@]+"${CONFIG_FILES[@]}"}; do
  while [[ "${config_file}" == ./* ]]; do config_file="${config_file#./}"; done
  case "${config_file}" in
    .env|.env.*)
      if [[ "${config_file}" == */* ]]; then echo '配置文件必须位于项目根目录或 scripts/。' >&2; exit 64; fi
      ;;
    scripts/*.env)
      if [[ "${config_file#scripts/}" == */* ]]; then echo '配置文件必须位于项目根目录或 scripts/。' >&2; exit 64; fi
      ;;
    *) echo '配置路径仅支持项目根目录 .env/.env.* 或 scripts/*.env。' >&2; exit 64 ;;
  esac
  if [[ ! -f "${config_file}" ]]; then echo "指定的配置文件不存在：${config_file}" >&2; exit 2; fi
  DUPLICATE=0
  for selected in ${SELECTED_CONFIGS[@]+"${SELECTED_CONFIGS[@]}"}; do
    if [[ "${selected}" == "${config_file}" ]]; then DUPLICATE=1; fi
  done
  if [[ ${DUPLICATE} -eq 0 ]]; then SELECTED_CONFIGS+=("${config_file}"); fi
done
CONFIG_FILES=(${SELECTED_CONFIGS[@]+"${SELECTED_CONFIGS[@]}"})

if [[ "${MODE}" == dev ]]; then
  if [[ ${START_DEV} -eq 1 ]]; then
    "${COMPOSE[@]}" up -d --wait --no-deps flutter-dev
  fi
  if [[ -z "$("${COMPOSE[@]}" ps --status running -q flutter-dev)" ]]; then
    echo '常驻容器未运行，请先执行 bash scripts/docker_dev.sh up（更新容器入口后需先 build）。' >&2
    exit 2
  fi
fi

export OMAO_RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$"
export OMAO_SOURCE_DIR="${ROOT}/build_output/docker/source/${OMAO_RUN_ID}"
mkdir -p "${OMAO_SOURCE_DIR}"
cleanup() {
  rm -f "${OMAO_SOURCE_DIR}/source.tar.gz" "${OMAO_SOURCE_DIR}/runtime-config.tar"
  rmdir "${OMAO_SOURCE_DIR}"
}
trap cleanup EXIT

# 业务配置作为独立的私有运行时输入传入，不写进源码包、镜像或报告。
# 不在宿主机 source，不把 debug/staging/release 的变量混合导出。
if [[ -n "${CONFIG_FILES[*]+set}" ]]; then
  (
    umask 077
    COPYFILE_DISABLE=1 tar -chf "${OMAO_SOURCE_DIR}/runtime-config.tar" "${CONFIG_FILES[@]}"
  )
fi

if [[ "${TASK}" != doctor ]]; then
  # 仅选取测试所需目录，保留未提交源码；不打包整个仓库或原生二进制。
  INPUTS=(pubspec.yaml analysis_options.yaml dart_test.yaml lib assets test test_support patrol_test tool vendor scripts docs)
  if [[ -f pubspec.lock ]]; then INPUTS+=(pubspec.lock); fi
  COPYFILE_DISABLE=1 tar -czf "${OMAO_SOURCE_DIR}/source.tar.gz" \
    --exclude='.git' --exclude='.dart_tool' --exclude='build' \
    --exclude='.DS_Store' --exclude='._*' \
    --exclude='.pub-cache' --exclude='.pub' --exclude='.gradle' \
    --exclude='.env' --exclude='.env.*' --exclude='*.env' \
    --exclude='*.jks' --exclude='*.keystore' --exclude='*.mobileprovision' \
    --exclude='credentials.json' --exclude='secrets.yaml' \
    --exclude='build.config' \
    --exclude='*.g.dart' --exclude='*.freezed.dart' --exclude='*.mocks.dart' \
    --exclude='.flutter-plugins*' --exclude='local.properties' \
    "${INPUTS[@]}"
fi

STATUS=0
if [[ "${MODE}" == dev ]]; then
  RUN=("${COMPOSE[@]}" exec -T \
    -e "RUN_ID=${OMAO_RUN_ID}" \
    -e "OUTPUT_UID=${OMAO_OUTPUT_UID}" -e "OUTPUT_GID=${OMAO_OUTPUT_GID}" \
    -e "SOURCE_ARCHIVE=/input/${OMAO_RUN_ID}/source.tar.gz" \
    -e "RUNTIME_CONFIG_ARCHIVE=/input/${OMAO_RUN_ID}/runtime-config.tar" \
    -e PERSIST_WORKSPACE=1 flutter-dev /usr/local/bin/omao-test --private-config-v2)
else
  RUN=("${COMPOSE[@]}" run --rm --no-deps -T \
    --name "omao-flutter-${TASK}-${OMAO_RUN_ID}" flutter-test --private-config-v2)
fi
if [[ ${COLOR_ENABLED} -eq 1 && ( "${TASK}" == test || "${TASK}" == check ) ]]; then
  "${RUN[@]}" "${TASK}" "$@" 2>&1 \
    | awk -f "${ROOT}/scripts/docker_test_color.awk" || STATUS=$?
else
  "${RUN[@]}" "${TASK}" "$@" || STATUS=$?
fi
RESULTS="${ROOT}/build_output/docker/results/${OMAO_RUN_ID}"
echo "本轮产物：${RESULTS}"
if [[ "${TASK}" == lock && ${STATUS} -eq 0 ]]; then
  cp "${RESULTS}/pubspec.lock" pubspec.lock
  echo 'pubspec.lock 已更新，请审查并提交。'
fi
if [[ ${OPEN_SHELL} -eq 1 && ${STATUS} -eq 0 ]]; then
  SHELL_ARGS=()
  if [[ ! -t 0 || ! -t 1 ]]; then SHELL_ARGS+=(-T); fi
  "${COMPOSE[@]}" exec ${SHELL_ARGS[@]+"${SHELL_ARGS[@]}"} --user flutter \
    -e HOME=/home/flutter -e "TERM=${TERM:-xterm}" \
    --workdir /workspace/src flutter-dev bash || STATUS=$?
fi
exit "${STATUS}"
