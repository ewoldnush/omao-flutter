#!/bin/bash
#
# 打 Android release APK。
# 输出：build/app/outputs/flutter-apk/app-release.apk
#
# 注意：当前 release 仍用 debug keystore 签名（android/app/build.gradle.kts 的 TODO），
# 适合侧载/真机测试，不能上架 Google Play。切到正式 keystore 时记得提示内测用户先卸载，
# 否则因签名不一致装不上（会报 INSTALL_FAILED_UPDATE_INCOMPATIBLE）。
#
# 环境变量：
#   WITH_UNITY=1   先跑 scripts/build_unity_android.sh 重新导出 unityLibrary
#                  （需要本机有 Unity 2021.3.41f1）。默认不跑，沿用上次导出的产物。

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${PROJECT_ROOT}"

if [[ "${WITH_UNITY:-0}" == "1" ]]; then
    echo "[$(date '+%F %T')] WITH_UNITY=1 → 重新导出 Unity Android 工程"
    "${PROJECT_ROOT}/scripts/build_unity_android.sh"
fi

echo "[$(date '+%F %T')] flutter build apk --release"
flutter build apk --release "$@"

APK="build/app/outputs/flutter-apk/app-release.apk"
if [ -f "${APK}" ]; then
    SIZE=$(du -h "${APK}" | awk '{print $1}')
    VERSION=$(grep -E '^version:' pubspec.yaml | awk '{print $2}')
    echo
    echo "================================================================"
    echo " ✓ APK ready: ${APK}"
    echo "   size:    ${SIZE}"
    echo "   version: ${VERSION}"
    echo "================================================================"
fi
