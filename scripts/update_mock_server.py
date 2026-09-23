#!/usr/bin/env python3
"""供 OMAO 真机调试使用的检查更新接口模拟服务。"""

from __future__ import annotations

import argparse
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse


def parse_bool(value: str) -> bool:
    normalized = value.strip().lower()
    if normalized == "true":
        return True
    if normalized == "false":
        return False
    raise argparse.ArgumentTypeError("必须是 true 或 false")


def optional_string(value: str) -> str | None:
    value = value.strip()
    return value or None


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="启动 /app/check-update 本地模拟服务（默认返回强制更新）。"
    )
    parser.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    parser.add_argument("--port", type=int, default=8787, help="监听端口，默认 8787")
    parser.add_argument("--latest-version", default="99.0.0", help="latestVersion")
    parser.add_argument("--has-update", type=parse_bool, default=True, help="hasUpdate")
    parser.add_argument("--force-update", type=parse_bool, default=True, help="forceUpdate")
    parser.add_argument(
        "--revoke-required-update",
        type=parse_bool,
        default=False,
        help="revokeRequiredUpdate；仅 true 表示撤销本地强更门禁",
    )
    parser.add_argument(
        "--revoked-required-version",
        default="",
        help="revokedRequiredVersion；必须精确匹配客户端本地 requiredVersion",
    )
    parser.add_argument("--min-supported-version", default="", help="minSupportedVersion；留空不返回")
    parser.add_argument("--download-url", default="", help="Android APK 下载 URL；留空返回 null")
    parser.add_argument("--app-store-url", default="", help="iOS App Store URL；留空返回 null")
    parser.add_argument("--changelog", default="本地模拟服务：请完成更新后继续使用。", help="changelog")
    return parser


def main() -> None:
    args = build_parser().parse_args()
    payload = {
        "latestVersion": args.latest_version,
        "downloadUrl": optional_string(args.download_url),
        "appStoreUrl": optional_string(args.app_store_url),
        "changelog": optional_string(args.changelog),
        "forceUpdate": args.force_update,
        "revokeRequiredUpdate": args.revoke_required_update,
        "revokedRequiredVersion": optional_string(args.revoked_required_version),
        "hasUpdate": args.has_update,
    }
    min_supported_version = optional_string(args.min_supported_version)
    if min_supported_version is not None:
        payload["minSupportedVersion"] = min_supported_version

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            parsed = urlparse(self.path)
            if parsed.path == "/healthz":
                self._write_json(200, {"status": "ok"})
                return
            if parsed.path != "/app/check-update":
                self._write_json(404, {"code": 404, "message": "Not Found"})
                return
            query = parse_qs(parsed.query)
            print(
                "[update-mock] "
                f"platform={query.get('platform', [''])[0]} "
                f"version={query.get('version', [''])[0]} "
                f"header-version={self.headers.get('X-App-Version', '')}"
            )
            self._write_json(
                200,
                {
                    "code": 200,
                    "message": "Success",
                    "data": payload,
                    "timestamp": int(time.time() * 1000),
                },
            )

        def _write_json(self, status: int, body: dict) -> None:
            encoded = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def log_message(self, _format: str, *_args: object) -> None:
            return

    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"[update-mock] listening on http://{args.host}:{args.port}")
    print(f"[update-mock] endpoint: http://<电脑局域网IP>:{args.port}/app/check-update")
    print("[update-mock] health:   /healthz")
    print("[update-mock] Ctrl-C 停止服务")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[update-mock] stopped")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
