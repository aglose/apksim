"""Fetcher: transfers paused, continued with Range, cut off and checked; a file browser; previews."""
import hashlib
import http.server
import random
import re
import select
import threading
import time
import urllib.parse

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
GAPS = set()
NOTES = ("High water at the pier: 06:12 and 18:40.\n" + "The caf\u00e9 keeps a printed table, \u201cthe blue one\u201d.\n" * 24)[:1100]


class Server:
    """`hold[name]`: stops there until released or left, but for a byte now and then, as a silent transfer times out
    after a minute. `drop[name]`: hangs up there, once."""

    def __init__(self):
        r = random.Random(7)
        self.files = {n: r.randbytes(size) for n, size in (("big.bin", 4_000_000), ("slow.bin", 3_000_000), ("drop.bin", 2_000_000),
                                                          ("plain.bin", 1_000_000), ("away.bin", 2_500_000), ("tiny.bin", 2048))}
        self.files["small.txt"] = b"A small file.\n" * 40
        self.files["latin.txt"] = "Caf\u00e9 \u00dcbersicht".encode("cp1252")
        self.files["notes"] = NOTES.encode()
        self.requests, self.hold, self.drop, self.released = [], {}, {}, set()
        self.active, self.most_active, self.lock = 0, 0, threading.Lock()
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                with outer.lock:
                    outer.active += 1
                    outer.most_active = max(outer.most_active, outer.active)
                try:
                    outer.serve(self, self.path.strip("/").split("?")[0])
                except OSError:
                    self.close_connection = True
                finally:
                    with outer.lock:
                        outer.active -= 1

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def serve(self, h, name):
        data, start, asked = self.files.get(name), 0, h.headers.get("Range")
        self.requests.append((name, asked))
        if data is None:
            page = b"<h1>404</h1>"
            h.send_response(404)
            h.send_header("Content-Type", "text/html")
            h.send_header("Content-Length", str(len(page)))
            h.end_headers()
            h.wfile.write(page)
            return
        etag = f'"{hashlib.md5(data).hexdigest()}"'
        ranges = name != "plain.bin"
        m = re.fullmatch(r"bytes=(\d+)-", asked or "")
        if ranges and m and h.headers.get("If-Range", etag) == etag:
            start = int(m[1])
        h.send_response(206 if start else 200)
        if start:
            h.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        if ranges:
            h.send_header("ETag", etag)
            h.send_header("Accept-Ranges", "bytes")
        h.send_header("Content-Type", "text/plain; charset=utf-8" if name in ("notes", "small.txt") else "application/octet-stream")
        if name == "notes":
            h.send_header("Content-Disposition", 'attachment; filename="tide notes.txt"')
        h.send_header("Content-Length", str(len(data) - start))
        h.end_headers()
        at, extra, spoke = start, 0, time.time()
        while at < len(data):
            end = min(at + 65536, len(data))
            stop = self.hold.get(name, 0) + extra
            if name in self.hold and name not in self.released and at <= stop:
                if at < stop:
                    end = min(end, stop)
                elif time.time() - spoke > 10:
                    end, extra = at + 1, extra + 1
                else:
                    if select.select([h.connection], [], [], 0.05)[0]:
                        raise ConnectionError("the app has hung up")
                    continue
            if name in self.drop and at >= self.drop[name]:
                del self.drop[name]
                raise ConnectionError("on purpose")
            h.wfile.write(data[at:end])
            at, spoke = end, time.time()

    def asked(self, name):
        return [r for n, r in self.requests if n == name]

    def digest(self, name):
        return hashlib.sha256(self.files[name]).hexdigest()


def has(text):
    return re.compile(re.escape(text))


def check(app):
    server = Server()
    width, height, scale = map(float, re.match(r"(\d+)x(\d+) @([\d.]+)x", app.cmd("display")).groups())

    def add(path):
        app.tap_text("Add")
        app.wait_text("New Download")
        app.type(path if "://" in path else f"{server.base}/{path}")
        app.tap_text("Download")

    def continued(name, most):
        """The second request went on where the first one stopped."""
        asked = server.asked(name)
        m = re.fullmatch(r"bytes=(\d+)-", asked[-1] or "")
        app.expect(len(asked) == 2 and asked[0] is None and m and 0 < int(m[1]) <= most + 99, f"{name} was asked for with {asked}")

    def swipe_row(text):
        n = app.wait_text(has(text))
        y = (n.rect[1] + n.rect[3]) // 2
        app.cmd(f"drag {width * 0.8:.0f} {y} {width * 0.45:.0f} {y} 300")
        app.settle()

    def row_order(*names):
        tops = [app.wait_text(re.compile("^" + re.escape(n))).rect[1] for n in names]
        app.expect(tops == sorted(tops), f"the order is not {', '.join(names)}")

    app.wait_text("Nothing to download")
    app.shot("empty")
    add("ftp://example.com/file")
    app.wait_text("This Is Not a Web Address")
    app.tap_text("OK")

    # A name from the server, and the preview with the checksum.
    add("notes")
    app.wait_text(has("tide notes.txt"))
    app.wait_text(has("1 KB"))
    app.tap_node(app.wait_text(has("tide notes.txt")))
    app.wait_text(has("High water at the pier: 06:12 and 18:40."))
    app.wait_text(has("caf\u00e9 keeps a printed table, \u201cthe blue one\u201d"))
    app.wait_text(has("SHA-256: " + server.digest("notes")))
    app.shot("preview")
    app.cmd("back")
    app.settle()

    # Two at a time; the third waits until one is paused.
    server.hold.update({"big.bin": 1_500_000, "slow.bin": 750_000})
    add("big.bin#sha256=" + server.digest("big.bin"))
    status = app.wait_text(has("1.5 MB of 4 MB"))
    add("slow.bin")
    app.wait_text(has("750 KB of 3 MB"))
    add("small.txt")
    app.wait_text(has("Waiting"))
    app.wait_text("3")  # the tab's badge
    app.expect(server.most_active == 2 and not server.asked("small.txt"), f"{server.most_active} transfers ran at once")
    app.shot("running")

    status = app.wait_text(has("1.5 MB of 4 MB"))
    y = int(status.rect[3] + 8 * scale)
    bar = app.region(18 * scale, y, width - 62 * scale, y + 1)
    blue = sum(n for (r, g, b), n in bar.items() if b > 200 and r < 80) / sum(bar.values())
    app.expect(0.33 < blue < 0.42, f"the bar of a transfer at 37.5% is {blue:.0%} full")

    app.tap_text("Pause big.bin")
    app.wait_text(has("Paused at 1.5 MB of 4 MB"))
    app.wait_text(has("560 bytes"))  # small.txt had its turn
    app.shot("paused")

    # Paused transfers survive a relaunch and go on from where they were.
    app.relaunch()
    app.wait_text(has("Paused at 1.5 MB of 4 MB"))
    server.released.add("big.bin")
    app.tap_text("Resume big.bin")
    app.wait_text(has("4 MB, checksum verified"))
    continued("big.bin", 1_500_000)

    # Failures: a wrong checksum, no such file, a connection that breaks and is taken up again.
    add("tiny.bin#sha256=" + "0" * 64)
    app.wait_text(has("The checksum does not match"))
    add("missing.txt")
    app.wait_text(has("The server answered with error 404"))
    app.shot("failed")
    server.drop["drop.bin"] = 655_360
    add("drop.bin")
    app.tap_text("Retry drop.bin")
    app.wait_for("drop.bin", lambda: len(server.asked("drop.bin")) == 2)
    app.no_text("Pause drop.bin")
    continued("drop.bin", 655_360)
    app.tap_node(app.wait_text(has("drop.bin")))
    app.wait_text(has("SHA-256: " + server.digest("drop.bin")))
    app.wait_text(re.compile("000000  " + " ".join(f"{b:02x}" for b in server.files["drop.bin"][:8])))
    app.shot("binary")
    app.cmd("back")
    app.settle()

    # A server without ranges: the transfer starts again.
    server.hold["plain.bin"] = 400_000
    add("plain.bin")
    app.wait_text(has("400 KB of 1 MB"))
    app.tap_text("Pause plain.bin")
    server.released.add("plain.bin")
    app.tap_text("Resume plain.bin")
    app.wait_for("the second request", lambda: len(server.asked("plain.bin")) == 2)
    app.no_text("Pause plain.bin")
    app.expect(server.asked("plain.bin") == [None, None], f"asked for {server.asked('plain.bin')}")

    # Leaving the app pauses, coming back continues.
    server.hold["away.bin"] = 1_000_000
    add("away.bin")
    app.wait_text(has("1 MB of 2.5 MB"))
    app.cmd("home")
    app.wait_for("the transfer to stop", lambda: server.active == 0)
    server.released.add("away.bin")
    app.cmd("resume")
    app.settle()
    app.no_text("Pause away.bin")
    app.wait_text(has("away.bin"))
    continued("away.bin", 1_000_000)

    # What was removed and what was cleared is gone; the files stay.
    swipe_row("missing.txt")
    app.tap_text("Remove")
    app.no_text(has("missing.txt"))
    app.tap_text("Clear")
    app.no_text(has("away.bin"))
    app.wait_text(has("slow.bin"))
    add("small.txt")
    app.wait_text(has("small 2.txt"))  # small.txt exists
    add("latin.txt")
    app.wait_text(has("14 bytes"))

    # The files.
    app.tap_text("Files")
    app.wait_text(re.compile("^8 files, 9.5 MB$"))
    row_order("away.bin", "big.bin", "drop.bin", "latin.txt", "plain.bin", "small 2.txt", "tide notes.txt")
    app.shot("files")
    app.tap_text("Sort")
    app.shot("sort-menu")
    app.tap_text("Size")
    app.wait_for("the largest first", lambda: app.find(re.compile("^big.bin")).rect[1] < app.find(re.compile("^away.bin")).rect[1])
    row_order("big.bin", "away.bin", "drop.bin", "plain.bin", "tide notes.txt", "latin.txt")
    app.tap_node(app.wait_text(re.compile("^latin.txt")))
    app.wait_text(has("Caf\u00e9 \u00dcbersicht"))
    app.cmd("back")
    app.settle()

    for _ in range(2):  # the second one is refused
        app.tap_text("New Folder")
        app.type("Archive")
        app.tap_text("Create")
        app.wait_text(re.compile("^Archive"))
    app.wait_text("That Did Not Work")
    app.tap_text("OK")
    row_order("Archive", "big.bin")
    swipe_row("tide notes.txt")
    app.tap_text("More")
    app.tap_text("To Archive")
    app.no_text(re.compile("^tide notes.txt"))
    app.wait_text(re.compile("^8 files, 9.5 MB$"))
    app.tap_node(app.wait_text(re.compile("^Archive")))
    app.wait_text(re.compile("^tide notes.txt"))
    app.wait_text(re.compile("^1 file, 1 KB$"))
    app.cmd("back")
    app.settle()
    swipe_row("big.bin")
    app.tap_text("More")
    app.tap_text("Rename")
    app.wait_text("New Name")
    for _ in "big.bin":
        app.cmd("key DEL")
    app.type("huge.bin")
    app.tap_text("Rename")
    app.wait_text(re.compile("^huge.bin"))
    app.no_text(re.compile("^big.bin"))
    swipe_row("huge.bin")
    app.shot("swipe")
    app.tap_text("Delete")
    app.no_text(re.compile("^huge.bin"))
    app.wait_text(re.compile("^7 files, 5.5 MB$"))
    app.relaunch()
    app.wait_text(has("slow.bin"))
    app.tap_text("Files")
    app.wait_text(re.compile("^7 files, 5.5 MB$"))
    row_order("Archive", "away.bin", "drop.bin")
    app.cmd("appearance dark")
    app.settle()
    app.shot("dark")
