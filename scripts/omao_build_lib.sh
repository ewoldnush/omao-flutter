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
// 由 ${generated_by} 根据 apk_build.config 生成，勿手动编辑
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
