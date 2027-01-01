"""Reader: a JSON feed with holes in it, thumbnails in reused cells, paging, retry, offline reading, read state."""
import datetime
import http.server
import json
import re
import socket
import struct
import threading
import time
import urllib.parse
import zlib

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
GAPS = set()

TOPICS = ["Ferry timetable", "Harbour wall", "Night market", "Old lighthouse", "Fishing quota", "Tram extension",
          "Botanical garden", "City library", "Swimming hall"]
PLACES = ["Lisbon", "Bergen", "Valletta", "Trieste", "Galway"]
COUNT = 45
MISSING_IMAGE, NO_IMAGE, UNTITLED, LONG = 6, 5, 3, 7
LONG_TITLE = "Why the smallest harbour on the coast handles more freight than its three larger neighbours put together, " \
             "and what the people who live beside it think about the lorries"


def title(i):
    return f"{TOPICS[i % 9]}, {PLACES[i % 5]}"


def colour(i):
    return (i * 47 % 180 + 40, i * 91 % 180 + 40, i * 29 % 180 + 40)


def png(rgb, w=96, h=64):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    rows = (b"\0" + bytes(rgb) * w) * h
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def article(i):
    now = datetime.datetime.now(datetime.timezone.utc)
    a = {"id": i, "title": title(i), "author": "Ana Duarte" if i % 2 else "Mikkel Lund", "summary": f"Summary of story {i}.",
         "published_at": (now - datetime.timedelta(hours=i + 1, minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ"),
         "image": f"/img/{i}.png", "views": 1200 + i,
         "body": [{"type": "p", "text": f"First paragraph of story {i}, thirty years in the making."}]}
    if i == 1:
        a["published_at"] = "2026-03-05T08:00:00Z"
        a["body"] = [{"type": "p", "text": "The wall took **thirty years** to build and *one* night to fail."},
                     {"type": "h", "text": "What happened"},
                     {"type": "quote", "text": "We heard it before we saw it."},
                     {"type": "p", "text": None}, "junk", {"type": "hologram", "text": "An unknown block is a paragraph."},
                     {"type": "link", "text": "Related: the ferry", "href": "/articles/2"}]
    if i == 2:
        a["id"] = "2"  # some feeds send strings
        del a["author"], a["summary"]
    if i == UNTITLED:
        a.update(title=None, author=None)
    if i == NO_IMAGE:
        a["image"] = None
    if i == LONG:
        a["title"] = LONG_TITLE
    return a


class Server:
    """Serves the feed; `down()` refuses connections, as an offline phone's do, until `up()`."""

    def __init__(self):
        self.ids, self.requests, self.fail_page_2 = list(range(1, COUNT + 1)), [], 1
        self.conditional, self.lock, self.port, self.socks = 0, threading.Lock(), 0, set()
        self.stories = {i: article(i) for i in self.ids}
        self.up()

    def up(self):
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                outer.get(self)

            def log_message(self, *a):
                pass

        class Httpd(http.server.ThreadingHTTPServer):
            daemon_threads = True

            def process_request(self, request, address):
                outer.socks.add(request)
                super().process_request(request, address)

            def handle_error(self, request, address):  # the app cancels transfers
                pass
        self.httpd = Httpd(("127.0.0.1", self.port), Handler)
        self.port = self.httpd.server_address[1]
        self.base = f"http://127.0.0.1:{self.port}"
        threading.Thread(target=self.httpd.serve_forever, args=(0.05,), daemon=True).start()

    def down(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        for s in self.socks:
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        self.socks.clear()

    def count(self, prefix):
        with self.lock:
            return sum(r.startswith(prefix) for r in self.requests)

    def send(self, h, status, body, **headers):
        h.send_response(status)
        for k, v in headers.items():
            h.send_header(k.replace("_", "-"), v)
        h.send_header("Content-Length", str(len(body)))
        h.end_headers()
        h.wfile.write(body)

    def get(self, h):
        with self.lock:
            self.requests.append(h.path)
        url = urllib.parse.urlsplit(h.path)
        if url.path == "/feed":
            page = int(urllib.parse.parse_qs(url.query).get("page", ["1"])[0])
            if page == 2 and self.fail_page_2:
                self.fail_page_2 -= 1
                return self.send(h, 500, b"database is locked", Content_Type="text/plain")
            chosen = self.ids[(page - 1) * 20:page * 20]
            entries = [self.stories[i] for i in chosen]
            if page == 1:
                entries[4:4] = ["not an article", {"title": "No identifier"}, None]
            feed = {"title": "Coastal News", "articles": entries, "next_page": page + 1 if len(self.ids) > page * 20 else None}
            body = json.dumps(feed, ensure_ascii=False).encode()
            etag = f'"{zlib.crc32(body):08x}"'
            if h.headers.get("If-None-Match") == etag:
                with self.lock:
                    self.conditional += 1
                h.send_response(304)
                h.send_header("ETag", etag)
                h.end_headers()
                return None
            return self.send(h, 200, body, Content_Type="application/json; charset=utf-8", ETag=etag, Cache_Control="no-cache")
        m = re.fullmatch(r"/img/(\d+)\.png", url.path)
        if m and int(m[1]) != MISSING_IMAGE:
            i = int(m[1])
            if i % 4 == 0:
                time.sleep(0.6)  # answers after its cell shows another story
            return self.send(h, 200, png(colour(i)), Content_Type="image/png", Cache_Control="public, max-age=86400")
        if url.path == "/page.html":
            return self.send(h, 200, b"<html><body>Hello</body></html>", Content_Type="text/html")
        return self.send(h, 404, b"", Content_Type="text/plain")


def close(a, b, tolerance=4):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def like(text):
    return re.compile(re.escape(text))


def check(app):
    server = Server()
    width, height, scale = map(float, re.match(r"(\d+)x(\d+) @([\d.]+)x", app.cmd("display")).groups())
    middle = width / 2

    def scroll(points):  # positive: further down the list
        y = height * (0.72 if points > 0 else 0.35)
        app.cmd(f"drag {middle:.0f} {y:.0f} {middle:.0f} {y - points * scale:.0f} 250")
        app.settle()

    def scroll_to(text, tries):
        for _ in range(tries):
            n = app.find(text)
            if n and "offscreen" not in n.line:
                return
            scroll(330)
        app.expect(False, f"{text!r} did not come into view")

    def pull():
        app.cmd(f"drag {middle:.0f} {height * 0.35:.0f} {middle:.0f} {height * 0.85:.0f} 500")
        app.settle()

    def open_story(i):
        app.tap_node(app.wait_text(like(title(i))))
        app.wait_text(re.compile("thirty years"))
        app.settle()

    def visible_thumbnails():
        """(story, colour in the middle of its thumbnail) of the stories whose thumbnail is fully on screen."""
        nodes, (w, h, ch, rows) = app.nodes(), app.pixels()
        out = []
        for i in range(1, COUNT + 1):
            n = next((n for n in nodes if i not in (UNTITLED, LONG) and title(i) in (n.text or n.desc)), None)
            if n and n.rect[1] > 200 * scale and n.rect[1] + 90 * scale < h - 40 * scale:
                x, y = int(width - 52 * scale), int(n.rect[1] + 40 * scale)
                out.append((i, tuple(rows[y][x * ch:x * ch + 3])))
        return out

    def thumbnails_right(what):
        seen = visible_thumbnails()
        app.expect(len(seen) >= 3, f"{what}: only {len(seen)} thumbnails on screen")
        for i, rgb in seen:
            if i == NO_IMAGE:
                app.expect(rgb == (255, 255, 255), f"{what}: story {i} has no picture, but {rgb} is where one would be")
            elif i != MISSING_IMAGE:
                app.expect(close(rgb, colour(i)), f"{what}: story {i} shows {rgb}, its picture is {colour(i)}")

    # No feed: the address typed into the alert. The button stays disabled until it is one.
    app.wait_text("No Feed Yet")
    app.shot("empty")
    app.tap_text("Add Feed")
    app.wait_text("Enter the address of a JSON feed.")
    app.type("harbour")
    app.tap_text("Subscribe")
    app.wait_text("Enter the address of a JSON feed.")
    for _ in "harbour":
        app.cmd("key DEL")
    app.type(server.base + "/page.html")
    app.shot("add-feed")
    app.tap_text("Subscribe")

    # An address without a feed, then the right one through a link.
    app.wait_text("Can\u2019t Load Articles")
    app.wait_text("This address does not serve a news feed.")
    app.expect(app.find("Try Again"), "no Try Again button")
    app.shot("not-a-feed")
    app.cmd("open reader://subscribe?url=" + urllib.parse.quote(server.base + "/feed", safe=""))
    app.wait_text("Coastal News")
    app.wait_text("20 unread articles")
    app.wait_text(like(title(1)))
    app.wait_text(like(title(2)))
    app.wait_text(like("Untitled"))
    app.expect(not app.find(like("No identifier")), "an entry without an identifier is listed")
    app.wait_text(re.compile(r"Mikkel Lund \u00b7 5 hours ago"))  # story 4
    time.sleep(1)
    app.settle()
    thumbnails_right("first page")
    app.shot("list")

    # The article page, its attributed text, links inside the feed, read state.
    open_story(1)
    app.wait_text(re.compile(r"By Ana Duarte, March 5, 2026"))
    app.wait_text(re.compile(r"The wall took thirty years to build and one night to fail\."))  # without the asterisks
    app.wait_text(re.compile(r"An unknown block is a paragraph\."))
    app.shot("article")
    before = app.screenshot()
    app.tap_text("Larger Text")
    app.expect(app.screenshot() != before, "larger text changed nothing")
    app.shot("article-larger")
    app.tap_text("Smaller Text")
    app.cmd("back")
    app.settle()
    app.wait_text("19 unread articles")
    open_story(2)
    app.tap_text("Mark as Unread")
    app.wait_text("19 unread articles")
    app.expect(server.count("/img/1.png") == 1, f"picture 1 was loaded {server.count('/img/1.png')} times; it may be cached for a day")

    # The blue dot is gone for the story that was read, and a swipe toggles it.
    def dot(i):
        n = app.wait_text(like(title(i)))
        return any(b > 200 and r < 90 and g < 160 for (r, g, b) in
                   app.region(12 * scale, n.rect[1], 24 * scale, n.rect[1] + 30 * scale))
    app.expect(not dot(1), "story 1 was read and still has its dot")
    app.expect(dot(2), "story 2 is unread and has no dot")
    n = app.wait_text(like(title(2)))
    y = n.rect[1] + 20 * scale
    app.cmd(f"drag {100 * scale:.0f} {y:.0f} {200 * scale:.0f} {y:.0f} 300")
    app.settle()
    app.shot("swipe-action")
    app.tap_text("Read")
    app.wait_text("18 unread articles")
    app.wait_for("story 2's dot to go", lambda: not dot(2))

    # Paging: page 2 fails once. A story published meanwhile moves the pages, so story 20 comes twice.
    server.stories[99] = {"id": 99, "title": "Fog closes the airport", "image": "/img/99.png", "published_at": None}
    scroll_to("Couldn\u2019t load more. Tap to retry.", 12)
    app.shot("page-failed")
    a, b, c, d = app.find("Couldn\u2019t load more. Tap to retry.").rect
    app.expect(abs(a + c - width) <= 2 * scale, f"the footer is at {a, b, c, d}")
    app.expect(len(app.region(width * 0.25, b, width * 0.75, d)) > 3, "the footer's text is not on the screen")
    server.ids.insert(0, 99)
    app.tap_text("Couldn\u2019t load more. Tap to retry.")
    app.wait_text("37 unread articles")  # 20 and 20 less the one that came twice, 2 of them read
    app.no_text("Couldn\u2019t load more. Tap to retry.")
    scroll_to(like(title(COUNT)), 25)
    scroll_to("You\u2019re all caught up", 3)
    app.wait_text("43 unread articles")
    time.sleep(1)
    app.settle()
    thumbnails_right("the end")
    for _ in range(4):  # quickly through reused cells, then look at once
        app.cmd(f"swipe {middle:.0f} {height * 0.3:.0f} {middle:.0f} {height * 0.8:.0f} 120")
    app.settle()
    time.sleep(1.2)
    app.settle()
    thumbnails_right("after flinging")
    for _ in range(40):
        if app.find(like(title(1))):
            break
        app.cmd(f"swipe {middle:.0f} {height * 0.3:.0f} {middle:.0f} {height * 0.8:.0f} 150")
        app.settle()

    # Pull to refresh, with news and without. Without, the cached copy is still good (ETag, 304).
    pages = server.count("/feed")
    pull()
    app.wait_text(like("Fog closes the airport"))
    app.wait_text("18 unread articles")
    app.expect(server.count("/feed") > pages, "pulling down did not reload the feed")
    app.shot("refreshed")
    pull()
    app.wait_for("a conditional request", lambda: server.conditional > 0)
    app.wait_text(like("Fog closes the airport"))
    app.wait_text("18 unread articles")

    # Dark mode and landscape.
    app.cmd("appearance dark")
    app.settle()
    app.expect(close(app.pixel(4 * scale, height * 0.6), (0, 0, 0)), "the list's background is not black in dark mode")
    app.shot("dark")
    app.cmd("rotate landscape")
    app.settle()
    app.shot("landscape")
    app.cmd("rotate portrait")
    app.cmd("appearance light")
    app.settle()

    # Offline: the saved copy stays, also after a relaunch, with its pictures. Then back online.
    server.down()
    pull()
    app.wait_text("You\u2019re offline. Showing saved articles.")
    app.shot("offline")
    app.relaunch()
    app.wait_text("You\u2019re offline. Showing saved articles.")
    app.wait_text("Coastal News")
    app.wait_text("18 unread articles")
    app.wait_text(like(title(1)))
    thumbnails_right("offline, after a relaunch")
    app.expect(not dot(1), "story 1's read state was lost")
    open_story(1)
    app.cmd("back")
    app.settle()
    server.up()
    pull()
    app.no_text("You\u2019re offline. Showing saved articles.")

    app.tap_text("Mark All")
    app.wait_text("Mark All as Read")
    app.shot("mark-all")
    app.tap_text("Mark All as Read")
    app.wait_text("No unread articles")
    server.down()
