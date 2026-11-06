#!/usr/bin/env bash
set -euo pipefail

# Old images reject this marker before reading any sensitive input archive.
if [[ "${1:-}" == --private-config-v2 ]]; then shift; fi

if [[ "${1:-}" == serve ]]; then
  mkdir -p /workspace/src /cache/pub
  chown flutter:flutter /workspace /workspace/src /cache/pub
  python3 /usr/local/lib/omao/runtime_config.py prune
  echo '常驻 Flutter 开发容器已启动，工作区：/workspace/src'
  exec gosu flutter sleep infinity
fi

if [[ "${1:-}" != --worker ]]; then
  TASK="${1:-doctor}"
  case "${TASK}" in doctor|lock|codegen|analyze|test|check|sync|exec) ;; *) exit 64 ;; esac
  RUN_ID="${RUN_ID:-manual}"
  [[ "${RUN_ID}" =~ ^[A-Za-z0-9_-]+$ ]] || exit 64
  [[ "${OUTPUT_UID:-1000}" =~ ^[0-9]+$ && "${OUTPUT_GID:-1000}" =~ ^[0-9]+$ ]] || exit 64
  export RESULT_DIR="/output/${RUN_ID}"
  mkdir -p /workspace /cache/pub "${RESULT_DIR}"
  chown flutter:flutter /workspace /cache/pub "${RESULT_DIR}"
  # 同一个 Compose 项目串行使用工作区，防止同时删除另一轮生成文件。
  exec 9>/workspace/.task.lock
  if ! flock -n 9; then
    echo '已有任务占用容器工作区，请等待该任务结束。' >&2
    exit 2
  fi
  finish() {
    local status=$?
    trap - EXIT
    printf '%s\n' "${status}" > "${RESULT_DIR}/exit-code.txt"
    chown -R "${OUTPUT_UID:-1000}:${OUTPUT_GID:-1000}" "${RESULT_DIR}"
    exit "${status}"
  }
  trap finish EXIT
  # Fail closed if an old Compose configuration has no private memory mount.
  if [[ "$(stat -f -c %T /run/omao-config 2>/dev/null)" != tmpfs ]]; then
    echo '缺少私有 tmpfs 配置目录，请更新镜像和 Compose 后重新 up。' >&2
    exit 2
  fi
  python3 /usr/local/lib/omao/runtime_config.py prepare "${RUNTIME_CONFIG_ARCHIVE:-/input/runtime-config.tar}"
  gosu flutter env HOME=/home/flutter /usr/local/bin/omao-test --worker "$@"
  exit 0
fi

shift
TASK="${1:-doctor}"
shift
exec > >(tee "${RESULT_DIR}/console.log") 2>&1
flutter --version --machine > "${RESULT_DIR}/flutter-version.json"
dart --version
python3 -c 'import sqlite3; print("SQLite:", sqlite3.sqlite_version)'
if [[ "${TASK}" == doctor ]]; then
  flutter --version
  echo 'Flutter 测试环境可用；普通测试无需 Android SDK、Xcode 或设备。'
  exit 0
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT
SOURCE_ARCHIVE="${SOURCE_ARCHIVE:-/input/source.tar.gz}"
tar -xzf "${SOURCE_ARCHIVE}" -C "${STAGING}"
sha256sum "${SOURCE_ARCHIVE}" > "${RESULT_DIR}/source-sha256.txt"
mkdir -p /workspace/src
if [[ "${PERSIST_WORKSPACE:-0}" == 1 ]]; then
  # 保留生成器的资产图、构建缓存和生成文件，后续 build_runner 增量更新。
  rsync -a --checksum --delete \
    --exclude='.dart_tool/' --exclude='build/' \
    --exclude='.flutter-plugins*' --exclude='.packages' \
    --exclude='*.g.dart' --exclude='*.freezed.dart' --exclude='*.mocks.dart' \
    "${STAGING}/" /workspace/src/
else
  rsync -a --delete "${STAGING}/" /workspace/src/
fi
cd /workspace/src

python3 /usr/local/lib/omao/runtime_config.py link

if [[ "${TASK}" == sync ]]; then
  echo '源码已同步到 /workspace/src，常驻构建缓存已保留。'
  exit 0
fi
if [[ "${TASK}" == exec ]]; then
  if [[ $# -eq 0 ]]; then echo 'exec 需要指定命令。' >&2; exit 64; fi
  "$@"
  exit 0
fi

if [[ "${TASK}" == lock ]]; then
  flutter pub get
  cp pubspec.lock "${RESULT_DIR}/pubspec.lock"
  exit 0
fi
flutter pub get --enforce-lockfile
dart run tool/generate_controller_official_catalog_migration_index.dart
dart run build_runner build --delete-conflicting-outputs
if [[ "${TASK}" == codegen ]]; then exit 0; fi

STATUS=0
if [[ "${TASK}" == analyze || "${TASK}" == check ]]; then
  flutter analyze --no-pub 2>&1 | tee "${RESULT_DIR}/analyze.log" || STATUS=$?
  printf '%s\n' "${STATUS}" > "${RESULT_DIR}/analyze-exit-code.txt"
fi
if [[ "${TASK}" == test || "${TASK}" == check ]]; then
  # 追加参数不能覆盖固定的素材排除策略和报告路径。
  for arg in "$@"; do
    case "${arg}" in
      --tags*|--exclude-tags*|--file-reporter*|--reporter*|-r|--machine)
        echo "不允许覆盖测试筛选或报告配置：${arg}" >&2; exit 64 ;;
    esac
  done
  TEST_STATUS=0
  flutter test --no-pub --exclude-tags real-fixture --reporter expanded \
    --file-reporter "json:${RESULT_DIR}/tests.jsonl" "$@" \
    2>&1 | tee "${RESULT_DIR}/test.log" || TEST_STATUS=$?
  printf '%s\n' "${TEST_STATUS}" > "${RESULT_DIR}/test-exit-code.txt"
  if [[ ${TEST_STATUS} -ne 0 ]]; then STATUS=${TEST_STATUS}; fi
fi
exit "${STATUS}"
