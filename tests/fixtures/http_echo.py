"""Loopback HTTP fixture for curl_spec.lua. Write its port to the readiness file."""

import base64
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer
from sys import argv
from time import sleep
from urllib.parse import parse_qsl, urlsplit


class EchoHandler(BaseHTTPRequestHandler):
    def respond(self, status, payload):
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            # Clients exercising timeout behavior may close before the response.
            pass

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/get":
            self.respond(200, {"args": dict(parse_qsl(url.query))})
        elif url.path == "/headers":
            # Preserve case and duplicates so tests can inspect the wire names.
            self.respond(200, list(self.headers.raw_items()))
        elif url.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/headers")
            self.end_headers()
        elif url.path == "/basic-auth":
            expected = base64.b64encode(b"postman:password").decode()
            ok = self.headers.get("Authorization") == "Basic " + expected
            self.respond(200 if ok else 401, {"authenticated": ok})
        elif url.path == "/slow":
            sleep(0.75)
            self.respond(200, {"ok": True})
        elif url.path == "/download":
            self.respond(200, "fixture download")
        else:
            self.respond(403, "forbidden")

    def read_body(self):
        return self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()

    def do_POST(self):
        body = self.read_body()
        if self.path == "/posts":
            self.respond(201, dict(parse_qsl(body)))
        elif self.headers.get_content_type() == "application/json":
            self.respond(200, {"json": json.loads(body)})
        else:
            self.respond(200, {"data": body})

    def do_PUT(self):
        self.respond(200, dict(parse_qsl(self.read_body())))

    do_PATCH = do_PUT

    def do_DELETE(self):
        self.respond(200, {})


class LoopbackServer(ThreadingHTTPServer):
    def server_bind(self):
        # HTTPServer.server_bind resolves the hostname. The fixture only needs
        # its loopback address and port, and reverse DNS can block on CI.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


# Port zero lets the OS choose a free port. The Lua spec waits for the port
# file before sending its first request.
with LoopbackServer(("127.0.0.1", 0), EchoHandler) as server:
    Path(argv[1]).write_text(str(server.server_port), encoding="ascii")
    server.serve_forever()
