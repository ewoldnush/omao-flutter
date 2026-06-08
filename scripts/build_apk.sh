#!/bin/bash
#
# 用法：
#   bash scripts/build_apk.sh                  # 默认 staging
#   bash scripts/build_apk.sh staging
#   bash scripts/build_apk.sh --type staging
#
# 配置：scripts/apk_build.config（包名、版本号等）
# 签名：项目根目录 .env.staging / .env.release（存在则加载；staging 用 debug 临时签名）

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/scripts/apk_build.config"
BUILD_TYPE="staging"

usage() {
    cat <<'EOF'
用法: bash scripts/build_apk.sh [staging|release]
      bash scripts/build_apk.sh --type <staging|release>

  staging  临时 debug 签名，包名 com.erotouch.omao.staging（默认）
  release  正式签名（.env.release），包名 com.erotouch.omao
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            --type)
                shift
                BUILD_TYPE="${1:-}"
                ;;
            staging|release)
                BUILD_TYPE="$1"
                ;;
            *)
                echo "[ERR] 未知参数: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
        shift
    done

    if [[ "${BUILD_TYPE}" != "staging" && "${BUILD_TYPE}" != "release" ]]; then
        echo "[ERR] 打包类型必须是 staging 或 release，当前: ${BUILD_TYPE}" >&2
        exit 1
    fi
}

read_config_value() {
    local key="$1"
    local line
    line="$(grep -E "^${key}=" "${CONFIG_FILE}" | tail -n 1 || true)"
    if [[ -z "${line}" ]]; then
        echo "[ERR] 配置项缺失: ${key}（${CONFIG_FILE}）" >&2
        exit 1
    fi
    echo "${line#*=}"
}

expand_output_template() {
    local template="$1"
    template="${template//\{version\}/${VERSION}}"
    template="${template//\{build_number\}/${BUILD_NUMBER}}"
    template="${template//\{timestamp\}/${TIMESTAMP}}"
    echo "${template}"
}

load_env_file() {
    local env_file="$1"
    if [[ ! -f "${env_file}" ]]; then
        echo "[$(date '+%F %T')] 未找到 ${env_file}，跳过加载"
        return 0
    fi

    echo "[$(date '+%F %T')] 加载 ${env_file}"
    set -a
    # shellcheck disable=SC1090
    source "${env_file}"
    set +a
}

validate_release_signing() {
    local missing=()
    for var in ANDROID_STORE_FILE ANDROID_STORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
        if [[ -z "${!var:-}" ]]; then
            missing+=("${var}")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[ERR] release 打包缺少签名环境变量: ${missing[*]}" >&2
        echo "      请复制 scripts/env.release.template 为 .env.release 并填写" >&2
        exit 1
    fi

    local keystore_path="${PROJECT_ROOT}/android/${ANDROID_STORE_FILE}"
    if [[ ! -f "${keystore_path}" ]]; then
        echo "[ERR] keystore 不存在: ${keystore_path}" >&2
        exit 1
    fi
}

parse_args "$@"
cd "${PROJECT_ROOT}"

if [[ ! -f "${CONFIG_FILE}" ]]; then
    echo "[ERR] 配置文件不存在: ${CONFIG_FILE}" >&2
    exit 1
fi

COMPANY="$(read_config_value company)"
VERSION="$(read_config_value version)"
APPLICATION_ID="$(read_config_value "${BUILD_TYPE}.application_id")"
APP_NAME="$(read_config_value "${BUILD_TYPE}.app_name")"
BUILD_NUMBER="$(read_config_value "${BUILD_TYPE}.build_number")"
BUILD_NUMBER_FLUTTER="${BUILD_NUMBER:-0}"
TIMESTAMP="$(date '+%Y%m%d%H%M%S')"

OUTPUT_DIR_REL="$(expand_output_template "$(read_config_value "${BUILD_TYPE}.output_dir")")"
OUTPUT_FILENAME="$(expand_output_template "$(read_config_value "${BUILD_TYPE}.output_filename")")"
OUTPUT_DIR="${PROJECT_ROOT}/${OUTPUT_DIR_REL}"
OUTPUT_APK="${OUTPUT_DIR}/${OUTPUT_FILENAME}"
FLUTTER_APK="${PROJECT_ROOT}/build/app/outputs/flutter-apk/app-release.apk"

load_env_file "${PROJECT_ROOT}/.env.${BUILD_TYPE}"

if [[ "${BUILD_TYPE}" == "release" ]]; then
    validate_release_signing
fi

echo "[$(date '+%F %T')] flutter clean"
flutter clean

echo "[$(date '+%F %T')] flutter pub get"
flutter pub get

echo "[$(date '+%F %T')] dart run build_runner build --delete-conflicting-outputs"
dart run build_runner build --delete-conflicting-outputs

IOS_APP_NAME_XCCONFIG="${PROJECT_ROOT}/ios/Flutter/BuildAppName.xcconfig"
cat > "${IOS_APP_NAME_XCCONFIG}" <<EOF
// 由 scripts/build_apk.sh 根据 apk_build.config 生成，勿手动编辑
INFOPLIST_KEY_CFBundleDisplayName=${APP_NAME}
INFOPLIST_KEY_CFBundleName=${APP_NAME}
EOF

echo "[$(date '+%F %T')] flutter build apk --release (type=${BUILD_TYPE})"
echo "  company:         ${COMPANY}"
echo "  app_name:        ${APP_NAME}"
echo "  application_id:  ${APPLICATION_ID}"
echo "  version:         ${VERSION}"
echo "  build_number:    ${BUILD_NUMBER:-<empty>}"
echo "  output:          ${OUTPUT_APK}"

# Flutter 新版不再把 `-- -P...` 透传给 Gradle，改由环境变量注入
export APK_DISTRIBUTION="${BUILD_TYPE}"
export TARGET_APPLICATION_ID="${APPLICATION_ID}"
export APP_DISPLAY_NAME="${APP_NAME}"

flutter build apk --release \
    --build-name="${VERSION}" \
    --build-number="${BUILD_NUMBER_FLUTTER}"

if [[ ! -f "${FLUTTER_APK}" ]]; then
    echo "[ERR] APK 未生成: ${FLUTTER_APK}" >&2
    exit 1
fi

mkdir -p "${OUTPUT_DIR}"
cp "${FLUTTER_APK}" "${OUTPUT_APK}"

SIZE="$(du -h "${OUTPUT_APK}" | awk '{print $1}')"
echo
echo "================================================================"
echo " ✓ APK ready: ${OUTPUT_APK}"
echo "   type:    ${BUILD_TYPE}"
echo "   company: ${COMPANY}"
echo "   size:    ${SIZE}"
echo "================================================================"
