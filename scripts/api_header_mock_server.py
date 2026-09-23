#!/usr/bin/env python3
"""Debug-only local API mock that displays OMAO request metadata safely."""

from __future__ import annotations

import argparse
import base64
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import urlparse


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="启动本地 API header mock；打印基础 header 并解码 X-Client-Ext。"
    )
    parser.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    parser.add_argument("--port", type=int, default=8788, help="监听端口，默认 8788")
    parser.add_argument("--base-path", default="/api", help="API 根路径，默认 /api")
    return parser


def decode_client_ext(value: str | None) -> Any:
    if not value:
        return None
    try:
        padded = value + "=" * (-len(value) % 4)
        return json.loads(base64.urlsafe_b64decode(padded).decode("utf-8"))
    except (UnicodeDecodeError, ValueError, json.JSONDecodeError) as error:
        return {"decodeError": type(error).__name__, "encodedLength": len(value)}


def normalized_base_path(value: str) -> str:
    path = "/" + value.strip("/")
    return "" if path == "/" else path


def main() -> None:
    args = build_parser().parse_args()
    base_path = normalized_base_path(args.base_path)

    class Handler(BaseHTTPRequestHandler):
        def _handle(self) -> None:
            parsed = urlparse(self.path)
            if parsed.path == "/healthz":
                self._write_json(200, {"status": "ok"})
                return

            content_length = self.headers.get("Content-Length", "0")
            try:
                body_length = max(0, int(content_length))
            except ValueError:
                body_length = 0
            if body_length:
                self.rfile.read(body_length)

            if base_path and not parsed.path.startswith(f"{base_path}/"):
                self._write_json(404, {"code": 404, "message": "Not Found"})
                return

            headers = {
                name: self.headers.get(name, "")
                for name in (
                    "X-Device-Brand",
                    "X-Device-Model",
                    "X-Device-Os",
                    "X-Device-Type",
                    "X-App-Version",
                    "X-App-Build",
                    "X-Request-Id",
                    "X-Platform",
                )
            }
            record = {
                "method": self.command,
                "path": parsed.path,
                "queryPresent": bool(parsed.query),
                "bodyLength": body_length,
                "headers": headers,
                "xClientExt": decode_client_ext(self.headers.get("X-Client-Ext")),
                # Credentials are intentionally never printed by this tool.
                "credentials": {
                    "satokenPresent": bool(self.headers.get("satoken")),
                    "cookiePresent": bool(self.headers.get("Cookie")),
                    "authorizationPresent": bool(self.headers.get("Authorization")),
                },
            }
            print("[api-header-mock] " + json.dumps(record, ensure_ascii=False), flush=True)
            self._write_json(
                200,
                {
                    "code": 200,
                    "message": "Success",
                    "data": {},
                    "timestamp": int(time.time() * 1000),
                },
            )

        def do_GET(self) -> None:  # noqa: N802
            self._handle()

        def do_POST(self) -> None:  # noqa: N802
            self._handle()

        def do_PUT(self) -> None:  # noqa: N802
            self._handle()

        def do_DELETE(self) -> None:  # noqa: N802
            self._handle()

        def _write_json(self, status: int, body: dict[str, Any]) -> None:
            encoded = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def log_message(self, _format: str, *_args: object) -> None:
            return

    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"[api-header-mock] listening on http://{args.host}:{args.port}{base_path}")
    print("[api-header-mock] health: /healthz")
    print("[api-header-mock] credentials and request bodies are never printed")
    print("[api-header-mock] Ctrl-C to stop")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[api-header-mock] stopped")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
