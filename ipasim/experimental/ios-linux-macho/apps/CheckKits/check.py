"""Linkboard: LinkPresentation (pages from a server of the test's), QuickLookThumbnailing, HomeKit without a home, CarPlay without a
car, MetricKit without payloads."""
import base64
import http.server
import struct
import threading
import time
import zlib

GAPS = {
    "MetricKit: nothing gathers metrics or diagnostics here, no payload will come",
    "UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to",
    "QuickLookThumbnailing: a thumbnail of anything but pictures, PDF, films and text",
    "HomeKit: there is no iCloud account, so there are no homes and none can be added",
}



def png(width, height, color):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(color) * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


PIER = """<!doctype html><html><head><!-- <title>Not this</title> --><title>The pier | Harbour</title>
<script>var x = "<meta property='og:title' content='nor this'>";</script>
<meta content="Harbour &amp; Pier &#8211; opening hours" property="og:title">
<meta property="og:image" content="/pier.png"><link rel="icon" href="/tab.png"><link rel="apple-touch-icon" href="touch.png">
</head><body><p>Open.</p></body></html>"""


PICTURE = png(20, 20, (0, 0, 200))
LONG = 40 << 20  # nobody needs all of these
# Pages and what is to be said of them.
PAGES = {
    "latin": ("text/html; charset=iso-8859-1", b"<title>Caf\xe9 \x96 men\xfc</title>", "Café – menü"),
    "russian": ("text/html", '<html><meta http-equiv=content-type content="text/html; charset=windows-1251"><title>Причал</title>'.encode("cp1251"), "Причал"),
    "chinese": ("text/html", '<meta charset="gb2312"><title>码头</title>'.encode("gbk"), "码头"),
    "names": ("text/html", "<title>Caf&eacute; &alpha; &hearts; &#150; &#x20ac; &no; Größe</title><p>".encode() + b"\xff</p>", "Café α ♥ – € &no; Größe"),
    "openers": ("text/html", b"<title>Openers</title>" + b"<!--" * 200000, "Openers"),
    "ands": ("text/html", b"<title>Ands</title><meta name=x content='" + b"&" * 300000 + b"'><meta " + b"a" * 300000, "Ands"),
    "quotes": ("text/html", b"""<p title="<title>no</title>"><title>Quotes</title><meta property=og:image content=data:image/png;base64,""" + base64.b64encode(PICTURE) + b">", "Quotes, image"),
    "types": ("text/html", b"<title>Types</title><meta property=og:image content=/x.jpg><link rel=icon href=/octets>", "Types, image, icon"),
    "x.jpg": ("image/jpg", PICTURE, "x.jpg, image"),
    "octets": ("application/octet-stream", PICTURE, "octets"),
    "bigpicture": ("text/html", b"<title>Too big</title><meta property=og:image content=/long.png>", "Too big"),
}
LONGS = {"/long": ("text/html", b"<title>Long page</title>"), "/film.mp4": ("video/mp4", b""), "/long.png": ("image/png", PICTURE)}


class Handler(http.server.BaseHTTPRequestHandler):
    seen, sent, folder = [], {}, ""

    def long(self):
        kind, start = LONGS[self.path]
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.end_headers()  # without a length
        n = self.wfile.write(start)
        try:
            while n < LONG:
                n += self.wfile.write(b" " * 65536)
        except OSError:
            pass
        self.close_connection = True
        self.sent[self.path] = n

    def do_GET(self):
        self.seen.append(self.path)
        if self.path in LONGS:
            return self.long()
        if self.path in ("/moved", "/inside"):
            self.send_response(302)
            self.send_header("Location", "/pier" if self.path == "/moved" else f"file://{self.folder}/own.png")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path in ("/slow", "/later"):
            time.sleep(4)
        pages = {"/pier": ("text/html; charset=utf-8", PIER.encode()), "/plain": ("text/html", b"<title>\n Plain\n page </title>"),
                 "/pier.png": ("image/png", png(120, 60, (200, 60, 40))), "/touch.png": ("image/png", png(60, 60, (30, 120, 90)))}
        pages |= {"/" + name: page[:2] for name, page in PAGES.items()}
        pages["/own"] = ("text/html", f"<title>Own files</title><meta property=og:image content='file://{self.folder}/own.png'>"
                                      f"<base href='FILE://{self.folder}/'><link rel=icon href=own.png>".encode())
        kind, data = pages.get(self.path, ("text/html", b"?"))
        try:
            self.send_response(200 if self.path in pages else 404)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except OSError:
            pass

    def log_message(self, *a):
        pass


def check(app):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    server.handle_error = lambda *a: None
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def add(path):
        app.tap_text("Address")
        app.type(f"http://127.0.0.1:{server.server_address[1]}/{path}")
        app.tap_text("Add")

    add("pier")
    app.wait_text("Harbour & Pier – opening hours, image, icon")
    app.wait_text("Harbour & Pier – opening hours, 127.0.0.1")
    app.settle()
    app.shot("card")
    # Its picture came after the card was measured, and has its whole height (half the width) between the two texts.
    title = app.wait_text("Harbour & Pier – opening hours").rect
    line, wide = app.wait_text("Harbour & Pier – opening hours, image, icon").rect, app.pixels()[0]
    app.expect(title[1] - line[3] > wide * 0.4, f"the card is cut: {line} and {title}")
    app.expect("/tab.png" not in Handler.seen and "/favicon.ico" not in Handler.seen, Handler.seen)
    app.tap_text("Share link")
    app.wait_text("Copy")
    app.settle()
    app.shot("share")
    app.tap_text("Close")
    app.no_text("Copy")
    add("moved")
    app.wait_text("Harbour & Pier – opening hours, image, icon, moved to pier")
    add("plain")
    app.wait_text("Plain page")
    app.expect(Handler.seen[-1] == "/plain", Handler.seen)
    add("missing")
    app.wait_text("Failed")
    add("slow")
    app.wait_text("Too slow")
    add("later")
    app.wait_text("Cancelled")

    # Each is looked at whether or not those before it are right.
    wrong = []

    def expect(path, *texts):
        add(path)
        text, deadline = "", time.time() + 45
        while text in ("", "Loading") and time.time() < deadline:
            time.sleep(0.05)
            shown = [n.text for n in app.nodes()]
            if not any(t.startswith("http:") for t in shown):  # the field is empty once it has begun
                text = shown[shown.index("Add") + 1]
        if text not in texts:
            wrong.append(f"{path}: {text}, not {texts[0]}")

    Handler.folder = app.data
    (app.data / "own.png").write_bytes(PICTURE)
    expect("own", "Own files")
    expect("inside", "Failed")
    for path, page in PAGES.items():
        expect(path, page[2])
    expect("long", "Long page")
    expect("film.mp4", "film.mp4")
    deadline = time.time() + 20
    while len(Handler.sent) < len(LONGS) and time.time() < deadline:
        time.sleep(0.1)
    for path in LONGS:
        if Handler.sent.get(path, LONG) >= LONG:
            wrong.append(f"{path} was read to its end")
    expect("race", "Raced")
    app.expect(not wrong, "\n".join(wrong))

    app.tap_text("Files")
    app.wait_text("Saved 40x20")
    app.wait_text("thumbnail 160x80")
    app.wait_text("thumbnail 124x160")
    app.wait_text("thumbnail 120x160")
    app.wait_text("generation failed, icon")
    app.wait_text("generation failed, nothing")
    app.shot("files")

    app.tap_text("Around")
    app.tap_text("Add home")
    app.tap_text("Find homes")
    app.wait_text("Links can switch your lights.")
    app.tap_text("Allow")
    app.wait_text("0 homes, allowed")
    app.tap_text("Add home")
    app.wait_text("Sign in to iCloud first")
    app.tap_text("Prepare car")
    app.wait_text("2 items in 2 tabs, wind in section 1, no car")
    app.tap_text("Measure")
    app.wait_text("0 payloads, feed measured, none unknown")
    app.shot("around")
    app.expect(app.gaps() == GAPS, app.gaps() ^ GAPS)
