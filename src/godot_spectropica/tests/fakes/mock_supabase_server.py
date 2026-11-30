#!/usr/bin/env python3
"""Tiny local HTTP server that imitates the shapes of Supabase replies, used only by
tests/run_auth_tests.ps1 to test the real SupabaseClient. Standard library only.
Listens on 127.0.0.1:8765. POST /__quit stops it."""
import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = 8765


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # keep the test output quiet

    def _send(self, status, body=None, content_type="application/json"):
        if body is None:
            data = b""
        elif isinstance(body, bytes):
            data = body
        elif isinstance(body, str):
            data = body.encode("utf-8")
        else:
            data = json.dumps(body).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if data:
            self.wfile.write(data)

    def _handle(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        path = self.path.split("?")[0]
        if path == "/auth/v1/ok":
            self._send(200, {"hello": "world"})
        elif path == "/auth/v1/empty":
            self._send(204)
        elif path == "/auth/v1/dup":
            self._send(422, {"code": 422, "error_code": "user_already_exists", "msg": "User already registered"})
        elif path == "/rest/v1/denied":
            self._send(403, {"code": "42501", "message": "permission denied for table x", "details": None, "hint": None})
        elif path == "/auth/v1/limit":
            self._send(429, {"code": 429, "msg": "Too many requests"})
        elif path == "/auth/v1/text":
            self._send(200, "plain text, not json", "text/plain")
        elif path == "/auth/v1/boom":
            self._send(500, "<html>server error</html>", "text/html")
        elif path == "/auth/v1/echo":
            self._send(200, {
                "method": self.command,
                "apikey": self.headers.get("apikey"),
                "authorization": self.headers.get("Authorization"),
                "content_type": self.headers.get("Content-Type"),
                "prefer": self.headers.get("Prefer"),
                "body": raw.decode("utf-8"),
            })
        elif path == "/__quit":
            self._send(200, {"bye": True})
            threading.Thread(target=self.server.shutdown, daemon=True).start()
        else:
            self._send(404, {"code": "PGRST125", "message": "not found"})

    do_GET = do_POST = do_PATCH = do_DELETE = _handle


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
