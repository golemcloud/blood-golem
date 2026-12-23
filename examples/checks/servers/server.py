#!/usr/bin/env python3
"""The HTTP and WebSocket server that the examples talk to: server.py PORT"""
import base64, hashlib, json, struct, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    trace = b"{}"
    upload = b"none"
    watched = []
    delay = 0.0

    def body(self):
        if self.headers.get("Transfer-Encoding") != "chunked":
            return self.rfile.read(int(self.headers.get("Content-Length") or 0)), 0
        out, parts = b"", 0
        while size := int(self.rfile.readline(), 16):
            out += self.rfile.read(size)
            parts += 1
            self.rfile.readline()
        self.rfile.readline()
        return out, parts

    def note_upload(self):
        Handler.upload = b"still reading"
        try:
            body, _ = self.body()
            Handler.upload = b"complete, %d bytes" % len(body)
        except (ValueError, OSError):  # it broke off within a part
            Handler.upload = b"broken off"
            self.close_connection = True

    def answer(self, status, body, kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_any(self):
        path, _, query = self.path.partition("?")
        if path == "/echo":
            body, parts = self.body()
            self.answer(200, json.dumps({
                "method": self.command, "query": query, "size": len(body), "parts": parts,
                "digest": hashlib.sha256(body).hexdigest(), "text": body[:100].decode("utf-8", "replace"),
                "headers": {k.lower(): v for k, v in self.headers.items()},
            }).encode())
        elif path == "/item":
            self.answer(200, b'{"name":"lamp","price":30}')
        elif path == "/big":
            self.answer(200, bytes(i % 251 for i in range(int(query))), "application/octet-stream")
        elif path == "/v1/traces":  # an OpenTelemetry collector that keeps the last trace
            if self.command == "POST":
                Handler.trace = self.body()[0]
                self.answer(200, b"{}")
            else:
                self.answer(200, Handler.trace)
        elif path == "/watched":  # what the plugin in examples/watcher reports
            if self.command == "POST":
                report = json.loads(self.body()[0])
                report["key"] = self.headers.get("idempotency-key")
                Handler.watched.append(report)
                time.sleep(Handler.delay)
                self.answer(200, b"{}")
            else:
                self.answer(200, json.dumps(Handler.watched).encode())
        elif path == "/watched-delay":  # how long it takes to answer a report
            Handler.delay = float(query)
            self.answer(200, b"{}")
        elif path == "/slow":
            time.sleep(3)
            self.answer(200, b"late")
        elif path == "/breaks":  # announces more than it sends
            self.send_response(200)
            self.send_header("Content-Length", "1000")
            self.end_headers()
            self.wfile.write(b"only this")
            self.close_connection = True
        elif path == "/eager":  # answers first, and then reads everything
            self.answer(200, b"reading", "text/plain")
            self.wfile.flush()
            self.note_upload()
        elif path == "/note":  # reads everything, and then answers
            self.note_upload()
            self.answer(200, Handler.upload, "text/plain")
        elif path == "/upload":  # how the last upload to `/eager` or `/note` ended
            time.sleep(0.5)
            self.answer(200, Handler.upload, "text/plain")
        elif path == "/ignores":  # answers, and leaves the body where it is
            self.answer(200, b"no, thanks", "text/plain")
            self.wfile.flush()
            time.sleep(12)
            self.close_connection = True
        elif path == "/early":  # refuses without reading the body
            self.answer(413, b"too large", "text/plain")
            self.close_connection = True
        elif path == "/socket":
            self.socket()
        else:
            self.answer(404, b"not here", "text/plain")

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_BREW = handle_any

    # A WebSocket that sends everything back. It closes after "bye", breaks the
    # connection after "drop", and waits after "wait".
    def socket(self):
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        self.end_headers()
        self.close_connection = True
        self.frame(1, ("hello " + self.headers.get("X-Name", "stranger")).encode())
        while True:
            head = self.rfile.read(2)
            if len(head) < 2:
                return
            kind, size = head[0] & 15, head[1] & 127
            if size == 126: size = struct.unpack(">H", self.rfile.read(2))[0]
            elif size == 127: size = struct.unpack(">Q", self.rfile.read(8))[0]
            mask = self.rfile.read(4)
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size)))
            if kind == 8:
                return self.frame(8, data)
            if data == b"bye":
                return self.frame(8, struct.pack(">H", 4001) + b"see you")
            if data == b"drop":
                return
            if data == b"wait":
                time.sleep(1)
            self.frame(kind, data)

    def frame(self, kind, data):
        n = len(data)
        size = bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
        self.wfile.write(bytes([128 | kind]) + size + data)
        self.wfile.flush()

    def log_message(self, *_):
        pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
