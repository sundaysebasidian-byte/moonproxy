"""Loopback backends used by the Envoy end-to-end test and the benchmark.

- 8081 echo: answers JSON describing the request it received
  (`/pii` streams a body with personal data in two chunks instead,
  `/pii-untyped` sends one without `content-type`, `/sse` sends
  server-sent events with a pause after the first one;
  `/__seen` lists every request received so far);
- 8082 auth: `/check` allows `authorization: Bearer good` (200 with
  `x-user-id: u-1`), denies anything else with 403;
- 8083 TCP echo;
- 8084 gRPC health service (`start_health`, needs `grpcio`).
"""
import json
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


SSE_CONTINUE = threading.Event()  # E2E client signals after reading event one
SEEN = []  # (method, path) of every request the echo backend received


class Echo(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body.encode()
        self.send_response(code)
        self.send_header("content-type", ctype)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _chunked(self, ctype, parts, pause, gate=None):
        self.send_response(200)
        if ctype:
            self.send_header("content-type", ctype)
        self.send_header("transfer-encoding", "chunked")
        self.end_headers()
        for i, part in enumerate(parts):
            raw = part.encode()
            self.wfile.write(b"%x\r\n%s\r\n" % (len(raw), raw))
            self.wfile.flush()
            if i == 0:
                if gate is None:
                    time.sleep(pause)
                elif not gate.wait(timeout=10):
                    self.close_connection = True
                    return  # never release event two without the client acknowledgement
        self.wfile.write(b"0\r\n\r\n")

    def _read_body(self):
        if "chunked" in (self.headers.get("transfer-encoding") or "").lower():
            raw = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                        pass  # trailers
                    return raw
                raw += self.rfile.read(size)
                self.rfile.readline()
        n = int(self.headers.get("content-length") or 0)
        return self.rfile.read(n) if n else b""

    def _handle(self):
        # Record the request as soon as its headers arrive: a filter that
        # lets headers through but rejects the body must still show up.
        if self.path != "/__seen":
            SEEN.append([self.command, self.path])
        raw = self._read_body()
        n = len(raw)
        body = raw.decode("utf-8", "replace")
        if self.path == "/__seen":
            self._send(200, json.dumps(SEEN))
            return
        if self.path == "/pii":
            # Chunked on purpose: the phone number straddles two chunks.
            self._chunked("application/json",
                          ['{"user":"alice@example.com","tel":"138123', '45678"}'], 0.05)
            return
        if self.path == "/pii-untyped":
            self._chunked(None, ['{"tel":"13812345678"}'], 0)
            return
        if self.path == "/sse":
            # One complete event, a pause, then an event split mid-number.
            self._chunked("text/event-stream",
                          ["data: 13812345678\n\n", "data: 139123", "45678\n\n"], 0, SSE_CONTINUE)
            return
        if self.path == "/hello":
            self._send(200, "hello", "text/plain")
            return
        self._send(200, json.dumps({
            "method": self.command,
            "path": self.path,
            "headers": {k.lower(): v for k, v in self.headers.items()},
            "body": body,
            "body_bytes": n,
        }))

    do_GET = do_POST = do_PUT = _handle


class Auth(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        ok = self.headers.get("authorization") == "Bearer good"
        body = b"" if ok else b'{"error":"bad token"}'
        self.send_response(200 if ok else 403)
        if ok:
            self.send_header("x-user-id", "u-1")
        else:
            self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class TcpEcho(socketserver.BaseRequestHandler):
    def handle(self):
        while True:
            data = self.request.recv(65536)
            if not data:
                return
            self.request.sendall(data)


class ThreadingTCP(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


class QuietHTTP(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        # Envoy drops the upstream connection when a plugin ends the stream
        # early (a rejected body, a reset); the backend's write then fails.
        if not isinstance(sys.exc_info()[1], (BrokenPipeError, ConnectionResetError)):
            super().handle_error(request, client_address)


def start(host="127.0.0.1"):
    servers = [
        QuietHTTP((host, 8081), Echo),
        QuietHTTP((host, 8082), Auth),
        ThreadingTCP((host, 8083), TcpEcho),
    ]
    for s in servers:
        s.daemon_threads = True
        threading.Thread(target=s.serve_forever, daemon=True).start()
    return servers


class Health:
    """`grpc.health.v1.Health` for the service "shop", without generated
    protobuf code: the messages are one field each."""

    STATUS = {"SERVING": b"\x08\x01", "NOT_SERVING": b"\x08\x02"}
    REQUEST = b"\x0a\x04shop"

    def __init__(self):
        self.changed = threading.Condition()
        self.status = "SERVING"
        self.generation = 0  # raised to end every open Watch stream
        self.watches = 0
        self.server = None

    def set(self, status):
        with self.changed:
            self.status = status
            self.changed.notify_all()

    def drop_watches(self):
        with self.changed:
            self.generation += 1
            self.changed.notify_all()

    def check(self, request, context):
        import grpc
        if request != self.REQUEST:
            context.abort(grpc.StatusCode.NOT_FOUND, "unknown service")
        return self.STATUS[self.status]

    def watch(self, request, context):
        import grpc
        if request != self.REQUEST:
            context.abort(grpc.StatusCode.NOT_FOUND, "unknown service")
        with self.changed:
            self.watches += 1
            generation, sent = self.generation, None
        while context.is_active():
            with self.changed:
                self.changed.wait_for(
                    lambda: self.status != sent or self.generation != generation, timeout=0.5)
                current, dropped = self.status, self.generation != generation
            if dropped:
                context.abort(grpc.StatusCode.UNAVAILABLE, "watch dropped")
            if current != sent:
                sent = current
                yield self.STATUS[current]

    def start(self, host="127.0.0.1"):
        import concurrent.futures
        import grpc
        self.server = grpc.server(concurrent.futures.ThreadPoolExecutor(max_workers=32))
        self.server.add_generic_rpc_handlers([grpc.method_handlers_generic_handler(
            "grpc.health.v1.Health", {
                "Check": grpc.unary_unary_rpc_method_handler(self.check),
                "Watch": grpc.unary_stream_rpc_method_handler(self.watch),
            })])
        if self.server.add_insecure_port(f"{host}:8084") != 8084:
            raise RuntimeError("port 8084 is in use")
        self.server.start()


if __name__ == "__main__":
    start()
    print("backends on 8081 (echo), 8082 (auth), 8083 (tcp echo)")
    threading.Event().wait()
