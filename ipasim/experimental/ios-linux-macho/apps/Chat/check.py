"""Chat: streamed events cut anywhere, sending with retries, a picture upload, the keyboard, background, unread counts."""
import datetime
import email.parser
import email.policy
import http.server
import json
import re
import select
import struct
import threading
import time
import urllib.parse
import zlib

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
TODAY = True
GAPS = set()
LONG = ("The harbour office says that the pier stays closed until the divers have looked at every one of its forty-two "
        "piles, which takes at least until the end of next week if the weather holds.")


def png(rgb, w=80, h=60):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress((b"\0" + bytes(rgb) * w) * h)) + chunk(b"IEND", b""))


def jpeg_size(data):
    i = 2
    while data[i] == 0xFF:
        kind, n = data[i + 1], struct.unpack(">H", data[i + 2:i + 4])[0]
        if kind in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack(">HH", data[i + 5:i + 9])
            return w, h
        i += 2 + n
    raise ValueError("no frame header")


class Server:
    def __init__(self):
        self.lock = threading.Condition()
        self.events, self.sent, self.attempts, self.uploads, self.since = [], [], {}, [], []
        self.failures = {}  # text -> how many more times it is refused, and how
        self.gate = threading.Event()
        self.gate.set()
        self.streams, self.stream_seconds = 0, 4
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                url = urllib.parse.urlsplit(self.path)
                if self.headers.get("Authorization") != "Bearer T0ken":
                    return outer.reply(self, 401, {"error": "Who are you?"})
                if url.path == "/events":
                    return outer.stream(self, int(urllib.parse.parse_qs(url.query)["since"][0]))
                if url.path == "/attachments/pier":
                    return outer.reply(self, 200, png((20, 160, 60)), "image/png")
                return outer.reply(self, 404, {"error": "Nothing here."})

            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                getattr(outer, "post_" + self.path.strip("/"))(self, body)

            def log_message(self, *a):
                pass
        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        httpd.daemon_threads = True
        httpd.handle_error = lambda *a: None
        self.base = f"http://127.0.0.1:{httpd.server_address[1]}"
        threading.Thread(target=httpd.serve_forever, daemon=True).start()

    def reply(self, h, status, body, kind="application/json"):
        body = body if isinstance(body, bytes) else json.dumps(body).encode()
        h.send_response(status)
        h.send_header("Content-Type", kind)
        h.send_header("Content-Length", str(len(body)))
        h.end_headers()
        h.wfile.write(body)

    def push(self, room, sender, text, at=None, **extra):
        with self.lock:
            seq = len(self.events) + 1
            self.events.append({"seq": seq, "type": "message", "room": room, "client_id": f"srv-{seq}", "from": sender, "text": text,
                                "attachment": None, "at": at or time.time(), **extra})
            self.lock.notify_all()

    def stream(self, h, since):
        """Lines of JSON in chunks that end in the middle of lines and of characters."""
        with self.lock:
            self.since.append(since)
            self.streams += 1

        def chunk(data):
            h.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
        try:
            h.send_response(200)
            h.send_header("Content-Type", "application/x-ndjson")
            h.send_header("Transfer-Encoding", "chunked")
            h.end_headers()
            end = time.time() + self.stream_seconds
            while time.time() < end:
                with self.lock:
                    self.lock.wait_for(lambda: len(self.events) > since, 0.1)
                    fresh, since = self.events[since:], len(self.events)
                data = "".join(json.dumps(e, ensure_ascii=False) + "\n" for e in fresh).encode()
                cut = data.find("\u00e9".encode()) + 1 or len(data) // 2
                for part in (data[:cut], data[cut:]):
                    if part:
                        chunk(part)
                        time.sleep(0.05)
                if select.select([h.connection], [], [], 0)[0]:
                    raise ConnectionError("the app has hung up")
            chunk(b'{"type": "ping"}\n')
            h.wfile.write(b"0\r\n\r\n")
        except OSError:
            h.close_connection = True
        finally:
            with self.lock:
                self.streams -= 1

    def post_join(self, h, body):
        name = json.loads(body)["name"]
        if name == "Mira":
            return self.reply(h, 409, {"error": "That name is taken."})
        return self.reply(h, 200, {"token": "T0ken", "rooms": [{"id": "general", "title": "General"}, {"id": "support", "title": "Support"}]})

    def post_messages(self, h, body):
        m = json.loads(body)
        self.gate.wait(30)
        with self.lock:
            self.attempts.setdefault(m["text"], []).append(time.time())
            left, status = self.failures.get(m["text"], (0, 0))
            if left:
                self.failures[m["text"]] = (left - 1, status)
        if left:
            return self.reply(h, status, {"error": "Not now."})
        with self.lock:
            self.sent.append(m)
        self.push(m["room"], None, m["text"], client_id=m["client_id"], attachment=m.get("attachment"))  # its own echo
        return self.reply(h, 201, {"ok": True})

    def post_upload(self, h, body):
        message = email.parser.BytesParser(policy=email.policy.HTTP).parsebytes(
            b"Content-Type: " + h.headers["Content-Type"].encode() + b"\r\n\r\n" + body)
        parts = {p.get_param("name", header="content-disposition"): p for p in message.iter_parts()}
        self.gate.wait(30)
        self.uploads.append(parts)
        return self.reply(h, 201, {"attachment": f"a{len(self.uploads)}"})

    def receipt(self, state):
        with self.lock:
            last = self.sent[-1]
            self.events.append({"seq": len(self.events) + 1, "type": "receipt", "room": last["room"], "client_id": last["client_id"], "state": state})
            self.lock.notify_all()


def has(text):
    return re.compile(re.escape(text))


def check(app):
    server = Server()
    width, height, scale = map(float, re.match(r"(\d+)x(\d+) @([\d.]+)x", app.cmd("display")).groups())
    midnight = datetime.datetime.now(datetime.timezone.utc).replace(hour=0, minute=0, second=1).timestamp()
    server.push("general", "Mira", "Did anyone see the tide table?", at=midnight - 43200)
    for i in range(8):  # so that the room is longer than the screen
        server.push("general", "Mira", f"Low water {i + 1} was at {i + 3} o\u2019clock.", at=midnight - 43000 + i)
    server.push("general", "Mira", "Good morning!", at=max(midnight, time.time() - 900))
    server.push("general", "Jonas", LONG, at=max(midnight + 1, time.time() - 600))
    server.push("support", "Ada", "Your ticket is open.", at=max(midnight + 2, time.time() - 500))
    server.push("general", "Jonas", "The caf\u00e9 opens at nine.", at=max(midnight + 3, time.time() - 300))

    def by_id(name):
        return app.wait_for(f"the element {name}", lambda: next((n for n in app.nodes() if n.id == name), None))

    def label(text):
        return app.wait_text(text if hasattr(text, "search") else has(text))

    def focus():  # at the right end, which puts the caret behind the text
        a, b, c, d = by_id("composer").rect
        app.tap(c - 12 * scale, d - 14 * scale)

    def send(text):
        focus()
        app.type(text)
        app.tap_text("Send")

    def above_composer(text):
        """The message ends above the composer, and not far above."""
        gap = by_id("composer").rect[1] - label(text).rect[3]
        app.expect(0 <= gap < 90 * scale, f"{text!r} ends {gap / scale:.0f} points above the composer")

    # Joining: the return key goes from field to field; a refusal is shown, and gone with the next change.
    app.tap_node(by_id("server"))
    app.type(server.base)
    app.cmd("key ENTER")
    app.type("Mira")
    app.shot("join")
    app.cmd("key ENTER")
    app.wait_text("That name is taken.")
    app.tap_node(by_id("name"))
    for _ in "Mira":
        app.cmd("key DEL")
    app.type("Robin")
    app.no_text("That name is taken.")
    app.tap_text("Join")
    label("Would Like to Send You Notifications")
    app.shot("notifications")
    app.tap_text("Allow")

    # The rooms with their unread messages, and the badge.
    app.wait_text(has("General"))
    label("Jonas: The caf\u00e9 opens at nine.")
    label("Ada: Your ticket is open.")
    app.wait_text(re.compile(r"(^|\D)12($|\D)"))
    app.shot("rooms")
    app.tap_text("Account")
    app.wait_text(has("Connected"))
    label("Robin")
    app.wait_text(re.compile(r"(^|\D)13$"))
    app.shot("account")
    app.cmd("back")
    app.settle()

    # A room: days, senders, bubbles as wide as their text up to three quarters, the end of the list above the composer.
    app.tap_node(label("General"))
    app.wait_text(has("Yesterday"))
    app.wait_text(has("Today"))
    short, long = label("Good morning!"), label(LONG)
    line = short.rect[3] - short.rect[1]
    app.expect(long.rect[3] - long.rect[1] > 3.5 * line, "the long message does not wrap into at least four lines")
    app.expect(short.rect[0] < 60 * scale and long.rect[2] < width * 0.8, f"incoming bubbles are at {short.rect} and {long.rect}")
    above_composer("The caf\u00e9 opens at nine.")
    app.shot("room")

    # The keyboard lifts the composer and the messages. Then the states of a message.
    resting = by_id("composer").rect
    focus()
    app.expect(by_id("composer").rect[1] < resting[1] - 150 * scale, "the composer did not move up with the keyboard")
    above_composer("The caf\u00e9 opens at nine.")
    server.gate.clear()
    app.type("Hello everyone")
    app.shot("typing")
    app.tap_text("Send")
    app.wait_text(has("Sending\u2026"))
    own = label("Hello everyone")
    app.expect(own.rect[2] > width * 0.85, f"the user's own bubble is at {own.rect}, not at the right")
    blue = app.region(own.rect[0], own.rect[1] - 4 * scale, own.rect[2], own.rect[1] - 2 * scale)
    app.expect(sum(n for (r, g, b), n in blue.items() if b > 200 and r < 60) > sum(blue.values()) * 0.8, "the user's own bubble is not blue")
    server.gate.set()
    app.wait_text(has("Sent"))
    app.expect(server.sent[-1]["text"] == "Hello everyone" and server.sent[-1]["room"] == "general", str(server.sent[-1]))
    server.receipt("delivered")
    app.wait_text(has("Delivered"))
    server.receipt("read")
    app.wait_text(re.compile(r"\bRead$"))
    app.expect(sum("Hello everyone" in (n.text or n.desc) for n in app.nodes()) == 1, "the echo of a sent message appears as a second one")
    above_composer("Hello everyone")

    # The composer grows with its lines, up to five, and shrinks after sending.
    one = by_id("composer").rect
    app.type("First line")
    app.cmd("key ENTER")
    app.type("Second line")
    two = by_id("composer").rect
    grown = ((two[3] - two[1]) - (one[3] - one[1])) / scale
    app.expect(15 < grown < 28, f"a second line made the composer {grown:.0f} points higher")
    app.expect(abs(two[3] - one[3]) <= 2 * scale, "the composer's lower edge moved while it grew")
    app.tap_text("Send")
    app.wait_for("the two lines", lambda: server.sent[-1]["text"] == "First line\nSecond line")
    app.settle()
    three = by_id("composer").rect
    app.expect(abs((three[3] - three[1]) - (one[3] - one[1])) <= scale, "the composer did not shrink after sending")
    app.type(LONG + " " + LONG)
    many = by_id("composer").rect
    app.expect(100 * scale < many[3] - many[1] < 126 * scale, f"the composer is {(many[3] - many[1]) / scale:.0f} points high with ten lines")
    app.shot("composer")
    app.tap_text("Send")
    app.wait_for("the long message", lambda: server.sent[-1]["text"] == LONG + " " + LONG)

    # An overloaded server: three more attempts, each after twice the time. A refusal is final until the user taps.
    server.failures["Storm warning"] = (3, 503)
    send("Storm warning")
    app.wait_text(has("Retrying\u2026"))
    app.wait_for("the fourth attempt", lambda: server.sent[-1]["text"] == "Storm warning", 15)
    app.wait_text(re.compile(r"\bSent$"))
    times = server.attempts["Storm warning"]
    gaps = [b - a for a, b in zip(times, times[1:])]
    app.expect(len(gaps) == 3 and all(gap > least for gap, least in zip(gaps, (0.45, 0.95, 1.95))), f"attempts came after {gaps}")
    server.failures["Not like this"] = (1, 422)
    send("Not like this")
    failed = app.wait_text(has("Not Delivered. Tap to try again."))
    app.expect(len(server.attempts["Not like this"]) == 1, "a final refusal was tried again")
    app.shot("failed")
    app.tap_node(label("Not like this"))
    app.no_text(has("Not Delivered. Tap to try again."))
    app.wait_for("the message", lambda: server.sent[-1]["text"] == "Not like this")

    # A picture: compressed, uploaded, then named in a message.
    server.gate.clear()
    app.tap_text("Attach")
    app.shot("attach")
    app.tap_text("Send \u201cSunset\u201d Card")
    app.wait_text(has("Uploading"))
    app.shot("uploading")
    server.gate.set()
    app.wait_for("the picture's message", lambda: server.sent[-1].get("attachment") == "a1")
    parts = server.uploads[0]
    picture = parts["image"].get_payload(decode=True)
    app.expect(parts["room"].get_payload().strip() == "general" and parts["client_id"].get_payload().strip() == server.sent[-1]["client_id"], "the upload's fields are wrong")
    app.expect(parts["image"].get_content_type() == "image/jpeg" and parts["image"].get_filename().endswith(".jpg"), str(parts["image"].items()))
    app.expect(picture[:3] == b"\xff\xd8\xff" and jpeg_size(picture) == (1024, 768), "the upload is not a JPEG of 1024x768")
    app.settle()
    orange = app.region(width * 0.4, height * 0.15, width, by_id("composer").rect[1])
    app.expect(sum(n for (r, g, b), n in orange.items() if r > 220 and 100 < g < 190 and b < 90) > 500, "the sunset is not on screen")
    server.push("general", "Mira", "The pier", attachment="pier")
    label("The pier")
    app.wait_for("the green picture", lambda: app.region(0, height * 0.2, width / 2, by_id("composer").rect[1]).get((20, 160, 60), 0) > 2000)
    app.shot("pictures")

    # Typing, and a message for the other room.
    with server.lock:
        server.events.append({"seq": len(server.events) + 1, "type": "typing", "room": "general", "from": "Jonas"})
        server.lock.notify_all()
    app.wait_text(has("Jonas is typing\u2026"))
    app.no_text(has("Jonas is typing\u2026"), 8)
    server.push("support", "Ada", "Any news?")

    # Copy, from the menu under a long press.
    n = label("The pier")
    x, y = (n.rect[0] + n.rect[2]) // 2, (n.rect[1] + n.rect[3]) // 2
    app.cmd(f"touch down {x} {y}")
    time.sleep(1.2)
    app.cmd(f"touch up {x} {y}")
    app.settle()
    app.shot("menu")
    app.tap_text("Copy")
    app.expect(app.cmd("clipboard") == "The pier", f"the clipboard has {app.cmd('clipboard')!r}")

    focus()
    app.type("An unfinished thou")
    app.cmd("back")
    app.settle()
    app.expect(not any(n.id == "composer" for n in app.nodes()), "the composer stays after its screen is gone")
    label("Ada: Any news?")
    app.wait_text(re.compile(r"(^|\D)2($|\D)"))

    # Background: what is being sent is finished, the stream ends, and afterwards nothing has been missed.
    app.tap_node(label("General"))
    app.expect("An unfinished thou" in by_id("composer").text, "the draft was lost")
    server.failures["An unfinished thought"] = (1, 503)
    focus()
    app.type("ght")
    app.tap_text("Send")
    app.cmd("home")
    app.wait_for("the message sent from the background", lambda: server.sent[-1]["text"] == "An unfinished thought")
    app.wait_for("the end of the stream", lambda: server.streams == 0)
    seen = len(server.events)
    server.push("support", "Ada", "Hello?")
    server.push("general", "Jonas", "Coming to the pier?")
    app.cmd("resume")
    app.settle()
    label("Coming to the pier?")
    app.expect(server.since[-1] <= seen, f"asked for events after {server.since[-1]}, with {seen} seen")
    focus()
    app.type("Another draft")
    app.cmd("home")
    app.relaunch()
    app.wait_text(re.compile(r"(^|\D)3($|\D)"))
    app.tap_text("Account")
    app.wait_text(re.compile(r"(^|\D)3$"))
    app.cmd("back")
    app.settle()
    app.tap_node(label("General"))
    label("An unfinished thought")
    app.expect("Another draft" in by_id("composer").text, "the draft did not survive a relaunch")
    app.cmd("appearance dark")
    app.settle()
    app.shot("dark")
    app.cmd("rotate landscape")
    app.settle()
    app.shot("landscape")
    app.cmd("rotate portrait")
    app.settle()
    app.cmd("back")
    app.settle()

    app.tap_text("Account")
    app.tap_text("Leave Chat")
    app.wait_text("Join a Chat")
    app.relaunch()
    app.wait_text("Join a Chat")
