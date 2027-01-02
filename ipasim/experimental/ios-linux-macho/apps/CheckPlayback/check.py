"""What goes with a player beside pictures and sound: main.m's own checks against streams that are made here."""
import http.server
import math
import os
import pathlib
import sys
import threading

APPS = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(APPS.parent / "tests" / "tools"))
import make_media as mm

HLS = APPS / "CheckVideo" / "Resources" / "hls"
GAPS = {
    'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)',
    "AVCaptureSession (this phone has no camera)",
    "AVFoundation: protected media (no FairPlay and no other keys)",
    "AVFAudio: a sound bank that is no SoundFont 2 file (DLS is not read)",
    "AVAudioUnitSampler: aupreset and EXS24 instruments (their formats are not public)",
    "AVFoundation: the depth of a picture (AVDepthData)",
    "AVFoundation: encoding sound as 'aac ' (it is written as PCM)",
    "AVFoundation: a track whose first sample comes when the description of a film in fragments is written (it is left out)",
    "AVLegibleMediaOptionsMenuController: how captions look (its menu has only the languages)",
    "AVFoundation: a value of an asset that is asked for on the main thread, while its resource loader needs that thread to load it",
    "AVFoundation: FairPlay (its key requests end with an error)",
    "AVFoundation: a key that an app hands to a content key session (nothing is unlocked with it)",
}
SECONDS_OF_FRAME = 1024 / 44100


def frames():
    """Those of the tone in CheckVideo, each with its ADTS header."""
    data, at, out = (APPS / "CheckVideo" / "Resources" / "tone.aac").read_bytes(), 0, []
    while at + 7 <= len(data):
        n = (data[at + 3] & 3) << 11 | data[at + 4] << 3 | data[at + 5] >> 5
        out.append(data[at : at + n])
        at += n
    return out


FRAMES = frames()


def tag(*texts):
    return mm.id3(list(texts), 4)


def title(text):
    return tag((b"TIT2", b"\3" + text.encode()))


def sound(second):
    return [FRAMES[i % len(FRAMES)] for i in range(round(second / SECONDS_OF_FRAME), round((second + 1) / SECONDS_OF_FRAME))]


def segment(second, notes=()):
    """A second of the tone, with [(time in the film, tag)]; the clock begins anywhere."""
    zero = 900000
    units = [(zero + round((second + i * SECONDS_OF_FRAME) * 90000), f) for i, f in enumerate(sound(second))]
    return mm.transport([(0x0F, 257, units), (0x15, 258, [(zero + round(at * 90000), data) for at, data in notes])])


def box(data, name):
    at = 0
    while data[at + 4 : at + 8] != name:
        at += int.from_bytes(data[at : at + 4], "big")
    return at


def playlist(names, extra="", first=0, ended=True, target=1):
    return (f"#EXTM3U\n#EXT-X-TARGETDURATION:{target}\n#EXT-X-MEDIA-SEQUENCE:{first}\n{extra}" + "".join(f"#EXTINF:1,\n{n}\n" for n in names)
            + ("#EXT-X-ENDLIST\n" if ended else "")).encode()


RANGES = """#EXT-X-PROGRAM-DATE-TIME:2024-02-29T22:59:59.500Z
#EXT-X-DATERANGE:ID="one",CLASS="ad",START-DATE="2024-02-29T23:00:00Z",DURATION=0.5,X-AD-ID="a name, or two",X-COUNT=2.5,X-BYTES=0x01FF
#EXT-X-DATERANGE:ID="two",CLASS="part",START-DATE="2024-02-29T23:00:01Z",END-ON-NEXT=YES
#EXT-X-DATERANGE:ID="three",CLASS="part",START-DATE="2024-02-29T23:00:02Z"
"""
FILES = {
    "notes.m3u8": playlist(["n0.ts", "n1.ts", "n2.ts"], RANGES),
    "n0.ts": segment(0, [(0, title("First")), (0.5, tag((b"TXXX", b"\3which\0half")))]),
    "n1.ts": segment(1, [(1.25, tag((b"PRIV", b"owner@example\0bytes")))]),
    "n2.ts": segment(2, [(2.5, tag((b"TIT2", b"\3Last"), (b"WXXX", b"\3there\0http://example.com/")))]),
    "short.m3u8": playlist(["n0.ts"]),
    "ads.m3u8": playlist(["n0.ts", "n1.ts"], """#EXT-X-PROGRAM-DATE-TIME:2024-01-01T00:00:00Z
#EXT-X-DATERANGE:ID="pre",CLASS="com.apple.hls.interstitial",START-DATE="2024-01-01T00:00:00Z",CUE="PRE,ONCE",X-ASSET-URI="short.m3u8",X-RESUME-OFFSET=0
#EXT-X-DATERANGE:ID="mid",CLASS="com.apple.hls.interstitial",START-DATE="2024-01-01T00:00:01.2Z",X-ASSET-LIST="list.json",X-RESUME-OFFSET=0,X-PLAYOUT-LIMIT=0.5,X-SNAP="OUT",X-RESTRICT="SKIP,JUMP",X-OURS="yes"
#EXT-X-DATERANGE:ID="post",CLASS="com.apple.hls.interstitial",START-DATE="2024-01-01T00:00:00Z",CUE="POST",X-ASSET-URI="short.m3u8",X-RESUME-OFFSET=0
#EXT-X-DATERANGE:ID="none",CLASS="com.apple.hls.interstitial",START-DATE="2024-01-01T00:00:00Z"
"""),
    "list.json": b'{"ASSETS": [{"URI": "short.m3u8", "DURATION": 1}, 7]}',
    "tongues.m3u8": b"""#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="English",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="short.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Deutsch",LANGUAGE="de",AUTOSELECT=YES,URI="short.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Beschreibung",LANGUAGE="de",CHARACTERISTICS="public.accessibility.describes-video",URI="short.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=90000,CODECS="mp4a.40.2",AUDIO="a"
short.m3u8
""",
    "fair.m3u8": playlist(["n0.ts"], '#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://the-key",KEYFORMAT="com.apple.streamingkeydelivery",KEYFORMATVERSIONS="1"\n'),
    "hole.m3u8": playlist(["n0.ts", "nowhere.ts"]),
    "choice.m3u8": b"""#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="One",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="short.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Two",LANGUAGE="de",URI="short.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=160x90,AUDIO="a"
short.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=320x180,AUDIO="a"
notes.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=640x360,AUDIO="a"
short.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=1280x720,CODECS="av01.0.05M.08",AUDIO="a"
short.m3u8
""",
    "two.m3u8": b"""#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="One",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="short.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=320x180,AUDIO="a"
notes.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=160x90,AUDIO="a"
short.m3u8
""",
    "packed.m3u8": playlist(["p0.aac", "p1.aac"]),
    "parts.m3u8": playlist(["m0.m4s", "part1.m4s", "part2.m4s"], '#EXT-X-MAP:URI="init.mp4"\n'),
}
FILES["song.mid"] = mm.midi(
    [(0, b"\xff\x03\x05Title"), (0, b"\xff\x51\x03\x07\xa1\x20"), (0, b"\xff\x58\x04\x04\x02\x18\x08"), (480, b"\xff\x51\x03\x03\xd0\x90")],
    [(0, b"\xc0\x10"), (0, b"\x90\x45\x64"), (240, b"\x45\x00"), (240, b"\x91\x48\x64"), (480, b"\x81\x48\x40"), (0, b"\xf0\x03\x01\x02\xf7")])
FILES["many.m3u8"] = playlist(["n0.ts"], "#EXT-X-PROGRAM-DATE-TIME:2024-01-01T00:00:00Z\n" + "".join(
    f'#EXT-X-DATERANGE:ID="{i}",CLASS="c",START-DATE="2024-01-01T{i // 3600:02}:{i // 60 % 60:02}:{i % 60:02}Z",END-ON-NEXT=YES\n' for i in range(9000)))
FILES["guarded.m3u8"] = FILES["short.m3u8"]
for name, second in (("half", "fair"), ("open", "live")):
    FILES[name + ".m3u8"] = f"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000\nshort.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=200000\n{second}.m3u8\n".encode()
FILES["words.m3u8"] = playlist(["words.vtt"], target=3).replace(b"#EXTINF:1", b"#EXTINF:3")
FILES["words.vtt"] = b"WEBVTT\n\n00:00.000 --> 00:01.000\nA word\n"
FILES["mid.m3u8"] = playlist(["n0.ts", "n1.ts", "n2.ts"], """#EXT-X-PROGRAM-DATE-TIME:2024-01-01T00:00:00Z
#EXT-X-DATERANGE:ID="mid",CLASS="com.apple.hls.interstitial",START-DATE="2024-01-01T00:00:00.5Z",X-ASSET-URI="short.m3u8",X-RESUME-OFFSET=1,X-PLAYOUT-LIMIT=0.3
""")
FILES["told.m3u8"] = b"""#EXTM3U
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="s",NAME="English",LANGUAGE="en",AUTOSELECT=YES,URI="words.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="s",NAME="Deutsch",LANGUAGE="de",AUTOSELECT=YES,URI="words.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=90000,SUBTITLES="s"
mid.m3u8
"""
FILES["muxed.m3u8"] = b"""#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="One",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES
#EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=320x180,AUDIO="a"
notes.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=160x90,AUDIO="a"
short.m3u8
"""
FILES["escape.mid"] = mm.midi([(0, b"\xf7\x02\xf3\x01"), (0, b"\xf0\x03\x01\x02\xf7")], form=0)
FILES["long.mid"] = mm.midi([(9, b"\xff\x51\x03\x07\xa1" + bytes([i & 31])) for i in range(10000)],
                            [(i % 60 == 0, b"\x90" + bytes([40 + i % 60, 1])) for i in range(30000)] + [(1, b"\x80" + bytes([40 + i, 0])) for i in range(60)]
                            + [(i == 0 and 480, b"\xb0\x07\x01") for i in range(70000)] + [(0, b"\xb0\x07\x7f"), (480 * 199 - 560, b"\x90\x45\x7f"), (240, b"\x80\x45\x40")])
FILES["both.mid"] = mm.midi([(0, b"\x90\x45\x64"), (0, b"\x91\x48\x64"), (480, b"\x80\x45\x40"), (0, b"\x81\x48\x40")], form=0)
WAVE = [round(20000 * math.sin(2 * math.pi * i / 100)) for i in range(4000)]  # 441 Hz at 44100
FILES["bank.sf2"] = mm.soundfont(
    [(WAVE, 44100, 69, 0, 4000), (WAVE[:2000], 44100, 69, 0, 2000)],
    [[(43, 0 | 59 << 8), (58, 57), (54, 1), (38, -12000), (53, 0)], [(43, 60 | 127 << 8), (17, 500), (38, -12000), (53, 1)]], ((0, 0), (128, 0), (3, 7)))
# Every key plays the same 441 Hz, with something else of a SoundFont. Q, delays and rates in the units of the file.
LOOP = [(58, 57), (54, 1), (38, 0), (56, 0), (48, 200), (53, 0)]
FILES["moves.sf2"] = mm.soundfont(
    [(WAVE, 44100, 69, 0, 4000)],
    [[(43, key | key << 8), *own, *LOOP] for key, own in (
        (20, []), (21, [(8, 6905), (9, 200)]), (22, [(8, 6905)]), (23, [(6, 1200), (24, -2438)]), (24, [(13, 100), (22, -2438), (21, -3986)]),
        (25, [(7, 1200), (27, -3986), (28, -1586), (29, 500)]), (26, []), (27, []), (28, [(8, 6905), (11, 2400), (27, 1200)]), (84, [(35, -3986), (37, 1000), (39, 100)]))],
    outer=[(0x80 | 74, 52, 600, 0)], mods=[(), (), (), (), (), (), [(0x0502, 48, 0, 0)], [(0x80 | 74, 52, 600, 0)]])
CLOCK = tag((b"PRIV", b"com.apple.streaming.transportStreamTimestamp\0" + bytes(8)))
for i, text in enumerate(("One", "Two")):
    FILES[f"p{i}.aac"] = CLOCK + title(text) + b"".join(sound(i))
part = (HLS / "part0.m4s").read_bytes()
FILES["m0.m4s"] = (part[: box(part, b"moof")] + mm.emsg(0, title("One"), version=0) + mm.emsg(0.3, b"no tag", b"urn:else", 0) + mm.emsg(0.75, title("Two"), version=0)
                   + part[box(part, b"moof") :])
LIVE = [
    (0, '#EXT-X-PROGRAM-DATE-TIME:1970-01-12T13:46:40Z\n#EXT-X-DATERANGE:ID="early",START-DATE="1970-01-12T13:46:40Z",DURATION=1\n'
        '#EXT-X-DATERANGE:ID="open",START-DATE="1970-01-12T13:46:41Z"\n'),
    (1, '#EXT-X-DATERANGE:ID="open",START-DATE="1970-01-12T13:46:41Z"\n#EXT-X-DATERANGE:ID="late",START-DATE="1970-01-12T13:46:45Z"\n'),
    (3, '#EXT-X-DATERANGE:ID="open",START-DATE="1970-01-12T13:46:41Z",DURATION=30\n#EXT-X-DATERANGE:ID="late",START-DATE="1970-01-12T13:46:45Z"\n'),
]
asked = []
told = []  # what requests say of themselves


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def do_GET(self):
        name = self.path.split("/")[-1].split("?")[0]
        n = sum(1 for a in asked if a == self.path)
        asked.append(self.path)
        if self.headers.get("CMCD-Session"):
            told.append(f"{name} {self.headers.get('CMCD-Object', '-')} {self.headers['CMCD-Session']}")
        body = str(len(asked)).encode() if name == "count" else "\n".join(told).encode() if name == "told" else FILES.get(name)
        if name == "guarded.m3u8" and self.headers.get("Authorization") != "Basic dTpw":
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="films"')
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if body is None and (HLS / name).is_file():
            body = (HLS / name).read_bytes()
        if name == "live.m3u8":
            first, says = LIVE[min(n, len(LIVE) - 1)]
            first += max(0, n - len(LIVE) + 1)
            body = playlist([f"n{i % 3}.ts" for i in range(first, first + 5)], says, first, False)
        self.send_response(200 if body is not None else 404)
        self.send_header("Content-Length", str(len(body or b"")))
        self.end_headers()
        try:
            self.wfile.write(body or b"")
        except OSError:
            pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, *a):
        pass


server = Server(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()

ENV = {**({"CHECKPLAYBACK_ONLY": os.environ["ONLY"]} if "ONLY" in os.environ else {}), "CHECKPLAYBACK_SLOW": os.environ.get("APKSIM_TEST_SLOW", "1"), "CHECKPLAYBACK_HTTP": f"http://127.0.0.1:{server.server_port}"}


def check(app):
    app.wait_for("its own checks", lambda: any(line.startswith("DONE") for line in app.log), 60)
    failed = [line for line in app.log if line.startswith("FAIL")]
    app.expect(not failed, "\n".join(failed))
    app.expect(not any(line.startswith("DONE 0 ") for line in app.log), "nothing was checked")
    app.wait_text("done")
