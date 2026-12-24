#!/usr/bin/env bash
# WSL orchestrates a Linux build container and installs using Windows ADB.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${OMAO_ANDROID_IMAGE:-omao-flutter-android:3.41.0}"
BASE="${OMAO_FLUTTER_IMAGE:-omao-flutter-dev:3.41.0}"
APK="${ROOT}/build_output/docker/android/app-debug.apk"
ADB="${OMAO_ADB:-adb.exe}"
usage() {
  cat <<'HELP'
用法: bash scripts/docker_android.sh <image|build|install|run> [构建参数] [--serial 设备序列号] [--apk APK路径]
  image    从现有 Flutter 测试镜像构建 Android 工具链镜像
  build    在隔离容器中调用 omao.sh build android（默认 debug）
  install  使用 Windows ADB 安装上一次成功构建的 APK
  run      构建并安装 APK
构建选项（build / run）：
  debug / staging / release  构建类型，行为与 omao.sh 一致
  --clean / --no-clean       是否运行 flutter clean（默认运行）
  --pub-get / --locked       常规依赖解析或严格校验锁文件
  --codegen / --no-codegen   是否运行 build_runner（默认运行）
安装选项（install）：
  --apk 路径                 安装指定的宿主机 APK（相对路径以当前目录为准）
安装可指定设备序列号；OMAO_ADB 可覆盖 adb.exe 路径。
OMAO_FLUTTER_IMAGE / OMAO_ANDROID_IMAGE 可覆盖 Docker 镜像名。
OMAO_UBUNTU_MIRROR 可覆盖 Ubuntu 软件源（默认阿里云 HTTPS 镜像）。
OMAO_GRADLE_MIRRORS=0 可关闭构建时注入的 Gradle 镜像。
HELP
}
TASK="${1:-help}"
case "$TASK" in help|-h|--help) usage; exit 0;; image|build|install|run) ;; *) usage >&2; exit 64;; esac
shift || true
SERIAL=''
INSTALL_APK=''
BUILD_ARGS=()
BUILD_TYPE=staging
BUILD_MODE=release
BUILD_SELECTED=0
GRADLE_MIRRORS="${OMAO_GRADLE_MIRRORS:-1}"
if [[ "$GRADLE_MIRRORS" != 0 && "$GRADLE_MIRRORS" != 1 ]]; then
  echo 'OMAO_GRADLE_MIRRORS 仅支持 0 或 1。' >&2; exit 64
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial) shift; [[ $# -gt 0 && -n "$1" ]] || { echo '--serial 需要设备序列号。' >&2; exit 64; }; SERIAL="$1" ;;
    --apk)
      [[ "$TASK" == install ]] || { echo '--apk 仅适用于 install。' >&2; exit 64; }
      shift
      [[ $# -gt 0 && -n "$1" && "$1" != --* ]] || { echo '--apk 需要 APK 文件路径。' >&2; exit 64; }
      [[ -z "$INSTALL_APK" ]] || { echo '--apk 只能指定一次。' >&2; exit 64; }
      INSTALL_APK="$1"
      ;;
    android|apk) BUILD_SELECTED=1 ;;
    staging|release) BUILD_TYPE="$1"; BUILD_SELECTED=1 ;;
    debug) BUILD_TYPE=staging; BUILD_MODE=debug; BUILD_SELECTED=1 ;;
    --debug) BUILD_MODE=debug; BUILD_SELECTED=1 ;;
    --clean|--no-clean|--pub-get|--locked|--codegen|--no-codegen) BUILD_ARGS+=("$1") ;;
    --type) shift; [[ $# -gt 0 ]] || exit 64; BUILD_TYPE="$1"; BUILD_SELECTED=1 ;;
    --platform) shift; [[ "${1:-}" == android || "${1:-}" == apk ]] || { echo 'Docker 入口仅支持 Android。' >&2; exit 64; }; BUILD_SELECTED=1 ;;
    -*) echo "未知选项: $1" >&2; exit 64 ;;
    *) if [[ ( "$TASK" == run || "$TASK" == install ) && -z "$SERIAL" ]]; then SERIAL="$1"; else echo "未知参数: $1" >&2; exit 64; fi ;;
  esac
  shift
done
if [[ "$BUILD_SELECTED" == 0 ]]; then BUILD_MODE=debug; fi
if [[ "$TASK" == install && ( ${#BUILD_ARGS[@]} -gt 0 || "$BUILD_SELECTED" == 1 ) ]]; then echo 'install 只接受设备序列号。' >&2; exit 64; fi
if [[ "$TASK" == build && -n "$SERIAL" ]]; then echo 'build 不接受设备序列号，请使用 run 或 install。' >&2; exit 64; fi
if [[ "$BUILD_TYPE" != staging && "$BUILD_TYPE" != release ]]; then echo '构建类型必须是 staging 或 release。' >&2; exit 64; fi
if [[ "$BUILD_TYPE" == release && "$BUILD_MODE" == debug ]]; then echo 'debug 构建不能与 release 类型组合。' >&2; exit 64; fi
if [[ "$TASK" == image && ( ${#BUILD_ARGS[@]} -gt 0 || -n "$SERIAL" || "$BUILD_TYPE" != staging || "$BUILD_MODE" != debug ) ]]; then usage >&2; exit 64; fi
if [[ "$TASK" != install ]]; then
  if command -v docker >/dev/null 2>&1 && docker version --format '{{.Server.Version}}' >/dev/null 2>&1; then
    DOCKER=(docker)
  elif [[ -x '/mnt/c/Program Files/Docker/Docker/resources/bin/docker.exe' ]] && '/mnt/c/Program Files/Docker/Docker/resources/bin/docker.exe' version --format '{{.Server.Version}}' >/dev/null 2>&1; then
    DOCKER=('/mnt/c/Program Files/Docker/Docker/resources/bin/docker.exe')
  else
    echo '无法连接 Docker：请启动 Docker Desktop 并启用 Linux 容器。' >&2; exit 1
  fi
fi
if [[ "$TASK" == image ]]; then
  "${DOCKER[@]}" image inspect "$BASE" >/dev/null || { echo "缺少基础镜像 $BASE，请先构建项目 Flutter 测试镜像。" >&2; exit 1; }
  sdk_cache="${ROOT}/build_output/docker/android-sdk"
  mkdir -p "$sdk_cache"
  download_platform() {
    local name="$1" url="$2" checksum="$3" dest="${sdk_cache}/$1"
    if [[ -f "$dest" ]] && printf '%s  %s\n' "$checksum" "$dest" | sha1sum -c --status; then return; fi
    echo "下载 $name（支持断点续传）..."
    curl -fL --retry 5 --retry-all-errors --connect-timeout 20 -C - -o "$dest.part" "$url"
    if ! printf '%s  %s\n' "$checksum" "$dest.part" | sha1sum -c --status; then
      echo "下载文件校验失败：$dest.part；请删除该文件后重试。" >&2; exit 1
    fi
    mv -f "$dest.part" "$dest"
  }
  download_platform platform-34.zip https://dl.google.com/android/repository/platform-34-ext7_r03.zip 1f2e9478d6a7601425ceaa553311dc43191f103d
  download_platform platform-33.zip https://dl.google.com/android/repository/platform-33-ext3_r03.zip 394bc86d8d3452aa4d419b67743025a6fb2cd9d0
  cp "$ROOT/docker/Dockerfile.android" "$sdk_cache/Dockerfile"
  echo '使用已校验的本地 Android 平台包构建镜像。'
  tar -C "$sdk_cache" -cf - Dockerfile platform-34.zip platform-33.zip | \
  "${DOCKER[@]}" build --build-arg "BASE_IMAGE=$BASE" \
    --build-arg "UBUNTU_MIRROR=${OMAO_UBUNTU_MIRROR:-https://mirrors.aliyun.com/ubuntu}" \
    -t "$IMAGE" -
  exit
fi
if [[ "$TASK" == build || "$TASK" == run ]]; then
  "${DOCKER[@]}" image inspect "$IMAGE" >/dev/null || { echo '缺少 Android 镜像，请先运行 bash scripts/docker_android.sh image。' >&2; exit 1; }
  [[ -f "$ROOT/scripts/build.config" ]] || { echo '缺少 scripts/build.config，请参考 scripts/build.config.template 创建。' >&2; exit 1; }
  [[ -f "$ROOT/pubspec.lock" ]] || { echo '缺少 pubspec.lock。' >&2; exit 1; }
  mkdir -p "$(dirname "$APK")"
  # The Gradle cache volume is shared; do not start two builds in this workspace.
  command -v flock >/dev/null || { echo '缺少 flock，无法安全协调 Android 构建。' >&2; exit 1; }
  exec 9>"$(dirname "$APK")/.build.lock"
  if ! flock -n 9; then
    echo '当前工作区已有 Android 构建正在运行，请等待其结束后重试。' >&2
    exit 1
  fi
  temp_apk="$(mktemp "${APK}.XXXXXX")"
  cid=''
  cleanup() { [[ -z "$cid" ]] || "${DOCKER[@]}" rm -f "$cid" >/dev/null 2>&1 || true; rm -f "$temp_apk"; }
  trap cleanup EXIT
  cid="$("${DOCKER[@]}" create --tmpfs /run/omao-private:rw,nosuid,nodev,noexec,size=64m -v omao-android-pub:/cache/pub -v omao-android-gradle:/cache/gradle -v omao-android-home:/home/flutter "$IMAGE" | tr -d '\r')"
  "${DOCKER[@]}" start "$cid" >/dev/null
  if ! "${DOCKER[@]}" exec "$cid" sh -c 'test -f /opt/android-sdk/build-tools/35.0.0/source.properties && test -x /opt/android-sdk/build-tools/35.0.0/aapt'; then
    echo 'Android 镜像缺少 Build-Tools 35.0.0，请重新执行 bash scripts/docker_android.sh image。' >&2
    exit 1
  fi
  for api in 33 34 35 36; do
    if ! "${DOCKER[@]}" exec "$cid" test -f "/opt/android-sdk/platforms/android-${api}/android.jar"; then
      echo "Android 镜像缺少 SDK Platform ${api}，请重新执行 bash scripts/docker_android.sh image。" >&2
      exit 1
    fi
  done
  # Only project build inputs; runtime configuration and signing use tmpfs.
  (cd "$ROOT" && tar -czf - --exclude='.git' --exclude='.dart_tool' --exclude='build' --exclude='.gradle' --exclude='local.properties' --exclude='*.jks' --exclude='*.keystore' --exclude='key.properties' --exclude='.env' --exclude='.env.*' --exclude='*.env' pubspec.yaml pubspec.lock analysis_options.yaml lib assets android native vendor tool scripts) | "${DOCKER[@]}" exec -i "$cid" tar -xzf - -C /workspace
  "${DOCKER[@]}" exec "$cid" mkdir -p /workspace/ios/Flutter
  GRADLE_HOME=/cache/gradle
  if [[ "$GRADLE_MIRRORS" == 1 ]]; then
    # Keep init scripts private to this container; reuse only dependency caches.
    "${DOCKER[@]}" exec "$cid" sh -c 'mkdir -p /workspace/gradle-home/init.d /cache/gradle/caches /cache/gradle/wrapper && ln -s /cache/gradle/caches /workspace/gradle-home/caches && ln -s /cache/gradle/wrapper /workspace/gradle-home/wrapper'
    "${DOCKER[@]}" exec -i "$cid" sh -c 'cat > /workspace/gradle-home/init.d/omao-mirrors.gradle' < "$ROOT/docker/gradle-mirrors.init.gradle"
    GRADLE_HOME=/workspace/gradle-home
    echo 'Gradle 镜像已启用（OMAO_GRADLE_MIRRORS=0 可关闭）。'
  fi
  "${DOCKER[@]}" exec "$cid" chown -R flutter:flutter /workspace /cache/pub /cache/gradle /home/flutter
  # Keep environment and signing material in a container-private tmpfs.
  private_env="$ROOT/.env.$BUILD_TYPE"
  if [[ -f "$private_env" ]]; then
    "${DOCKER[@]}" exec -i "$cid" sh -c 'cat > /run/omao-private/build.env && chmod 600 /run/omao-private/build.env && chown flutter:flutter /run/omao-private/build.env && ln -s /run/omao-private/build.env "/workspace/.env.$1"' sh "$BUILD_TYPE" < "$private_env"
  fi
  # Resolve the same shell configuration as omao.sh, without displaying secrets.
  key_override=''
  if [[ "$BUILD_TYPE" == release && "$BUILD_MODE" == release ]]; then
    key_path="$(bash -c 'if [[ -f "$1" ]]; then source "$1" >/dev/null; fi; printf "%s" "${ANDROID_STORE_FILE:-}"' _ "$private_env")"
    if [[ -n "$key_path" ]]; then
      [[ "$key_path" == /* ]] || key_path="$ROOT/android/$key_path"
      [[ -f "$key_path" ]] || { echo 'Android 签名文件不存在，请检查 ANDROID_STORE_FILE。' >&2; exit 1; }
      "${DOCKER[@]}" exec -i "$cid" sh -c 'cat > /run/omao-private/signing.keystore && chmod 600 /run/omao-private/signing.keystore && chown flutter:flutter /run/omao-private/signing.keystore' < "$key_path"
      key_override=/run/omao-private/signing.keystore
    fi
  fi
  {
    for var in ANDROID_STORE_FILE ANDROID_STORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL GRADLE_OPTS JAVA_TOOL_OPTIONS HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy; do
      if [[ -n "${!var+x}" ]]; then printf 'export %s=%q\n' "$var" "${!var}"; fi
    done
  } | "${DOCKER[@]}" exec -i "$cid" sh -c 'cat > /run/omao-private/inherited.env && chmod 600 /run/omao-private/inherited.env && chown flutter:flutter /run/omao-private/inherited.env'
  host_tz="${TZ:-}"
  if [[ -z "$host_tz" && -r /etc/timezone ]]; then host_tz="$(cat /etc/timezone)"; fi
  worker_env=(HOME=/home/flutter "GRADLE_USER_HOME=$GRADLE_HOME" "OMAO_ANDROID_KEYSTORE_OVERRIDE=$key_override" OMAO_ARTIFACT_MANIFEST=/workspace/.omao-artifact)
  if [[ -n "$host_tz" ]]; then worker_env+=("TZ=$host_tz"); fi
  worker() { "${DOCKER[@]}" exec -w /workspace "$cid" gosu flutter env "${worker_env[@]}" bash -c 'source /run/omao-private/inherited.env; exec "$@"' _ "$@"; }
  canonical_args=(android "$BUILD_TYPE")
  if [[ "$BUILD_MODE" == debug ]]; then canonical_args=(android debug); fi
  worker bash scripts/omao.sh build "${canonical_args[@]}" "${BUILD_ARGS[@]}"
  lock_copy="${ROOT}/build_output/docker/android/pubspec.lock"
  "${DOCKER[@]}" exec "$cid" cat /workspace/pubspec.lock > "${lock_copy}.tmp"
  mv -f "${lock_copy}.tmp" "$lock_copy"
  if ! cmp -s "$ROOT/pubspec.lock" "$lock_copy"; then
    echo '容器内 pubspec.lock 有变化，已导出到 build_output/docker/android/pubspec.lock；请审查。'
  fi
  artifact="$("${DOCKER[@]}" exec "$cid" cat /workspace/.omao-artifact | tr -d '\r')"
  case "$artifact" in /workspace/*) relative="${artifact#/workspace/}" ;; *) echo '构建产物路径无效。' >&2; exit 1 ;; esac
  case "/$relative/" in *'/../'*|*'/./'*) echo '构建产物路径不允许包含目录跳转。' >&2; exit 1 ;; esac
  destination="$ROOT/$relative"
  mkdir -p "$(dirname "$destination")"
  "${DOCKER[@]}" exec "$cid" cat "$artifact" > "$temp_apk"
  [[ -s "$temp_apk" ]] || { echo 'APK 为空。' >&2; exit 1; }
  mv -f "$temp_apk" "$destination"
  printf '%s\n' "$relative" > "${ROOT}/build_output/docker/android/latest-apk.txt"
  echo "APK: $destination"

fi
if [[ "$TASK" == install || "$TASK" == run ]]; then
  if [[ -n "$INSTALL_APK" ]]; then
    [[ -f "$INSTALL_APK" && -s "$INSTALL_APK" ]] || { echo "APK 不存在或为空: $INSTALL_APK" >&2; exit 1; }
    APK="$(cd "$(dirname "$INSTALL_APK")" && pwd -P)/$(basename "$INSTALL_APK")"
  else
    latest="${ROOT}/build_output/docker/android/latest-apk.txt"
    [[ -f "$latest" ]] || { echo '没有可安装的 APK，请先执行 build 或通过 --apk 指定。' >&2; exit 1; }
    relative="$(cat "$latest")"
    case "/$relative/" in *'/../'*|*'/./'*) echo 'APK 路径无效。' >&2; exit 1 ;; esac
    [[ "$relative" != /* ]] || { echo 'APK 路径无效。' >&2; exit 1; }
    APK="$ROOT/$relative"
    [[ -f "$APK" && -s "$APK" ]] || { echo 'APK 不存在，请先执行 build。' >&2; exit 1; }
  fi
  command -v "$ADB" >/dev/null || { echo "找不到 Windows ADB: $ADB" >&2; exit 1; }
  command -v wslpath >/dev/null || { echo '安装需要在 WSL 中运行并提供 wslpath。' >&2; exit 1; }
  adb_args=()
  [[ -z "$SERIAL" ]] || adb_args=(-s "$SERIAL")
  echo "安装 APK: $APK"
  "$ADB" "${adb_args[@]}" install -r "$(wslpath -w "$APK")"
fi
