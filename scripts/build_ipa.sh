#!/bin/bash
#
# 打 iOS release IPA（手动签名 + 自定义 ExportOptions.plist）。
# 输出：build/ios/ipa/OMAO.ipa
#
# 为什么不直接用 flutter build ipa：
#   flutter 自动生成的 ExportOptions.plist 里 provisioningProfiles[bundle_id] 用的是
#   profile name，但 Xcode 16+ 在 manual signing 下要求 UUID。本脚本走两步：
#     1. flutter build ipa --no-codesign 生成 xcarchive
#     2. xcodebuild -exportArchive 用 ios/ExportOptions.plist（UUID 版）做 export
#
# 前置条件（一台干净 Mac 第一次跑要确认）：
#   - Xcode 已登录开发者账号（Team 5LZT726LN4 / Shanghai Elotouch Technology）
#   - keychain 里有 "iPhone Distribution: Shanghai Elotouch Technology Co., Ltd (5LZT726LN4)"
#   - ~/Library/MobileDevice/Provisioning Profiles/ 下有 OMAO_AppStore.mobileprovision
#   - Profile 续期后请同步更新 ios/ExportOptions.plist 里的 UUID

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_FILE="${PROJECT_ROOT}/scripts/apk_build.config"
cd "${PROJECT_ROOT}"

if [[ -f "${CONFIG_FILE}" ]]; then
    APP_NAME="$(grep -E '^release\.app_name=' "${CONFIG_FILE}" | tail -n 1 | cut -d= -f2-)"
    if [[ -n "${APP_NAME}" ]]; then
        cat > "${PROJECT_ROOT}/ios/Flutter/BuildAppName.xcconfig" <<EOF
// 由 scripts/build_ipa.sh 根据 apk_build.config 生成，勿手动编辑
INFOPLIST_KEY_CFBundleDisplayName=${APP_NAME}
INFOPLIST_KEY_CFBundleName=${APP_NAME}
EOF
        echo "[$(date '+%F %T')] app_name: ${APP_NAME}"
    fi
fi

ARCHIVE_PATH="build/ios/archive/Runner.xcarchive"
EXPORT_DIR="build/ios/ipa"
EXPORT_OPTIONS="ios/ExportOptions.plist"

if [ ! -f "${EXPORT_OPTIONS}" ]; then
    echo "[ERR] ${EXPORT_OPTIONS} 不存在，请确认仓库根目录正确" >&2
    exit 1
fi

echo "[$(date '+%F %T')] patch Unity iOS IL2CPP P/Invoke resolution"
"${PROJECT_ROOT}/scripts/patch_unity_ios_internal_pinvoke.sh"

echo "[$(date '+%F %T')] [1/2] flutter build ipa --release --no-codesign"
flutter build ipa --release --no-codesign "$@"

if [ ! -d "${ARCHIVE_PATH}" ]; then
    echo "[ERR] xcarchive 没产出：${ARCHIVE_PATH}" >&2
    exit 1
fi

# 清空旧的 export 输出
rm -rf "${EXPORT_DIR}"
mkdir -p "${EXPORT_DIR}"

echo "[$(date '+%F %T')] [2/2] xcodebuild -exportArchive (UUID-based plist)"
xcodebuild -exportArchive \
    -archivePath "${ARCHIVE_PATH}" \
    -exportOptionsPlist "${EXPORT_OPTIONS}" \
    -exportPath "${EXPORT_DIR}" \
    -allowProvisioningUpdates

IPA=$(find "${EXPORT_DIR}" -maxdepth 1 -name '*.ipa' -print -quit)
if [ -n "${IPA}" ] && [ -f "${IPA}" ]; then
    SIZE=$(du -h "${IPA}" | awk '{print $1}')
    VERSION=$(grep -E '^version:' pubspec.yaml | awk '{print $2}')
    echo
    echo "================================================================"
    echo " ✓ IPA ready: ${IPA}"
    echo "   size:    ${SIZE}"
    echo "   version: ${VERSION}"
    echo "================================================================"
else
    echo "[ERR] export 完成但找不到 .ipa；请查看 ${EXPORT_DIR}/Packaging.log" >&2
    exit 1
fi
