#!/usr/bin/env bash
# Debug Unity ↔ iOS ↔ Flutter bridge by streaming os_log diagnostics
# from a connected iPhone.
#
# Layer markers (set up in code):
#   [OmaoBuildStamp]            ← OmaoUnityLoader.mm:124   app launch / build version
#   [onUnityMessage_C_ENTRY]    ← UnityChannelBridge.swift:9 Unity DllImport reached native
#   [UnityChannelBridge]        ← UnityChannelBridge.swift  swift bridge state (dispatch/flush/defer)
#   [FlutterBridge]             ← FlutterBridge.cs          Unity C# logs (Debug.Log/LogError)
#
# How to use:
#   1. Plug in iPhone, unlock.
#   2. Run this script in one terminal.
#   3. In another terminal: `cd /Users/yan/Desktop/代码库/omao-dev && flutter run -d <udid>`
#      OR just launch the already-installed OMAO from the iPhone.
#   4. Reproduce the bug (enter Story mode, trigger Unity→Flutter message).
#   5. Watch which markers appear. The diagnosis matrix is at the bottom.

set -euo pipefail

UDID="${1:-00008150-001134513ADB401C}"  # default: Xinan's iPhone (override via $1)
TAG_REGEX='\[OmaoBuildStamp\]|\[onUnityMessage_C_ENTRY\]|\[UnityChannelBridge\]|\[FlutterBridge\]'

if ! command -v idevicesyslog >/dev/null 2>&1; then
  echo "idevicesyslog not found. Install with: brew install libimobiledevice" >&2
  exit 1
fi

if ! idevice_id -l 2>/dev/null | grep -q "$UDID"; then
  echo "Device $UDID not connected. Currently visible:" >&2
  idevice_id -l >&2 || true
  exit 1
fi

# ANSI colors
C_STAMP=$'\e[1;36m'   # cyan bold — build stamp
C_CENTRY=$'\e[1;32m'  # green bold — DllImport hit C entry (CRITICAL signal)
C_BRIDGE=$'\e[0;33m'  # yellow — swift bridge state
C_UNITY=$'\e[0;35m'   # magenta — Unity C# logs
C_DIM=$'\e[2m'        # dim — line metadata
C_RST=$'\e[0m'

echo "${C_DIM}[debug-bridge] streaming syslog from $UDID${C_RST}"
echo "${C_DIM}[debug-bridge] filtering by: ${TAG_REGEX}${C_RST}"
echo "${C_DIM}[debug-bridge] Ctrl-C to stop. Launch OMAO and reproduce now.${C_RST}"
echo ""

# stdbuf -oL keeps grep line-buffered so we see lines immediately.
idevicesyslog -u "$UDID" --no-colors 2>&1 \
  | stdbuf -oL grep -E "$TAG_REGEX" \
  | while IFS= read -r line; do
      case "$line" in
        *"[OmaoBuildStamp]"*)         color="$C_STAMP"  ;;
        *"[onUnityMessage_C_ENTRY]"*) color="$C_CENTRY" ;;
        *"[UnityChannelBridge]"*)     color="$C_BRIDGE" ;;
        *"[FlutterBridge]"*)          color="$C_UNITY"  ;;
        *)                            color=""          ;;
      esac
      printf '%s%s%s\n' "$color" "$line" "$C_RST"
    done

# ────────────────────────────────────────────────────────────────────────
# Diagnosis matrix for Unity → Flutter direction (the broken one):
#
#   1. App launch → see [OmaoBuildStamp] tag=... built ...
#      Missing → wrong build installed / device not running our build.
#
#   2. Enter Story → see [UnityChannelBridge] dispatch from Unity type=...
#      from Flutter→Unity messages. Confirms Swift channel attached.
#
#   3. Unity calls SendToFlutter → expected:
#        a. [onUnityMessage_C_ENTRY] called
#        b. [UnityChannelBridge] dispatch from Unity type=<type>
#
#      If (a) MISSING:
#        → Unity's DllImport("__Internal") didn't resolve onUnityMessage.
#        → Likely cause: HybridCLR hot-update assembly (BigBoom.asmdef)
#          calling DllImport but symbol stripped by linker, OR Unity is
#          loaded inside UnityFramework.framework dylib whose dlsym scope
#          excludes the host Runner executable.
#        → Test: add `@objc dynamic` reference to onUnityMessage from
#          another Swift call site so linker keeps the symbol, or add
#          __attribute__((used, visibility("default"))) wrapper.
#
#      If (a) PRESENT but (b) MISSING:
#        → C entry hit but Swift static dispatchUnityMessage didn't fire.
#        → Check UnityChannelBridge.swift:11 — String(cString:) on null?
#
#      If BOTH present but Flutter still doesn't see it:
#        → unityChannel?.invokeMethod was called but Flutter side handler
#          not registered. Check `ref.read(unityBridgeProvider)` was
#          called before the Unity message fired. story_screen.dart:55
#          does this in initState — but if user enters Story too fast
#          (before initState runs), pre-Story messages would be dropped.
# ────────────────────────────────────────────────────────────────────────
