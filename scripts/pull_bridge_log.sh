#!/usr/bin/env bash
# Pull bridge_diag.log from the OMAO app's Documents/ via AFC (no sudo / tunneld).
set -euo pipefail
UDID="${1:-00008150-001134513ADB401C}"
BUNDLE_ID="com.junhua.omao.dev"
OUT="${2:-/tmp/bridge_diag.log}"
PMD=/Users/yan/Library/Python/3.9/bin/pymobiledevice3
mkdir -p "$(dirname "$OUT")"
# `apps afc` opens a HouseArrest channel for the named bundle, then we pull
# Documents/bridge_diag.log from the container.
"$PMD" apps afc --udid "$UDID" --bundle-id "$BUNDLE_ID" pull Documents/bridge_diag.log "$OUT" 2>&1
echo "--- pulled to $OUT ---"
wc -l "$OUT" 2>/dev/null || true
tail -50 "$OUT" 2>/dev/null || true
