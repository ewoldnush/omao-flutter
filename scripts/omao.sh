#!/bin/bash
#
# OMAO 开发 / 打包统一入口
#
# 用法：
#   bash scripts/omao.sh                              # 默认 run（staging + debug）
#   bash scripts/omao.sh run [-d <device>] [--clean] [--codegen] [--catalog-index] [--update-check-url <URL>] [--api-base-url <URL>]
#   bash scripts/omao.sh build <android|ios|all> [staging|release|debug]
#
# 配置：scripts/build.config
# 签名：.env.debug（macOS run / iOS 真机）/ .env.staging、.env.release（build，由 scripts/env.template 复制）

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/scripts/build.config"
ANDROID_LOCAL_PROPERTIES="${PROJECT_ROOT}/android/local.properties"
IOS_BUILD_XCCONFIG="${PROJECT_ROOT}/ios/Flutter/BuildAppName.xcconfig"
IOS_SIGNING_DEBUG_XCCONFIG="${PROJECT_ROOT}/ios/Flutter/Signing.Debug.xcconfig"
RUN_CONFIG_TYPE="staging"
RUN_ENV_FILE="${PROJECT_ROOT}/.env.debug"
RUN_ENTRYPOINT="lib/main_debug.dart"

# shellcheck source=omao_build_lib.sh
source "${PROJECT_ROOT}/scripts/omao_build_lib.sh"

usage() {
    cat <<'EOF'
用法:
  bash scripts/omao.sh
  bash scripts/omao.sh run [-d <device_id>] [--clean] [--codegen] [--catalog-index] [--update-check-url <URL>] [--api-base-url <URL>] [flutter run 参数...]
  bash scripts/omao.sh build <android|ios|all> [staging|release|debug]
  bash scripts/omao.sh build --platform <android|ios|all> --type <staging|release> [--debug]

子命令:
  run    本地调试（固定 staging 包名/应用名，debug 模式；入口为 lib/main_debug.dart）
         Android 使用 debug 临时签名，无需 .env.debug
         macOS 上会 patch Unity iOS IL2CPP，且需 .env.debug（iOS 真机签名）
         --clean    运行前执行 flutter clean
         --codegen  运行前执行 build_runner
         --catalog-index
                    运行前从官方目录 JSON 生成 SQLite 迁移索引；默认不执行。
         --update-check-url <URL>
                    仅覆盖检查更新接口；其他接口仍使用 staging 服务。
                    例：http://192.168.1.10:8787/app/check-update
         --api-base-url <URL>
                    仅覆盖 Debug App 的完整业务 API 根地址；Release/Profile 忽略。
                    例：http://127.0.0.1:8788/api

  build  打包（必须显式指定平台，默认 staging）
         android / apk  → Android APK
         ios            → iOS IPA（需 .env.* 中 iOS 签名段）
         all            → 先 Android 后 iOS
         固定执行 clean → pub get → 官方目录迁移索引生成 → build_runner → flutter build
         android debug  → 使用 staging 配置和 lib/main_debug.dart 打 Debug APK
         --no-clean / --locked / --no-codegen 可分别跳过清理、严格检查锁文件或跳过代码生成
         --clean / --pub-get / --codegen 可显式选择默认行为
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
    local platform="$2"
    local ext="$3"
    local output_type="${BUILD_TYPE}"
    if [[ "${BUILD_MODE:-release}" == "debug" ]]; then
        output_type="debug"
    fi
    template="${template//\{appType\}/${output_type}}"
    template="${template//\{version\}/${VERSION}}"
    template="${template//\{build_number\}/${BUILD_NUMBER}}"
    template="${template//\{timestamp\}/${TIMESTAMP}}"
    template="${template//\{platform\}/${platform}}"
    template="${template//\{ext\}/${ext}}"
    echo "${template}"
}

resolve_output_paths() {
    local platform="$1"
    local ext="$2"

    OUTPUT_DIR_REL="$(expand_output_template "$(read_config_value output_dir)" "${platform}" "${ext}")"
    OUTPUT_FILENAME="$(expand_output_template "$(read_config_value output_filename)" "${platform}" "${ext}")"
    OUTPUT_DIR="${PROJECT_ROOT}/${OUTPUT_DIR_REL}"
    OUTPUT_ARTIFACT="${OUTPUT_DIR}/${OUTPUT_FILENAME}"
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

require_env_file() {
    local env_file="$1"
    local hint="$2"

    if [[ ! -f "${env_file}" ]]; then
        echo "[ERR] 缺少 ${env_file}" >&2
        echo "      ${hint}" >&2
        exit 1
    fi

    load_env_file "${env_file}"
}

validate_android_release_signing() {
    local missing=()
    for var in ANDROID_STORE_FILE ANDROID_STORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
        if [[ -z "${!var:-}" ]]; then
            missing+=("${var}")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[ERR] Android release 打包缺少签名环境变量: ${missing[*]}" >&2
        echo "      请复制 scripts/env.template 为 .env.release 并填写" >&2
        exit 1
    fi

    local keystore_path="${ANDROID_STORE_FILE}"
    if [[ "${keystore_path}" != /* ]]; then
        keystore_path="${PROJECT_ROOT}/android/${keystore_path}"
    fi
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

run_controller_official_catalog_migration_index_generator() {
    echo "[$(date '+%F %T')] dart run tool/generate_controller_official_catalog_migration_index.dart"
    dart run tool/generate_controller_official_catalog_migration_index.dart
}

run_flutter_clean() {
    echo "[$(date '+%F %T')] flutter clean"
    flutter clean
}

prepare_build_pipeline() {
    load_build_config "${BUILD_TYPE}"
    TIMESTAMP="$(date '+%Y%m%d%H%M%S')"
    load_env_file "${PROJECT_ROOT}/.env.${BUILD_TYPE}"
    if [[ -n "${OMAO_ANDROID_KEYSTORE_OVERRIDE:-}" ]]; then
        export ANDROID_STORE_FILE="${OMAO_ANDROID_KEYSTORE_OVERRIDE}"
    fi
    apply_native_build_env "${BUILD_TYPE}" "${APPLICATION_ID}" "${APP_NAME}"

    if [[ "${BUILD_CLEAN:-1}" == 1 ]]; then run_flutter_clean; fi
    if [[ "${BUILD_LOCKED:-0}" == 1 ]]; then flutter pub get --enforce-lockfile; else run_flutter_pub_get; fi
    apply_build_versions
    run_controller_official_catalog_migration_index_generator
    if [[ "${BUILD_CODEGEN:-1}" == 1 ]]; then run_build_runner; fi
}

print_build_banner() {
    local platform_label="$1"
    echo "[$(date '+%F %T')] build ${platform_label} (type=${BUILD_TYPE})"
    echo "  company:         ${COMPANY}"
    echo "  app_name:        ${APP_NAME}"
    echo "  application_id:  ${APPLICATION_ID}"
    echo "  version:         ${VERSION}"
    echo "  build_number:    ${BUILD_NUMBER:-<empty>}"
    echo "  output:          ${OUTPUT_ARTIFACT}"
}

parse_run_args() {
    RUN_CLEAN=0
    RUN_CODEGEN=0
    RUN_CATALOG_INDEX=0
    RUN_UPDATE_CHECK_URL="${OMAO_UPDATE_CHECK_URL:-}"
    RUN_API_BASE_URL="${OMAO_API_BASE_URL:-}"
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
            --catalog-index)
                RUN_CATALOG_INDEX=1
                shift
                ;;
            --update-check-url)
                shift
                RUN_UPDATE_CHECK_URL="${1:-}"
                if [[ -z "${RUN_UPDATE_CHECK_URL}" ]]; then
                    echo "[ERR] --update-check-url 必须提供完整 URL" >&2
                    exit 1
                fi
                shift
                ;;
            --api-base-url)
                shift
                RUN_API_BASE_URL="${1:-}"
                if [[ -z "${RUN_API_BASE_URL}" ]]; then
                    echo "[ERR] --api-base-url 必须提供完整 URL" >&2
                    exit 1
                fi
                shift
                ;;
            android|apk|ios|all|staging|release|android/|apk/|ios/|all/)
                reject_run_platform_token "$1"
                ;;
            *)
                FLUTTER_RUN_ARGS+=("$1")
                shift
                ;;
        esac
    done
}

parse_build_args() {
    BUILD_PLATFORM=""
    BUILD_TYPE="staging"
    BUILD_MODE="release"
    BUILD_CLEAN=1
    BUILD_LOCKED=0
    BUILD_CODEGEN=1

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            --platform)
                shift
                case "${1:-}" in
                    android|apk)
                        BUILD_PLATFORM="apk"
                        ;;
                    ios)
                        BUILD_PLATFORM="ios"
                        ;;
                    all)
                        BUILD_PLATFORM="all"
                        ;;
                    *)
                        BUILD_PLATFORM="${1:-}"
                        ;;
                esac
                ;;
            --type)
                shift
                BUILD_TYPE="${1:-}"
                ;;
            --debug)
                BUILD_MODE="debug"
                ;;
            android|apk)
                BUILD_PLATFORM="apk"
                ;;
            ios)
                BUILD_PLATFORM="ios"
                ;;
            all)
                BUILD_PLATFORM="all"
                ;;
            staging|release)
                BUILD_TYPE="$1"
                ;;
            debug)
                BUILD_TYPE="staging"
                BUILD_MODE="debug"
                ;;
            --clean) BUILD_CLEAN=1 ;;
            --no-clean) BUILD_CLEAN=0 ;;
            --pub-get) BUILD_LOCKED=0 ;;
            --locked) BUILD_LOCKED=1 ;;
            --codegen) BUILD_CODEGEN=1 ;;
            --no-codegen) BUILD_CODEGEN=0 ;;
            *)
                echo "[ERR] 未知参数: $1" >&2
                usage >&2
                exit 1
                ;;
        esac
        shift
    done

    if [[ -z "${BUILD_PLATFORM}" ]]; then
        echo "[ERR] build 必须指定平台: android、ios 或 all" >&2
        echo "      示例: bash scripts/omao.sh build android staging" >&2
        echo "            bash scripts/omao.sh build ios release" >&2
        exit 1
    fi

    if [[ "${BUILD_TYPE}" != "staging" && "${BUILD_TYPE}" != "release" ]]; then
        echo "[ERR] build 类型必须是 staging 或 release，当前: ${BUILD_TYPE}" >&2
        exit 1
    fi

    if [[ "${BUILD_MODE}" == "debug" && "${BUILD_PLATFORM}" != "apk" ]]; then
        echo "[ERR] debug 构建目前只支持 Android APK" >&2
        exit 1
    fi

    if [[ "${BUILD_MODE}" == "debug" && "${BUILD_TYPE}" != "staging" ]]; then
        echo "[ERR] debug 构建固定使用 staging 配置，不能与 release 类型组合" >&2
        exit 1
    fi

    if [[ "${BUILD_PLATFORM}" != "apk" && "${BUILD_PLATFORM}" != "ios" && "${BUILD_PLATFORM}" != "all" ]]; then
        echo "[ERR] build 平台必须是 android、ios 或 all，当前: ${BUILD_PLATFORM}" >&2
        exit 1
    fi
}

# 本地模拟服务指向开发机环回地址时，让 Android 真机的同端口反向转发到开发机。
# 适用于 WSL2：无需暴露 WSL 内网 IP 或配置防火墙。
setup_local_reverse() {
    local url="$1"
    local label="$2"
    if [[ -z "${url}" ]]; then
        return 0
    fi
    if [[ ! "${url}" =~ ^https?://(127\.0\.0\.1|localhost)(:([0-9]+))? ]]; then
        return 0
    fi

    local port="${BASH_REMATCH[3]:-80}"
    if adb reverse "tcp:${port}" "tcp:${port}" >/dev/null 2>&1; then
        echo "[$(date '+%F %T')] ${label}端口转发就绪: 设备 127.0.0.1:${port} -> 本机"
    else
        echo "[WARN] ${label} adb reverse tcp:${port} 失败；请确认仅连接一台状态为 device 的 Android 真机" >&2
    fi
}

apply_ios_debug_signing() {
    prepare_ios_debug_signing "${PROJECT_ROOT}" "${APPLICATION_ID}"
    write_ios_signing_xcconfig \
        "${IOS_SIGNING_DEBUG_XCCONFIG}" \
        "${IOS_SIGNING_STYLE}" \
        "${IOS_TEAM_ID}" \
        "${IOS_BUNDLE_ID}" \
        "${IOS_PROVISIONING_PROFILE_NAME:-}" \
        "${IOS_SIGNING_CERTIFICATE:-Apple Development}" \
        "scripts/omao.sh"

    echo "[$(date '+%F %T')] iOS debug signing"
    echo "  ios_signing_style: ${IOS_SIGNING_STYLE}"
    echo "  ios_team:          ${IOS_TEAM_ID}"
    echo "  ios_bundle_id:     ${IOS_BUNDLE_ID}"

    if [[ "${IOS_SIGNING_STYLE}" == "manual" ]]; then
        if [[ -n "${IOS_PROVISIONING_PROFILE_FILE:-}" ]]; then
            echo "  ios_profile_file:  ${IOS_PROVISIONING_PROFILE_FILE}"
        fi
        echo "  ios_profile_name:  ${IOS_PROVISIONING_PROFILE_NAME:-}"
        echo "  ios_cert:          ${IOS_SIGNING_CERTIFICATE:-Apple Development}"
    fi
}

cmd_run() {
    parse_run_args "$@"

    load_build_config "${RUN_CONFIG_TYPE}"
    apply_native_build_env "staging" "${APPLICATION_ID}" "${APP_NAME}"

    if [[ "${RUN_CLEAN}" == "1" ]]; then
        run_flutter_clean
    fi

    run_flutter_pub_get
    apply_build_versions

    if [[ "$(uname -s)" == "Darwin" ]]; then
        require_env_file \
            "${RUN_ENV_FILE}" \
            "请复制 scripts/env.template 为 .env.debug 并填写 iOS debug 签名段"
        run_patch_unity_ios "${PROJECT_ROOT}"
        apply_ios_debug_signing
    fi

    if [[ "${RUN_CODEGEN}" == "1" ]]; then
        run_build_runner
    fi

    if [[ "${RUN_CATALOG_INDEX}" == "1" ]]; then
        run_controller_official_catalog_migration_index_generator
    fi

    echo "[$(date '+%F %T')] flutter run (debug, staging config)"
    echo "  entrypoint:      ${RUN_ENTRYPOINT}"
    echo "  company:         ${COMPANY}"
    echo "  app_name:        ${APP_NAME}"
    echo "  application_id:  ${APPLICATION_ID}"
    echo "  version:         ${VERSION}"
    echo "  build_number:    ${BUILD_NUMBER:-<empty>}"
    if [[ -n "${RUN_UPDATE_CHECK_URL}" ]]; then
        echo "  update_check:    ${RUN_UPDATE_CHECK_URL}"
        FLUTTER_RUN_ARGS+=("--dart-define=OMAO_UPDATE_CHECK_URL=${RUN_UPDATE_CHECK_URL}")
        FLUTTER_RUN_ARGS+=("--dart-define=OMAO_ENABLE_LOCAL_UPDATE_CHECK_OVERRIDE=true")
        setup_local_reverse "${RUN_UPDATE_CHECK_URL}" "更新模拟服务"
    fi
    if [[ -n "${RUN_API_BASE_URL}" ]]; then
        echo "  api_base_url:    ${RUN_API_BASE_URL}"
        FLUTTER_RUN_ARGS+=("--dart-define=OMAO_API_BASE_URL=${RUN_API_BASE_URL}")
        FLUTTER_RUN_ARGS+=("--dart-define=OMAO_ENABLE_LOCAL_API_BASE_URL_OVERRIDE=true")
        setup_local_reverse "${RUN_API_BASE_URL}" "API header mock"
    fi

    if ((${#FLUTTER_RUN_ARGS[@]} > 0)); then
        flutter run -t "${RUN_ENTRYPOINT}" "${FLUTTER_RUN_ARGS[@]}"
    else
        flutter run -t "${RUN_ENTRYPOINT}"
    fi
}

cmd_build_apk() {
    resolve_output_paths "apk" "apk"

    if [[ "${BUILD_MODE}" == "release" && "${BUILD_TYPE}" == "release" ]]; then
        validate_android_release_signing
    fi

    print_build_banner "android (${BUILD_MODE})"
    if [[ "${BUILD_MODE}" == "debug" ]]; then
        flutter build apk --debug -t "${RUN_ENTRYPOINT}"
    else
        flutter build apk --release
    fi

    local flutter_apk
    if [[ "${BUILD_MODE}" == "debug" ]]; then
        flutter_apk="${PROJECT_ROOT}/build/app/outputs/flutter-apk/app-debug.apk"
    else
        flutter_apk="${PROJECT_ROOT}/build/app/outputs/flutter-apk/app-release.apk"
    fi
    if [[ ! -f "${flutter_apk}" ]]; then
        echo "[ERR] APK 未生成: ${flutter_apk}" >&2
        exit 1
    fi

    mkdir -p "${OUTPUT_DIR}"
    cp "${flutter_apk}" "${OUTPUT_ARTIFACT}"
    if [[ -n "${OMAO_ARTIFACT_MANIFEST:-}" ]]; then
        printf '%s\n' "${OUTPUT_ARTIFACT}" > "${OMAO_ARTIFACT_MANIFEST}"
    fi

    local size
    size="$(du -h "${OUTPUT_ARTIFACT}" | awk '{print $1}')"
    echo
    echo "================================================================"
    echo " ✓ APK ready: ${OUTPUT_ARTIFACT}"
    echo "   type:    ${BUILD_TYPE} (${BUILD_MODE})"
    echo "   company: ${COMPANY}"
    echo "   size:    ${size}"
    echo "================================================================"
}

cmd_build_ios() {
    resolve_output_paths "ios" "ipa"
    prepare_ios_signing "${PROJECT_ROOT}"

    local archive_path="${PROJECT_ROOT}/build/ios/archive/Runner.xcarchive"
    local export_dir="${PROJECT_ROOT}/build/ios/ipa"
    local export_options="${PROJECT_ROOT}/build/ios/ExportOptions.generated.plist"

    write_ios_export_options_plist \
        "${export_options}" \
        "${IOS_TEAM_ID}" \
        "${IOS_BUNDLE_ID}" \
        "${IOS_PROVISIONING_PROFILE_UUID}" \
        "${IOS_SIGNING_CERTIFICATE}" \
        "${IOS_EXPORT_METHOD}"

    print_build_banner "ios"
    echo "  ios_team:        ${IOS_TEAM_ID}"
    echo "  ios_bundle_id:   ${IOS_BUNDLE_ID}"
    if [[ -n "${IOS_PROVISIONING_PROFILE_FILE:-}" ]]; then
        echo "  ios_profile_file: ${IOS_PROVISIONING_PROFILE_FILE}"
    fi
    echo "  ios_cert:        ${IOS_SIGNING_CERTIFICATE}"
    echo "  ios_method:      ${IOS_EXPORT_METHOD}"

    run_patch_unity_ios "${PROJECT_ROOT}"
    run_flutter_build_ipa_no_codesign

    run_xcodebuild_export_ipa \
        "${archive_path}" \
        "${export_options}" \
        "${export_dir}"

    local exported_ipa
    exported_ipa="$(find_exported_ipa "${export_dir}")"
    if [[ -z "${exported_ipa}" || ! -f "${exported_ipa}" ]]; then
        echo "[ERR] export 完成但找不到 .ipa；请查看 ${export_dir}/Packaging.log" >&2
        exit 1
    fi

    mkdir -p "${OUTPUT_DIR}"
    cp "${exported_ipa}" "${OUTPUT_ARTIFACT}"

    local size
    size="$(du -h "${OUTPUT_ARTIFACT}" | awk '{print $1}')"
    echo
    echo "================================================================"
    echo " ✓ IPA ready: ${OUTPUT_ARTIFACT}"
    echo "   type:    ${BUILD_TYPE}"
    echo "   company: ${COMPANY}"
    echo "   size:    ${size}"
    echo "================================================================"
}

cmd_build() {
    parse_build_args "$@"

    case "${BUILD_PLATFORM}" in
        apk)
            prepare_build_pipeline
            cmd_build_apk
            ;;
        ios)
            prepare_build_pipeline
            cmd_build_ios
            ;;
        all)
            prepare_build_pipeline
            cmd_build_apk
            echo
            cmd_build_ios
            ;;
    esac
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
