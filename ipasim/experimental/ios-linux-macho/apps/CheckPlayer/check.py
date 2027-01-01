"""AVPlayer without a decoder: assertions at launch (main.m) with a small server, then a film on the screen, `media` and `settle`."""
import http.server
import pathlib
import re
import struct
import sys
import threading
import time

from apptest import SLOW

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "tests" / "tools"))
import make_media as mm

CLIPS = pathlib.Path(__file__).parent / "Resources"
GAPS = {
    "decoders for video and sound (the plugin \"video\" is not there: PLUGINS.md)",
    "AVFoundation: video of the kind 'vp09'",
    "AVFoundation: protected media (no FairPlay and no other keys)",
    "AVFoundation: a sound without an end (a radio station: its time passes, nothing is loaded)",
    "AVFoundation: a value of an asset that is asked for on the main thread, while its resource loader needs that thread to load it",
    "AVPlayerViewController: picture in picture",
    "AVPlayerViewController: pixelBufferAttributes (they change nothing)",
}
asked = []
held = {}  # the connections that wait for nothing: they end when the app leaves
seen = {}  # how often each of /odd was asked for
sounds = (CLIPS / "sound.mp3").read_bytes()
MADE = {
    "fast.wav": mm.wav(0x80000001, bytes(2000)),
    "slow.caf": mm.caf(0.5, 1000),
    "infinite.caf": mm.caf(float("inf"), 1000),
    "tiny.caf": mm.caf(1e-300, 1000),
    "negative.caf": mm.caf(44100, -1),
    "fraction.caf": mm.caf(1.5, 6),
    "empty.wav": mm.wav(8000, b""),
    "claims.wav": mm.wav(8000, bytes(16000), 0x10000000),
    "footer.mp3": mm.footer(mm.id3([(b"TIT2", b"\3Behind")], 4)) + sounds[10 + sum((b & 127) << s for b, s in zip(sounds[6:10], (21, 14, 7, 0))) :],
    "one.flac": mm.flac({"title": "One"}, bytes(10) + struct.pack(">Q", 48000 << 44 | 1 << 41 | 15 << 36 | 1) + bytes(16)) + bytes(1000000),
    "high.m4a": mm.film([mm.sound(rate=96000, field=0)]),
    "chinese.mp4": mm.film([mm.sound(number=i + 1, group=1, tag=t) for i, t in enumerate(("zh-Hans", "zh-Hant"))]),
    "english.mp4": mm.film([mm.sound(number=i + 1, group=1, tag=t) for i, t in enumerate(("en", "en-GB", "de"))]),
}


def large(file):
    """The clip with 5 MB between its beginning and its headers, which are at the end."""
    data = file.read_bytes()
    at = data.index(b"moov") - 4
    return data[:at] + (5 << 20).to_bytes(4, "big") + b"free" + bytes((5 << 20) - 8) + data[at:]


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def radio(self):
        self.close_connection = True
        self.send_response(200)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            while True:
                self.wfile.write(bytes(2000))
                time.sleep(0.05)
        except OSError:
            pass

    def hold(self):
        """/hold/...: no answer. GET /held: how many still wait for one, and how many ever did."""
        held[self] = True
        self.close_connection = True
        self.connection.settimeout(300)
        try:
            self.connection.recv(1)
        except OSError:
            pass
        held[self] = False

    def part(self, body, start, end, says=None, status=206):
        part = body[start : end + 1]
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Range", says or f"bytes {start}-{start + len(part) - 1}/{len(body)}")
        self.send_header("Content-Length", str(len(part)))
        self.end_headers()
        self.wfile.write(part)

    def odd(self, kind):
        """/odd/KIND/film.mp4: servers that do not do what they are asked for."""
        wanted = self.headers.get("Range")
        asked.append(f"{self.path} {wanted or 'all'}")
        seen[self.path] = first = seen.get(self.path, 0) + 1
        first = first == 1
        film, small = large(CLIPS / "film.mp4"), (CLIPS / "film.mp4").read_bytes()
        start, end = map(int, wanted.removeprefix("bytes=").split("-")) if wanted else (0, len(film))
        if kind == "senseless" and wanted:
            return self.part(small, 0, len(small), "bytes */*")
        if kind == "whole":  # as a part, whatever was asked for
            return self.part(film, 0, len(film))
        if kind == "behind" and wanted:  # from there on, up to the end
            return self.part(film, start, len(film))
        if kind == "less" and wanted:
            return self.part(film, start, min(end, start + (1 << 19) - 1))
        if kind == "grown":
            return self.part(film if first else film + bytes(1 << 20), start, end)
        if kind == "elsewhere":
            return self.part(film, 0 if first else 8, end if first else 8 + end - start)
        if kind == "gone":
            return self.part(film, start, end) if first else self.part(b"no such range", 0, 99, "bytes */9", 416)
        if kind == "other":
            return self.part(film, start, end) if first else self.part(small, 0, len(small), status=200)
        if kind == "late":  # a sound that says where it ends, and takes its time
            self.send_response(206)
            self.send_header("Content-Type", "audio/mpeg")
            self.send_header("Content-Range", f"bytes 0-{len(sounds) - 1}/{len(sounds)}")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for some in (sounds[:2000], sounds[2000:]):
                self.wfile.write(b"%x\r\n" % len(some) + some + b"\r\n")
                self.wfile.flush()
                time.sleep(4)
            return self.wfile.write(b"0\r\n\r\n")
        self.part(small, 0, len(small), status=200)

    def ranged(self, body):
        """/ranges/NAME: what `large` makes of the clip, in parts. GET /asked: what was asked for."""
        wanted = self.headers.get("Range", "")
        asked.append(f"{self.path} {wanted} {self.headers.get('X-Token')} {self.headers.get('User-Agent')} {self.headers.get('Cookie')}")
        start, end = wanted.removeprefix("bytes=").split("-")
        part = body[int(start):int(end) + 1]
        self.send_response(206)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Range", f"bytes {start}-{int(start) + len(part) - 1}/{len(body)}")
        self.send_header("Content-Length", str(len(part)))
        self.end_headers()
        self.wfile.write(part)

    def do_GET(self):
        name = self.path.split("/")[-1]
        if name == "radio":
            return self.radio()
        if self.path.startswith("/hold/"):
            return self.hold()
        if self.path.startswith("/odd/"):
            try:
                return self.odd(self.path.split("/")[2])
            except OSError:
                self.close_connection = True
                return
        if name == "hop":
            self.send_response(302)
            self.send_header("Location", "/ranges/turned.mov")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if self.path.startswith("/ranges/"):
            return self.ranged(large(CLIPS / name))
        file = CLIPS / name
        body, status = file.read_bytes() if file.exists() else b"nothing", 200 if file.exists() else 404
        if name == "live.m3u8":
            body, status = b"#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\nnowhere.ts\n", 200
        if name in MADE:
            body, status = MADE[name], 200
        if name == "held":
            body, status = f"{sum(list(held.values()))} {len(held)}".encode(), 200
        if name == "asked":
            body, status = "\n".join(asked).encode(), 200
        if name == "forbidden.mp4":
            status = 403
        if self.path.startswith("/slow/"):
            time.sleep(1)
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except OSError:  # who cancelled does not listen any more
            pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, *a):  # who cancels does not say goodbye
        pass


server = Server(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
ENV = {"CHECKPLAYER_HTTP": f"http://127.0.0.1:{server.server_port}"}


def check(app):
    app.wait_for("its own checks", lambda: any(line.startswith("DONE") for line in app.log), 240)
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))

    app.tap_text("Start")
    app.wait_text("playing")
    begin = time.time()
    app.settle()  # a film that plays does not keep it waiting
    app.expect(time.time() - begin < 8 * SLOW, "settle waits for the film")
    app.wait_text(re.compile(r"time 2\."))  # each is told when somebody is there to hear it, which may be later
    app.wait_text(re.compile(r"time 0\."))  # from the beginning again
    app.wait_text(re.compile(r"time 1\."))
    app.expect("playing" in app.cmd("media"), "media says that it plays")
    app.cmd("media pause")
    app.wait_text("paused")
    app.expect("paused 1.50/3.0" in app.cmd("media seek 1.5"), "media seek")
    app.wait_text("time 1.5")
    app.settle()
    app.shot("1-film")
    app.expect(app.pixel(200, 240)[:3] == (0, 0, 0), "a film without a decoder is black")
    app.expect(max(max(p[:3]) for p in app.region(300, 400, 900, 600)) > 100, "and says why")
    first = app.screenshot()
    app.expect(app.screenshot() == first, "a paused film stands still")
    app.cmd("media play")
    app.wait_text("playing")
    app.cmd("home")
    app.cmd("resume")
    app.wait_text("paused")  # as it went to the background
    app.expect(app.raw("media 999 play").startswith("error"), "there is no such player")

    app.tap_text("Full screen")
    app.wait_text("Pause")  # it plays
    app.settle()
    app.tap_text("Pause")
    app.wait_text("Play")
    app.cmd("media seek 1.2")
    app.wait_text("0:01")
    app.wait_text("-0:02")
    app.settle()
    app.shot("2-full")
    slider = app.find("Current position")
    x1, y1, x2, y2 = slider.rect
    app.cmd(f"drag {x1 + (x2 - x1) * 2 // 5} {(y1 + y2) // 2} {x2 + 40} {(y1 + y2) // 2} 400")
    app.wait_text("-0:00")
    app.expect("paused 3.0" in app.cmd("media"), "the scrubber leads to the end")
    app.tap_text("Skip Backward 10 Seconds")
    app.wait_text("0:00")
    app.tap_text("Skip Forward 10 Seconds")
    app.wait_text("-0:00")
    app.tap_text("Play")  # at the end: from the beginning again
    app.wait_text("Pause")
    app.tap_text("Mute")
    app.wait_text("Unmute")
    app.wait_text("Play", 25)  # it has come to its end
    app.tap_text("Close")
    app.no_text("Unmute")
    app.expect("playing" not in app.cmd("media"), "it stops when it is closed")
    silent = [g for g in GAPS if not any(f"gap: {g}" in line for line in app.log)]
    app.expect(not silent, f"not named in the log: {silent}")
