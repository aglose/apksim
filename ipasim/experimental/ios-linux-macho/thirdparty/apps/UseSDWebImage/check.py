"""SDWebImage: rows that load, are cancelled and come from the caches, animated images, transformers, errors, prefetching; own server."""
import http.server
import pathlib
import re
import struct
import threading
import zlib


def png(width, height, colour):  # colour: of a point
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + b"".join(bytes(colour(x, y)) for x in range(width)) for y in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def gif(size, frames, loops):  # frames: (colour of four, hundredths of a second)
    out = b"GIF89a" + struct.pack("<HHBBB", size, size, 0x91, 0, 0) + bytes([255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255])
    if loops is not None:
        out += b"\x21\xff\x0bNETSCAPE2.0\x03\x01" + struct.pack("<H", loops) + b"\0"
    for colour, delay in frames:
        out += b"\x21\xf9\x04\x04" + struct.pack("<H", delay) + b"\0\0" + b"\x2c" + struct.pack("<HHHHB", 0, 0, size, size, 0) + b"\x02"
        bits = n = 0
        for code in [c for _ in range(size * size // 2) for c in (4, colour, colour)] + [5]:  # cleared before the codes grow
            bits, n = bits | code << n, n + 3
        data = bits.to_bytes((n + 7) // 8, "little")
        out += b"".join(bytes([len(data[i:i + 255])]) + data[i:i + 255] for i in range(0, len(data), 255)) + b"\0"
    return out + b"\x3b"


def picture(n):
    return n * 37 % 256, 120, n * 91 % 256


class Server:
    def __init__(self):
        self.requests, self.open, outer = [], threading.Event(), self
        self.seen = threading.Lock()
        turned = pathlib.Path(__file__).parents[3] / "apps/CheckGraphics/Resources/turned.jpg"
        files = {
            "/quarters.png": png(60, 40, lambda x, y: [[(255, 0, 0), (0, 255, 0)], [(0, 0, 255), (255, 255, 255)]][y >= 20][x >= 30]),
            "/tall.png": png(100, 200, lambda x, y: (x * 7 % 256, y * 13 % 256, x * y % 256) if y < 190 else (0, 0, 255)),
            "/anim.gif": gif(20, [(0, 30), (1, 30), (2, 40)], 3), "/anim.gif?forever": gif(20, [(0, 30), (1, 30), (2, 40)], 0), "/anim.gif?player": gif(20, [(0, 30), (1, 30), (2, 40)], 0),
            "/turned.jpg": turned.read_bytes(), "/text.png": b"this is no picture"}
        files["/quarters@2x.png"] = files["/quarters.png"]

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                with outer.seen:
                    outer.requests.append((self.path, dict(self.headers)))
                    times = sum(p == self.path for p, _ in outer.requests)
                status, data = 200, files.get(self.path)
                if m := re.match(r"/(pic|held)/(\d+)\.png", self.path):
                    n = int(m[2])
                    if m[1] == "held" or 20 <= n < 30 and not outer.open.is_set():
                        outer.open.wait(120)
                    data = png(60, 40, lambda x, y: picture(n))
                elif self.path == "/changing.png":
                    data = png(4, 4, lambda x, y: (255, 0, 0) if times == 1 else (0, 0, 255))
                elif data is None:
                    status, data = 404, b"none"
                self.send_response(status)
                self.send_header("Content-Type", "image/gif" if ".gif" in self.path else "image/png")
                self.send_header("Content-Length", str(len(data)))
                if self.path == "/changing.png":
                    self.send_header("Cache-Control", "no-cache")
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def asked(self, path):
        return [h for p, h in self.requests if p == path]


SERVER = Server()
ENV = {"ALBUM": SERVER.base}


def check(app):
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def rows():
        return {int(m[1]): (m[2], n.rect) for n in app.nodes() if (m := re.match(r"(\d+): (.*)", n.text or ""))}

    def shown(where):
        """Every row on the screen has its own picture."""
        app.wait_for(f"the rows of {where}", lambda: (r := rows()) and all(s in ("network", "memory", "disk") for s, _ in r.values()))
        app.settle()
        for n, (_, (l, t, r, b)) in rows().items():
            y = (t + b) // 2
            if 120 * scale < y < 700 * scale:
                got = app.pixel(l - 45 * scale, y)
                app.expect(got == picture(n), f"the picture of row {n} is {got}, not {picture(n)}")

    app.wait_text("0: network")
    shown("the first page")
    app.shot("album")
    first = len(rows())

    # Rows whose pictures the server holds back: scrolled past, their loads are cancelled and never show up in others.
    w, h = 393 * scale, 852 * scale
    app.wait_for("row 24", lambda: 24 in rows() or app.cmd(f"swipe {w / 2} {h * .7} {w / 2} {h * .3} 300") is None, 60)
    app.wait_for("the held pictures", lambda: any(re.match(r"/pic/2\d\.png", p) for p, _ in SERVER.requests))
    app.wait_for("row 59", lambda: 59 in rows() or app.cmd(f"swipe {w / 2} {h * .8} {w / 2} {h * .2} 200") is None, 60)
    SERVER.open.set()
    shown("the last page")
    app.wait_for("row 0", lambda: 0 in rows() or app.cmd(f"swipe {w / 2} {h * .3} {w / 2} {h * .8} 200") is None, 60)
    shown("the first page again")
    app.expect(all(rows()[n][0] == "memory" for n in range(5)), str(rows()))
    app.tap_text("Forget")
    app.wait_text("1: disk")
    shown("the first page from the disk")
    app.expect(all(len(SERVER.asked(f"/pic/{n}.png")) == 1 for n in range(first - 1)), "one request for each picture")
    app.tap_text("Count")
    m = re.match(r"(\d+) files, (\d+) cancelled", app.wait_text(re.compile(r"^\d+ files, \d+ cancelled")).text)
    app.expect(int(m[1]) >= 20 and int(m[2]) > 0, m[0])

    app.wait_text("Moving")
    app.cmd("tap-text Moving")  # and no `settle`: its pictures move for ever
    app.wait_text("SDAnimatedImage, 3 frames")
    seen = {"player": set(), "plain": set()}

    def look():
        for name, x in (("player", 70), ("plain", 190)):
            seen[name].add(app.pixel(x * scale, 250 * scale))
        return all({(255, 0, 0), (0, 255, 0), (0, 0, 255)} <= c for c in seen.values())
    app.wait_for("three colours of both", look, 30)
    app.wait_for("the button's picture", lambda: app.pixel(290 * scale, 220 * scale) == picture(7))
    app.shot("moving")
    app.cmd("back")
    app.tap_text("Trials")
    app.wait_text("All trials pass", 60)
    app.expect(SERVER.asked("/pic/103.png?modified")[0].get("X-From") == "album", "the header of the modifier")
    app.expect(re.match(r"image/", SERVER.asked("/pic/1.png")[0].get("Accept", "")), str(SERVER.asked("/pic/1.png")[0]))
