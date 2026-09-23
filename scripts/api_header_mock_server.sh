#!/bin/bash
# 启动本地 API header mock。参数透传给 api_header_mock_server.py。
# 示例：bash scripts/api_header_mock_server.sh --port 8788

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
exec python3 "${PROJECT_ROOT}/scripts/api_header_mock_server.py" "$@"
