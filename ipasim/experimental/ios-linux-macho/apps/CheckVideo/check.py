"""Films with the plugin "video": assertions at launch, then layers on the screen. Without the plugin only the refusals are checked, and
APKSIM_TEST_VIDEO=1 insists on it. It is named by APKSIM_IOS_PLUGINS, or is what plugins/video/build.py has made here."""
import contextlib
import hashlib
import http.server
import os
import pathlib
import re
import socket
import struct
import tempfile
import threading
import time

from apptest import OUT, App

CLIPS = pathlib.Path(__file__).parent / "Resources"

NAMED = "video" in os.environ.get("APKSIM_IOS_PLUGINS", "")
THERE = NAMED or (OUT / "plugins" / "video" / "apksim-plugin.properties").exists()
ARGS = ("--plugin", "video") if THERE and not NAMED else ()
GAPS = {
    'AVFoundation: pictures in HEVC (the plugin "video" was built without: VIDEO_DECODERS)' if THERE else 'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)'
}
GAPS.add("AVSampleBufferAudioRenderer: sound is not heard (its time goes by)")
if THERE:
    GAPS.add("AVFoundation: protected media (no FairPlay and no other keys)")
    GAPS.add("AVFoundation: a file of the device that a playlist from elsewhere names (it is not read)")
    GAPS.add("VideoToolbox: B-frames without kVTDecodeFrame_EnableTemporalProcessing (their pictures come later than their data, as with it)")
RED, GREEN, BLUE, GREY = (255, 0, 0), (0, 255, 0), (0, 0, 255), (128, 128, 128)


def near(a, b):
    return all(abs(x - y) < 28 for x, y in zip(a, b))


def look(app):
    """What a point of the screen shows, at 2 pixels a point, in one picture of it."""
    _, _, ch, rows = app.pixels()
    return lambda x, y: tuple(rows[y * 2][x * 2 * ch : x * 2 * ch + 3])


def number(app):
    """The film's number on the screen: it lies at (20, 60), 320 x 192."""
    at = look(app)
    return int("".join("1" if at(20 + 40 * i + 20, 60 + 48)[1] > 128 else "0" for i in range(8)), 2)


def check(app):
    if not THERE:
        app.expect(not os.environ.get("APKSIM_TEST_VIDEO"), "the plugin video is not there: plugins/video/build.py")
        app.wait_for("the refusals", lambda: any(line.startswith("NO DECODER") for line in app.log), 60)
        app.expect(not any(line.startswith("FAIL") for line in app.log), app.tail())
        print("CheckVideo: the plugin video is not there; only the refusals were checked")
        return
    app.wait_for("its own checks", lambda: any(line.startswith("DONE") for line in app.log), 240)
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))

    # Standing films: a picture of the screen waits for theirs, so what it shows is exact.
    for n in (0, 31, 62, 74, 8):
        app.cmd(f"media {film(app)} seek {n / 25 + 0.02}")
        app.expect((got := number(app)) == n, f"the picture is number {got}, not {n}")
    at = look(app)
    for x, want in ((60, RED), (140, GREEN), (220, BLUE), (300, GREY)):
        app.expect(near(at(x, 200), want), f"at {x}: {at(x, 200)}, not {want}")
    # Turned to the right: its lower half is on the left, red at the top.
    for y, want in ((290, RED), (330, GREEN), (370, BLUE), (410, GREY)):
        app.expect(near(at(40, y), want), f"turned, at {y}: {at(40, y)}, not {want}")
    # Of this one only the red and the green count, which fill the layer.
    for x, want in ((140, RED), (200, RED), (220, GREEN), (280, GREEN)):
        app.expect(near(at(x, 280), want), f"cut, at {x}: {at(x, 280)}, not {want}")

    # A film that plays: every picture of the screen has the one of its time, and nobody waits for it to end.
    app.cmd(f"media {film(app)} seek 0")
    app.cmd(f"media {film(app)} play")
    app.settle()
    seen = []
    for _ in range(3):
        seen.append(number(app))
    app.expect(seen == sorted(seen) and seen[-1] > 0, f"pictures {seen}")
    app.wait_for("the end", lambda: "paused" in app.cmd(f"media {film(app)}"), 30)
    app.expect((got := number(app)) == 74, f"at its end it shows number {got}")
    app.keep("films")

    sound(app)
    stream_sound(app)
    sample_sound(app)
    streamed(app)


def sound(app):
    """Capture the device output without a sound card, including gain changes and a seek."""
    film = CLIPS.parents[1] / "CheckPlayer" / "Resources" / "film.mp4"
    with tempfile.TemporaryDirectory() as tmp:
        raw, config = (pathlib.Path(tmp) / n for n in ("samples.raw", "asound.conf"))
        config.write_text('pcm.null { type null }\n'
                          f'pcm.!default {{ type file slave.pcm "null" file "{raw}" format "raw" }}\n')
        one = App(app.ipa, "CheckVideo-sound", [*app.args, "--audio", "on"],
                  env={"CHECKVIDEO_PAGE": film.resolve().as_uri(), "ALSA_CONFIG_PATH": str(config)})
        try:
            one.wait_for("the film", lambda: "PAGE" in one.log, 60)
            one.settle()
            one.expect(one.raw("media volume nan").startswith("error"), "accepted a non-numeric gain")
            one.cmd("media play")
            # Read the last 200 ms after at least 400 ms of new output, past buffering.
            def samples():
                start = raw.stat().st_size if raw.exists() else 0
                one.wait_for("the sound", lambda: raw.exists() and raw.stat().st_size >= start + 76800, 10)
                data = struct.unpack("<19200h", raw.read_bytes()[-38400:])
                one.expect(data[::2] == data[1::2], "mono track was not copied to both channels")
                return data[::2]

            tone = samples()
            crossings = sum(a <= 0 < b for a, b in zip(tone, tone[1:]))
            one.expect(84 <= crossings <= 92, f"expected 440 Hz, got {crossings * 5} Hz")
            one.cmd("media volume 0.25")
            quieter = sum(map(abs, samples())) / sum(map(abs, tone))
            one.expect(0.18 < quieter < 0.32, f"quarter volume gave {quieter}")
            one.cmd("media mute on")
            one.expect(not any(samples()), "sound while muted")
            one.cmd("media pause")
            time.sleep(0.15)
            size = raw.stat().st_size
            time.sleep(0.15)
            one.expect(raw.stat().st_size == size, "sound while paused")
            one.cmd("media seek 0.5")
            one.settle()
            one.cmd("media mute off")
            raw.unlink()
            one.cmd("media play")
            one.expect(any(samples()), "silent after seeking")
            one.quit()
            one.expect(not one.gaps(), str(one.gaps()))
        finally:
            one.close()


@contextlib.contextmanager
def device(app, audio="on", **env):
    """A page under --audio whose ALSA device is a file: the runner and the file."""
    with tempfile.TemporaryDirectory() as tmp:
        raw, config = (pathlib.Path(tmp) / n for n in ("samples.raw", "asound.conf"))
        config.write_text('pcm.null { type null }\n'
                          f'pcm.!default {{ type file slave.pcm "null" file "{raw}" format "raw" }}\n')
        one = App(app.ipa, "CheckVideo-sound", [*app.args, "--audio", audio], env={"ALSA_CONFIG_PATH": str(config), **env})
        try:
            one.wait_for("the page", lambda: "PAGE" in one.log, 60)
            one.settle()
            yield one, raw
            one.expect(not any(line.startswith("FAIL") for line in one.log), one.tail())
            one.quit()
        finally:
            one.close()


def stereo(raw):
    """Left and right of what the device was given."""
    data = raw.read_bytes() if raw.exists() else b""
    data = struct.unpack(f"<{len(data) // 4 * 2}h", data[: len(data) // 4 * 4])
    return data[::2], data[1::2]


def pitch(samples):
    return sum(a <= 0 < b for a, b in zip(samples, samples[1:])) * 48000 / len(samples)


def stream_sound(app):
    """The sound of a stream, in transport stream segments and in fragments of MPEG-4: three seconds of a tone, once."""
    for name in ("ts", "parts"):
        with device(app, CHECKVIDEO_PAGE=f"hls/{name}.m3u8") as (one, raw):
            one.expect(not stereo(raw)[0], f"{name}: sound before it plays")
            one.cmd("media play")
            one.wait_for("the end", lambda: "paused" in one.cmd("media"), 30)
            time.sleep(0.3)
            left, right = stereo(raw)
            one.expect(left == right, f"{name}: mono track was not copied to both channels")
            one.expect(2.6 < len(left) / 48000 < 3.2, f"{name}: {len(left) / 48000} s of a film of 3 s")
            middle = left[48000:96000]
            one.expect(420 < pitch(middle) < 460, f"{name}: expected 440 Hz, got {pitch(middle)}")
            # From a place in the middle on: the rest of it, and nothing while it stands.
            one.cmd("media seek 2")
            one.settle()
            raw.unlink()
            one.cmd("media play")
            one.wait_for("the end", lambda: "paused" in one.cmd("media"), 30)
            time.sleep(0.3)
            n = len(stereo(raw)[0])
            one.expect(0.6 < n / 48000 < 1.2, f"{name}: {n / 48000} s from 2 s on")
            time.sleep(0.3)
            one.expect(len(stereo(raw)[0]) == n, f"{name}: sound after the end")
            one.expect(not one.gaps(), str(one.gaps()))


def sample_sound(app):
    """An app's own sample buffers in an AVSampleBufferAudioRenderer at a quarter of the volume: PCM, AAC packets, a flush, mute and a time that stands."""
    def heard(what, audio="on"):
        with device(app, audio, CHECKVIDEO_PAGE="heard", CHECKVIDEO_HEARD=what) as (one, raw):
            time.sleep(0.3)
            return stereo(raw), raw.exists(), one.gaps()

    for what, hertz, seconds in (("pcm", 440, 1), ("flushed", 880, 0.5)):
        (left, right), _, gaps = heard(what)
        app.expect(left == right, f"{what}: mono sound was not copied to both channels")
        app.expect(seconds - 0.15 < len(left) / 48000 < seconds + 0.1, f"{what}: {len(left) / 48000} s of {seconds}")
        middle = left[4800:19200]
        app.expect(abs(pitch(middle) - hertz) < 20, f"{what}: expected {hertz} Hz, got {pitch(middle)}")
        app.expect(3600 < max(middle) < 4400, f"{what}: a quarter of 16000 gave {max(middle)}")
        app.expect(not gaps, str(gaps))
    (left, right), _, gaps = heard("packets")
    app.expect(0.85 < len(left) / 48000 < 1.1, f"AAC packets: {len(left) / 48000} s of 1")
    loud, soft = (sum(map(abs, side[9600:38400])) for side in (left, right))
    app.expect(soft and 1.8 < loud / soft < 2.2, f"AAC packets: left {loud}, right {soft}, not twice as loud on the left")
    app.expect(420 < pitch(left[9600:38400]) < 460, f"AAC packets: expected 440 Hz, got {pitch(left[9600:38400])}")
    app.expect(not gaps, str(gaps))
    (left, _), _, gaps = heard("muted")
    app.expect(len(left) > 40000 and not any(left), "a muted renderer is heard")
    (left, _), _, gaps = heard("stands")
    app.expect(not left, "sound while the time stands")
    for audio in ("off", "mute"):
        (left, _), there, gaps = heard("pcm", audio)
        app.expect(not there, f"--audio {audio} opened the device")
        app.expect(gaps == {"AVSampleBufferAudioRenderer: sound is not heard (its time goes by)"}, str(gaps))


def film(app):
    """The number that `media` has for the film in the first layer."""
    return next(int(re.match(r"\d+", p)[0]) for p in app.cmd("media").split("; ") if "numbers.mp4" in p)


# ---- What somebody sees who watches the screen while it changes: pages with one film, and a connection that is sent every picture ----
class Watch:
    """A `stream` connection: the pictures that came, as (when, hash)."""

    def __init__(self, app):
        port = next(int(m[1]) for line in app.log if (m := re.search(r"control port (\d+)", line)))
        self.pictures = []
        self.socket = socket.create_connection(("127.0.0.1", port))
        self.file = self.socket.makefile("rb")
        self.socket.sendall(b"stream 60\n")
        self.file.readline()
        threading.Thread(target=self.read, daemon=True).start()
        app.wait_for("the first picture", lambda: self.pictures, 20)

    def read(self):
        try:
            while head := self.file.read(4):
                packet = self.file.read(struct.unpack(">i", head)[0])
                self.pictures.append((time.time(), hashlib.sha256(packet[20:]).digest()))
        except (OSError, struct.error, ValueError):
            pass

    def new(self, since):
        """How many that were not seen before `since` came later."""
        all = list(self.pictures)
        return len({h for t, h in all if t >= since} - {h for t, h in all if t < since})


def spread(name):
    """A film in two fragments, the samples of the second one three megabytes behind its headers: they are asked for when they are needed."""
    data, out, second = (CLIPS / name).read_bytes(), b"", 0
    at = 0
    while at < len(data):
        n, kind = struct.unpack_from(">I4s", data, at)
        box = bytearray(data[at : at + n])
        at += n
        if kind == b"moof":
            second += 1
            if second == 2:
                run = box.index(b"trun") + 12  # behind the flags and the count: where the samples lie
                struct.pack_into(">i", box, run, struct.unpack_from(">i", box, run)[0] + (3 << 20))
        if kind == b"mdat" and second == 2:
            box[8:8] = bytes(3 << 20)  # inside of the box, as its beginning is read with the headers
            struct.pack_into(">I", box, 0, len(box))
            far = len(out) + 8 + (3 << 20)
        if kind != b"mfra":  # the index of the fragments has other places in it now
            out += box
    return out, far


class Films(http.server.BaseHTTPRequestHandler):
    """/fail/...: the second fragment's samples cannot be had the first time. /slow/...: they take two seconds."""
    film, far = spread("pieces.mp4")
    failed, sent, hangs = 0, 0, 0
    over = threading.Event()

    def log_message(self, *a):
        pass

    endless = 0  # bytes that were taken of a key without an end

    def bad(self):
        """/bad/key.m3u8: its key never ends."""
        self.send_response(200)
        self.end_headers()
        if not self.path.endswith("endless"):
            return self.wfile.write(b'#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="endless"\n#EXTINF:1,\n/hls/locked0.ts\n#EXT-X-ENDLIST\n')
        try:
            while Films.endless < 64 << 20:
                self.wfile.write(bytes(1 << 16))
                Films.endless += 1 << 16
        except OSError:
            pass

    begun = 0  # when the live stream was asked for first

    def live(self):
        """/live/live.m3u8: a segment more each second, of which the last six are there. The numbers begin anew every three. It ends after twelve."""
        Films.begun = Films.begun or time.time()
        there = min(12, 6 + int(time.time() - Films.begun))
        first = max(0, there - 6)
        text = f"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:{first}\n#EXT-X-DISCONTINUITY-SEQUENCE:{(first + 2) // 3}\n"
        for i in range(first, there):
            text += ("#EXT-X-DISCONTINUITY\n" if i and i % 3 == 0 and i > first else "") + f"#EXTINF:1,\n/hls/ts{i % 3}.ts\n"
        return (text + ("#EXT-X-ENDLIST\n" if there == 12 else "")).encode()

    def segments(self):
        """/hls/NAME, /moved/NAME: elsewhere; /broken/NAME: the second segment cannot be had the first time."""
        name = self.path.split("/")[-1]
        if self.path.startswith("/moved/"):
            self.send_response(302)
            self.send_header("Location", f"/hls/{name}")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if self.path == "/broken/ts1.ts" and not Films.failed:
            Films.failed = time.time()
            self.send_response(503)
            self.send_header("Content-Length", "0")
            return self.end_headers()
        body = self.live() if self.path.startswith("/live/") else (CLIPS / "hls" / name).read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.apple.mpegurl" if name.endswith("m3u8") else "video/mp2t")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/bad/"):
            return self.bad()
        if self.path.split("/")[1] in ("hls", "moved", "broken", "live"):
            return self.segments()
        start, end = map(int, self.headers["Range"].removeprefix("bytes=").split("-"))
        late = end >= self.far
        if late and self.path.startswith("/fail/") and not Films.failed:
            Films.failed = time.time()
            self.send_response(503)
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if late and self.path.startswith("/hang/"):  # the first time an error, and then no answer for long
            Films.hangs += 1
            if Films.hangs > 1:
                Films.over.wait(60)
            self.send_response(503)
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if late and self.path.startswith("/slow/"):
            time.sleep(2)
        part = self.film[start : end + 1]
        self.send_response(206)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Range", f"bytes {start}-{start + len(part) - 1}/{len(self.film)}")
        self.send_header("Content-Length", str(len(part)))
        self.end_headers()
        self.wfile.write(part)
        if late:
            Films.sent = time.time()


def streamed(app):  # pieces.mp4 begins with its number 0 at 0.08 s, as it has no edit list
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Films)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    pages = []
    try:
        watched(app, f"http://127.0.0.1:{server.server_port}", pages)
    finally:
        Films.over.set()
        for one in pages:  # also after a failure: no runner stays behind
            one.close()
        server.shutdown()
        server.server_close()


def watched(app, url, pages):

    def page(name, **env):
        one = App(app.ipa, "CheckVideo-page", app.args, env={"CHECKVIDEO_PAGE": name, **env})
        pages.append(one)
        one.wait_for("the page", lambda: "PAGE" in one.log, 60)
        one.settle()
        return one, Watch(one)

    def play(one):
        one.cmd("media play")
        one.wait_for("the end", lambda: "paused" in one.cmd("media"), 30)

    # The file may change between decoding the first picture and seeking to the last one.
    with tempfile.TemporaryDirectory() as tmp:
        clip = pathlib.Path(tmp) / "shrinking.mp4"
        clip.write_bytes((CLIPS / "numbers.mp4").read_bytes())
        one, watch = page(clip.as_uri())
        clip.write_bytes(b"")
        one.cmd("media seek 2.8")
        one.settle()
        one.expect(one.cmd("ping") == "pong", "truncating an open film killed the runner")
        one.quit()
        one.close()

    # Its first second cannot be decoded, the rest can: it goes on by itself.
    one, watch = page("late.mp4")
    begin = time.time()
    play(one)
    app.expect((n := watch.new(begin)) >= 3, f"a film whose beginning is damaged stands still: {n} new pictures")
    one.close()

    # A server fails once in the middle: the film goes on when it is asked again.
    one, watch = page(url + "/fail/film.mp4")
    play(one)
    app.expect(Films.failed, "the server was to fail")
    # One comes at the end in any case, as a film that stops is drawn.
    app.expect((n := watch.new(Films.failed + 0.3)) >= 2, f"the film stands still after the failure: {n} new pictures")
    app.expect((got := number(one)) == 48, f"after the failure it ends with number {got}")
    one.close()

    # A picture that takes its time: `shot` and `settle` wait for it, also when the screen was sent without it already.
    for what in ("shot", "settle"):
        one, watch = page(url + "/slow/film.mp4")
        Films.sent = 0
        one.cmd("media seek 1.42")
        time.sleep(0.3)
        if what == "settle":
            one.settle()
            app.expect(Films.sent, "`settle` does not wait for the picture of a film that stands")
        app.expect(Films.sent or what == "shot", "the picture was there before")
        app.expect((got := number(one)) == 33, f"{what}: the picture is number {got}, not 33")
        one.close()

    # A server that answers no more: the first try is worth waiting for, the ones behind it are not.
    one, watch = page(url + "/hang/film.mp4")
    one.cmd("media seek 1.42")
    one.wait_for("another try", lambda: Films.hangs > 1, 20)
    one.settle()
    app.expect(not Films.over.is_set(), "the server was to hang")
    one.close()

    # Nothing is to be seen for half a second, and then a picture from the middle of the samples: the screen does not wait for one that is there.
    one, watch = page("held.mp4")
    app.expect((got := number(one)) == 15, f"before a film that begins later: the picture is number {got}, not 15")
    app.expect(not any("was not ready" in line for line in one.log), "a picture that is there was waited for")
    one.close()

    # Streams: one that has moved, whose segments lie beside it there; and one of whose segments cannot be had at once.
    one, watch = page(url + "/moved/ts.m3u8")
    one.cmd("media seek 1.5")
    app.expect((got := number(one)) == 37, f"a stream that has moved: the picture is number {got}, not 37")
    one.close()
    Films.failed = 0
    one, watch = page(url + "/broken/ts.m3u8")
    play(one)
    app.expect(Films.failed, "the server was to fail for a segment")
    app.expect((n := watch.new(Films.failed + 0.3)) >= 2, f"the stream stands still after the failure: {n} new pictures")
    app.expect((got := number(one)) == 74, f"after the failure the stream ends with number {got}")
    one.close()

    # A key that never ends is no key: it is not taken into the disk for as long as it comes.
    one, watch = page(url + "/bad/key.m3u8")
    app.expect(any("REFUSED" in line for line in one.log) and Films.endless < 32 << 20, f"{Films.endless} bytes of a key were taken")
    one.close()

    # One that still grows: it begins three segments before the end of what is there, goes on with what comes, and has an end once the server says so.
    one, watch = page(url + "/live/live.m3u8")
    place = lambda: float(re.search(r"([\d.]+)/", one.cmd("media"))[1])
    app.expect((at := place()) == 3, f"a live stream begins at {at}, not at 3")
    begin = time.time()
    play(one)
    app.expect((n := watch.new(begin)) >= 5, f"a live stream stands still: {n} new pictures")
    app.expect((at := place()) == 12 and number(one) == 74, f"a live stream ends at {at} with number {number(one)}")
    one.close()

    # An app's own stream without an end: `settle` does not wait for it (`page` has asked already), and its pictures come one after the other.
    one, watch = page("samples")
    first = number(one)
    one.wait_for("another picture", lambda: number(one) != first, 10)
    one.close()

    # One that was given long before its time: also its last picture comes to the screen by itself, and `settle` knows a film whose time stands
    # from one that is still being decoded, whatever its decoder keeps back.
    one, watch = page("ahead")
    begin = time.time()
    time.sleep(3.5)
    app.expect((got := number(one)) == 3, f"a stream that was given ahead ends with number {got} on the screen")
    app.expect(watch.new(begin) >= 1, "the last picture of a stream that was given ahead was not sent")
    one.wait_for("an empty layer", lambda: number(one) != 3, 20)
    one.close()
    one, watch = page("still")
    app.expect((got := number(one)) == 0, f"a stream whose time stands shows number {got}")
    one.close()

    # The screen is drawn for each picture once, and not for a film that nobody sees.
    for far in (False, True):
        one, watch = page("numbers.mp4", **({"CHECKVIDEO_FAR": "1"} if far else {}))
        drawn = lambda: int(re.search(r"frames=(\d+)", one.cmd("stats"))[1])
        before = drawn()
        play(one)
        n = drawn() - before
        app.expect(n <= 6 if far else 1 < n <= 78, f"{n} drawings for {'a film out of sight' if far else '75 pictures'}")
        one.close()
