#!/bin/bash
# 启动检查更新本地模拟服务。参数透传给 update_mock_server.py。
# 示例：bash scripts/update_mock_server.sh --port 8787 --force-update true

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
exec python3 "${PROJECT_ROOT}/scripts/update_mock_server.py" "$@"
