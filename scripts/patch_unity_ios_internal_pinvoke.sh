#!/bin/bash
#
# Patch Unity iOS IL2CPP runtime P/Invoke resolution for HybridCLR.
#
# Unity/HybridCLR interpreted methods can still carry legacy
# [DllImport("__Internal")] declarations. In an embedded UnityFramework app,
# treating "__Internal" as a dylib name makes IL2CPP try dlopen("/__Internal"),
# which raises DllNotFoundException before it can resolve exported C symbols.
# Map both "__Internal" and "__InternalDynamic" to the current process symbol
# table, matching the existing project bridge strategy.

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLATFORM_INVOKE="${PROJECT_ROOT}/ios/Unity/Libraries/libil2cpp/vm/PlatformInvoke.cpp"

if [ ! -f "${PLATFORM_INVOKE}" ]; then
  echo "[WARN] Unity iOS export not found, skip IL2CPP P/Invoke patch: ${PLATFORM_INVOKE}" >&2
  exit 0
fi

if grep -q 'CaseSensitiveEquals(moduleName.c_str(), "__Internal")' "${PLATFORM_INVOKE}"; then
  echo "[OK] Unity iOS IL2CPP P/Invoke patch already applied"
  exit 0
fi

PATCHED=0

# Unity 旧导出：已有 moduleName 变量，只补 __Internal 分支。
if grep -q 'const std::string moduleName = il2cpp::utils::StringUtils::NativeStringToUtf8(pinvokeArgs.moduleName.Str());' "${PLATFORM_INVOKE}"; then
  perl -0pi -e 's/const std::string moduleName = il2cpp::utils::StringUtils::NativeStringToUtf8\(pinvokeArgs\.moduleName\.Str\(\)\);\n        if \(utils::VmStringUtils::CaseSensitiveEquals\(moduleName\.c_str\(\), "__InternalDynamic"\)\)/const std::string moduleName = il2cpp::utils::StringUtils::NativeStringToUtf8(pinvokeArgs.moduleName.Str());\n        if (utils::VmStringUtils::CaseSensitiveEquals(moduleName.c_str(), "__Internal") ||\n            utils::VmStringUtils::CaseSensitiveEquals(moduleName.c_str(), "__InternalDynamic"))/' "${PLATFORM_INVOKE}"
  PATCHED=1
fi

# Unity 新导出：Resolve() 里 inline NativeStringToUtf8(...)，先抽 moduleName 再补 __Internal。
if [ "${PATCHED}" -eq 0 ] && grep -q '__InternalDynamic' "${PLATFORM_INVOKE}"; then
  perl -0pi -e 's/if \(utils::VmStringUtils::CaseSensitiveEquals\(il2cpp::utils::StringUtils::NativeStringToUtf8\(pinvokeArgs\.moduleName\.Str\(\)\)\.c_str\(\), "__InternalDynamic"\)\)\n            dynamicLibrary = os::LibraryLoader::LoadDynamicLibrary\(il2cpp::utils::StringView<Il2CppNativeChar>::Empty\(\), detailedLoadError\);/const std::string moduleName = il2cpp::utils::StringUtils::NativeStringToUtf8(pinvokeArgs.moduleName.Str());\n        if (utils::VmStringUtils::CaseSensitiveEquals(moduleName.c_str(), "__Internal") ||\n            utils::VmStringUtils::CaseSensitiveEquals(moduleName.c_str(), "__InternalDynamic"))\n            dynamicLibrary = os::LibraryLoader::LoadDynamicLibrary(il2cpp::utils::StringView<Il2CppNativeChar>::Empty(), detailedLoadError);/' "${PLATFORM_INVOKE}"
  PATCHED=1
fi

if ! grep -q 'CaseSensitiveEquals(moduleName.c_str(), "__Internal")' "${PLATFORM_INVOKE}"; then
  echo "[ERR] Failed to patch ${PLATFORM_INVOKE}; inspect PlatformInvoke::Resolve manually" >&2
  exit 1
fi

echo "[OK] Patched Unity iOS IL2CPP P/Invoke __Internal resolution"
