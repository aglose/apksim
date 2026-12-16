#!/usr/bin/env python3
"""A serve tab's sound (issue 532; docs/serve.md "Sound"): /ws?audio=stream gets `u` messages (16-bit PCM) while the
app plays, `audio stream off` stops them, the `i` message says `"audio":"stream"`, and a session started without the
option gets none until it sends `audio stream on`. With `audiocodec=opus` (a page whose browser decodes Opus) it gets
`o` messages instead, one Opus packet each: every packet's TOC byte says one 20 ms frame with the stereo flag its line
names, packets follow one another 20 ms apart, there is no `u` message for the track, and the packets, decoded with
libopus, are the same tone as the PCM session's (pitch within 1%, level within 1 dB, SINAD at least 20 dB);
`audio codec pcm` turns the same session to `u` messages and `audio codec opus` back. It prints the bytes per second
of both, and how far ahead of its time each message arrived (the server's clock, synced with `t` messages).

  scripts/serve-audio-check.py URL APP_ID [--token FILE] [--opus required|optional|skip] [--decode-exec CMD]
The sound is the test app's Settings > Media > Play clip (a 3 s clip whose sound is a tone, 44.1 kHz stereo AAC, played
by ExoPlayer at full volume); --open URL plays a deep link's instead (apksim://media?sample=aac-lc.m4a is muted: lines
of silence, so only the format is checked).
--opus required: the server must send Opus (the Linux image, a Mac); optional (the default) checks it when it comes.
--decode-exec CMD: decode with the libopus CMD reaches (`docker exec -i NAME`: the image's libopus0, through its
python3) where this machine has none; else this machine's libopus, or the TOC and timing checks alone.
"""
import base64, importlib.util, json, math, os, shlex, struct, subprocess, sys, time, urllib.parse

spec = importlib.util.spec_from_file_location("sc", __file__.replace("serve-audio-check.py", "serve-check.py"))
sc = importlib.util.module_from_spec(spec)
sys.argv, argv = sys.argv[:1], sys.argv[1:]
spec.loader.exec_module(sc)
url, app = argv[0], argv[1]


def opt(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default


token = open(opt("--token")).read().strip() if opt("--token") else None
open_url = opt("--open")
opus_mode = opt("--opus", "optional")
decode_exec = opt("--decode-exec")

# Decodes {"channels": C, "packets": [base64...]} from stdin (or decode() below) to base64 16-bit PCM at 48 kHz, with
# libopus through ctypes: here, or in the image (python3 and libopus0 are there).
DECODER = r'''
import base64, ctypes, ctypes.util, json, sys
def lib():
    for n in [ctypes.util.find_library("opus"), "libopus.so.0", "/opt/homebrew/opt/opus/lib/libopus.0.dylib", "/usr/local/opt/opus/lib/libopus.0.dylib"]:
        if not n:
            continue
        try:
            return ctypes.CDLL(n)
        except OSError:
            pass
    return None
def decode(channels, packets):
    l = lib()
    if l is None:
        return None
    l.opus_decoder_create.restype = ctypes.c_void_p
    l.opus_decoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
    l.opus_decode.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int32, ctypes.POINTER(ctypes.c_int16), ctypes.c_int, ctypes.c_int]
    l.opus_decoder_destroy.argtypes = [ctypes.c_void_p]
    err = ctypes.c_int()
    d = l.opus_decoder_create(48000, channels, ctypes.byref(err))
    buf = (ctypes.c_int16 * (5760 * channels))()
    out = bytearray()
    for p in packets:
        n = l.opus_decode(d, p, len(p), buf, 5760, 0)
        if n < 0:
            raise RuntimeError("opus_decode: %d" % n)
        out += bytes(memoryview(buf).cast("B")[: n * channels * 2])
    l.opus_decoder_destroy(d)
    return bytes(out)
if __name__ == "__main__":
    q = json.load(sys.stdin)
    pcm = decode(q["channels"], [base64.b64decode(p) for p in q["packets"]])
    print(json.dumps({"pcm": base64.b64encode(pcm).decode() if pcm is not None else None}))
'''


def decode(channels, packets):
    """16-bit PCM at 48 kHz, interleaved, of these packets in order; None when no libopus is reachable."""
    if decode_exec:
        q = json.dumps({"channels": channels, "packets": [base64.b64encode(p).decode() for p in packets]})
        r = subprocess.run(shlex.split(decode_exec) + ["python3", "-c", DECODER], input=q, capture_output=True, text=True, timeout=120)
        if r.returncode != 0:
            print("     the decoder failed: " + r.stderr.strip()[-400:])
            return None
        pcm = json.loads(r.stdout)["pcm"]
        return base64.b64decode(pcm) if pcm else None
    g = {"__name__": "decoder"}
    exec(DECODER, g)
    return g["decode"](channels, packets)


def tone(samples, rate, hz=None):
    """(pitch from zero crossings, level in dBFS, SINAD in dB) of the loudest half second: a sine fitted at hz (else at
    the pitch, to the Hz)."""
    step, win = rate // 20, rate // 2
    if len(samples) < win:
        return 0, -200, 0
    best = max(range(0, len(samples) - win + 1, step), key=lambda s: sum(v * v for v in samples[s:s + win:8]))
    x = samples[best:best + win]
    z = [i for i in range(1, len(x)) if x[i - 1] < 0 <= x[i]]
    pitch = (len(z) - 1) * rate / (z[-1] - z[0]) if len(z) > 2 else 0
    hz = hz or round(pitch) or 1
    ss = sc = cc = xs = xc = 0.0
    for i, v in enumerate(x):
        s, c = math.sin(2 * math.pi * hz * i / rate), math.cos(2 * math.pi * hz * i / rate)
        ss, sc, cc, xs, xc = ss + s * s, sc + s * c, cc + c * c, xs + v * s, xc + v * c
    det = ss * cc - sc * sc
    a, b = (xs * cc - xc * sc) / det, (xc * ss - xs * sc) / det
    fit = res = 0.0
    for i, v in enumerate(x):
        f = a * math.sin(2 * math.pi * hz * i / rate) + b * math.cos(2 * math.pi * hz * i / rate)
        fit, res = fit + f * f, res + (v - f) ** 2
    rms = math.sqrt(sum(v * v for v in x) / len(x)) / 32768
    return pitch, 20 * math.log10(rms + 1e-12), 10 * math.log10(fit / (res + 1e-9))


def toc_ok(packet, channels):
    """One 20 ms frame (RFC 6716 3.1: SILK 0-11, hybrid 12-15, CELT 16-31), code 0, the stereo flag as the line says."""
    config, stereo, code = packet[0] >> 3, (packet[0] >> 2) & 1, packet[0] & 3
    ms20 = (config & 3) == 1 if config < 12 else (config & 1) == 1 if config < 16 else (config & 3) == 3
    return ms20 and code == 0 and stereo == (channels == 2)


class Tab:
    """A session's socket, its sound messages kept with when they arrived, and the server's clock offset."""

    def __init__(self, query):
        self.s = sc.Session(url, token, app, "phone", path=f"/ws?app={app}&device=phone" + query)
        self.sound = []  # (arrived, line)
        self.s.pump(15, until=lambda: any(t.startswith("i ") for t in self.s.texts))
        self.info = json.loads(next((t for t in self.s.texts if t.startswith("i ")), "i {}")[2:])
        for _ in range(4):
            self.s.ws.send(f"t {time.time() * 1000}")
            self.pump(0.2)

    def pump(self, seconds, until=None):
        end = time.time() + seconds
        while time.time() < end:
            n = len(self.s.texts)
            self.s.pump(0.005)  # short, so each message's arrival time is when it came
            self.sound += [(time.time(), t) for t in self.s.texts[n:] if t[:2] in ("u ", "o ")]
            if until and until():
                return True
        return until is None or until()

    def play(self):
        """Starts the sound: the deep link, or the clip on the Settings tab (Home first, so it plays again)."""
        if open_url:
            self.s.ws.send("open " + urllib.parse.unquote(open_url))
            return
        for cmd, wait in (("touch down 130 1690", 0), ("touch up 130 1690", 1.0), ("touch down 515 1690", 0), ("touch up 515 1690", 1.2),
                          ("wheel 411 900 -20", 1.0), ("tap-text Play clip", 0)):
            self.s.ws.send(cmd)
            self.pump(wait)

    def lines(self, kind, since=0):
        return [(a, t) for a, t in self.sound[since:] if t.startswith(kind + " ")]

    def close(self):
        try:
            self.s.ws.send("", op=8, raw=b"")
        except OSError:
            pass


def summary(name, lines, seconds):
    """Bytes per second as the tab got them (the message's text) and how far ahead of its time each one came (ms)."""
    if not lines:
        return
    nbytes = sum(len(t) for _, t in lines)
    ahead = sorted(int(t.split(" ")[1]) / 1000 - (a * 1000 + offset_ms) for a, t in lines)
    print("     %s: %d messages, %.1f kbit/s over %.1f s of sound; ahead of their time: min %.0f ms, p10 %.0f, p50 %.0f"
          % (name, len(lines), nbytes * 8 / seconds / 1000, seconds, ahead[0], ahead[len(ahead) // 10], ahead[len(ahead) // 2]))


def sound_seconds(lines, opus):
    if opus:
        return len(lines) * 0.02
    total = 0.0
    for _, t in lines:
        f = t.split(" ")
        total += len(base64.b64decode(f[5])) / (2 * int(f[4])) / int(f[3])
    return total


def pcm_tone(lines):
    """The loudest track's left channel, as (samples, rate)."""
    by = {}
    for _, t in lines:
        f = t.split(" ")
        by.setdefault(f[2], []).append(f)
    track = max(by.values(), key=len)
    ch, rate = int(track[0][4]), int(track[0][3])
    pcm = b"".join(base64.b64decode(f[5]) for f in track)
    return list(struct.unpack("<%dh" % (len(pcm) // 2), pcm[: len(pcm) // 2 * 2]))[0::ch], rate


offset_ms = 0.0

# PCM: a tab that does not ask for Opus gets what it always got.
pcm_tab = Tab("&audio=stream")
s, info = pcm_tab.s, pcm_tab.info
offset_ms = s.offset
sc.check(info.get("audio") == "stream", "the i message says audio: stream (%r)" % info.get("audio"))
pcm_tab.pump(2)
pcm_tab.play()
pcm_tab.pump(15, until=lambda: len(pcm_tab.lines("u")) > 20)
pcm_tab.pump(4)
us = pcm_tab.lines("u")
sc.check(bool(us), "the app's sound arrives as u messages (%d)" % len(us))
sc.check(not pcm_tab.lines("o"), "a tab that did not ask for Opus gets no o messages")
if us:
    f = us[0][1].split(" ")
    sc.check(abs(int(f[1]) / 1e6 - time.time()) < 60 and int(f[3]) >= 8000 and 1 <= int(f[4]) <= 8, "a u message carries epoch microseconds, a rate and channels")
pcm_pitch = pcm_level = None
if us and not open_url:
    samples, rate = pcm_tone(us)
    pcm_pitch, pcm_level, pcm_sinad = tone(samples, rate)
    print("     PCM: %d Hz, the tone at %.1f Hz, %.2f dBFS, SINAD %.1f dB (the app's own decode)" % (rate, pcm_pitch, pcm_level, pcm_sinad))
    summary("PCM", us, sound_seconds(us, False))
s.ws.send("audio stream off")
pcm_tab.pump(1)
n = len(pcm_tab.lines("u"))
pcm_tab.pump(2)
sc.check(len(pcm_tab.lines("u")) - n <= 3, "audio stream off stops them")
s.ws.send("audio stream on")
pcm_tab.pump(1)
s.ws.send("audio mute")
pcm_tab.pump(0.5)
refused = [t for t in s.texts if t.startswith("r refused")]
sc.check(not refused, "audio stream on/off/mute are accepted (no refusal) %s" % refused[:2])
pcm_tab.close()

s2 = Tab("")
s2.pump(6)
sc.check(not s2.sound, "a session that did not ask hears nothing")
s2.s.ws.send("audio stream on")  # asked for later: the sound starts with what plays from then on
s2.play()
s2.pump(15, until=lambda: bool(s2.lines("u")))
sc.check(bool(s2.lines("u")), "audio stream on mid-session starts it")
s2.close()

# Opus: a tab that decodes it (audiocodec=opus) gets packets, where the instance has an encoder.
if opus_mode != "skip":
    tab = Tab("&audio=stream&audiocodec=opus")
    offset_ms = tab.s.offset
    tab.pump(2)
    tab.play()
    tab.pump(15, until=lambda: len(tab.lines("o")) > 20 or len(tab.lines("u")) > 20)
    tab.pump(4)
    os_, us_ = tab.lines("o"), tab.lines("u")
    if opus_mode == "required" or os_:
        sc.check(bool(os_) and not us_, "a tab that asked for Opus gets o messages and no u messages (%d o, %d u)" % (len(os_), len(us_)))
    else:
        print("     no Opus from this server (%d u messages): an instance without an encoder sends PCM" % len(us_))
        sc.check(bool(us_), "a tab that asked for Opus where there is no encoder gets PCM")
    if os_:
        fields = [t.split(" ") for _, t in os_]
        sc.check(all(f[3] == "48000" and f[4] in ("1", "2") for f in fields), "o messages are 48 kHz, one or two channels")
        packets = [(f[2], int(f[1]), int(f[4]), base64.b64decode(f[5])) for f in fields]
        sc.check(all(toc_ok(p, c) for _, _, c, p in packets), "every packet is one 20 ms Opus frame with the stereo flag its line names")
        track = max({p[0] for p in packets}, key=lambda tr: sum(1 for p in packets if p[0] == tr))
        mine = [p for p in packets if p[0] == track]
        steps = [b[1] - a[1] for a, b in zip(mine, mine[1:])]
        joined = sum(1 for d in steps if abs(d - 20000) <= 1)
        sc.check(joined >= len(steps) * 0.9, "packets follow one another 20 ms apart (%d of %d; the rest new streams)" % (joined, len(steps)))
        summary("Opus", os_, sound_seconds(os_, True))
        ch = mine[0][2]
        pcm = decode(ch, [p[3] for p in mine])
        # The tone is measured within the longest run of packets 20 ms apart (a new stream, padded, breaks its phase).
        best, start = (0, 0), 0
        for i in range(1, len(mine) + 1):
            if i == len(mine) or abs(mine[i][1] - mine[i - 1][1] - 20000) > 1:
                best, start = max(best, (i - start, start)), i
        if pcm is None or open_url:
            if not open_url:
                print("     no libopus here (--decode-exec to decode in the image): the TOC and timing checks stand alone")
            if decode_exec and pcm is None:
                sc.check(False, "the packets decode with libopus through --decode-exec")
        else:
            per = len(pcm) // (2 * ch * len(mine))  # samples per channel in a packet (960)
            left = list(struct.unpack("<%dh" % (len(pcm) // 2), pcm))[0::ch][best[1] * per:(best[1] + best[0]) * per]
            pitch, level, sinad = tone(left, 48000)
            print("     Opus decoded: the tone at %.1f Hz, %.2f dBFS, SINAD %.1f dB" % (pitch, level, sinad))
            want = pcm_pitch or 0
            sc.check(want > 0 and abs(pitch - want) < want * 0.01, "the decoded tone is the PCM's pitch within 1%% (%.1f against %.1f Hz)" % (pitch, want))
            if pcm_level is not None:
                sc.check(abs(level - pcm_level) < 1, "its level is the PCM's within 1 dB (%.2f against %.2f dBFS)" % (level, pcm_level))
            sc.check(sinad >= 20, "its SINAD is at least 20 dB (%.1f)" % sinad)
        # The same session switched to PCM and back, as a page whose decoder fails does.
        tab.s.ws.send("audio codec pcm")
        tab.pump(1)
        mark = len(tab.sound)
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("u", mark)) > 10)
        sc.check(len(tab.lines("u", mark)) > 10 and not tab.lines("o", mark + 5), "audio codec pcm turns the session to u messages")
        tab.s.ws.send("audio codec opus")
        tab.pump(1)
        mark = len(tab.sound)
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("o", mark)) > 10)
        sc.check(len(tab.lines("o", mark)) > 10, "audio codec opus turns it back")
    tab.close()
sys.exit(1 if sc.FAILED else 0)
