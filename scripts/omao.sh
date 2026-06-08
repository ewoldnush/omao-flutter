#!/bin/bash
#
# OMAO 开发 / 打包统一入口
#
# 用法：
#   bash scripts/omao.sh                         # 默认 run（staging 配置 + debug）
#   bash scripts/omao.sh run [-d <device>] [--clean] [--codegen] [flutter run 参数...]
#   bash scripts/omao.sh build [staging|release] [--type <staging|release>]
#
# 配置：scripts/apk_build.config
# 签名：项目根目录 .env.staging / .env.release（build release 时需要）

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/scripts/apk_build.config"
ANDROID_LOCAL_PROPERTIES="${PROJECT_ROOT}/android/local.properties"
IOS_BUILD_XCCONFIG="${PROJECT_ROOT}/ios/Flutter/BuildAppName.xcconfig"
RUN_CONFIG_TYPE="staging"

# shellcheck source=omao_build_lib.sh
source "${PROJECT_ROOT}/scripts/omao_build_lib.sh"

usage() {
    cat <<'EOF'
用法:
  bash scripts/omao.sh
  bash scripts/omao.sh run [-d <device_id>] [--clean] [--codegen] [flutter run 参数...]
  bash scripts/omao.sh build [staging|release]
  bash scripts/omao.sh build --type <staging|release>

子命令:
  run    本地调试（固定 staging 包名/应用名，debug 模式）
         --clean    运行前执行 flutter clean
         --codegen  运行前执行 build_runner

  build  打 release APK（默认 staging；release 需 .env.release）
         固定执行 clean → pub get → build_runner → flutter build apk
EOF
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

    local keystore_path="${ANDROID_STORE_FILE}"
    if [[ ! -f "${keystore_path}" ]]; then
        echo "[ERR] keystore 不存在: ${keystore_path}" >&2
        exit 1
    fi
}

load_build_config() {
    local config_type="$1"

    COMPANY="$(read_config_value company)"
    VERSION="$(read_config_value version)"
    APPLICATION_ID="$(read_config_value "${config_type}.application_id")"
    APP_NAME="$(read_config_value "${config_type}.app_name")"
    BUILD_NUMBER="$(read_config_value "${config_type}.build_number")"
    BUILD_NUMBER_FLUTTER="${BUILD_NUMBER:-0}"
}

apply_native_build_env() {
    local distribution="$1"
    local application_id="$2"
    local app_name="$3"

    export APK_DISTRIBUTION="${distribution}"
    export TARGET_APPLICATION_ID="${application_id}"
    export APP_DISPLAY_NAME="${app_name}"
}

apply_build_versions() {
    write_ios_build_xcconfig \
        "${IOS_BUILD_XCCONFIG}" \
        "${APP_NAME}" \
        "${VERSION}" \
        "${BUILD_NUMBER_FLUTTER}" \
        "scripts/omao.sh"
    apply_android_build_version_to_local_properties \
        "${ANDROID_LOCAL_PROPERTIES}" \
        "${VERSION}" \
        "${BUILD_NUMBER_FLUTTER}"
}

run_flutter_pub_get() {
    echo "[$(date '+%F %T')] flutter pub get"
    flutter pub get
}

run_build_runner() {
    echo "[$(date '+%F %T')] dart run build_runner build --delete-conflicting-outputs"
    dart run build_runner build --delete-conflicting-outputs
}

run_flutter_clean() {
    echo "[$(date '+%F %T')] flutter clean"
    flutter clean
}

parse_run_args() {
    RUN_CLEAN=0
    RUN_CODEGEN=0
    FLUTTER_RUN_ARGS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            --clean)
                RUN_CLEAN=1
                shift
                ;;
            --codegen)
                RUN_CODEGEN=1
                shift
                ;;
            staging|release)
                echo "[ERR] run 不支持 staging/release，请使用: bash scripts/omao.sh build ${1}" >&2
                exit 1
                ;;
            *)
                FLUTTER_RUN_ARGS+=("$1")
                shift
                ;;
        esac
    done
}

parse_build_args() {
    BUILD_TYPE="staging"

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
            --clean|--codegen|-d)
                echo "[ERR] build 不支持 ${1}，可选参数请用于 run 子命令" >&2
                exit 1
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
        echo "[ERR] build 类型必须是 staging 或 release，当前: ${BUILD_TYPE}" >&2
        exit 1
    fi
}

cmd_run() {
    parse_run_args "$@"

    load_build_config "${RUN_CONFIG_TYPE}"
    load_env_file "${PROJECT_ROOT}/.env.${RUN_CONFIG_TYPE}"
    apply_native_build_env "staging" "${APPLICATION_ID}" "${APP_NAME}"

    if [[ "${RUN_CLEAN}" == "1" ]]; then
        run_flutter_clean
    fi

    run_flutter_pub_get
    apply_build_versions

    if [[ "${RUN_CODEGEN}" == "1" ]]; then
        run_build_runner
    fi

    echo "[$(date '+%F %T')] flutter run (debug, staging config)"
    echo "  company:         ${COMPANY}"
    echo "  app_name:        ${APP_NAME}"
    echo "  application_id:  ${APPLICATION_ID}"
    echo "  version:         ${VERSION}"
    echo "  build_number:    ${BUILD_NUMBER:-<empty>}"

    flutter run "${FLUTTER_RUN_ARGS[@]}"
}

cmd_build() {
    parse_build_args "$@"

    load_build_config "${BUILD_TYPE}"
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

    apply_native_build_env "${BUILD_TYPE}" "${APPLICATION_ID}" "${APP_NAME}"

    run_flutter_clean
    run_flutter_pub_get
    apply_build_versions
    run_build_runner

    echo "[$(date '+%F %T')] flutter build apk --release (type=${BUILD_TYPE})"
    echo "  company:         ${COMPANY}"
    echo "  app_name:        ${APP_NAME}"
    echo "  application_id:  ${APPLICATION_ID}"
    echo "  version:         ${VERSION}"
    echo "  build_number:    ${BUILD_NUMBER:-<empty>}"
    echo "  output:          ${OUTPUT_APK}"

    flutter build apk --release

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
}

main() {
    if [[ $# -eq 0 ]]; then
        cmd_run
        return
    fi

    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        run)
            shift
            cmd_run "$@"
            ;;
        build)
            shift
            cmd_build "$@"
            ;;
        *)
            cmd_run "$@"
            ;;
    esac
}

cd "${PROJECT_ROOT}"

if [[ ! -f "${CONFIG_FILE}" ]]; then
    echo "[ERR] 配置文件不存在: ${CONFIG_FILE}" >&2
    exit 1
fi

main "$@"
