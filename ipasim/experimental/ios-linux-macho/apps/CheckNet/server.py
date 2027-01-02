"""What CheckNet talks to: an HTTP server, the same over TLS, one with a certificate nobody trusts, and a proxy that keeps a record."""
import base64
import gzip
import hashlib
import http.server
import json
import pathlib
import select
import socket
import socketserver
import ssl
import subprocess
import threading
import time
import urllib.parse


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    counts = {}

    def log_message(self, *a):
        pass

    def send(self, body=b"", status=200, headers=(), type_="text/plain; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode()
        self.send_response(status)
        if type_:
            self.send_header("Content-Type", type_)
        for k, v in headers:
            self.send_header(k, v)
        if status != 304:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            out = b""
            while True:
                n = int(self.rfile.readline().split(b";")[0], 16)
                out += self.rfile.read(n)
                self.rfile.readline()
                if not n:
                    return out
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def chunk(self, data):
        self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
        self.wfile.flush()

    def answer(self):
        url = urllib.parse.urlsplit(self.path)
        parts = url.path.strip("/").split("/")
        query = dict(urllib.parse.parse_qsl(url.query))
        body = self.body()
        count = self.counts[url.path] = self.counts.get(url.path, 0) + 1
        name = parts[0]
        if name == "text":
            self.send("hello")
        elif name == "echo":
            self.send(json.dumps({"method": self.command, "path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()},
                                  "length": len(body), "body": body[:2000].decode("latin1"), "sha": hashlib.sha256(body).hexdigest()}), type_="application/json")
        elif name == "status":
            self.send("" if parts[1] == "204" else "status " + parts[1], int(parts[1]))
        elif name == "redirect":
            left = int(parts[1])
            self.send("moved", int(query.get("code", 302)), [("Location", f"/redirect/{left - 1}" if left > 1 else query.get("to", "/text"))])
        elif name == "loop":
            self.send("", 302, [("Location", "/loop")])
        elif name == "slow":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for i in range(int(query.get("n", 5))):
                self.chunk(b"%d" % (i % 10) * 10)
                time.sleep(0.1)
            self.chunk(b"")
        elif name == "stall":
            time.sleep(float(query.get("s", 6)))
            self.close_connection = True
        elif name == "gzip":
            self.send(gzip.compress(b"squeezed " * 1000), headers=[("Content-Encoding", "gzip")])
        elif name == "cookie":
            if len(parts) > 1:
                self.send("set", headers=[("Set-Cookie", "a=1; Path=/"), ("Set-Cookie", "b=2; Path=/cookie; Max-Age=3600; HttpOnly"),
                                          ("Set-Cookie", "c=3; Path=/elsewhere")])
            else:
                self.send(self.headers.get("Cookie", "none"))
        elif name == "auth":
            want = "Basic " + base64.b64encode(b"user:pa:ss").decode()
            if self.headers.get("Authorization") == want:
                self.send("welcome")
            else:
                self.send("who?", 401, [("WWW-Authenticate", 'Basic realm="Check"')])
        elif name == "authorization":
            self.send(self.headers.get("Authorization", "none"))
        elif name == "bearer":
            self.send("who?", 401, [("WWW-Authenticate", 'Bearer error="invalid_token"')])
        elif name == "digest":
            self.digest()
        elif name == "drop":
            if len(parts) > 1:
                self.send_response(200)
                self.send_header("Content-Length", "1000")
                self.end_headers()
                self.wfile.write(b"x" * 100)
                self.wfile.flush()
            self.close_connection = True
            self.connection.shutdown(socket.SHUT_RDWR)
        elif name == "nonsense":
            self.wfile.write(b"this is not HTTP\r\n\r\n")
            self.close_connection = True
        elif name == "big":
            self.big(int(parts[1]))
        elif name == "cached":
            self.send(f"copy {count}", headers=[("Cache-Control", "max-age=60")])
        elif name == "etag":
            if self.headers.get("If-None-Match") == '"v1"':
                self.send("", 304, [("ETag", '"v1"')], None)
            else:
                self.send(f"tagged {count}", headers=[("ETag", '"v1"'), ("Cache-Control", "no-cache")])
        elif name == "nostore":
            self.send(f"copy {count}", headers=[("Cache-Control", "no-store")])
        elif name == "count":
            self.send(str(self.counts.get("/" + "/".join(parts[1:]), 0)))
        elif name == "port":  # the client's: which connection this is
            self.send(str(self.client_address[1]), headers=[("Cache-Control", "no-store")])
        elif name == "named":
            self.send("x", headers=[("Content-Disposition", 'attachment; filename="report one.pdf"')], type_="application/pdf")
        else:
            self.send("no such page", 404)

    do_GET = do_POST = do_PUT = do_HEAD = do_DELETE = do_PATCH = answer

    def big(self, n):
        """n bytes that say where they are; in parts for whoever asks for a range"""
        start, status, more = 0, 200, []
        wanted = self.headers.get("Range")
        if wanted:
            start = int(wanted.split("=")[1].split("-")[0])
            status, more = 206, [("Content-Range", f"bytes {start}-{n - 1}/{n}")]
        self.send_response(status)
        for k, v in [("Content-Type", "application/octet-stream"), ("Accept-Ranges", "bytes"), ("ETag", '"big"'), ("Content-Length", str(n - start)), *more]:
            self.send_header(k, v)
        self.end_headers()
        block = bytes(range(251)) * 261
        while start < n:
            part = block[start % 251:][:n - start]
            self.wfile.write(part)
            start += len(part)

    def digest(self):
        def md5(s):
            return hashlib.md5(s.encode()).hexdigest()
        given = self.headers.get("Authorization", "")
        if given.startswith("Digest "):
            f = {k.strip(): v.strip().strip('"') for k, v in (x.split("=", 1) for x in given[7:].split(","))}
            a1, a2 = md5("user:Digest realm:secret"), md5(f"{self.command}:{f.get('uri')}")
            if f.get("response") == md5(f"{a1}:{f.get('nonce')}:{f.get('nc')}:{f.get('cnonce')}:{f.get('qop')}:{a2}"):
                return self.send("digested")
        self.send("who?", 401, [("WWW-Authenticate", 'Digest realm="Digest realm", qop="auth", nonce="abc123", algorithm=MD5')])


class Quiet(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, address):  # a client that leaves early is part of the test
        pass


class Two(socketserver.StreamRequestHandler):
    """As much of HTTP/2 as it takes to answer every request with "two"; they are counted as /two"""

    def frame(self, kind, flags, stream, body=b""):
        self.wfile.write(len(body).to_bytes(3, "big") + bytes([kind, flags]) + stream.to_bytes(4, "big") + body)

    def handle(self):
        if self.rfile.read(24) != b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n":
            return
        self.frame(4, 0, 0)  # SETTINGS
        while len(head := self.rfile.read(9)) == 9:
            body = self.rfile.read(int.from_bytes(head[:3], "big"))
            kind, flags, stream = head[3], head[4], int.from_bytes(head[5:], "big")
            if kind == 1:  # HEADERS of a GET
                Handler.counts["/two"] = Handler.counts.get("/two", 0) + 1
                self.frame(1, 4, stream, b"\x88")  # :status 200
                self.frame(0, 1, stream, b"two")
            elif kind in (4, 6) and not flags & 1:  # SETTINGS and PING want an answer
                self.frame(kind, 1, 0, body if kind == 6 else b"")


class QuietTwo(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def handle_error(self, request, address):
        pass


class Later(socketserver.StreamRequestHandler):
    """TLS after the first line, which has an answer when it is "STARTTLS"; what comes then is sent back"""
    context = None
    rbufsize = 0  # what follows the first line stays in the socket

    def handle(self):
        if self.rfile.readline() == b"STARTTLS\n":
            self.wfile.write(b"go\n")
        with self.context.wrap_socket(self.request, server_side=True) as inside:
            inside.sendall(inside.recv(100))


def later(context):
    Later.context = context
    return serve(None, QuietTwo, Later)


def serve(context=None, kind=Quiet, handler=Handler):
    server = kind(("127.0.0.1", 0), handler)
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


def certificates(folder):
    """A CA of our own, a certificate from it for localhost, a self-signed one, and the good one with the self-signed
    one sent behind it. For the app alone: more that name the CA as their issuer, most of them with something wrong."""
    folder = pathlib.Path(folder)

    def openssl(*args):
        subprocess.run(["openssl", *args], cwd=folder, check=True, capture_output=True)

    ec = ["ec", "-pkeyopt", "ec_paramgen_curve:prime256v1"]
    names, server = "subjectAltName=DNS:localhost,DNS:named.test,IP:127.0.0.1", "extendedKeyUsage=serverAuth"

    def own(name, subject, *extensions):
        new = ["-newkey", *ec, "-nodes", "-keyout", f"{name}.key", "-out", f"{name}.pem"]
        more = [a for e in extensions for a in ("-addext", e)]
        openssl("req", "-x509", *new, "-days", "30", "-subj", f"/CN={subject}", *more)

    def issued(name, *extensions, key=ec, days=30, digest="sha256", ca="ca"):
        new = ["-newkey", *key, "-nodes", "-keyout", f"{name}.key", "-out", f"{name}.csr"]
        openssl("req", *new, "-subj", "/CN=localhost")
        (folder / "ext").write_text("\n".join([names, *extensions]))
        ca = ["-CA", f"{ca}.pem", "-CAkey", f"{ca}.key", "-CAcreateserial"]
        out = ["-out", f"{name}.pem", "-days", str(days), f"-{digest}", "-extfile", "ext"]
        openssl("x509", "-req", "-in", f"{name}.csr", *ca, *out)

    own("ca", "CheckNet CA", "basicConstraints=critical,CA:TRUE")
    own("other", "CheckNet CA", "basicConstraints=critical,CA:TRUE")  # by its name the same
    unnamed = ["subjectKeyIdentifier=none", "authorityKeyIdentifier=none"]  # nothing tells whose key signed
    own("twin", "CheckNet CA", "basicConstraints=critical,CA:TRUE", *unnamed)
    own("bad", "localhost", names, server)
    issued("good", server)
    issued("evil", server, ca="other")
    issued("client", "extendedKeyUsage=clientAuth")
    issued("nothing")
    issued("days825", server, days=825)
    issued("days826", server, days=826)
    issued("sha1", server, digest="sha1")
    issued("rsa1024", server, key=["rsa:1024"])
    issued("rsa2048", server, key=["rsa:2048"])

    def context(name, protocol=None):
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        c.load_cert_chain(folder / f"{name}.pem", folder / f"{name}.key")
        if protocol:
            c.set_alpn_protocols([protocol])
        return c
    (folder / "padded.pem").write_text((folder / "good.pem").read_text() + (folder / "bad.pem").read_text())
    (folder / "padded.key").write_text((folder / "good.key").read_text())
    return folder / "ca.pem", context("good"), context("bad"), context("padded"), context("good", "h2")


class Proxy(http.server.BaseHTTPRequestHandler):
    seen = []

    def log_message(self, *a):
        pass

    def do_CONNECT(self):
        self.seen.append(f"CONNECT {self.path}")
        host, port = self.path.rsplit(":", 1)
        if host == "none.test":
            return self.send_error(502)
        host = "localhost" if host.endswith(".test") else host
        with socket.create_connection((host, int(port))) as there:
            self.send_response(200, "Connection established")
            self.end_headers()
            pair = {self.connection: there, there: self.connection}
            while True:
                for s in select.select(list(pair), [], [], 30)[0]:
                    data = s.recv(65536)
                    if not data:
                        return
                    pair[s].sendall(data)

    def do_GET(self):
        self.seen.append(f"GET {self.path}")
        body = b"from the proxy"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def proxy():
    server = Quiet(("127.0.0.1", 0), Proxy)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1], Proxy.seen
