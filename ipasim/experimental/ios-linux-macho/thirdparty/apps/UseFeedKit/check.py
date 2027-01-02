"""A feed with MJRefresh, SDCycleScrollView, HMSegmentedControl, SVProgressHUD and Toast; the banners come from a server
here."""
import http.server
import re
import struct
import threading
import time
import zlib

COLOURS = [(200, 60, 60), (60, 160, 60), (60, 60, 200)]


class Pictures(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
        rows = (b"\0" + bytes(COLOURS[int(self.path[1])]) * 80) * 40
        head = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 80, 40, 8, 2, 0, 0, 0))
        data = head + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


SERVER = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pictures)
SERVER.daemon_threads = True
threading.Thread(target=SERVER.serve_forever, daemon=True).start()
ENV = {"FEED": f"http://127.0.0.1:{SERVER.server_address[1]}"}


def check(app):
    def events(since):
        return [l.split("ev: ", 1)[1] for l in app.log[since:] if "ev: " in l]

    def told(what, since=0):
        app.wait_for(what, lambda: what in events(since), 15)

    def by_hand(*points):  # a finger that goes from point to point and stays down
        app.cmd("touch down {} {}".format(*points[0]))
        for (x, y), (u, v) in zip(points, points[1:]):
            for i in range(1, 11):
                app.cmd(f"touch move {x + (u - x) * i // 10} {y + (v - y) * i // 10}")

    def top(text):
        return next((n.rect[1] for n in app.nodes() if n.text == text), None)

    # The banners: three pictures without an end, to be dragged to both sides.
    app.wait_text("   Banner zero")
    app.wait_for("the first banner", lambda: app.pixel(400, 300) == COLOURS[0])
    app.settle()
    app.shot("feed")
    rest = top("Story 0")
    for x, to, n in ((100, 600, 2), (600, 100, 0), (600, 100, 1), (600, 100, 2), (600, 100, 0)):
        start = len(app.log)
        app.cmd(f"swipe {x} 300 {to} 300 200")
        app.settle()
        app.expect(app.pixel(400, 300) == COLOURS[n], f"banner {n}: {app.pixel(400, 300)}")
        told(f"at banner {n}", start)
    app.cmd("tap 400 300")
    told("banner 0")

    # Pull to refresh: the header says what a release does, holds the content while it loads and goes away.
    by_hand((400, 700), (400, 850))
    app.wait_text("Pull down to refresh")
    by_hand((400, 850), (400, 1200))
    app.wait_text("Release to refresh")
    app.settle()
    app.shot("pull")
    app.expect("refresh" not in events(0), "it refreshes before the finger is gone")
    app.cmd("touch up 400 1200")
    told("refresh")
    app.wait_text("Loading...")
    app.wait_text("Refreshed 1")
    app.settle()
    app.expect(top("Refreshed 1") == rest, f"the feed is back at {top('Refreshed 1')}, not at {rest}")

    # The strip of channels stays at the top and scrolls by itself; the footer loads more rows as it comes up.
    count = events(0).count("more")
    app.cmd("swipe 400 1500 400 700 200")
    app.wait_for("the first load", lambda: events(0).count("more") == count + 1, 15)
    app.wait_for("row 23", lambda: top("Story 23") or app.cmd("swipe 400 1500 400 700 200") is None, 30)
    # The footer is there below the screen as well: a row is only there when it can be seen.
    app.wait_for("the last row", lambda: top("Story 35") or app.cmd("swipe 400 1500 400 500 200") is None, 30)
    app.wait_text("No more data")
    app.settle()
    app.shot("end")
    app.cmd("swipe 700 230 100 230 200")
    app.settle()
    app.tap_text("Nothing yet")
    told("channel 5")
    app.wait_text("Nothing here yet")
    app.settle()
    app.shot("empty")
    app.tap_text("Sports")
    told("channel 2")
    app.settle()

    # Toasts.
    app.tap_text("Story 0")
    app.wait_text("You chose Story 0")
    app.settle()
    app.shot("toast")
    app.wait_for("the toast's end", lambda: not top("You chose Story 0"), 15)
    app.tap_text("Story 1")
    app.wait_text("It opens in a moment, once all of it is here")
    told("toast gone 0")

    # Strips of every style.
    app.tap_text("Strips")
    app.settle()
    for y in (264, 372, 480, 588, 696, 820):
        app.cmd(f"tap 500 {y}")
        app.settle()
    app.shot("strips")
    strips = [e for e in events(0) if e.startswith("strip ")]
    app.expect(strips == [f"strip {i}: {2 if i < 4 else 1}" for i in range(6)], str(strips))
    for n in (1, 2, 0):
        start = len(app.log)
        told(f"headline {n}", start)
    app.cmd("back")
    app.settle()

    # Progress.
    app.tap_text("HUD")
    app.settle()
    app.tap_text("Loading")
    told("DidAppear One moment")
    app.shot("loading")
    start = len(app.log)
    app.tap_text("Success")
    app.wait_text("All is well")
    app.settle()
    app.shot("success")
    told("DidDisappear All is well", start)
    app.cmd("tap-text Progress")
    app.wait_text("2 of 4")
    app.shot("progress")
    app.wait_text("4 of 4")
    app.wait_for("the end of the progress", lambda: not top("4 of 4"), 15)
    app.tap_text("Dark, dimmed")
    told("DidAppear In the dark")
    app.shot("dimmed")
    app.cmd("tap 300 300")
    told("DidReceiveTouchEvent In the dark")
    told("DidDisappear In the dark")
    app.cmd("back")
    app.settle()

    # On its side, and at night.
    app.cmd("rotate landscape")
    app.settle()
    app.shot("landscape")
    app.cmd("rotate portrait")
    app.cmd("appearance dark")
    app.settle()
    app.shot("night")
    light = sum(n for c, n in app.region(120, 630, 700, 665).items() if min(c) > 200)
    app.expect(light > 200, f"the channels are drawn again, in light letters: {light} light pixels")
