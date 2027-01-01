"""The site that CheckWeb's web views load: HTTP, and the same over TLS with a good certificate and with bad ones."""
import http.server
import json
import pathlib
import ssl
import subprocess
import threading
import time
import urllib.parse

SEEN = []  # (method, path, headers, body) of every request


class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, body, status=200, headers=(), kind="text/html; charset=utf-8"):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(status)
        for name, value in [("Content-Type", kind), ("Content-Length", str(len(body))), *headers]:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def page(self, title, body="", **more):
        self.send(f"<!DOCTYPE html><title>{title}</title><body>{body}", **more)

    def answer(self):
        url = urllib.parse.urlsplit(self.path)
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        SEEN.append((self.command, self.path, dict(self.headers), body))
        name = url.path.strip("/")
        if name == "redirect":
            self.page("moved", status=302, headers=[("Location", "/arrived"), ("Set-Cookie", "way=over; Path=/")])
        elif name == "cookies":
            self.page("cookies", headers=[("Set-Cookie", "one=1; Path=/"), ("Set-Cookie", "two=2; Path=/; HttpOnly; Expires=Wed, 01 Jan 2099 00:00:00 GMT")])
        elif name == "seen":
            self.page("seen", json.dumps({"cookie": self.headers.get("Cookie", ""), "agent": self.headers.get("User-Agent", ""), "language": self.headers.get("Accept-Language", ""),
                                          "x": self.headers.get("X-App", ""), "method": self.command, "body": body.decode()}).join(["<pre>", "</pre>"]))
        elif name == "signin" and not url.query and self.headers.get("X-App") == "yes":
            self.page("done", status=302, headers=[("Location", "checkweb://done?code=yes")])
        elif name == "signin" and url.query:
            self.page("sign in", "<iframe src=/other></iframe><script>onload = () => setTimeout(() => { location.href = 'checkweb://done?code=yes' }, 50)</script>")
        elif name == "leave":
            self.page("done", status=302, headers=[("Location", "otherapp://open?x=1")])
        elif name == "missing":
            self.page("not there", status=404)
        elif name == "private":
            if self.headers.get("Authorization") == "Basic dXNlcjpwYXNz":
                self.page("let in")
            else:
                self.page("refused", status=401, headers=[("WWW-Authenticate", 'Basic realm="Check"')])
        elif name == "file.bin":
            self.send(b"\0\1\2" * 1000, kind="application/octet-stream", headers=[("X-Kind", "file")])
        elif name == "slow":
            time.sleep(3)
            self.page("late")
        elif name == "large":
            self.send(b"0123456789" * 500000, kind="text/plain")
        elif name == "frames":
            self.page("frames", f"<iframe src='http://localhost:{self.server.server_address[1]}/inner'></iframe>")
        elif name == "inner":
            self.page("inner", "<script>addEventListener('message', e => webkit.messageHandlers.note.postMessage(e.data)); webkit.messageHandlers.note.postMessage('inner is here')</script>")
        elif name == "colours":
            self.page("colours", "<meta name=viewport content='width=device-width,initial-scale=1'><style>body { margin: 0; background: #0a0 } div { width: 100px; height: 100px; background: #c00 }</style><div></div>")
        elif name == "desktop":
            self.page("desktop", "<style>body { margin: 0 } #box { width: 900px; height: 40px }</style><div id=box>Desktop layout</div>")
        else:
            self.page(name)

    do_GET = do_POST = do_HEAD = answer


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, address):  # who does not like the certificate leaves in the middle
        pass


def serve(context=None):
    server = Server(("127.0.0.1", 0), Site)
    if context:
        server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


def certificates(folder):
    """The file of a CA of our own, and contexts: good, for another name, expired, and one that nobody has signed but itself."""
    folder = pathlib.Path(folder)

    def openssl(*args):
        subprocess.run(["openssl", *args], cwd=folder, check=True, capture_output=True)

    key = ["-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes"]
    openssl("req", "-x509", *key, "-keyout", "ca.key", "-out", "ca.pem", "-days", "30", "-subj", "/CN=CheckWeb CA", "-addext", "basicConstraints=critical,CA:TRUE")
    openssl("req", "-x509", *key, "-keyout", "alone.key", "-out", "alone.pem", "-days", "30", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost", "-addext", "extendedKeyUsage=serverAuth")
    (folder / "ca.cnf").write_text("[ca]\ndefault_ca=d\n[d]\ndatabase=index\nserial=serial\nnew_certs_dir=.\ndefault_md=sha256\npolicy=p\nunique_subject=no\ncopy_extensions=none\n[p]\ncommonName=supplied\n")
    (folder / "index").write_text("")
    (folder / "serial").write_text("1000\n")

    def issued(name, host, start, end):
        openssl("req", "-new", *key, "-keyout", f"{name}.key", "-out", f"{name}.csr", "-subj", f"/CN={host}")
        (folder / "ext").write_text(f"subjectAltName=DNS:{host}\nextendedKeyUsage=serverAuth\n")
        openssl("ca", "-batch", "-config", "ca.cnf", "-cert", "ca.pem", "-keyfile", "ca.key", "-in", f"{name}.csr", "-out", f"{name}.pem", "-notext",
                "-startdate", start, "-enddate", end, "-extfile", "ext")

    def day(offset):
        return time.strftime("%Y%m%d%H%M%SZ", time.gmtime(time.time() + offset * 86400))
    issued("good", "localhost", day(-1), day(20))
    issued("name", "elsewhere.test", day(-1), day(20))
    issued("expired", "localhost", day(-20), day(-1))

    def context(name):
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        c.load_cert_chain(folder / f"{name}.pem", folder / f"{name}.key")
        return c
    return folder / "ca.pem", {name: context(name) for name in ("good", "name", "expired", "alone")}
