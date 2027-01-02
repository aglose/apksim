"""Data, keys and system stores inside the app's container. The certificates, files and servers that the app meets are made here."""
import base64
import http.server
import pathlib
import re
import socketserver
import ssl
import struct
import subprocess
import tempfile
import threading

GAPS = {
    "NSLocale: no data for language",  # Greek and Thai, whose index sections are checked
    "UILocalizedIndexedCollation: the sections of Chinese names without ICU (install the package libicu74 or a newer one)",  # where it is not installed
    'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)',  # the picture of a video in the picker
}
folder = pathlib.Path((keep := tempfile.TemporaryDirectory(prefix="checkdata-")).name)


def openssl(*args):
    subprocess.run(["openssl", *args], cwd=folder, check=True, capture_output=True)


def tlv(tag, body):
    n = len(body)
    return bytes([tag]) + (bytes([n]) if n < 128 else bytes([0x82]) + struct.pack(">H", n)) + body


def parts(der):
    """The elements inside of a sequence, as (tag, body)."""
    out, at = [], 0
    while at < len(der):
        tag, n, at = der[at], der[at + 1], at + 2
        if n & 128:
            n, at = int.from_bytes(der[at:at + (n & 127)], "big"), at + (n & 127)
        out.append((tag, der[at:at + n]))
        at += n
    return out


def files():
    ec, rsa = ["ec", "-pkeyopt", "ec_paramgen_curve:prime256v1"], ["rsa:2048"]
    openssl("req", "-x509", "-newkey", *ec, "-nodes", "-keyout", "ca.key", "-out", "ca.pem", "-days", "30", "-subj", "/CN=Data CA", "-addext", "basicConstraints=critical,CA:TRUE")
    for name, key, subject, more in (("ann", rsa, "/O=Example/CN=Ann", "extendedKeyUsage=clientAuth\nsubjectAltName=email:ann@example.com"),
                                     ("curve", ec, "/CN=Curve", "extendedKeyUsage=clientAuth"),
                                     ("server", ec, "/CN=localhost", "extendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost"),
                                     ("other", ec, "/CN=other.test", "extendedKeyUsage=serverAuth\nsubjectAltName=DNS:other.test")):
        openssl("req", "-newkey", *key, "-nodes", "-keyout", f"{name}.key", "-out", f"{name}.csr", "-subj", subject)
        (folder / "ext").write_text(more)
        openssl("x509", "-req", "-in", f"{name}.csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial", "-out", f"{name}.pem", "-days", "30", "-extfile", "ext")

    def p12(name, of, *more, password="secret"):
        openssl("pkcs12", "-export", "-in", f"{of}.pem", "-inkey", f"{of}.key", "-out", f"{name}.p12", "-passout", f"pass:{password}", *more)
        return (folder / f"{name}.p12").read_bytes()
    new = p12("new", "ann", "-name", "My identity", "-certfile", "ca.pem")
    old = p12("old", "ann", "-legacy", "-name", "My identity")
    # The same file, that says that its password is to be hashed two thousand million times
    version, safe, (_, mac) = parts(parts(new)[0][1])
    digest, salt, _ = parts(mac)
    long = tlv(0x30, tlv(*version) + tlv(*safe) + tlv(0x30, tlv(*digest) + tlv(*salt) + tlv(2, b"\x7f\xff\xff\xff")))
    made = {"P12_NEW": new, "P12_OLD": old, "P12_LONG": long, "P12_EC": p12("ec", "curve", password=""), "P12_SERVER": p12("srv", "server", "-certfile", "ca.pem")}
    return {k: base64.b64encode(v).decode() for k, v in made.items()}


class Socks(socketserver.StreamRequestHandler):
    """RFC 1928 with a name and a password, and SOCKS 4A. It is the far side as well: echo.test says the version and what it hears."""
    def handle(self):
        read, send = self.rfile.read, self.wfile.write
        version = read(1)[0]
        if version == 4:
            _, port, address = struct.unpack(">BH4s", read(7))
            words = []
            while len(words) < 2:
                word = b""
                while (b := read(1)) != b"\0":
                    word += b
                words.append(word)
            good = words[1] == b"echo.test" and port == 7 and address == b"\0\0\0\1"
            send(bytes([0, 90 if good else 91]) + bytes(6))
        else:
            methods = read(read(1)[0])
            if 2 not in methods:
                return send(b"\5\xff")
            send(b"\5\2")
            read(1)
            who = read(read(1)[0]), read(read(1)[0])
            send(bytes([1, who != (b"ann", b"pass")]))
            if who != (b"ann", b"pass"):
                return
            _, _, _, kind = read(4)
            place = read(4) if kind == 1 else read(read(1)[0])
            port = struct.unpack(">H", read(2))[0]
            good = (place, port) in ((b"echo.test", 7), (b"\x0a\1\2\3", 8))
            send(bytes([5, 0 if good else 5, 0, 3, 4]) + b"here" + b"\0\7")
        if good:
            send(str(version).encode() + read(5))


class Who(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        subject = dict(pair for part in self.connection.getpeercert()["subject"] for pair in part)
        body = subject["commonName"].encode()
        if self.path == "/digest":
            body += b" by digest"
            if not self.headers.get("Authorization", "").startswith("Digest "):
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Digest realm="data", nonce="1", qop="auth"')
                self.send_header("Content-Length", "0")
                return self.end_headers()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Late(Who):
    """Keeps its connections open, and wants to know who asks for /private when that is asked for."""
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        body = b"open"
        if self.path == "/private":
            try:
                self.connection.verify_client_post_handshake()
                body = b"asked"
            except ssl.SSLError:
                body = b"cannot ask"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Mutual(http.server.ThreadingHTTPServer):
    name, late = "server", False

    def finish_request(self, request, address):
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(folder / f"{self.name}.pem", folder / f"{self.name}.key")
        context.load_verify_locations(folder / "ca.pem")
        context.verify_mode = ssl.CERT_REQUIRED
        context.post_handshake_auth = self.late
        super().finish_request(context.wrap_socket(request, server_side=True), address)

    def handle_error(self, *args):
        pass


class Other(Mutual):
    name = "other"


class LateServer(Mutual):
    late = True


def served(server):
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return str(server.server_address[1])


CLIP = pathlib.Path(__file__).parents[1] / "CheckPlayer/Resources/short.mp4"
ENV = {**files(), "DATA_CLIP": base64.b64encode(CLIP.read_bytes()).decode(), "DATA_SOCKS": served(socketserver.ThreadingTCPServer(("127.0.0.1", 0), Socks)), "DATA_MUTUAL": served(Mutual(("127.0.0.1", 0), Who)),
       "DATA_OTHER": served(Other(("127.0.0.1", 0), Who)), "DATA_LATE": served(LateServer(("127.0.0.1", 0), Late)), "TRUSTED": "1"}
ARGS = ["--ios-ca-cert", str(folder / "ca.pem"), "--permissions", "allow contacts, allow calendar, allow reminders, allow photos"]


def results(app, after=0):
    done = app.wait_for("the assertions", lambda: next((s for s in app.log[after:] if s.startswith("DONE")), None), 60)
    lines = [s for s in app.log[after:] if s.startswith("FAIL")]
    app.expect(not lines and done.endswith(" 0 failed"), "\n".join([*lines, done]))


def tap_photo(app, place):
    """The picture at that place of the grid, the newest first."""
    app.wait_text(re.compile("^(Photo|Video), "))
    app.settle()
    app.tap_node([n for n in app.nodes() if re.match("(Photo|Video), ", n.desc or n.text or "")][place])


def heard(app, after, line):
    app.wait_for(f"{line!r} in the log", lambda: any(s.endswith(line) for s in app.log[after:]))


def pickers(app):
    after = len(app.log)
    app.tap_text("Person")
    app.tap_text("Zoë Adams")
    heard(app, after, "picked Zoë +44 20 7946 0999")
    app.tap_text("Number")
    app.tap_text("Zoë Adams")  # has no address, and cannot be chosen
    app.tap_text("Ada Lovelace")
    app.tap_text("(020) 7946-0123")  # nor can a number
    app.shot("contact")
    app.tap_text("ada@example.com")
    heard(app, after, "picked Ada emailAddresses ada@example.com")
    app.tap_text("Person")
    app.tap_text("Cancel")
    heard(app, after, "picked nobody")

    app.tap_text("One photo")
    tap_photo(app, 0)
    heard(app, after, "picked 1 named 0")
    heard(app, after, "image 30")
    app.tap_text("All photos")
    tap_photo(app, 0)
    tap_photo(app, 2)
    app.shot("photos")
    app.tap_text("Add")
    heard(app, after, "picked 2 named 1")
    heard(app, after, "movie mp4 1")
    heard(app, after, "image 60")
    app.tap_text("Old picker")
    tap_photo(app, 1)
    heard(app, after, "old picker public.image 60 file 1 asset 1")


def background(app):
    after = len(app.log)
    app.expect(app.cmd("background tasks") == "clean pending; export.1 done; refresh pending", app.cmd("background tasks"))
    app.cmd("background launch refresh")
    heard(app, after, "launched refresh BGAppRefreshTask main 1")
    app.wait_for("its end", lambda: "refresh done" in app.cmd("background tasks"))
    app.expect("no request" in app.raw("background launch refresh"), app.raw("background launch refresh"))


def expire(app):
    after = len(app.log)
    app.cmd("background launch clean")
    heard(app, after, "launched clean main 0")
    app.expect(app.cmd("background tasks") == "clean running", app.cmd("background tasks"))
    app.cmd("background expire clean")
    heard(app, after, "expired clean")
    app.wait_for("its end", lambda: app.cmd("background tasks") == "clean failed")


def check(app):
    results(app)
    pickers(app)
    background(app)
    after = len(app.log)
    app.relaunch()  # what was saved is there
    results(app, after)
    expire(app)
    for locale in ("ru_RU", "ko_KR", "ja_JP", "el_GR", "th_TH", "zh_CN"):
        after = len(app.log)
        app.relaunch("--locale", locale)
        results(app, after)
        app.expect("sections of " + locale[:2] in app.log[after:], app.log[after:])
