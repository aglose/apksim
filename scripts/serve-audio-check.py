#!/usr/bin/env python3
"""A serve tab's sound (issue 532; docs/serve.md "Sound"): /ws?audio=stream gets `u` messages (16-bit PCM) while the
app plays, `audio stream off` stops them, the `i` message says `"audio":"stream"`, and a session started without the
option gets none until it sends `audio stream on`. With `audiocodec=opus` (a page whose browser decodes Opus) it gets
`o` messages instead, one Opus packet each: every packet's TOC byte says one 20 ms frame with the stereo flag its line
names, packets follow one another 20 ms apart, there is no `u` message for the track, and the packets, decoded with
libopus, are the same tone as the PCM session's (pitch within 1%, level within 1 dB, SINAD at least 20 dB);
`audio codec pcm` turns the same session to `u` messages and `audio codec opus` back. It prints the bytes per second
of both, and how far ahead of its time each message arrived (the server's clock, synced with `t` messages). No `o`
message reaches the tab once the server has taken `audio codec pcm`. Each Opus packet must reach the tab early enough
for the page to play it (within the page's 120 ms of its time), the end of each sound too (OpusTap ends a stream when
the track stops, pauses or flushes, or has played what it wrote): run with `--link-delay 40` for a link's share of
those 120 ms (before the end was sent on a stop, 2 of 152 packets came late so); and the
packets, decoded one after another, have no silence inside the sound (a stream ended in the middle of it would put its
padding there), except where the track itself wrote late (an underrun, which the page hears for PCM too): proved
independently from a parallel raw-PCM `audiowatch` on the same instance (or, when the instance's control port is not
reachable, gaps over 30 ms).

  scripts/serve-audio-check.py URL APP_ID [--token FILE] [--opus required|optional|skip] [--decode-exec CMD] [--link-delay MS]
  scripts/serve-audio-check.py --self-test
The sound is the test app's Settings > Media > Play clip (a 3 s clip whose sound is a tone, 44.1 kHz stereo AAC, played
by ExoPlayer at full volume); --open URL plays a deep link's instead (apksim://media?sample=aac-lc.m4a is muted: lines
of silence, so only the format is checked).
--opus required: the server must send Opus (the Linux image, a Mac); optional (the default) checks it when it comes.
--decode-exec CMD: decode with the libopus CMD reaches (`docker exec -i NAME`: the image's libopus0, through its
python3) where this machine has none; else this machine's libopus, or the TOC and timing checks alone.
--link-delay MS: talk to the server through a proxy that holds every byte MS ms each way (a link's one-way latency),
so the lateness check counts it.
"""
import base64, importlib.util, json, math, os, queue, re, shlex, socket, struct, subprocess, sys, threading, time, urllib.parse

spec = importlib.util.spec_from_file_location("sc", __file__.replace("serve-audio-check.py", "serve-check.py"))
sc = importlib.util.module_from_spec(spec)
sys.argv, argv = sys.argv[:1], sys.argv[1:]
spec.loader.exec_module(sc)


def opt(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default


url = orig_url = app = token = open_url = decode_exec = None
opus_mode = "optional"
link_delay = 0.0
if "--self-test" not in argv:
    url = orig_url = argv[0]
    app = argv[1]
    token = open(opt("--token")).read().strip() if opt("--token") else None
    open_url = opt("--open")
    opus_mode = opt("--opus", "optional")
    decode_exec = opt("--decode-exec")
    link_delay = float(opt("--link-delay", "0")) / 1000


def delay_proxy(target, delay):
    """A local TCP proxy to [target] (host:port) holding every byte [delay] s each way; its URL."""
    host, port = target.rsplit(":", 1)
    ls = socket.socket()
    ls.bind(("127.0.0.1", 0))
    ls.listen(16)

    def pipe(src, dst):
        q = queue.Queue()

        def writer():
            while True:
                due, data = q.get()
                time.sleep(max(0, due - time.time()))
                try:
                    dst.sendall(data) if data else dst.shutdown(socket.SHUT_WR)
                except OSError:
                    return
                if not data:
                    return

        threading.Thread(target=writer, daemon=True).start()
        while True:
            try:
                data = src.recv(1 << 16)
            except OSError:
                data = b""
            q.put((time.time() + delay, data))
            if not data:
                return

    def accept():
        while True:
            c, _ = ls.accept()
            u = socket.create_connection((host, int(port)))
            for x in (c, u):
                x.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            threading.Thread(target=pipe, args=(c, u), daemon=True).start()
            threading.Thread(target=pipe, args=(u, c), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    return "http://127.0.0.1:%d%s" % (ls.getsockname()[1], sc.parts(url)[1])


if link_delay:
    url = delay_proxy(sc.parts(url)[0], link_delay)
    print("     through a proxy holding every byte %d ms each way: %s" % (link_delay * 1000, url))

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


def crossings(x):
    """Where [x] rises through zero, counted once per swing: the next counts only after the sound has gone a tenth of
    its peak below zero. A sample or two of codec noise beside a crossing is no extra cycle: two of them in half a
    second read 440 Hz as 444, and a sine fitted 4 Hz off for half a second cancels, so an intact tone had a SINAD of
    -51 dB."""
    low, armed, out = -max(map(abs, x), default=0) / 10, False, []
    for i in range(1, len(x)):
        if x[i] < low:
            armed = True
        elif armed and x[i - 1] < 0 <= x[i]:
            out.append(i)
            armed = False
    return out


def tone(samples, rate, hz=None):
    """(pitch from zero crossings, level in dBFS, SINAD in dB) of the loudest half second: a sine fitted at hz (else at
    the pitch, to the Hz)."""
    step, win = rate // 20, rate // 2
    if len(samples) < win:
        return 0, -200, 0
    best = max(range(0, len(samples) - win + 1, step), key=lambda s: sum(v * v for v in samples[s:s + win:8]))
    x = samples[best:best + win]
    z = crossings(x)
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


def lateness(lines):
    """How long after its time each Opus packet reached the tab (ms; the page has 120), all and the ends of streams (a
    packet not followed 20 ms on by the next of its track)."""
    by, late, ends = {}, [], []
    for a, t in lines:
        f = t.split(" ")
        by.setdefault(f[2], []).append((int(f[1]), a * 1000 + offset_ms - int(f[1]) / 1000))
    for pk in by.values():
        for i, (pt, l) in enumerate(pk):
            late.append(l)
            if i + 1 == len(pk) or abs(pk[i + 1][0] - pt - 20000) > 1:
                ends.append(l)
    return late, ends


# Watches raw PCM `u` lines on the instance's control port (`audiowatch`, bypassing OpusTap/Resampler/OpusEncoder/serve)
# and prints only `TRACK PRESENTED_US DUR_US` per chunk, so silence_inside can verify independently whether the AudioTrack
# itself wrote late at a stream break (issue 947). Note: attaching a PCM listener makes AudioTap base64-encode 20 ms
# chunks on the audio write thread during the Opus play (detached before the codec-switch checks). Exits on stdin EOF.
PCM_WATCHER = r'''
import base64, os, socket, sys, threading
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5)
s.sendall(b"audiowatch\n")
r = s.makefile("r", encoding="ascii", errors="replace")
if (r.readline() or "").strip() != "ok audiowatch":
    s.close()
    sys.exit(1)
s.settimeout(None)  # audio may take >5 s to start on a slow runner (tab.play() + ExoPlayer startup)
def watch_eof():
    try:
        sys.stdin.read()
    finally:
        try:
            s.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        os._exit(0)
threading.Thread(target=watch_eof, daemon=True).start()
sys.stdout.write("ready\n")
sys.stdout.flush()
for line in r:
    if not line.startswith("u "):
        continue
    f = line.split(" ")
    if len(f) < 6:
        continue
    rate, ch = int(f[3]), int(f[4])
    nbytes = len(base64.b64decode(f[5]))
    dur_us = (nbytes // (2 * ch)) * 1_000_000 / rate
    sys.stdout.write("%s %s %.1f\n" % (f[2], f[1], dur_us))
    sys.stdout.flush()
'''

# Minimum gap between consecutive PCM chunks of one track that proves a real underrun (above 1 ms currentTimeMillis()
# quantization on VirtualOut).
PCM_GAP_US = 3000
# Maximum offset between a PCM track gap and the corresponding Opus stream break: next_start equals the next chunk's
# presented time (inBase = c.presented, lookahead 6.5 ms) to within a few ms; sound_end has resampler/edge slack.
START_MATCH_US = 10000
END_MATCH_US = 15000
GAP_MATCH_US = 15000
# The Opus stream's own rule (OpusTap.JOIN_US): it keeps its timeline while a write is at most this late.
JOIN_US = 30000


def _parse_u_chunk(line):
    """Parses one `u PRESENTED_US TRACK RATE CHANNELS BASE64` line into (track, presented_us, dur_us), or None."""
    if not line.startswith("u "):
        return None
    f = line.split(" ")
    if len(f) < 6:
        return None
    rate, ch = int(f[3]), int(f[4])
    nbytes = len(base64.b64decode(f[5]))
    return f[2], int(f[1]), (nbytes // (2 * ch)) * 1_000_000 / rate


class PcmWatch:
    """Parallel raw-PCM `audiowatch` on the same instance, recording (presented_us, dur_us) per track."""

    def __init__(self, port, via_exec=None, connect_timeout=5):
        self.by_track = {}
        self._proc = None
        self._sock = None
        self._thread = None
        if via_exec:
            self._proc = subprocess.Popen(
                shlex.split(via_exec) + ["python3", "-c", PCM_WATCHER, str(port)],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
            )
            ready = self._proc.stdout.readline().strip()
            if ready != "ready":
                self.stop()
                raise RuntimeError("pcm watcher did not become ready")
            self._thread = threading.Thread(target=self._read_lines, args=(self._proc.stdout,), daemon=True)
            self._thread.start()
        else:
            s = socket.create_connection(("127.0.0.1", int(port)), timeout=connect_timeout)
            try:
                s.sendall(b"audiowatch\n")
                r = s.makefile("r", encoding="ascii", errors="replace")
                if (r.readline() or "").strip() != "ok audiowatch":
                    raise RuntimeError("audiowatch refused")
                s.settimeout(None)  # audio may take >5 s to start on a slow runner
            except Exception:
                s.close()
                raise
            self._sock = s
            self._thread = threading.Thread(target=self._read_sock, args=(r,), daemon=True)
            self._thread.start()

    def _read_lines(self, stream):
        for line in stream:
            p = line.split()
            if len(p) == 3:
                self.by_track.setdefault(p[0], []).append((int(p[1]), float(p[2])))

    def _read_sock(self, r):
        try:
            for line in r:
                parsed = _parse_u_chunk(line)
                if parsed is not None:
                    tr, presented, dur_us = parsed
                    self.by_track.setdefault(tr, []).append((presented, dur_us))
        except OSError:
            pass

    def stop(self):
        if self._proc is not None:
            try:
                if self._proc.stdin:
                    self._proc.stdin.close()
            except OSError:
                pass
            try:
                self._proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self._proc.kill()
                self._proc.wait()
            self._proc = None
        if self._sock is not None:
            try:
                self._sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None
        if self._thread is not None:
            self._thread.join(timeout=2)
            self._thread = None


def start_pcm_watch(sid):
    """Attaches a raw-PCM `audiowatch` to this session's instance when reachable; else None (printing why)."""
    if not sid:
        print("     pcm side-channel skipped (no session id in i message); falling back to >30 ms gap rule")
        return None
    if not decode_exec:
        host = urllib.parse.urlparse(orig_url).hostname
        if host not in ("127.0.0.1", "localhost", "::1"):
            print("     pcm side-channel skipped (non-loopback serve %s without --decode-exec); falling back to >30 ms gap rule" % host)
            return None
    port = None
    end = time.time() + 5
    while time.time() < end:
        st, body = sc.http(url, f"/api/sessions/{sid}/log", token)
        if st == 200:
            m = re.search(r"\[apksim\] control port (\d+)", body.decode("utf-8", "replace"))
            if m:
                port = int(m.group(1))
                break
        time.sleep(0.1)
    if not port:
        print("     pcm side-channel unavailable (no control port in session log within 5 s); falling back to >30 ms gap rule")
        return None
    try:
        return PcmWatch(port, decode_exec)
    except Exception as e:
        print("     pcm side-channel unavailable (%s); falling back to >30 ms gap rule" % e)
        return None


def pcm_track_gaps(chunks):
    """Gaps where the AudioTrack itself wrote late: [(prev_end_us, next_start_us, gap_us), ...]."""
    gaps = []
    for (p0, d0), (p1, _) in zip(chunks, chunks[1:]):
        end0 = p0 + d0
        gap = p1 - end0
        if gap > PCM_GAP_US:
            gaps.append((end0, p1, gap))
    return gaps


def stream_lag(chunks, start_us, end_us):
    """How far behind the track's times an Opus stream that began at start_us is when the track's sound stops at end_us.
    `OpusTap` joins writes up to 30 ms late without moving the stream's times, so its last sound is named that much
    earlier than the track played it: each short underrun since the stream's start adds to the gap at its end."""
    first = min(range(len(chunks)), key=lambda i: abs(chunks[i][0] - start_us), default=None)
    if first is None or abs(chunks[first][0] - start_us) > START_MATCH_US:
        return 0.0
    expected = chunks[first][0]
    for presented, dur in chunks[first:]:
        if presented >= end_us:
            break
        if abs(presented - expected) > JOIN_US:
            expected = presented  # the stream's times are set again from this write's
        expected += dur
    lag = end_us - expected
    return lag if abs(lag) <= JOIN_US else 0.0


def silence_inside(mine, pcm, ch, pcm_gaps=None, pcm_chunks=()):
    """5 ms windows under -50 dBFS between the first and last above -40 dBFS in the packets decoded one after another
    (a stream ended in the middle of the sound leaves its padding there; a jump in the times does not), and the sound's
    seconds, and the windows excused: those after a stream's last sound when an independent raw-PCM `audiowatch` on the
    same track shows the track itself wrote late at that boundary (issue 947; or, when no PCM watcher is attached, gaps
    over 30 ms), with the stream's own lag there taken out (`stream_lag`, from the watcher's chunks). Silence inside a
    continuous stream is never excused."""
    left = list(struct.unpack("<%dh" % (len(pcm) // 2), pcm))[0::ch]
    w, per = 240, len(left) // len(mine)
    rms = [math.sqrt(sum(v * v for v in left[i:i + w]) / w) / 32768 for i in range(0, len(left) - w + 1, w)]
    loud = [i for i, r in enumerate(rms) if r > 10 ** (-40 / 20)]
    if not loud or not per:
        return 0, 0, 0
    excused, breaks, used_gaps, audible = set(), [], set(), set(loud)
    stream_start = mine[0][1] + 6500
    for i in range(len(mine) - 1):
        if abs(mine[i + 1][1] - mine[i][1] - 20000) <= 1:
            continue
        next_start = mine[i + 1][1] + 6500
        end = (i + 1) * per // w  # the first window of the next stream
        last = max((k for k in loud if k < end), default=None)
        if last is None:
            stream_start = next_start
            continue
        # Sample-accurate end of the stream's last sound (not the end of its 5 ms window, which overestimates by up to
        # 5 ms and can drop a 31-35 ms underrun below the 30 ms threshold).
        amp = 32768 * 10 ** (-40 / 20)
        j = max((s for s in range(last * w, (last + 1) * w) if abs(left[s]) > amp), default=last * w)
        sound_end = mine[j // per][1] + (j % per + 1) * 1000 / 48
        gap = next_start - sound_end
        if pcm_gaps is not None:
            matched = None
            best_err = None
            for idx, (g_end, g_start, g_us) in enumerate(pcm_gaps):
                if idx in used_gaps:
                    continue
                lag = stream_lag(pcm_chunks, stream_start, g_end)
                d_start = abs(g_start - next_start)
                d_end = abs(g_end - lag - sound_end)
                if d_start <= START_MATCH_US and d_end <= END_MATCH_US and abs(gap - lag - g_us) <= GAP_MATCH_US:
                    err = d_start + d_end
                    if best_err is None or err < best_err:
                        best_err = err
                        matched = (idx, g_us, lag)
            excuse = matched is not None
            if matched is not None:
                used_gaps.add(matched[0])
            if excuse:
                why = ", excused (PCM track gap %.1f ms, the stream %.1f ms behind it)" % (matched[1] / 1000, matched[2] / 1000)
            elif pcm_gaps:
                g_end, g_start, g_us = min(pcm_gaps, key=lambda g: abs(g[1] - next_start))
                why = " (no matching PCM track gap: the nearest%s is %.1f ms long, starting %+.1f ms and ending %+.1f ms from this one's times (+ is later), the stream %.1f ms behind it)" % (
                    ", an earlier break's," if pcm_gaps.index((g_end, g_start, g_us)) in used_gaps else "",
                    g_us / 1000, (g_end - sound_end) / 1000, (g_start - next_start) / 1000, stream_lag(pcm_chunks, stream_start, g_end) / 1000)
            else:
                why = " (no matching PCM track gap: the track had none)"
        else:
            excuse = gap > 30000
            why = ", excused" if excuse else ""
        breaks.append("     break after packet %d: the next stream starts at %.3f s, %.1f ms after the last packet's time and %.1f ms after the last sound (%.3f s)%s; dB from %.3f s: %s" % (
            i, (end - loud[0]) * w / 48000, (mine[i + 1][1] - mine[i][1]) / 1000, gap / 1000, (last - loud[0]) * w / 48000, why,
            (max(end - 6, 0) - loud[0]) * w / 48000, " ".join("%.0f" % (20 * math.log10(r + 1e-9)) for r in rms[max(end - 6, 0):end + 4])))
        # The next stream's sound starts a lookahead (6.5 ms, 1.3 windows) after its first packet's time: the decoder
        # gives the encoder's held samples first, so both window `end` (0-5 ms) and `end + 1` (5-10 ms) can be quiet.
        if excuse:
            excused.update(range(last + 1, end + 2))
        # Sound right through the joint: no stream ended here, `OpusTap` set the playing one's times again (a write over
        # 30 ms late, all its short underruns so far counted). Its lag is then still told from where it began: from here,
        # the underrun that moved the times would count a second time.
        if not {end - 1, end, end + 1} <= audible:
            stream_start = next_start
    quiet = [i for i in range(loud[0], loud[-1] + 1) if rms[i] < 10 ** (-50 / 20)]
    counted = [i for i in quiet if i not in excused]
    if counted:
        print("     silent windows at (s): " + " ".join("%.3f" % ((i - loud[0]) * w / 48000) for i in counted))
    # Each place a stream ended, on a failure: a silent window beside none of them was inside a stream (the encoder's or
    # the server's), one beside a break without a matching track underrun was not the track's own underrun.
    if breaks and (counted or os.environ.get("SAC_DEBUG")):
        print("\n".join(breaks))
    return len(counted), (loud[-1] - loud[0] + 1) * w / 48000, len(quiet) - len(counted)


def self_test():
    """Unit checks for silence_inside and pcm_track_gaps (no server or Docker): proves short real underruns are excused
    only with a matching PCM track gap, and silence inside a stream or unbacked encoder/server breaks still fail."""
    rate, per = 48000, 960
    amp = 32768 * 10 ** (-24 / 20) * math.sqrt(2)

    def sine(n, start_i=0):
        return [round(amp * math.sin(2 * math.pi * 440.0 * (start_i + i) / rate)) for i in range(n)]

    def pack(samples):
        return struct.pack("<%dh" % len(samples), *samples)

    # 0. The tone's measure: noise at a zero crossing is no extra cycle; a wrong pitch, a break in the phase and a hole
    #    in the sound still fail the 1% and the 20 dB asked of it (with any counter: they guard the limits), and two
    #    cycles at a fifth of the level are still two cycles.
    good = sine(rate)
    flipped = good[:]
    for k in range(3, 440, 10):  # a sample just after a rising crossing, pushed back below zero
        z = next(i for i in range(k * rate // 440, rate) if good[i - 1] < 0 <= good[i])
        flipped[z + 1] = -60
    dip = [round(v * 0.2) if 12000 <= i < 12000 + 2 * rate // 440 else v for i, v in enumerate(good[:rate // 2])]
    for name, x, intact in (("a clean tone", good, True), ("a tone with samples flipped beside its zero crossings", flipped, True),
                            ("a tone with two quiet cycles", dip, True),
                            ("a tone 2% sharp", [round(amp * math.sin(2 * math.pi * 448.8 * i / rate)) for i in range(rate)], False),
                            ("a tone whose phase breaks every 0.2 s", [v for j in range(5) for v in sine(rate // 5, 37 * j)], False),
                            ("a tone with 15 ms missing every 0.2 s", [0 if i % 9600 < 720 else v for i, v in enumerate(good)], False)):
        pitch, _, sinad = tone(x, rate)
        sc.check((abs(pitch - 440) < 4.4 and sinad >= 20) == intact, "self-test: %s %s (%.1f Hz, SINAD %.1f dB)" % (name, "passes" if intact else "fails", pitch, sinad))

    t0 = 1_700_000_000_000_000

    # 1. Clean continuous 50-packet (1.0 s) stream: no breaks, no silence.
    mine = [("1", t0 + i * 20000, 1, b"") for i in range(50)]
    pcm = pack(sine(50 * per))
    counted, _, exc = silence_inside(mine, pcm, 1, pcm_gaps=[])
    sc.check(counted == 0 and exc == 0, "self-test: clean continuous stream has no silent windows (%d, %d)" % (counted, exc))

    # 2. Silence made inside a continuous stream (15 ms of zeros at packet 25, no stream break): must FAIL even if
    #    pcm_gaps has an unrelated gap elsewhere.
    s_mid = sine(50 * per)
    for k in range(25 * per, 25 * per + 720):
        s_mid[k] = 0
    counted, _, _ = silence_inside(mine, pack(s_mid), 1, pcm_gaps=[(t0 + 200000, t0 + 230000, 30000)])
    sc.check(counted >= 2, "self-test: silence inside a continuous stream fails (%d silent windows)" % counted)

    # Helper: stream 1 = 25 packets (packet 24 ends with 7 ms trailing silence), stream 2 = 25 packets starting
    # `step_us` after packet 24's timestamp (with 6.5 ms Opus lookahead silence at the start of packet 25).
    def with_break(step_us):
        m = [("1", t0 + i * 20000, 1, b"") for i in range(25)]
        t_next = m[-1][1] + step_us
        m += [("1", t_next + i * 20000, 1, b"") for i in range(25)]
        s1 = sine(25 * per)
        for k in range(24 * per + 624, 25 * per):  # last 7 ms of packet 24 padded with silence
            s1[k] = 0
        s2 = sine(25 * per)
        for k in range(312):  # 6.5 ms Opus lookahead at start of stream 2
            s2[k] = 0
        return m, pack(s1 + s2), t0 + 24 * 20000 + 13000, t_next + 6500

    # 3. Issue #947 shape: short break (25.7 ms packet step, ~19.2 ms after last sound) WITH a matching PCM track gap.
    m_short, p_short, g_end, g_start = with_break(25700)
    pcm_chunks = [(t0 + i * 20000, 20000.0) for i in range(24)] + [(t0 + 24 * 20000, 13000.0), (g_start, 20000.0)]
    gaps = pcm_track_gaps(pcm_chunks)
    sc.check(len(gaps) == 1 and abs(gaps[0][2] - (g_start - g_end)) < 100, "self-test: pcm_track_gaps detects the short underrun (%s)" % (gaps,))
    counted, _, exc = silence_inside(m_short, p_short, 1, pcm_gaps=gaps)
    sc.check(counted == 0 and exc >= 2, "self-test: short underrun backed by PCM track gap is excused (counted=%d, excused=%d)" % (counted, exc))

    # 4. Same short break WITHOUT a matching PCM track gap (gap made by encoder/server): must FAIL.
    counted, _, _ = silence_inside(m_short, p_short, 1, pcm_gaps=[])
    sc.check(counted >= 2, "self-test: short break without PCM track gap fails (%d silent windows)" % counted)

    # 5. Long break (77 ms packet step) WITHOUT a matching PCM track gap (server/encoder stall): must FAIL.
    m_long, p_long, lg_end, lg_start = with_break(77000)
    counted, _, _ = silence_inside(m_long, p_long, 1, pcm_gaps=[])
    sc.check(counted >= 2, "self-test: long break without PCM track gap fails (%d silent windows)" % counted)

    # 6. Long break WITH a matching PCM track gap: excused.
    counted, _, exc = silence_inside(m_long, p_long, 1, pcm_gaps=[(lg_end, lg_start, lg_start - lg_end)])
    sc.check(counted == 0 and exc >= 2, "self-test: long underrun backed by PCM track gap is excused (counted=%d, excused=%d)" % (counted, exc))

    # 7. One PCM track gap cannot excuse two separate breaks.
    m2 = [("1", t0 + i * 20000, 1, b"") for i in range(10)]
    t_b1 = m2[-1][1] + 25700
    m2 += [("1", t_b1, 1, b"")]
    t_b2 = t_b1 + 25700
    m2 += [("1", t_b2 + i * 20000, 1, b"") for i in range(10)]
    s_a, s_b, s_c = sine(10 * per), sine(per), sine(10 * per)
    for k in range(9 * per + 624, 10 * per): s_a[k] = 0
    for k in range(312): s_b[k] = 0
    for k in range(624, per): s_b[k] = 0
    for k in range(312): s_c[k] = 0
    counted, _, _ = silence_inside(m2, pack(s_a + s_b + s_c), 1, pcm_gaps=[(t0 + 9 * 20000 + 13000, t_b1 + 6500, t_b1 + 6500 - (t0 + 9 * 20000 + 13000))])
    sc.check(counted >= 2, "self-test: one PCM track gap excuses only its own break (%d silent windows left)" % counted)

    # 8. Fallback (pcm_gaps=None): >30 ms excused, <=30 ms fails (preserves original rule when control port is unreachable).
    c_long, _, _ = silence_inside(m_long, p_long, 1, pcm_gaps=None)
    c_short, _, _ = silence_inside(m_short, p_short, 1, pcm_gaps=None)
    sc.check(c_long == 0 and c_short >= 2, "self-test: fallback rule without PCM watcher excuses >30 ms (%d) and fails <=30 ms (%d)" % (c_long, c_short))

    # 9. Normal 1-2 ms clock jitter in PCM chunks is not treated as an underrun.
    jitter = [(t0 + i * 20000 + (i % 2) * 1500, 20000.0) for i in range(10)]
    sc.check(pcm_track_gaps(jitter) == [], "self-test: 1.5 ms PCM clock jitter is not treated as an underrun (%s)" % (pcm_track_gaps(jitter),))

    # 10. Tight tolerance: a 3.5 ms PCM jitter gap cannot excuse an unrelated 25 ms encoder/server break.
    m_25, p_25, b25_end, b25_start = with_break(32000)  # ~25.5 ms gap after sound_end
    counted, _, _ = silence_inside(m_25, p_25, 1, pcm_gaps=[(b25_end, b25_end + 3500, 3500.0)])
    sc.check(counted >= 2, "self-test: 3.5 ms PCM gap cannot excuse a 25.5 ms break (%d silent windows)" % counted)

    # 11. Best-fit matching: when two PCM gaps lie within the window, the closer one is consumed so the second break
    #     still matches its own gap.
    counted, _, exc = silence_inside(
        m_short, p_short, 1,
        pcm_gaps=[(g_end - 8000, g_start - 8000, g_start - g_end), (g_end, g_start, g_start - g_end)],
    )
    sc.check(counted == 0 and exc >= 2, "self-test: best-fit matching excuses break with closest PCM gap (%d, %d)" % (counted, exc))

    # 12. Short underruns inside the stream, which OpusTap joins without moving the stream's times (two of 11 ms here),
    #     leave its last sound 22 ms earlier than the track's: the break is the track's underrun all the same.
    def lagging(real_gap_us):
        chunks, at = [], t0 + 6500
        for i in range(24):
            at += 11000 if i in (8, 16) else 0
            chunks.append((at, 20000.0))
            at += 20000
        chunks.append((at, 6500.0))  # the sound ends 13 ms into packet 24, its first 6.5 ms the encoder's lookahead
        return chunks, at + 6500 + real_gap_us

    m_lag, p_lag, l_end, l_start = with_break(83000)
    chunks, start = lagging(l_start - l_end - 22000)
    sc.check(abs(start - l_start) < 1, "self-test: the lagging track's next write is the next stream's start (%.1f ms)" % ((start - l_start) / 1000))
    chunks.append((l_start, 20000.0))
    gaps = pcm_track_gaps(chunks)
    counted, _, exc = silence_inside(m_lag, p_lag, 1, pcm_gaps=gaps, pcm_chunks=chunks)
    sc.check(len(gaps) == 3 and counted == 0 and exc >= 2, "self-test: an underrun after joined short ones is excused (%d gaps, counted=%d, excused=%d)" % (len(gaps), counted, exc))

    # 13. The same joined underruns, and a break 22 ms longer than they and the track's own gap explain (the encoder's or
    #     the server's): the lag excuses no more than itself.
    chunks, _ = lagging(0)
    chunks[-1] = (chunks[-1][0], 28500.0)
    chunks.append((l_start, 20000.0))
    counted, _, _ = silence_inside(m_lag, p_lag, 1, pcm_gaps=pcm_track_gaps(chunks), pcm_chunks=chunks)
    sc.check(counted >= 2, "self-test: a break 22 ms longer than the track's gap and the lag explain fails (%d silent windows)" % counted)

    # 14. stream_lag: a write over 30 ms late sets the stream's times again (only what is late after it counts), an early
    #     one is joined too, and with no chunk at the stream's start there is no lag to take out.
    late = [(t0, 20000.0), (t0 + 30000, 20000.0), (t0 + 90000, 20000.0), (t0 + 115000, 20000.0)]
    lags = (stream_lag(late, t0, t0 + 50000), stream_lag(late, t0, t0 + 135000),
            stream_lag([(t0, 20000.0), (t0 + 15000, 20000.0)], t0, t0 + 35000), stream_lag(late, t0 - 20000, t0 + 50000))
    sc.check(lags == (10000, 5000, -5000, 0), "self-test: stream_lag after joined, late and early writes and with no start (%s)" % (lags,))

    # 15. A 7.5 ms and a 25.4 ms underrun together pass the 30 ms `OpusTap` joins: it sets the playing stream's times
    #     again, in the middle of a packet, and the sound goes on. The track's own 134 ms underrun later in that stream is
    #     excused (CI, with these times: its lag came out as the 25.4 ms once more); 22 ms more than the track's are not.
    def tapped(chunks):  # OpusTap's packets for one stream of chunks, and its decoded sound
        out, base, fed, sent = [], None, 0, 0
        for at, dur in chunks:
            if base is None or abs(at - base - fed) > JOIN_US:
                base = at - fed
            fed += dur
            while sent + 20000 <= fed:
                out.append(("1", round(base + sent - 6500), 1, b""))
                sent += 20000
        while sent < fed + 6500:  # the partial frame, and one more while the lookahead holds sound
            out.append(("1", round(base + sent - 6500), 1, b""))
            sent += 20000
        sound = [0] * 312 + sine(round(fed * 48 / 1000))
        return out, sound + [0] * (len(out) * per - len(sound))

    def writes(at, n, late):  # n decoded buffers of 23.2 ms, written in two parts, those in [late] so many us late
        out = []
        for i in range(n):
            at += late.get(i, 0)
            out += [(at, 20000.0), (at + 20000, 3220.0)]
            at += 23220
        return out, at

    one, end_at = writes(t0, 70, {10: 7500, 37: 25400})  # 37: 19.1 ms into a packet, as there
    for extra, name in ((0, "excused"), (22000, "not excused when 22 ms longer than the track's")):
        two, _ = writes(end_at + 134100, 20, {})
        a, b = tapped(one), tapped([(at + extra, dur) for at, dur in two])
        jumps = sum(abs(y[1] - x[1] - 20000) > 1 for x, y in zip(a[0], a[0][1:]))
        counted, _, exc = silence_inside(a[0] + b[0], pack(a[1] + b[1]), 1, pcm_gaps=pcm_track_gaps(one + two), pcm_chunks=one + two)
        sc.check(jumps == 1 and (counted == 0 and exc >= 2 if not extra else counted >= 2),
                 "self-test: an underrun after the stream's times were set again is %s (counted=%d, excused=%d)" % (name, counted, exc))

    # 16. Embedded PCM_WATCHER compiles cleanly and both PcmWatch paths (direct socket + subprocess) survive a quiet
    #     start past connect_timeout (verifying s.settimeout(None) after handshake) and parse `u` lines cleanly.
    compile(PCM_WATCHER, "<PCM_WATCHER>", "exec")
    b64_20ms = base64.b64encode(b"\x00" * (960 * 2 * 2)).decode("ascii")

    def run_fake_watch(via_exec, quiet_s, timeout_s):
        ls = socket.socket()
        ls.bind(("127.0.0.1", 0))
        ls.listen(2)
        p_fake = ls.getsockname()[1]

        def serve_one():
            c, _ = ls.accept()
            try:
                req = c.makefile("r", encoding="ascii").readline().strip()
                if req == "audiowatch":
                    c.sendall(b"ok audiowatch\n")
                    time.sleep(quiet_s)
                    c.sendall(f"u {t0} 7 48000 2 {b64_20ms}\n".encode("ascii"))
                    c.sendall(f"u {t0 + 40000} 7 48000 2 {b64_20ms}\n".encode("ascii"))
                    time.sleep(0.5)
            except OSError:
                pass
            finally:
                c.close()
                ls.close()

        th = threading.Thread(target=serve_one, daemon=True)
        th.start()
        w_obj = PcmWatch(p_fake, via_exec=via_exec, connect_timeout=timeout_s)
        try:
            end_w = time.time() + 3
            while time.time() < end_w and len(w_obj.by_track.get("7", [])) < 2:
                time.sleep(0.02)
            chunks = list(w_obj.by_track.get("7", []))
        finally:
            w_obj.stop()
            th.join(timeout=2)
        return chunks

    # Direct socket: quiet_s=0.35 > connect_timeout=0.15 proves settimeout(None) took effect after handshake.
    direct_chunks = run_fake_watch(None, quiet_s=0.35, timeout_s=0.15)
    sc.check(len(direct_chunks) == 2 and pcm_track_gaps(direct_chunks) == [(t0 + 20000.0, t0 + 40000, 20000.0)],
             "self-test: direct PcmWatch survives quiet start past connect_timeout and records gaps (%s)" % (direct_chunks,))
    # Subprocess (PCM_WATCHER): exercises exact --decode-exec code path and clean EOF teardown.
    sub_chunks = run_fake_watch("env", quiet_s=0.05, timeout_s=5)
    sc.check(len(sub_chunks) == 2 and pcm_track_gaps(sub_chunks) == [(t0 + 20000.0, t0 + 40000, 20000.0)],
             "self-test: subprocess PCM_WATCHER records gaps and exits cleanly on EOF (%s)" % (sub_chunks,))


if "--self-test" in argv:
    self_test()
    sys.exit(1 if sc.FAILED else 0)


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
    pcm_watch = start_pcm_watch(tab.info.get("id")) if not open_url else None
    try:
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("o")) > 20 or len(tab.lines("u")) > 20)
        tab.pump(4)
    finally:
        if pcm_watch is not None:
            pcm_watch.stop()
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
        late, ends = lateness(os_)
        print("     Opus: after its time at the tab (ms): max %.0f; ends of streams (%d): %s" % (max(late), len(ends), " ".join("%.0f" % e for e in sorted(ends)[-8:])))
        n_late = sum(1 for x in late if x > 120)
        sc.check(n_late == 0, "%sno packet reaches the tab after the page's 120 ms (%d of %d; the end of each sound at most %.0f ms after its time)"
                 % ("with %d ms each way, " % (link_delay * 1000) if link_delay else "", n_late, len(late), max(ends)))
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
            if not open_url:
                pcm_chunks = pcm_watch.by_track.get(track, []) if pcm_watch is not None else []
                if pcm_chunks:
                    pcm_gaps = pcm_track_gaps(pcm_chunks)
                else:
                    pcm_gaps = None
                    if pcm_watch is not None:
                        print("     pcm side-channel saw no chunks for track %s (tracks seen: %s); falling back to >30 ms gap rule"
                              % (track, sorted(pcm_watch.by_track)))
                    if decode_exec:
                        sc.check(False, "pcm side-channel observed track %s through --decode-exec" % track)
                # What ended each stream, for a break the track does not explain: OpusTap sends the end at once when the
                # track pauses, stops or is flushed (ahead of its time while sound is buffered), and 40-60 ms after it
                # when no write came (END_US past the last sample).
                arrived = [x for x, line in os_ if line.split(" ")[2] == track]
                print("     Opus: the last packet before each break, after its time at the tab (packet: ms): " + (" ".join(
                    "%d: %.0f" % (i, arrived[i] * 1000 + offset_ms - mine[i][1] / 1000) for i, d in enumerate(steps) if abs(d - 20000) > 1) or "none"))
                gaps, secs, underruns = silence_inside(mine, pcm, ch, pcm_gaps=pcm_gaps, pcm_chunks=pcm_chunks)
                sc.check(gaps == 0, "no silence inside the sound (%d windows of 5 ms in %.2f s; %d streams; %d windows at the track's own underruns)"
                         % (gaps, secs, len(mine) - joined, underruns))
        # The same session switched to PCM and back, as a page whose decoder fails does.
        tab.s.ws.send("audio codec pcm")
        tab.pump(1)
        mark = len(tab.sound)
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("u", mark)) > 10)
        sc.check(len(tab.lines("u", mark)) > 10, "audio codec pcm turns the session to u messages")
        sc.check(not tab.lines("o", mark), "and no o message reaches it after (%d)" % len(tab.lines("o", mark)))
        tab.s.ws.send("audio codec opus")
        tab.pump(1)
        mark = len(tab.sound)
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("o", mark)) > 10)
        sc.check(len(tab.lines("o", mark)) > 10, "audio codec opus turns it back")
        # Switched to PCM while the sound plays, again and again: once the server has answered a `t` sent after
        # `audio codec pcm` (it handles the tab's messages in order), no `o` message may come, not even one the
        # instance had encoded before it read the switch.
        tab.pump(4)
        tab.play()
        tab.pump(15, until=lambda: len(tab.lines("o", mark)) > 20)
        leaks = rounds = 0
        for i in range(12):
            fence = "t %.3f" % (time.time() * 1000)
            tab.s.ws.send("audio codec pcm")
            tab.s.ws.send(fence)
            if not tab.pump(2, until=lambda: any(t.startswith(fence + " ") for t in tab.s.texts)):
                continue
            m = len(tab.sound)
            tab.pump(0.08)
            leaks += len(tab.lines("o", m))
            rounds += 1
            tab.s.ws.send("audio codec opus")
            tab.pump(0.08)
        sc.check(rounds >= 10 and leaks == 0, "switched to PCM %d times mid-sound, no o message after the server took it (%d)" % (rounds, leaks))
    tab.close()
sys.exit(1 if sc.FAILED else 0)
