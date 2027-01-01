#!/usr/bin/env python3
"""The web that scripts/webview-check.py's part `web` gives the test app's WebViews (WebViewNetworkTest), on 127.0.0.1:

    scripts/webview-fixture.py DIR [IP]

Prints one JSON line with its ports, then serves until its input closes: "http" and "https" (with DIR/cert.pem, for
*.apksim.test), "bad" (https with a certificate nobody trusts). With an IP, one of this Mac's own, also "own" (https
there), whose certificate names no issuer it sends, but where to fetch that one: "aia", new each time, or the Mac would know it;
"lan" (http there), "six" (https at ::1) and "here" (https at 127.0.0.1, for nothing else).
DIR/requests.log gets a line for each connection, "NAME connected", and each request, "NAME HOST METHOD PATH", as it comes.
Any path takes ms=N: its answer comes after that long.
The pages are in `Page.get`. Needs openssl. Standard library only."""
import base64, hashlib, http.server, json, secrets, socket, ssl, struct, subprocess, sys, threading, time, urllib.parse
from pathlib import Path

DIR = Path(sys.argv[1])
hits, carried, lock = {}, [], threading.Lock()


def certificate(name):
    cert, key = DIR / f"{name}.pem", DIR / f"{name}-key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "30",
                    "-subj", "/CN=apksim.test", "-addext", "subjectAltName=DNS:*.apksim.test,DNS:*.localhost"], check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)
    return context


def openssl(*args):
    subprocess.run(["openssl", *map(str, args)], check=True, capture_output=True)


def unfinished(ip, issuer):
    """A certificate for `ip` by an intermediate that only `issuer`, an address, has."""
    d, name = DIR / "aia", secrets.token_hex(6)
    d.mkdir(exist_ok=True)
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", d / "root.key", "-out", d / "root.pem", "-days", "30", "-subj", f"/CN=root {name}")
    for who, by, extensions in (("middle", "root", "basicConstraints=critical,CA:TRUE\n"),
                                ("leaf", "middle", f"subjectAltName=IP:{ip}\nextendedKeyUsage=serverAuth\nauthorityInfoAccess=caIssuers;URI:{issuer}\n")):
        (d / f"{who}.ext").write_text(extensions)
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-keyout", d / f"{who}.key", "-out", d / f"{who}.csr", "-subj", f"/CN={who} {name}")
        openssl("x509", "-req", "-in", d / f"{who}.csr", "-CA", d / f"{by}.pem", "-CAkey", d / f"{by}.key", "-CAcreateserial", "-days", "30",
                "-extfile", d / f"{who}.ext", "-out", d / f"{who}.pem")
    openssl("x509", "-in", d / "middle.pem", "-outform", "DER", "-out", d / "middle.der")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(d / "leaf.pem", d / "leaf.key")
    return context


def log(line):
    with lock, open(DIR / "requests.log", "a") as f:
        f.write(line + "\n")


class Page(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60

    def log_message(self, *a):
        pass

    def answer(self, body, status=200, kind="text/html; charset=utf-8", **headers):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(status)
        if status != 204:
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
        for k, v in {"Cache_Control": "no-store", **headers}.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        self.wfile.write(b"" if status == 204 else body)

    def do_GET(self):
        self.serve("")

    def do_POST(self):
        self.serve(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())

    def serve(self, body):
        url = urllib.parse.urlsplit(self.path)
        host = self.headers.get("Host", "").split(":")[0]
        with lock:
            n = hits[host + url.path] = hits.get(host + url.path, 0) + 1
            if "X-Mine" in self.headers:
                carried.append(host + url.path)
        log(f"{self.server.name} {host} {self.command} {self.path}")
        try:
            self.get(url.path, dict(urllib.parse.parse_qsl(url.query)), n, body)
        except OSError:
            self.close_connection = True

    def get(self, path, q, n, body):
        def page(what, title=None):
            self.answer(f"<!doctype html><title>{title or path[1:]}</title><meta name=viewport content='width=device-width'>{what}")

        time.sleep(int(q.get("ms", 0)) / 1000)
        if path == "/redirect":
            self.answer("", 302, Location=q["to"])
        elif path == "/once":  # a page the first time, then a redirect
            if n == 1:
                self.answer("<title>once</title>once", Cache_Control="no-store")
            else:
                self.answer("", 302, Location=q["to"])
        elif path == "/gone":
            self.answer("<title>gone</title>no such page", 404, X_Fixture="yes")
        elif path == "/odd":
            self.answer("<title>odd</title>go away", 999)
        elif path == "/nothing":
            self.answer("", 204)
        elif path == "/file":
            self.answer("a,b\n", 200, "text/csv", Content_Disposition="attachment; filename=a.csv")
        elif path == "/pdf":
            self.answer(b"%PDF-1.1\n1 0 obj<</Pages 2 0 R>>endobj 2 0 obj<</Kids[3 0 R]/Count 1>>endobj 3 0 obj<</Parent 2 0 R/MediaBox[0 0 9 9]>>endobj trailer<</Root 1 0 R>>", 200, "application/pdf")
        elif path == "/hang":
            time.sleep(40)
            self.close_connection = True
        elif path == "/slow":
            page("slow")
        elif path.startswith("/asked"):
            page(self.path)
        elif path == "/broken":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", "100000")
            self.end_headers()
            self.wfile.write(b"<!doctype html><title>broken</title>" + b"<p>half a page" * 200)
            self.wfile.flush()
            time.sleep(0.5)
            self.connection.close()
            self.close_connection = True
        elif path == "/headers":
            page(json.dumps({k.lower(): v for k, v in self.headers.items()}).replace("<", "&lt;"))
        elif path == "/carried":  # who has been sent X-Mine since this was last asked
            with lock:
                was = " ".join(sorted(set(carried)))
                carried.clear()
            page(was or "nobody")
        elif path == "/session" and "over=1" in self.headers.get("Cookie", ""):
            self.answer("", 302, Location=q["to"])
        elif path == "/session":
            page("in")
        elif path == "/count":
            page(str(n))
        elif path == "/posted-gone":
            self.answer("<title>gone</title>no such form", 404)
        elif path == "/posted":
            page(f"{self.command} {body} {n}")
        elif path == "/login":
            self.answer("<title>login</title>who are you", 401, WWW_Authenticate='Basic realm="fixture"')
        elif path == "/cookie":
            self.answer(f"<title>cookie</title>{self.headers.get('Cookie', 'none')}", Set_Cookie="visit=1; Max-Age=1000")
        elif path == "/set":  # a cookie of the test's choice, and where to go next
            if "to" in q:
                self.answer("", 302, Location=q["to"], Set_Cookie=q["cookie"])
            else:
                self.answer("<title>set</title>", Set_Cookie=q["cookie"])
        elif path == "/sent":
            page("", "sent " + (self.headers.get("Cookie") or "none"))
        elif path == "/cached":
            self.answer(f"<title>cached</title>{n}", Cache_Control="max-age=1000")
        elif path == "/data":
            self.answer('{"n": 1}', 200, "application/json", Access_Control_Allow_Origin="*")
        elif path == "/pixel":
            self.answer(base64.b64decode("R0lGODlhAQABAPAAAP8AAAAAACwAAAAAAQABAAACAkQBADs="), 200, "image/gif")
        elif path == "/issuer":
            self.answer((DIR / "aia/middle.der").read_bytes(), 200, "application/pkix-cert")
        elif path == "/socket":
            self.socket()
        elif path == "/page":  # whatever the test asks for
            page(q.get("html", ""), q.get("title", "page"))
        else:
            page("ok")

    def socket(self):
        """Answers the first text message with it in capitals."""
        accept = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.wfile.write(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n".encode())
        self.wfile.flush()
        length = self.rfile.read(2)[1] & 0x7F
        mask = self.rfile.read(4)
        text = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(length))).upper()
        self.wfile.write(struct.pack("BB", 0x81, len(text)) + text)
        self.wfile.flush()
        time.sleep(1)
        self.close_connection = True


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64

    def __init__(self, name, context=None, ip="127.0.0.1"):
        self.address_family = socket.AF_INET6 if ":" in ip else socket.AF_INET
        super().__init__((ip, 0), Page)
        self.name, self.context = name, context
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def finish_request(self, request, address):
        log(f"{self.name} connected")
        if self.context:
            request.settimeout(10)
            request = self.context.wrap_socket(request, server_side=True)
        super().finish_request(request, address)

    def handle_error(self, request, address):
        pass


if __name__ == "__main__":
    DIR.mkdir(parents=True, exist_ok=True)
    (DIR / "requests.log").write_text("")
    servers = {"http": Server("http"), "https": Server("https", certificate("cert")), "bad": Server("https", certificate("bad"))}
    if sys.argv[2:]:
        servers["aia"] = Server("aia")
        servers |= {"lan": Server("lan", ip=sys.argv[2]), "six": Server("six", certificate("six"), "::1"), "here": Server("here", certificate("here"))}
        servers["own"] = Server("own", unfinished(sys.argv[2], f"http://127.0.0.1:{servers['aia'].server_port}/issuer"), sys.argv[2])
    print(json.dumps({k: s.server_port for k, s in servers.items()}), flush=True)
    sys.stdin.read()
