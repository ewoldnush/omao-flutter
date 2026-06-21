#!/bin/bash
# omao.sh 构建配置写入工具

merge_local_property() {
    local file="$1"
    local key="$2"
    local value="$3"

    touch "${file}"

    if grep -q "^${key}=" "${file}" 2>/dev/null; then
        local tmp
        tmp="$(mktemp)"
        while IFS= read -r line || [[ -n "${line}" ]]; do
            if [[ "${line}" == "${key}="* ]]; then
                echo "${key}=${value}"
            else
                echo "${line}"
            fi
        done < "${file}" > "${tmp}"
        mv "${tmp}" "${file}"
    else
        if [[ -s "${file}" ]] && [[ -n "$(tail -c 1 "${file}")" ]]; then
            printf '\n' >> "${file}"
        fi
        echo "${key}=${value}" >> "${file}"
    fi
}

write_ios_build_xcconfig() {
    local xcconfig_file="$1"
    local app_name="$2"
    local version_name="$3"
    local build_number="$4"
    local generated_by="$5"

    cat > "${xcconfig_file}" <<EOF
// 由 ${generated_by} 根据 build.config 生成，勿手动编辑
FLUTTER_BUILD_NAME=${version_name}
FLUTTER_BUILD_NUMBER=${build_number}
INFOPLIST_KEY_CFBundleDisplayName=${app_name}
INFOPLIST_KEY_CFBundleName=${app_name}
EOF
}

apply_android_build_version_to_local_properties() {
    local props_file="$1"
    local version_name="$2"
    local build_number="$3"

    merge_local_property "${props_file}" "omao.versionName" "${version_name}"
    merge_local_property "${props_file}" "omao.versionCode" "${build_number}"
    echo "[$(date '+%F %T')] 写入 ${props_file}: omao.versionName=${version_name}, omao.versionCode=${build_number}"
}

write_ios_export_options_plist() {
    local output_path="$1"
    local team_id="$2"
    local bundle_id="$3"
    local profile_uuid="$4"
    local signing_certificate="$5"
    local export_method="$6"

    mkdir -p "$(dirname "${output_path}")"
    cat > "${output_path}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>export</string>
	<key>manageAppVersionAndBuildNumber</key>
	<true/>
	<key>method</key>
	<string>${export_method}</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>${bundle_id}</key>
		<string>${profile_uuid}</string>
	</dict>
	<key>signingCertificate</key>
	<string>${signing_certificate}</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>stripSwiftSymbols</key>
	<true/>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF
}

resolve_ios_provisioning_profile_path() {
    local project_root="$1"
    local profile_path="${IOS_PROVISIONING_PROFILE_FILE}"

    if [[ "${profile_path}" != /* ]]; then
        profile_path="${project_root}/${profile_path}"
    fi

    if [[ ! -f "${profile_path}" ]]; then
        echo "[ERR] iOS 描述文件不存在: ${profile_path}" >&2
        exit 1
    fi

    echo "${profile_path}"
}

extract_provisioning_profile_uuid() {
    local profile_file="$1"
    local uuid

    uuid="$(
        security cms -D -i "${profile_file}" 2>/dev/null \
            | plutil -extract UUID raw - 2>/dev/null \
            || true
    )"

    if [[ -z "${uuid}" ]]; then
        echo "[ERR] 无法从描述文件解析 UUID: ${profile_file}" >&2
        exit 1
    fi

    echo "${uuid}"
}

extract_provisioning_profile_name() {
    local profile_file="$1"
    local name

    name="$(
        security cms -D -i "${profile_file}" 2>/dev/null \
            | plutil -extract Name raw - 2>/dev/null \
            || true
    )"

    if [[ -z "${name}" ]]; then
        echo "[ERR] 无法从描述文件解析 Name: ${profile_file}" >&2
        exit 1
    fi

    echo "${name}"
}

normalize_ios_signing_style() {
    local style="${1:-manual}"
    style="$(echo "${style}" | tr '[:upper:]' '[:lower:]')"
    case "${style}" in
        automatic|auto)
            echo "automatic"
            ;;
        manual)
            echo "manual"
            ;;
        *)
            echo "[ERR] IOS_SIGNING_STYLE 必须是 automatic 或 manual，当前: ${1}" >&2
            exit 1
            ;;
    esac
}

write_ios_signing_xcconfig() {
    local xcconfig_file="$1"
    local signing_style="$2"
    local team_id="$3"
    local bundle_id="$4"
    local profile_specifier="$5"
    local signing_certificate="$6"
    local generated_by="$7"

    if [[ "${signing_style}" == "automatic" ]]; then
        cat > "${xcconfig_file}" <<EOF
// 由 ${generated_by} 根据 .env.debug 生成，勿手动编辑
CODE_SIGN_STYLE = Automatic
DEVELOPMENT_TEAM = ${team_id}
PRODUCT_BUNDLE_IDENTIFIER = ${bundle_id}
EOF
        return
    fi

    cat > "${xcconfig_file}" <<EOF
// 由 ${generated_by} 根据 .env.debug 生成，勿手动编辑
CODE_SIGN_STYLE = Manual
DEVELOPMENT_TEAM = ${team_id}
PRODUCT_BUNDLE_IDENTIFIER = ${bundle_id}
CODE_SIGN_IDENTITY = ${signing_certificate}
PROVISIONING_PROFILE_SPECIFIER = ${profile_specifier}
EOF
}

prepare_ios_debug_signing() {
    local project_root="$1"
    local default_bundle_id="$2"
    local missing=()

    for var in IOS_TEAM_ID; do
        if [[ -z "${!var:-}" ]]; then
            missing+=("${var}")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[ERR] iOS debug 缺少签名环境变量: ${missing[*]}" >&2
        echo "      请复制 scripts/env.template 为 .env.debug 并填写 iOS debug 段" >&2
        exit 1
    fi

    : "${IOS_SIGNING_STYLE:=manual}"
    IOS_SIGNING_STYLE="$(normalize_ios_signing_style "${IOS_SIGNING_STYLE}")"
    : "${IOS_BUNDLE_ID:=${default_bundle_id}}"

    export IOS_SIGNING_STYLE
    export IOS_BUNDLE_ID

    if [[ "${IOS_SIGNING_STYLE}" == "automatic" ]]; then
        return
    fi

    : "${IOS_SIGNING_CERTIFICATE:=Apple Development}"

    if [[ -n "${IOS_PROVISIONING_PROFILE_FILE:-}" ]]; then
        local resolved_profile
        resolved_profile="$(resolve_ios_provisioning_profile_path "${project_root}")"
        IOS_PROVISIONING_PROFILE_UUID="$(extract_provisioning_profile_uuid "${resolved_profile}")"
        IOS_PROVISIONING_PROFILE_NAME="$(extract_provisioning_profile_name "${resolved_profile}")"
        export IOS_PROVISIONING_PROFILE_UUID
        export IOS_PROVISIONING_PROFILE_NAME
        install_ios_provisioning_profile \
            "${resolved_profile}" \
            "${IOS_PROVISIONING_PROFILE_UUID}"
    elif [[ -z "${IOS_PROVISIONING_PROFILE_UUID:-}" ]]; then
        echo "[ERR] iOS debug（manual）需设置 IOS_PROVISIONING_PROFILE_FILE 或 IOS_PROVISIONING_PROFILE_UUID" >&2
        exit 1
    else
        : "${IOS_PROVISIONING_PROFILE_NAME:=${IOS_PROVISIONING_PROFILE_UUID}}"
        local profiles_dir="${HOME}/Library/MobileDevice/Provisioning Profiles"
        if [[ -d "${profiles_dir}" ]] \
            && ! grep -rq "${IOS_PROVISIONING_PROFILE_UUID}" "${profiles_dir}" 2>/dev/null; then
            echo "[WARN] 本机未找到 UUID ${IOS_PROVISIONING_PROFILE_UUID}，建议在 .env.debug 中配置 IOS_PROVISIONING_PROFILE_FILE" >&2
        fi
    fi

    export IOS_SIGNING_CERTIFICATE
}

install_ios_provisioning_profile() {
    local profile_file="$1"
    local uuid="$2"
    local dest_dir="${HOME}/Library/MobileDevice/Provisioning Profiles"
    local dest_file="${dest_dir}/${uuid}.mobileprovision"

    mkdir -p "${dest_dir}"
    cp "${profile_file}" "${dest_file}"
    echo "[$(date '+%F %T')] 已安装描述文件: ${dest_file}"
}

prepare_ios_signing() {
    local project_root="$1"
    local missing=()

    for var in IOS_TEAM_ID IOS_BUNDLE_ID; do
        if [[ -z "${!var:-}" ]]; then
            missing+=("${var}")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[ERR] iOS 打包缺少签名环境变量: ${missing[*]}" >&2
        echo "      请复制 scripts/env.template 为 .env.${BUILD_TYPE} 并填写 iOS 段" >&2
        exit 1
    fi

    if [[ -n "${IOS_PROVISIONING_PROFILE_FILE:-}" ]]; then
        local resolved_profile
        resolved_profile="$(resolve_ios_provisioning_profile_path "${project_root}")"
        IOS_PROVISIONING_PROFILE_UUID="$(extract_provisioning_profile_uuid "${resolved_profile}")"
        export IOS_PROVISIONING_PROFILE_UUID
        install_ios_provisioning_profile \
            "${resolved_profile}" \
            "${IOS_PROVISIONING_PROFILE_UUID}"
    elif [[ -z "${IOS_PROVISIONING_PROFILE_UUID:-}" ]]; then
        echo "[ERR] iOS 打包需设置 IOS_PROVISIONING_PROFILE_FILE 或 IOS_PROVISIONING_PROFILE_UUID" >&2
        exit 1
    else
        local profiles_dir="${HOME}/Library/MobileDevice/Provisioning Profiles"
        if [[ -d "${profiles_dir}" ]] \
            && ! grep -rq "${IOS_PROVISIONING_PROFILE_UUID}" "${profiles_dir}" 2>/dev/null; then
            echo "[WARN] 本机未找到 UUID ${IOS_PROVISIONING_PROFILE_UUID}，建议在 .env 中配置 IOS_PROVISIONING_PROFILE_FILE" >&2
        fi
    fi

    : "${IOS_SIGNING_CERTIFICATE:=Apple Distribution}"
    : "${IOS_EXPORT_METHOD:=app-store-connect}"
}

run_patch_unity_ios() {
    local project_root="$1"
    echo "[$(date '+%F %T')] patch Unity iOS IL2CPP P/Invoke resolution"
    "${project_root}/scripts/patch_unity_ios_internal_pinvoke.sh"
}

run_flutter_build_ipa_no_codesign() {
    echo "[$(date '+%F %T')] flutter build ipa --release --no-codesign"
    flutter build ipa --release --no-codesign "$@"
}

run_xcodebuild_export_ipa() {
    local archive_path="$1"
    local export_options_plist="$2"
    local export_dir="$3"

    if [[ ! -d "${archive_path}" ]]; then
        echo "[ERR] xcarchive 未生成: ${archive_path}" >&2
        exit 1
    fi

    rm -rf "${export_dir}"
    mkdir -p "${export_dir}"

    echo "[$(date '+%F %T')] xcodebuild -exportArchive"
    xcodebuild -exportArchive \
        -archivePath "${archive_path}" \
        -exportOptionsPlist "${export_options_plist}" \
        -exportPath "${export_dir}" \
        -allowProvisioningUpdates
}

find_exported_ipa() {
    local export_dir="$1"
    find "${export_dir}" -maxdepth 1 -name '*.ipa' -print -quit
}
