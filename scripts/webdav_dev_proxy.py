#!/usr/bin/env python3
"""
Local loopback-only WebDAV CORS relay for Flutter Web preview (127.0.0.1:8766).
Used ONLY during local browser preview when the remote WebDAV server does not send
CORS headers for preflight OPTIONS requests. Native iOS / Windows clients always
connect directly to WebDAV without this proxy.
"""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse
import urllib.error
import urllib.request

HOST = "127.0.0.1"
PORT = 8766


class WebDavCorsRelayHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send_cors_headers(self):
        origin = self.headers.get("Origin") or "*"
        self.send_header("Access-Control-Allow-Origin", origin)
        self.send_header("Vary", "Origin")
        self.send_header(
            "Access-Control-Allow-Methods",
            "GET, PUT, MKCOL, PROPFIND, DELETE, HEAD, OPTIONS",
        )
        self.send_header(
            "Access-Control-Allow-Headers",
            "Authorization, Content-Type, Depth, X-Requested-With",
        )
        self.send_header("Access-Control-Max-Age", "86400")

    def do_OPTIONS(self):
        self.send_response(204)
        self._send_cors_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def _relay(self):
        parsed = urlparse(self.path)
        if parsed.path != "/webdav-proxy":
            body = b"Not Found"
            self.send_response(404)
            self._send_cors_headers()
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        target_list = parse_qs(parsed.query).get("url")
        target_url = target_list[0].strip() if target_list else ""
        target_parsed = urlparse(target_url)
        if target_parsed.scheme not in ("http", "https") or not target_parsed.netloc:
            body = b"Invalid target url"
            self.send_response(400)
            self._send_cors_headers()
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        content_length = int(self.headers.get("Content-Length", "0") or "0")
        req_body = self.rfile.read(content_length) if content_length > 0 else None

        forward_headers = {}
        for header_name in ("Authorization", "Content-Type", "Depth", "Accept"):
            val = self.headers.get(header_name)
            if val is not None:
                forward_headers[header_name] = val

        req = urllib.request.Request(
            target_url,
            data=req_body,
            headers=forward_headers,
            method=self.command,
        )

        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                status = resp.status
                resp_body = resp.read()
                content_type = resp.headers.get("Content-Type", "application/octet-stream")
        except urllib.error.HTTPError as err:
            status = err.code
            resp_body = err.read() if err.fp else b""
            content_type = err.headers.get("Content-Type", "text/plain; charset=utf-8") if err.headers else "text/plain; charset=utf-8"
        except Exception as exc:
            status = 502
            resp_body = f"Upstream WebDAV error: {exc}".encode("utf-8")
            content_type = "text/plain; charset=utf-8"

        self.send_response(status)
        self._send_cors_headers()
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(resp_body)))
        self.end_headers()
        if self.command != "HEAD" and resp_body:
            self.wfile.write(resp_body)

    def do_GET(self):
        self._relay()

    def do_PUT(self):
        self._relay()

    def do_MKCOL(self):
        self._relay()

    def do_PROPFIND(self):
        self._relay()

    def do_DELETE(self):
        self._relay()

    def do_HEAD(self):
        self._relay()

    def log_message(self, format, *args):
        print(f"[webdav-dev-proxy] {self.command} {self.path.split('?')[0]} -> {args}", flush=True)


if __name__ == "__main__":
    server = ThreadingHTTPServer((HOST, PORT), WebDavCorsRelayHandler)
    print(f"WebDAV local CORS dev relay listening on http://{HOST}:{PORT}/webdav-proxy", flush=True)
    server.serve_forever()
