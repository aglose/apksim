"""A WebSocket server of ours, by RFC 6455 and without a library: what it says is what its path asks for."""
import base64
import hashlib
import socket
import socketserver
import struct
import threading
import time


def frame(opcode, body=b"", final=True, first=None):
    n = len(body)
    size = bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)
    return (bytes([(0x80 if final else 0) | opcode]) if first is None else first) + size + body


class Socket(socketserver.StreamRequestHandler):
    seen = []  # (path, what came in)
    ping_body = b"p" * 125

    def note(self, what):
        self.seen.append((self.path, what))

    def read(self):
        """(final, opcode, body) of a frame of the client, which has to mask it."""
        a, b = self.rfile.read(2)
        n = b & 127
        n = int.from_bytes(self.rfile.read(2 if n == 126 else 8), "big") if n > 125 else n
        assert b & 128, "not masked"
        mask, body = self.rfile.read(4), self.rfile.read(n)
        if len(body) < n:
            raise ConnectionError
        mask = (mask * (n // 4 + 1))[:n]
        return bool(a & 128), a & 15, (int.from_bytes(body, "big") ^ int.from_bytes(mask, "big")).to_bytes(n, "big")

    def handle(self):
        try:
            self.serve()
        except (ConnectionError, ValueError, OSError) as e:  # the client is gone
            self.note(f"gone {type(e).__name__}")

    def serve(self):
        line = self.rfile.readline().decode()
        if not line:
            return
        self.path = path = line.split()[1]
        head = {}
        while (h := self.rfile.readline().strip()):
            name, value = h.decode().split(":", 1)
            head[name.lower()] = value.strip()
        self.head = head
        send = self.wfile.write
        if path == "/moved":
            return send(b"HTTP/1.1 302 Found\r\nLocation: /echo\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        if path == "/stream":  # no web socket: bytes without an end
            while True:
                send(b"x" * 65536)
        if path == "/plain":
            return send(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nno")
        accept = base64.b64encode(hashlib.sha1((head["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        if path == "/forged":
            accept = accept[::-1]
        lines = ["HTTP/1.1 101 Switching Protocols", "Upgrade: WebSocket", "Connection: Upgrade", f"Sec-WebSocket-Accept: {accept}", "Set-Cookie: ws=1", "X-Server: ours"]
        wanted = [p.strip() for p in head.get("sec-websocket-protocol", "").split(",")]
        if "v2" in wanted:
            lines.append("Sec-WebSocket-Protocol: v2")
        first = b""
        if path == "/early":  # in one packet with the answer
            first = frame(1, b"early")
        send("\r\n".join([*lines, "", ""]).encode() + first)
        if path == "/fragments":
            send(frame(1, "a\u20ac".encode()[:2], False) + frame(9, b"mid") + frame(0, "a\u20ac".encode()[2:], False) + frame(0, b"!"))
        elif path == "/bytewise":
            for b in frame(2, b"slowly") + frame(1, b"done"):
                send(bytes([b]))
                time.sleep(0.002)
        elif path == "/big":
            send(frame(2, b"x" * 100000))
        elif path == "/reserved":
            send(frame(1, b"bad", first=b"\xc1"))
        elif path == "/badtext":
            send(frame(1, b"\xff"))
        elif path == "/close":
            send(frame(1, b"last") + frame(8, struct.pack(">H", 4001) + b"enough"))
        elif path == "/nocode":
            send(frame(8))
        elif path == "/drop":
            send(frame(1, b"one")[:3])
            return
        elif path == "/headers":
            send(frame(1, f"{head.get('origin')} {head.get('x-app')} {head.get('cookie')} {head.get('sec-websocket-protocol')}".encode()))
        elif path == "/ping":
            send(frame(9, b"there?"))
        elif path in ("/pings", "/empties"):  # without a pause, until the client has said its close
            if path == "/pings":
                # Keep the pipe full, but don't put millions of two-byte frames
                # ahead of the marker while an emulated client sends its first pong.
                self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 16384)
                block = frame(9, self.ping_body) * 128
            else:
                block = frame(1) * 8192
            # Only unread empty messages must stall the writer within a second.
            timeout = 1 if path == "/empties" else 10
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, struct.pack("@ll", timeout, 0))
            self.answered = threading.Event()
            threading.Thread(target=self.flood, args=(block,), daemon=True).start()
        while True:
            final, opcode, body = self.read()
            if opcode in (1, 2, 0):
                self.note(f"{opcode} {len(body)} {body[:20]!r}{'' if final else ' more'}")
                if path in ("/deaf", "/pings", "/empties"):
                    continue
                send(frame(opcode, body, final))
            elif opcode == 9:
                self.note(f"ping {body!r}")
                send(frame(10, body))
            elif opcode == 10 and path == "/pings":
                if body == self.ping_body and not self.answered.is_set():
                    self.note("a pong")
                    self.answered.set()
            elif opcode == 10:
                self.note(f"pong {body!r}")
                send(frame(1, b"pong came"))
            else:
                self.note(f"close {int.from_bytes(body[:2], 'big')} {body[2:]!r}")
                if path not in ("/close", "/nocode", "/reserved", "/badtext", "/big", "/deaf", "/pings", "/empties"):
                    send(frame(8, body[:2]))
                if path == "/deaf":  # it never answers the close
                    time.sleep(5)
                return

    def flood(self, block):
        """Notes when the client takes no more."""
        end = time.monotonic() + 20
        announced = False
        try:
            while time.monotonic() < end:
                # This thread owns the write side so the marker can never
                # land in the middle of a frame. Keep flooding after it.
                if not announced and self.answered.is_set():
                    self.connection.sendall(frame(1, b"pong seen"))
                    announced = True
                self.connection.sendall(block)
        except BlockingIOError:
            self.note("stalled")
        except OSError:
            pass
