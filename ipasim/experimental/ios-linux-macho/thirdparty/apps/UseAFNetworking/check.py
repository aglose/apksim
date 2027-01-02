"""AFNetworking 4: GET, forms, JSON, multipart, downloads, errors, cancelling, images, reachability, against this file's own server."""
import base64
import email.parser
import email.policy
import http.server
import json
import re
import struct
import threading
import time
import urllib.parse
import zlib

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
REPORT = b"0123456789" * 30000


def png(width, height, colour):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes(colour) * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Server:
    def __init__(self):
        self.requests, outer = [], self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def answer(self, status, data, kind="application/json", **headers):
                data = data if isinstance(data, bytes) else json.dumps(data).encode()
                self.send_response(status)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(data)))
                for k, v in headers.items():
                    self.send_header(k.replace("_", "-"), v)
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(data)

            def body(self):
                if self.headers.get("Transfer-Encoding") == "chunked":
                    data = b""
                    while n := int(self.rfile.readline(), 16):
                        data += self.rfile.read(n)
                        self.rfile.readline()
                    self.rfile.readline()
                    return data
                return self.rfile.read(int(self.headers.get("Content-Length") or 0))

            def handle_any(self):
                url, body = urllib.parse.urlsplit(self.path), self.body()
                outer.requests.append((self.command, self.path, dict(self.headers), body))
                path = url.path
                if path == "/search":
                    self.answer(200, {"total": 12, "results": [{"title": "Café Größe"}, {"title": "Crème"}]})
                elif path == "/login":
                    self.answer(201, {"name": "Ann"})
                elif path == "/notes":
                    self.answer(200, {"id": 7, "title": "x", "removed": None, "nested": {"gone": None}})
                elif path == "/photos":
                    self.answer(200, {"bytes": len(body)})
                elif path == "/report":
                    self.answer(200, REPORT, "text/plain", Content_Disposition='attachment; filename="report 2024.txt"')
                elif path == "/slow":
                    time.sleep(20)
                elif path == "/broken":
                    self.answer(200, b'{"a": [1, 2')
                elif path == "/page":
                    self.answer(200, b"<p>Hello</p>", "text/html")
                elif path == "/echo":
                    self.answer(200, {"method": self.command}, X_Method=self.command)
                elif path == "/feed.xml":
                    self.answer(200, b"<feed><entry/></feed>", "application/xml")
                elif path == "/photo.png":
                    self.answer(200, png(60, 40, (200, 30, 30)), "image/png")
                elif path == "/badge.png":
                    self.answer(200, png(20, 20, (30, 30, 200)), "image/png")
                else:
                    self.answer(404, {"error": "no such page"})
            do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = handle_any

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}/"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def last(self, path):
        return [r for r in self.requests if r[1].split("?")[0] == path][-1]


def check(app):
    server = Server()

    def go(row, *expected):
        app.tap_text(row)
        for e in expected:
            app.wait_text(e)

    go("Search", "No server yet")
    app.tap_text("Server address")
    app.type(server.base)
    app.cmd("key ENTER")
    app.wait_text("Reachable via WiFi")

    go("Search", "2 of 12: Café Größe, Crème")
    method, path, headers, _ = server.last("/search")
    app.expect(path == "/search?page=2&q=caf%C3%A9%20%26%20cr%C3%A8me&range%5Bfrom%5D=1&range%5Bto%5D=9&tags%5B%5D=a%20b&tags%5B%5D=c%2Bd", path)
    app.expect(headers.get("X-Client") == "UseAFNetworking/1.0" and headers.get("X-Trace") == "17", str(headers))
    app.expect(headers.get("Accept-Language") == "en-US;q=1" or headers.get("Accept-Language", "").startswith("en"), str(headers.get("Accept-Language")))
    app.expect(re.fullmatch(r"UseAFNetworking/1\.0 \(iPhone; iOS [\d.]+; Scale/[\d.]+\)", headers.get("User-Agent", "")), headers.get("User-Agent"))

    go("Sign In", "Welcome, Ann (201)")
    method, path, headers, body = server.last("/login")
    app.expect(method == "POST" and body == b"name=ann&remember=1", f"{method} {body}")
    app.expect(headers["Content-Type"] == "application/x-www-form-urlencoded", headers["Content-Type"])
    app.expect(headers["Authorization"] == "Basic " + base64.b64encode("ann:pässword".encode()).decode(), headers["Authorization"])

    go("Save Note", "saved as 7 with id nested title")
    _, _, headers, body = server.last("/notes")
    app.expect(headers["Content-Type"] == "application/json", headers["Content-Type"])
    app.expect(json.loads(body) == {"title": "Zoë's list", "done": False, "price": 12.5, "lines": ["milk", None]}, body.decode())

    go("Upload Photo", re.compile(r"^stored \d+ bytes, with progress, bar full$"))
    _, _, headers, body = server.last("/photos")
    form = email.parser.BytesParser(policy=email.policy.HTTP).parsebytes(b"Content-Type: " + headers["Content-Type"].encode() + b"\r\n\r\n" + body)
    parts = {p.get_param("name", header="content-disposition"): p for p in form.iter_parts()}
    app.expect(list(parts) == ["album", "photo", "caption", "size"], str(list(parts)))
    app.expect(parts["album"].get_payload(decode=True).decode() == "Lörrach" and parts["size"].get_payload(decode=True) == b"42", "the fields")
    app.expect(parts["photo"].get_payload(decode=True) == bytes((i * 31 >> 3) & 255 for i in range(600000)), "the photo")
    app.expect((parts["photo"].get_filename(), parts["photo"].get_content_type()) == ("photo.bin", "application/octet-stream"), "the photo's headers")
    app.expect((parts["caption"].get_filename(), parts["caption"].get_content_type()) == ("caption.txt", "text/plain"), str(parts["caption"].items()))
    app.expect(int(headers["Content-Length"]) == len(body), "Content-Length")

    go("Download Report", "report 2024.txt: 300000 bytes, 300000 of 300000")
    app.expect(next(app.data.rglob("report 2024.txt")).read_bytes() == REPORT, "the report")

    go("Slow Request", "waiting")
    app.wait_for("the slow request", lambda: any(r[1] == "/slow" for r in server.requests))
    go("Stop It", "NSURLErrorDomain -999, 0 tasks left")
    go("Missing Page", 'Request failed: not found (404) (-1011) 404 {"error": "no such page"}')
    go("Broken JSON", "Cocoa error 3840")
    go("Wrong Type", "serialization: Request failed: unacceptable content-type: text/html")
    go("Methods", "DELETE HEAD PATCH PUT")
    app.expect(any(r[0] == "DELETE" and r[1] == "/echo?a=1" for r in server.requests), "the parameters of DELETE")
    app.expect(any(r[0] == "PUT" and r[3] == b"a=1" for r in server.requests), "the parameters of PUT")
    go("XML", "NSXMLParser parses")
    app.wait_for("the activity indicator", lambda: any("network activity on" in s for s in app.log) and "network activity off" in "\n".join(app.log[-40:]))
    app.shot("client")

    go("People")
    app.wait_for("the images", lambda: (n := app.find(re.compile("photo"))) and {"photo 60x40", "cached", "status 404"} <= set((n.text or n.desc).split(", ")))
    app.wait_for("the button's image", lambda: any(r[1] == "/badge.png" for r in server.requests) and any(r[1].endswith("?background") for r in server.requests))
    app.settle()
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    app.shot("people")
    pixel = lambda x, y: app.pixel(x * scale, y * scale)
    app.wait_for("the photo", lambda: pixel(70, 170) == (200, 30, 30))
    app.expect(pixel(190, 170) == (128, 128, 128) or pixel(190, 170) == (127, 127, 127), f"the placeholder is {pixel(190, 170)}")
    app.wait_for("the button", lambda: pixel(310, 170) == (30, 30, 200) and pixel(265, 125) == (200, 30, 30))
