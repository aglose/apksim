#!/usr/bin/env python3
"""Checks a running `apksim serve` end to end, as a browser tab uses it (docs/serve.md), with only the standard library.

    scripts/serve-check.py URL [--token FILE] [--app ID] [--upload APK] [--device phone] [--max-upload-mb N]
                           [--allow-origin ORIGIN] [--add-url URL [--add-options JSON]]

URL is the server (http://localhost:8080). It checks that the token is required (when given), that a cross-origin
WebSocket and a command outside the allowed set are refused, an upload over the size limit (when given) is refused,
then starts a session with --app (or the first listed app, or --upload's APK), waits for the first frame, taps the
test app's FAB, drags, scrolls, types and switches tabs, and checks that new frames follow each. It prints the time to
the first frame, fps while dragging, frame and input latency (this machine's clock against the instance's: the
same machine, or a container's clock) and the session's memory. Exits 1 on any failure.

It also checks that /api/health answers without the token, that an upload sent chunked is stored, and that a URL add
with a launch option outside the allowed set is refused. With --allow-origin (the server's own), that origin may open a
WebSocket and frame the page, and an embedded page's token link is served rather than redirected. With --add-url, the
session runs that APK, added with POST /api/apps (and --add-options, a JSON list of launch options), once it has
downloaded. --ack-delay MS holds every ack and pong that long, a link with delay; with --window-only only a drag on that
link is checked: the window covers it (up to --in-flight, the server's cap) and video never drops to a keyframe.
"""
import http.client as httpc
import argparse
import base64
import hashlib
import io
import json
import math
import os
import re
import socket
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

FAILED = []
ACK_DELAY_MS = 0


def parts(url):
    """(host:port, path prefix, origin) of a server URL, which may have a path (a proxy's prefix, --base-path)."""
    u = urllib.parse.urlsplit(url)
    if u.scheme.lower() != "http":
        # Its WebSocket and raw requests are plain sockets: an https URL would send the token unencrypted.
        sys.exit(f"serve-check.py speaks plain HTTP only (no TLS): use an http:// URL, not {url}")
    # Origin as a browser sends it: lower case, no default port.
    scheme, host = u.scheme.lower(), u.netloc.lower()
    if (scheme, u.port) in (("http", 80), ("https", 443)):
        host = host.rsplit(":", 1)[0]
    netloc = u.netloc if u.port else u.netloc + (":443" if scheme == "https" else ":80")
    return netloc, u.path.rstrip("/"), f"{scheme}://{host}"


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        FAILED.append(what)


class WS:
    def __init__(self, url, path, headers):
        hostport, prefix, _ = parts(url)
        host, port = hostport.rsplit(":", 1)
        path = prefix + path
        self.s = socket.create_connection((host, int(port)), timeout=30)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        key = base64.b64encode(os.urandom(16)).decode()
        authority = parts(url)[2].split("//", 1)[1]  # Host as a browser sends it: no default port
        req = f"GET {path} HTTP/1.1\r\nHost: {authority}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" \
              f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n"
        for k, v in headers.items():
            req += f"{k}: {v}\r\n"
        self.s.sendall((req + "\r\n").encode())
        head = b""
        while b"\r\n\r\n" not in head:
            b = self.s.recv(1)
            if not b:
                break
            head += b
        self.status = int(head.split(b" ", 2)[1]) if head else 0
        self.buf = b""

    def _read(self, n):
        while len(self.buf) < n:
            b = self.s.recv(1 << 16)
            if not b:
                raise EOFError
            self.buf += b
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self, timeout):
        """(opcode, payload), or None on timeout."""
        self.s.settimeout(timeout)
        try:
            b0, b1 = self._read(2)
        except socket.timeout:
            return None
        self.s.settimeout(30)
        n = b1 & 0x7f
        if n == 126:
            n = struct.unpack(">H", self._read(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self._read(8))[0]
        return b0 & 0x0f, self._read(n)

    def send(self, text, op=1, raw=None):
        data = raw if raw is not None else text.encode()
        mask = os.urandom(4)
        head = bytes([0x80 | op])
        head += (bytes([0x80 | len(data)]) if len(data) < 126 else bytes([0x80 | 126]) + struct.pack(">H", len(data))
                 if len(data) < 65536 else bytes([0x80 | 127]) + struct.pack(">Q", len(data)))
        self.s.sendall(head + mask + bytes(c ^ mask[i & 3] for i, c in enumerate(data)))


def http(url, path, token=None, data=None, headers=None):
    h = dict(headers or {})
    if token:
        h["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url + path, data=data, headers=h, method="POST" if data is not None else "GET")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


class Session:
    def __init__(self, url, token, app, device, codec=None, path=None, still=False):
        hdr = {"Origin": parts(url)[2]}
        if token:
            hdr["Cookie"] = "apksim_token=" + token
        self.ws = WS(url, path or f"/ws?app={app}" + (f"&device={device}" if device else "") + (f"&codec={codec}" if codec else "")
                     + ("&still=1" if still else ""), hdr)
        # (arrived, present_ms in this machine's time, encode_ms, size, w, h, payload digest, H.264 keyframe, payload,
        # H.264 flag: 0 delta, 1 keyframe, 2 still frame (a PNG, only to a tab that asked with still=1); None for JPEG)
        self.frames = []
        self.stills = []  # the still frames, (index in frames, PNG)
        self.codec = "jpeg"  # what the server answered ("c h264" or "c jpeg"), when asked
        self.acking = True
        self.offset, self.best_rtt = 0.0, float("inf")  # the server's clock minus this one's
        self.texts = []
        self.stats = {}
        self.ack_delay = ACK_DELAY_MS / 1000
        self.acks = []  # when each delayed ack is due

    def pump(self, seconds, until=None):
        """Reads messages for this long (or until until() is true), acknowledging each frame as a tab does."""
        end = time.time() + seconds
        while time.time() < end:
            while self.acks and self.acks[0][0] <= time.time():
                kind, raw = self.acks.pop(0)[1:]
                if kind == "ack":
                    self.ws.send("ack")
                else:
                    self.ws.send("", op=0xA, raw=raw)
            m = self.ws.recv(max(0.01, min(end, self.acks[0][0] if self.acks else end) - time.time()))
            if m is None:
                continue
            op, p = m
            if op == 2:
                w, h, present_us, encode_us = struct.unpack(">iiqi", p[:20])
                video = self.codec in ("h264", "vp9")
                key = video and len(p) > 20 and p[20] == 1
                flag = p[20] if video and len(p) > 20 else None
                if flag == 2:
                    self.stills.append((len(self.frames), p[21:]))
                self.frames.append((time.time() * 1000, present_us / 1000 - self.offset, encode_us / 1000, len(p), w, h,
                                    hashlib.sha1(p[20:]).hexdigest(), key, p[21:] if video else b"", flag))
                delay = self.frame_ack_delay()
                if self.acking and delay:
                    self.acks.append((time.time() + delay, "ack", None))
                elif self.acking:
                    self.ws.send("ack")
            elif op == 1:
                t = p.decode()
                self.texts.append(t)
                if t.startswith("t "):
                    sent, server = (float(x) for x in t[2:].split())
                    rtt = time.time() * 1000 - sent
                    if rtt < self.best_rtt:
                        self.best_rtt, self.offset = rtt, server - (sent + rtt / 2)
                if t.startswith("s "):
                    self.stats = json.loads(t[2:])
                if t.startswith("c "):
                    self.codec = t[2:]
                if t.startswith("x "):
                    print("     session ended: " + t[2:])
                    return False
            elif op == 9:  # a ping: its pong, held as a slow link would (the link's delay only: a browser answers pings
                # without waiting for the page or its decoder)
                if self.ack_delay:
                    self.acks.append((time.time() + self.ack_delay, "pong", p))
                else:
                    self.ws.send("", op=0xA, raw=p)
            elif op == 8:
                return False
            if until and until():
                return True
        return until is None or until()

    def frame_ack_delay(self):
        """Seconds to hold a frame's ack: the link's delay."""
        return self.ack_delay

    def read_stats(self):
        """The server's stats of this session, asked for now; {} if it does not answer."""
        self.stats = {}
        self.ws.send("stats")
        self.pump(3, until=lambda: "stillsSent" in self.stats)
        return self.stats

    def after(self, cmds, wait=1.5):
        """Sends commands; the frames that arrived after them."""
        n = len(self.frames)
        t = time.time() * 1000
        for c in cmds:
            self.ws.send(c)
        self.pump(wait)
        return [f for f in self.frames[n:] if f[0] > t]


def median(xs):
    xs = sorted(xs)
    return xs[len(xs) // 2] if xs else float("nan")


def dedupe_check(url, token, host, apk):
    """Adds of one URL share a download (issue 162): variants differing in options fetch once; other headers fetch again."""
    import http.server as hs
    import threading
    hits = []

    class H(hs.BaseHTTPRequestHandler):
        def do_GET(self):
            hits.append(self.headers.get("X-Variant"))
            time.sleep(1.5)  # long enough for the second add to arrive mid-download
            self.send_response(200)
            self.send_header("Content-Length", str(len(apk)))
            self.end_headers()
            self.wfile.write(apk)

        def log_message(self, *args):
            pass

    srv = hs.ThreadingHTTPServer(("0.0.0.0", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    src = f"http://{host}:{srv.server_address[1]}/dedupe.apk"

    def add(options, headers=None):
        status, body = http(url, "/api/apps", token, data=json.dumps({"url": src, "options": options,
                                                                      "headers": headers or {}}).encode())
        return json.loads(body)["id"] if status == 200 else None

    def wait(app):
        for _ in range(100):
            _, body = http(url, "/api/apps/" + app, token)
            st = json.loads(body).get("state")
            if st != "downloading":
                return st
            time.sleep(0.2)
        return "timeout"

    a1 = add(["--audio", "mute"])
    time.sleep(0.5)
    a2 = add(["--anim-scale", "0"])
    check(a1 and a2 and a1 != a2, "two adds of one URL get ids of their own")
    check(wait(a1) == "ready" and wait(a2) == "ready", "both are ready")
    check(len(hits) == 1, f"two adds of one URL during a download fetch it once ({len(hits)} requests)")
    a3 = add(["--video", "blank"])
    check(a3 and wait(a3) == "ready" and len(hits) == 1, f"an add after it finished reuses the stored APK ({len(hits)} requests)")
    a4 = add([], {"X-Variant": "other"})
    check(a4 and wait(a4) == "ready" and len(hits) == 2, f"other headers fetch again ({len(hits)} requests)")
    srv.shutdown()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--token")
    ap.add_argument("--app")
    ap.add_argument("--upload")
    ap.add_argument("--device", default="phone")
    ap.add_argument("--max-upload-mb", type=int)
    ap.add_argument("--first-frame-timeout", type=int, default=180)
    ap.add_argument("--allow-origin")
    ap.add_argument("--ack-delay", type=int, default=0, help="ms to hold each ack: a slow link's return half; the server's window should grow")
    ap.add_argument("--in-flight", type=int, help="the server's --in-flight cap, for the --ack-delay check")
    ap.add_argument("--device-size", help="NAME=WxH@density, as the server was given: a session on NAME must show that size")
    ap.add_argument("--app-default-size", help="WxH in pixels: a session that names no device (on the app added with --add-url and"
                    " --add-options '[\"--device\",\"1280x720@1.5\"]') must show it")
    ap.add_argument("--fixture-host", help="an address serve can reach this machine on (127.0.0.1 for a serve here): "
                    "runs the shared-download check against a small server of ours that counts requests (issue 162)")
    ap.add_argument("--add-url")
    ap.add_argument("--add-options", default="[]")
    ap.add_argument("--h264", choices=["required", "optional", "skip"], default="optional",
                    help="the H.264 stream's checks: required fails when the server answers JPEG (no encoder there)")
    ap.add_argument("--vp9", choices=["required", "optional", "skip"], default="optional",
                    help="the VP9 multi-codec check: required fails when codec=vp9,h264 does not negotiate vp9")
    ap.add_argument("--crash-app", help="id of an app that crashes at start (test app: -- --activity .CrashActivity)")
    ap.add_argument("--crash-rec", action="store_true",
                    help="the crash app records (--rec input in its options) on a server with --allow-rec: the end message must name the crash bundle (issue 516)")
    ap.add_argument("--rejoin", action="store_true",
                    help="issue 529: a held session outlives its socket and the reloaded tab takes it back (waits out one grace period)")
    ap.add_argument("--rejoin-only", action="store_true", help="only the --rejoin checks (with the token checks before them)")
    ap.add_argument("--window-only", action="store_true",
                    help="with --ack-delay: only the slow link's window during a drag (with the token checks before it)")
    a = ap.parse_args()
    if a.window_only and not a.ack_delay:
        ap.error("--window-only needs --ack-delay")
    global ACK_DELAY_MS
    ACK_DELAY_MS = a.ack_delay
    url = a.url.rstrip("/")
    token = open(a.token).readline().strip() if a.token else None

    # A request head that never ends (a byte now and then would do the same): the server must drop it (10 s).
    hostport, prefix, origin = parts(url)
    slow = socket.create_connection((hostport.split(":")[0], int(hostport.split(":")[1])), timeout=30)
    slow.sendall(b"GET " + (prefix + "/").encode() + b" HTTP/1.1\r\nHost: " + hostport.encode() + b"\r\n")
    slow_since = time.time()
    if token:
        status, _ = http(url, "/api/apps")
        check(status == 401, f"no token: refused ({status})")
        status, _ = http(url, "/api/apps", token="wrong-" + token)
        check(status == 401, f"wrong token: refused ({status})")
    status, body = http(url, "/api/health")
    check(status == 200 and body.strip() == b"ok", f"/api/health answers without the token ({status} {body.strip()[:60]!r})")
    status, body = http(url, "/api/apps", token)
    check(status == 200, f"apps listed ({status})")
    apps = json.loads(body) if status == 200 else []
    page_status, page = http(url, "/", token)
    check(page_status == 200 and b"<script" in page and b"src=" not in page.lower().split(b"<script", 1)[1][:20],
          "the page is served and loads no external script")

    evil = WS(url, "/ws?app=x", {"Origin": "http://evil.example", **({"Cookie": "apksim_token=" + token} if token else {})})
    check(evil.status == 403, f"cross-origin WebSocket refused ({evil.status})")
    if a.allow_origin:
        friend = WS(url, "/ws?app=x", {"Origin": a.allow_origin, **({"Cookie": "apksim_token=" + token} if token else {})})
        check(friend.status == 101, f"a WebSocket from an --allow-origin page is accepted ({friend.status})")
        friend.s.close()
        c = httpc.HTTPConnection(hostport, timeout=30)
        c.request("GET", prefix + "/", headers={"Authorization": "Bearer " + token} if token else {})
        r = c.getresponse()
        csp, xfo = r.getheader("Content-Security-Policy", ""), r.getheader("X-Frame-Options")
        r.read()
        check(a.allow_origin in csp and "frame-ancestors" in csp and xfo is None,
              f"the page may be framed by the allowed origin (X-Frame-Options {xfo})")
        if token:
            c = httpc.HTTPConnection(hostport, timeout=30)
            c.request("GET", prefix + "/?embed=1&app=x&token=" + urllib.parse.quote(token))
            r = c.getresponse()
            r.read()
            check(r.status == 200, f"an embedded page's token link is served, not redirected ({r.status})")
    else:
        page_hdrs = urllib.request.urlopen(urllib.request.Request(
            url + "/", headers={"Authorization": "Bearer " + token} if token else {}), timeout=30).headers
        check(page_hdrs.get("X-Frame-Options") == "DENY", "without --allow-origin the page cannot be framed")
    if a.max_upload_mb:
        too_big = (a.max_upload_mb << 20) + 1
        s = socket.create_connection((hostport.split(":")[0], int(hostport.split(":")[1])), timeout=30)
        s.sendall(f"POST {prefix}/api/upload HTTP/1.1\r\nHost: {hostport}\r\nContent-Length: {too_big}\r\n".encode()
                  + (f"Authorization: Bearer {token}\r\n" if token else "").encode() + b"\r\n")
        reply = s.recv(200)
        check(b" 413 " in reply, "an upload over the limit is refused: " + reply.split(b"\r\n")[0].decode())
        s.close()
    # A name outside Latin-1 travels URL-encoded (as the page sends it) and is kept in a plain-ASCII form.
    tiny = io.BytesIO()
    with zipfile.ZipFile(tiny, "w") as z:
        z.writestr("AndroidManifest.xml", b"")
    status, body = http(url, "/api/upload", token, data=tiny.getvalue(),
                        headers={"X-Filename": urllib.parse.quote("测试 build.apk")})
    check(status == 200 and json.loads(body).get("name", "").endswith(" build.apk"),
          f"an upload named outside Latin-1 is stored ({status} {body[:60]!r})")
    status, _ = http(url, "/api/upload", token, data=b"not a zip file", headers={"X-Filename": "x.apk"})
    check(status == 400, f"an upload that is not an APK is refused ({status})")
    # A streamed body (fetch with a ReadableStream, curl -T -) comes chunked, without Content-Length.
    c = httpc.HTTPConnection(hostport, timeout=60)
    c.request("POST", prefix + "/api/upload", body=iter([tiny.getvalue()[:10], tiny.getvalue()[10:]]), encode_chunked=True,
              headers={"X-Filename": "chunked.apk", "Transfer-Encoding": "chunked",
                       **({"Authorization": "Bearer " + token} if token else {})})
    r = c.getresponse()
    body = r.read()
    check(r.status == 200 and json.loads(body).get("name") == "chunked.apk", f"a chunked upload is stored ({r.status} {body[:60]!r})")
    status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/a.apk",
                                                                  "options": ["--jvm", "-Dx=1"]}).encode())
    check(status == 400 and b"not allowed" in body, f"a URL add with a launch option outside the allowed set is refused ({status})")
    status, body = http(url, "/api/apps", token, data=json.dumps({"url": "file:///etc/passwd"}).encode())
    check(status == 400, f"a URL add that is not http(s) is refused ({status})")
    status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/a.apk", "sha256": "zz"}).encode())
    check(status == 400, f"a URL add with a malformed sha256 is refused ({status})")
    # The chunked upload above is stored by its hash, which GET /api/apps/ID gives; an add of any URL naming that hash
    # is ready at once, with no fetch (example.invalid cannot be fetched), and an unknown hash falls back to the URL.
    up_id = json.loads(http(url, "/api/upload", token, data=tiny.getvalue(), headers={"X-Filename": "hashed.apk"})[1])["id"]
    status, body = http(url, "/api/apps/" + up_id, token)
    sha = json.loads(body).get("sha256") if status == 200 else None
    import hashlib
    check(sha == hashlib.sha256(tiny.getvalue()).hexdigest(), f"GET /api/apps/ID gives the stored build's SHA-256 ({sha})")
    if sha:
        status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/never.apk", "sha256": sha}).encode())
        check(status == 200 and json.loads(body).get("state") == "ready", f"an add naming a stored build's sha256 is ready at once ({status} {body[:80]!r})")
    status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/a.apk", "sha256": "0" * 64}).encode())
    check(status == 200 and json.loads(body).get("state") == "downloading", f"an add naming an unknown sha256 downloads as usual ({status})")
    if a.fixture_host:
        dedupe_check(url, token, a.fixture_host, tiny.getvalue())
    # --move-shared-data only changes how the app's own libraries are mapped: an app may carry it (issue 161). The add
    # answers at once; the download from this address then fails in the background, which is fine here.
    status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/b.apk",
                                                                  "options": ["--move-shared-data"]}).encode())
    check(status == 200, f"a URL add with --move-shared-data is accepted ({status} {body[:80]!r})")

    # A custom device in a URL add is checked strictly (it comes from the API): sizes and names outside the rules are refused.
    for bad in ["1280x720@5", "1280x720@1.555", "100x100", "9000x720", "1280x720@4", "1280x720 -x", "x", "1280x720px", "$(id)", "phone2"]:
        status, body = http(url, "/api/apps", token, data=json.dumps({"url": "https://example.invalid/a.apk",
                                                                      "options": ["--device", bad]}).encode())
        check(status == 400, f"a URL add with --device {bad!r} is refused ({status})")
    status, body = http(url, "/api/devices", token)
    named = json.loads(body) if status == 200 else None
    check(status == 200 and isinstance(named, list), f"/api/devices lists the named sizes ({status} {body[:80]!r})")
    if a.device_size:
        name, size = a.device_size.split("=")
        check({"name": name, "size": size} in (named or []), f"/api/devices has {a.device_size}")

    app = a.app
    if a.add_url:
        status, body = http(url, "/api/apps", token, data=json.dumps({"url": a.add_url, "options": json.loads(a.add_options)}).encode(),
                            headers={"Content-Type": "application/json"})
        check(status == 200, f"URL add accepted ({status} {body[:80]!r})")
        app = json.loads(body)["id"] if status == 200 else None
        state = {}
        t_add = time.time()
        while app and time.time() - t_add < 300:
            _, body = http(url, "/api/apps/" + app, token)
            state = json.loads(body)
            if state.get("state") != "downloading":
                break
            time.sleep(0.5)
        check(state.get("state") == "ready", f"the added app downloaded ({state}) in {time.time() - t_add:.1f} s")
    if a.upload:
        with open(a.upload, "rb") as f:
            status, body = http(url, "/api/upload", token, data=f.read(), headers={"X-Filename": os.path.basename(a.upload)})
        check(status == 200, f"upload stored ({status})")
        app = json.loads(body)["id"]
    if not app:
        app = apps[0]["id"] if apps else None
    if not app:
        check(False, "an app to run")
        return finish()
    if a.rejoin_only:
        rejoin_check(url, token, app, a.device, a.first_frame_timeout)
        return finish()
    if a.window_only:
        window_check(url, token, app, a)
        return finish()

    t0 = time.time()
    s = Session(url, token, app, a.device)
    check(s.ws.status == 101, f"session WebSocket open ({s.ws.status})")
    got = s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0)
    check(got, "first frame")
    if not got:
        return finish()
    first_ms = (time.time() - t0) * 1000
    w, h = s.frames[0][4], s.frames[0][5]
    print(f"     first frame after {first_ms:.0f} ms ({w}x{h}, {s.frames[0][3] // 1024} KB)")
    for _ in range(5):  # the server's clock, as the page learns it
        s.ws.send(f"t {time.time() * 1000}")
        s.pump(0.1)
    s.pump(3)  # let the app settle
    synced = len(s.frames)
    s.ws.send("shot /tmp/x.png")
    s.pump(0.5)
    check(any(t.startswith("r refused") for t in s.texts), "a command outside the allowed set is refused")
    # The failed-request count (issue 712): readable by a tab with or without the inspector; `clear` stays the instance's.
    texts = len(s.texts)
    s.ws.send("network failures")
    s.pump(1.5)
    check(any(re.match(r"r network: \d+ failed", t) for t in s.texts[texts:]), "`network failures` is answered with the failed-request count")
    texts = len(s.texts)
    s.ws.send("network failures clear")
    s.pump(0.5)
    check(any(t.startswith("r refused: network") for t in s.texts[texts:]), "`network failures clear` is refused (the count is the instance's)")
    # The page's display pace (docs/beam.md "Phase 1b"): taken without a reply, and the instance then paces to it.
    texts = len(s.texts)
    s.ws.send("vsync 8333 -1200")
    s.pump(0.5)
    # Only an answer to it counts: the server's stats come every 2 s whatever is sent.
    check(not any(t.startswith(("r vsync", "r refused: vsync")) for t in s.texts[texts:]), "the page's vsync pace is accepted and not answered")
    s.ws.send("vsync 8333 -1200 x")
    s.pump(0.5)
    check(any(t.startswith("r refused: vsync") for t in s.texts[texts:]), "a malformed vsync is refused")
    texts = len(s.texts)
    s.ws.send("vsync 3000 0")
    s.ws.send("vsync 8333 9000")
    s.pump(0.5)
    check(sum(t.startswith("r refused: vsync") for t in s.texts[texts:]) == 2, "a vsync out of the instance's range is refused")

    # The test app's FAB counts taps: each tap changes the screen.
    taps = []
    for _ in range(3):
        t = time.time() * 1000
        frames = s.after(["touch down 733 1533", "touch up 733 1533"], 1.0)
        check(len(frames) > 0, "a frame after tapping the FAB")
        if frames:
            taps.append(frames[0][0] - t)
    # A smooth drag on the list: one move per 8 ms, as a browser on a 120 Hz display sends them.
    s.ws.send("touch down 400 1300")
    s.pump(0.1)
    n0 = len(s.frames)
    t_drag = time.time()
    for i in range(1, 91):
        s.ws.send(f"touch move 400 {1300 - i * 8}")
        s.pump(0.008)
    drag_s = time.time() - t_drag
    drag = s.frames[n0:]
    s.ws.send("touch up 400 580")
    s.pump(0.5)
    fps = len(drag) / drag_s
    drag_mb_s = sum(f[3] for f in drag) / drag_s / 1e6
    check(len(drag) > 10, f"frames while dragging ({len(drag)} in {drag_s:.2f} s)")
    if ACK_DELAY_MS:
        # A slow link (acks and pongs held): with --in-flight 1 or 2 the window is exactly that; otherwise it must have
        # grown past two frames for the drag's frame rate, and stay within --in-flight's cap when given.
        s.stats = {}
        s.ws.send("stats")
        s.pump(3, until=lambda: "window" in s.stats)
        w = s.stats.get("window", 0)
        cap = a.in_flight
        ok = w == cap if cap and cap <= 2 else w > 2 and (not cap or w <= cap)
        check(ok, f"the window on a {ACK_DELAY_MS} ms link ({w}, cap {cap or 'default'}, ping {s.stats.get('pingRttMs')} ms, frames every {s.stats.get('frameMs')} ms)")
    check(len(s.after(["wheel 400 1000 -3"], 1.0)) > 0, "a frame after scrolling with the wheel")
    # Trips tab, then its note field: typing changes the screen.
    check(len(s.after(["touch down 350 1690", "touch up 350 1690"], 2.0)) > 0, "a frame after switching to Trips")
    s.pump(1)
    # Trips' note field (bottom left of the phone screen). Once focused its caret blinks, so frames keep coming; typing
    # must bring a screen that never showed before it.
    n0 = len(s.frames)
    s.after(["touch down 300 1490", "touch up 300 1490"], 1.5)
    before = {f[6] for f in s.frames[n0:]}
    typed = s.after(["type hi", "key SPACE", "type there"], 1.5)
    check(len(before) > 0 and any(f[6] not in before for f in typed), "typing in the note field changes the screen")
    # Backspace mid-text ("hi there" -> "hithere"): erasing from the end would bring back a screen seen while typing.
    erased = s.after(["key MOVE_HOME", "key DPAD_RIGHT 3", "key DEL"], 1.5)
    check(any(f[6] not in before and f[6] not in {g[6] for g in typed} for f in erased), "Backspace changes it again")
    check(len(s.after(["appearance dark"], 2.5)) > 0, "a frame after dark mode")
    check(len(s.after(["rotate right"], 3.0)) > 0 and s.frames[-1][4] > s.frames[-1][5], "landscape frames after rotating")
    s.after(["rotate left", "appearance light"], 2.5)
    # The Shader tab animates without end: the stream's own ceiling (every frame differs, and noise compresses badly).
    s.after(["touch down 720 1690", "touch up 720 1690"], 1.0)
    n0, t_sh = len(s.frames), time.time()
    s.pump(3)
    s.pump(9, until=lambda: len(s.frames) - n0 >= 3)  # a busy CI runner's CPU draws one a second, or fewer
    shader = s.frames[n0:]
    shader_fps = len(shader) / (time.time() - t_sh)
    shader_kb = sum(f[3] for f in shader) / max(1, len(shader)) / 1024
    shader_enc = median([f[2] for f in shader])
    # (On Linux the shader runs on the CPU, a few frames a second: the app's rate, not the stream's.)
    check(len(shader) >= 3, f"frames on the Shader tab ({len(shader)})")
    s.after(["touch down 130 1690", "touch up 130 1690"], 1.0)
    signin_check(s)
    s.ws.send("stats")
    s.pump(3, until=lambda: s.stats.get("rssMb", -1) > 0)
    lat = [f[0] - f[1] for f in s.frames[synced:]]
    enc = [f[2] for f in s.frames]
    kb = sum(f[3] for f in s.frames) / len(s.frames) / 1024
    print(f"     taps: input -> frame {median(taps):.0f} ms (median of {len(taps)}); drag: {fps:.0f} fps, {len(drag)} frames")
    print(f"     present -> received {median(lat):.0f} ms median (clocks matched to {s.best_rtt:.1f} ms round trip); encode {median(enc):.1f} ms median; {kb:.0f} KB/frame")
    print(f"     shader tab: {shader_fps:.0f} fps, {shader_kb:.0f} KB/frame, encode {shader_enc:.1f} ms")
    print(f"     window {s.stats.get('window')} frames in flight, ack round trip {s.stats.get('ackRttMs')} ms, frame interval {s.stats.get('frameMs')} ms")
    check(isinstance(s.stats.get("window"), int) and 1 <= s.stats["window"] <= 32, f"stats report the window ({s.stats.get('window')})")
    print(f"     bandwidth (JPEG): drag {drag_mb_s:.2f} MB/s, shader tab {shader_kb * shader_fps / 1024:.2f} MB/s")
    print(f"     memory: {s.stats.get('rssMb')} MB resident, {s.stats.get('heapMb')} MB heap; frames sent {s.stats.get('framesSent')}")
    status, body = http(url, "/api/status", token)
    st = json.loads(body) if status == 200 else {}
    check(any(x.get("id") == s.stats.get("id") for x in st.get("sessions", [])), "the session is in /api/status")
    s.ws.s.close()
    slow.settimeout(max(1, 15 - (time.time() - slow_since)))
    try:
        dropped = slow.recv(100) == b""
    except (socket.timeout, ConnectionResetError):
        dropped = False
    check(dropped, "an unfinished request head is dropped")
    # The tab closed: the session ends and its instance goes.
    gone = False
    for _ in range(30):
        time.sleep(0.5)
        _, body = http(url, "/api/status", token)
        if not any(x.get("id") == s.stats.get("id") for x in json.loads(body).get("sessions", [])):
            gone = True
            break
    check(gone, "closing the tab ends the session")
    check("apps" in st, "/api/status lists the apps' cache states")
    if a.crash_app:
        crash_check(url, token, a.crash_app, a.device, want_rec=a.crash_rec)
    if a.rejoin:
        rejoin_check(url, token, app, a.device, a.first_frame_timeout)
    print("RESULT " + json.dumps({"firstFrameMs": round(first_ms), "tapMs": round(median(taps)), "dragFps": round(fps),
                                  "frameLatencyMs": round(median(lat)), "encodeMs": round(median(enc), 1),
                                  "kbPerFrame": round(kb), "shaderFps": round(shader_fps), "shaderKb": round(shader_kb),
                                  "shaderEncodeMs": round(shader_enc, 1), "rssMb": s.stats.get("rssMb"), "heapMb": s.stats.get("heapMb"),
                                  "dragMBps": round(drag_mb_s, 2)}))
    if a.device_size:
        custom_device_check(url, token, app, a)
    if a.app_default_size:
        px = tuple(int(x) for x in a.app_default_size.split("x"))
        d = Session(url, token, app, None)  # names no device: the app's own default
        d.pump(a.first_frame_timeout, until=lambda: len(d.frames) > 0)
        got = (d.frames[0][4], d.frames[0][5]) if d.frames else None
        check(got == px, f"a session naming no device shows the app's default size {a.app_default_size} px (got {got})")
        info = [t for t in d.texts if t.startswith("i ")]
        check(info and json.loads(info[0][2:]).get("device"), "the session's info says which device it runs on")
        d.ws.s.close()
    if a.h264 != "skip":
        check_h264(url, token, app, a)
        if a.vp9 != "skip":
            check_vp9(url, token, app, a)
        check_still(url, token, app, a)
        check_h264_pacing(url, token, app, a)
    return finish()


def signin_check(s):
    """A tab signs the test app's apksim://login in with values it hands over (`autofill fill`, found by the fields'
    labels, not by where they are), then finds the signed-in screen by its text (`tap-text`)."""
    def answer(cmd, prefix, until, seconds):
        n = len(s.texts)
        s.ws.send(cmd)
        s.pump(seconds, until=lambda: any(t.startswith(prefix) and until(t) for t in s.texts[n:]))
        return next((t for t in s.texts[n:] if t.startswith(prefix)), "")
    s.after(["open apksim://login"], 3.0)
    refused = answer("autofill fill Username=tester&Password=secret b", "r ", lambda t: True, 2)
    check(refused.startswith("r refused: autofill") and "secret" not in refused and "tester" not in refused,
          f"`autofill fill` with a space outside its URL encoding is refused, without its values ({refused!r})")
    # A value with a space and an escape (a non-password field reads back, so `done` says it arrived whole); no submit.
    spaced = None
    if answer("autofill fill Username=te+st%25er&Password=x", "r autofill", lambda t: True, 3) == "r autofill: waiting":
        for _ in range(20):
            spaced = answer("autofill", "r autofill", lambda t: True, 1)
            if not spaced.startswith(("r autofill: waiting", "r autofill: filling")):
                break
            s.pump(0.5)
    check(spaced == "r autofill: done: filled Username, Password", f"a value's spaces and escapes arrive whole ({spaced!r})")
    started = answer("autofill fill Username=tester&Password=apksim-test&submit=Sign+in", "r autofill", lambda t: True, 3)
    check(started == "r autofill: waiting", f"`autofill fill` starts looking for the form ({started!r})")
    state = ""
    for _ in range(20):
        state = answer("autofill", "r autofill", lambda t: True, 1)
        if not state.startswith(("r autofill: waiting", "r autofill: filling")):
            break
        s.pump(0.5)
    check(state == "r autofill: done: filled Username, Password; pressed Sign in", f"the form is filled and sent ({state!r})")
    check(not any(v in t for t in s.texts for v in ("apksim-test", "secret", "te st%er")), "no value is in any answer")
    # The press shows the signed-in screen at once, but it is laid out (and so found) only at the next frame: a
    # tap-text sent straight after the answer could get there first (seen 0.2 s early in the arm64 image).
    for _ in range(15):
        tapped = answer("tap-text Account", "r tap-text", lambda t: True, 3)
        if not tapped.startswith("r tap-text: not found"):
            break
        s.pump(0.2)
    check(tapped.startswith("r tap-text: tapped"), f"`tap-text` finds the signed-in screen's Account button ({tapped!r})")
    s.after(["back", "back", "back"], 2.0)


def custom_device_check(url, token, app, a):
    """A named size (serve --device-size NAME=WxH@density): sessions on it show it, and only checked names are accepted."""
    name, size = a.device_size.split("=")
    m = re.fullmatch(r"(\d+)x(\d+)(?:@([\d.]+))?", size)
    density = float(m.group(3) or 2)
    f32 = lambda x: struct.unpack(">f", struct.pack(">f", x))[0]  # Java's float arithmetic, Math.round: floor(x + 0.5)
    px = tuple(math.floor(f32(int(m.group(i)) * f32(density)) + 0.5) for i in (1, 2))
    s = Session(url, token, app, name)
    s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0)
    got = (s.frames[0][4], s.frames[0][5]) if s.frames else None
    check(got == px, f"a session on {name} ({size}) shows {px[0]}x{px[1]} px (got {got})")
    # Switching away and back by name resizes the screen each time.
    s.after(["device tablet"], 3.0)
    got = (s.frames[-1][4], s.frames[-1][5])
    check(got == (2560, 1600), f"device tablet from {name} shows 2560x1600 (got {got})")
    s.after([f"device {name}"], 3.0)
    got = (s.frames[-1][4], s.frames[-1][5])
    check(got == px, f"device {name} shows {px[0]}x{px[1]} again (got {got})")
    n = len(s.texts)
    spelled = "1111x777@1.25"  # not a name, nor the app's default or any --device-size's: refused, never passed on as given
    assert spelled != size
    s.ws.send(f"device {spelled}")
    s.ws.send("device nosuchsize")
    s.pump(1)
    refused = [t for t in s.texts[n:] if t.startswith("r refused")]
    check(len(refused) == 2, f"a size the client spells out, and an unknown name, are refused ({refused})")
    s.ws.s.close()
    # An unknown name in the URL falls back, never to the string itself.
    u = Session(url, token, app, "9999x9999")
    u.pump(a.first_frame_timeout, until=lambda: len(u.frames) > 0)
    got = (u.frames[0][4], u.frames[0][5]) if u.frames else None
    check(got != (9999, 9999) and got is not None, f"an unlisted device in /ws is not used as given (got {got})")
    u.ws.s.close()


def nal_types(unit):
    """The NAL unit types of an Annex B access unit."""
    types, i = [], 0
    while True:
        i = unit.find(b"\x00\x00\x01", i)
        if i < 0 or i + 3 >= len(unit):
            return types
        types.append(unit[i + 3] & 0x1F)
        i += 3


class SlowTab(Session):
    """A tab whose decoder takes decode_ms per frame, one after another, on a link with no delay: each ack is sent once
    the frames before it and its own decode are done (as the page acks after its VideoDecoder outputs the frame). Pongs
    are not held: a browser answers pings without waiting for the page."""
    decode_ms = 0
    _due = 0.0

    def frame_ack_delay(self):
        if not self.decode_ms:
            return 0
        now = time.time()
        self._due = max(self._due, now) + self.decode_ms / 1000
        return self._due - now


def check_h264_pacing(url, token, app, a):
    """A tab that decodes slower than the app draws (issue 232): the server paces the encoder to the tab rather than
    dropping to a keyframe over and over, so the stream settles at the tab's rate on delta frames."""
    if ACK_DELAY_MS:
        return  # the slow-link run measures the window; pacing needs a tab that acks without a link's delay
    s = SlowTab(url, token, app, a.device, codec="h264")
    if not s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0) or s.codec != "h264":
        s.ws.s.close()
        return
    print("  -- H.264 pacing (a tab slower than the app)")
    s.after(["touch down 720 1690", "touch up 720 1690"], 1.0)  # the Shader tab: every frame differs
    n0, t0 = len(s.frames), time.time()
    s.pump(2)
    app_fps = (len(s.frames) - n0) / (time.time() - t0)
    if app_fps < 40:  # only where the app draws fast enough for a tab to be slower than it (not the Linux image's CPU shader)
        print(f"     skipped: the Shader tab streams {app_fps:.0f} fps here")
        s.ws.s.close()
        return
    s.decode_ms = 2.5 * 1000 / app_fps  # well behind the app: drops to keyframes without pacing
    s.pump(20)  # the first drops set the pace; it settles within ~15 s
    n0, t0 = len(s.frames), time.time()
    s.ws.send("stats")
    s.pump(8)
    tail = s.frames[n0:]
    secs = time.time() - t0
    keys = sum(1 for f in tail if f[7])
    tab_fps = 1000 / s.decode_ms
    pace = s.stats.get("paceMs", 0)
    check(pace and pace > 0, f"a tab decoding {s.decode_ms:.0f} ms a frame gets a pace (paceMs {pace}, keyDrops {s.stats.get('keyDrops')})")
    check(keys <= 1, f"paced, at most one keyframe in {secs:.0f} s ({keys}; drops to keyframes would be several a second)")
    check(len(tail) / secs >= 0.5 * tab_fps, f"paced, the tab still gets at least half its rate ({len(tail) / secs:.1f} fps of {tab_fps:.0f})")
    # The tab is quick again (issue 465): the pace goes within a few seconds, not in 15% steps 8 s apart.
    s.decode_ms = 0
    s.pump(3)
    n0, t0 = len(s.frames), time.time()
    s.pump(3)
    fps = (len(s.frames) - n0) / (time.time() - t0)
    s.ws.send("stats")
    s.pump(1)
    pace = s.stats.get("paceMs", 0)
    check(not pace, f"a tab quick again has no pace within 6 s (paceMs {pace})")
    check(fps >= 0.8 * app_fps, f"and the app's rate back ({fps:.0f} fps of {app_fps:.0f})")
    s.ws.s.close()


def print_drag(t_drag, drag, turns):
    """Where a drag's frames went, for the run that fails: what a keyframe came after, and on a slow link (--ack-delay),
    where drops to a keyframe are expected, every frame. A stream drops to a keyframe when more than six frames wait at
    the server, so something held them up. The ages (from the app's frame to this tab) grow when it was the instance or
    the server; this script's own longest turn, when it was this tab, its acks with it. A long gap before a K is the frames
    the server dropped until that keyframe, in runs that pass too. One longer than a round trip before any other frame is a
    pause: of the instance when the frames' drawing has it, of the server when only their arrival does. Even gaps over the
    link's (a round trip per window) are a pace too slow."""
    ranges = [range(len(drag))] if ACK_DELAY_MS and drag else \
        [range(max(0, i - 8), min(len(drag), i + 3)) for i, f in enumerate(drag) if f[7]]
    at = [(t_drag * 1000, t_drag * 1000)] + [(f[0], f[1]) for f in drag]  # the first frame's gaps are from the drag's start
    for near in ranges:
        print(f"     frames {near[0]}-{near[-1]} of the drag (K: a keyframe), ms since the one before was drawn / arrived, age: "
              + ", ".join(f"{'K ' if drag[j][7] else ''}{at[j + 1][1] - at[j][1]:.0f}/{at[j + 1][0] - at[j][0]:.0f} {drag[j][0] - drag[j][1]:.0f}"
                          for j in near)
              + f"; this script's longest turns {' '.join(f'{t * 1000:.0f}' for t in sorted(turns)[-3:])} ms", flush=True)


def check_h264(url, token, app, a):
    """A second tab that asks for H.264 (as the page does when WebCodecs decodes it): keyframes, deltas, flow control."""
    print("  -- H.264 stream (codec=h264)")
    s = Session(url, token, app, a.device, codec="h264")
    got = s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0)
    check(got and any(t.startswith("c ") for t in s.texts), "the server names the stream's codec")
    if not got:
        return
    if s.codec != "h264":
        check(a.h264 != "required", f"an H.264 stream (the server answered {s.codec}: no encoder there)")
        s.ws.s.close()
        return
    first = s.frames[0]
    types = nal_types(first[8])
    check(first[7] and {7, 8, 5} <= set(types), f"the first frame is a keyframe with SPS, PPS and IDR ({types})")
    s.pump(3)  # let the app settle
    # A drag, as in the JPEG session: delta frames, every one in order.
    s.ws.send("touch down 400 1300")
    s.pump(0.1)
    n0, t_drag, turns = len(s.frames), time.time(), []
    for i in range(1, 91):
        t = time.time()
        s.ws.send(f"touch move 400 {1300 - i * 8}")
        s.pump(0.008)
        turns.append(time.time() - t)
    drag_s = time.time() - t_drag
    drag = s.frames[n0:]
    # (On a slow link, --ack-delay, a window at its cap leaves frames waiting past six: the stream then drops to
    # keyframes, as designed, so only the frames are counted.)
    s.stats = {}
    s.ws.send("stats")  # still dragging: half a second later a pace that was too slow has gone (issue 1807)
    s.pump(3, until=lambda: "window" in s.stats)
    s.ws.send("touch up 400 580")
    s.pump(0.5)
    print(f"     H.264 drag: {len(drag)} frames in {drag_s:.2f} s; window {s.stats.get('window')}, pace {s.stats.get('paceMs')} ms,"
          f" key drops {s.stats.get('keyDrops')}, tab busy {s.stats.get('busyMs')} ms, {s.stats.get('tabFrameMs')} ms a frame, ack round trip {s.stats.get('ackRttMs')} ms")
    print_drag(t_drag, drag, turns)
    check(len(drag) > 10 and (ACK_DELAY_MS or not any(f[7] for f in drag)), f"delta frames while dragging ({len(drag)}, no keyframes)")
    drag_mb_s = sum(f[3] for f in drag) / drag_s / 1e6
    # A still screen still answers a keyframe request (a tab whose decoder failed asks for one).
    s.pump(1)
    check(any(f[7] for f in s.after(["key"], 1.0)), "a keyframe after the tab asks for one, on a still screen")
    # The Shader tab: every frame differs.
    s.after(["touch down 720 1690", "touch up 720 1690"], 1.0)
    n0, t_sh = len(s.frames), time.time()
    s.pump(3)
    s.pump(9, until=lambda: len(s.frames) - n0 >= 3)  # a busy CI runner's CPU draws one a second, or fewer
    shader = s.frames[n0:]
    shader_s = time.time() - t_sh
    shader_mb_s = sum(f[3] for f in shader) / shader_s / 1e6
    check(len(shader) >= 3, f"H.264 frames on the Shader tab ({len(shader)})")
    # A tab that stops acknowledging gets no more than its window in flight; once it acknowledges again the stream
    # starts over at a keyframe, not with frames it could no longer decode. Wait past any delayed acks still queued
    # plus enough time to overflow Session.MAX_WAITING (6) even on a 10 fps CPU shader (4 in flight + 7 waiting = 11).
    s.acking = False
    n0 = len(s.frames)
    s.pump(2.0 + s.ack_delay)
    held = s.frames[n0:]
    s.acking = True
    for _ in held:
        s.ws.send("ack")
    n1 = len(s.frames)
    s.pump(2.0)
    resumed = s.frames[n1:]
    # The window may have grown on a slow link (simulated or real): its cap, or exactly two where --in-flight is 1 or 2.
    cap = a.in_flight if a.in_flight and a.in_flight <= 2 else max(2, a.in_flight or 24)
    check(len(held) <= cap, f"at most {cap} frames in flight to a tab that does not acknowledge ({len(held)})")
    if len(shader) >= 30:  # only where the app animates fast enough to fall behind (not the Linux image's CPU shader)
        check(bool(resumed) and resumed[0][7],
              f"after falling behind, the stream resumes at a keyframe (got {len(resumed)}, first key={resumed[0][7] if resumed else None})")
    s.after(["touch down 130 1690", "touch up 130 1690"], 1.0)
    s.pump(1.0)  # past the settled screen's refinements, when a tab that asked would get its still frame
    check(not s.stills, f"a tab that did not ask (no still=1) gets no still frame ({len(s.stills)})")
    enc = median([f[2] for f in s.frames if f[9] != 2])
    kb = sum(f[3] for f in s.frames) / len(s.frames) / 1024
    print(f"     H.264: encode {enc:.1f} ms median, {kb:.1f} KB/frame; drag {len(drag) / drag_s:.0f} fps {drag_mb_s:.2f} MB/s; "
          f"shader tab {len(shader) / shader_s:.0f} fps {shader_mb_s:.2f} MB/s")
    print("RESULT-H264 " + json.dumps({"encodeMs": round(enc, 1), "kbPerFrame": round(kb, 1), "dragMBps": round(drag_mb_s, 2),
                                       "shaderFps": round(len(shader) / shader_s), "shaderMBps": round(shader_mb_s, 2)}))
    s.ws.s.close()


def check_vp9(url, token, app, a):
    """Multi-codec negotiation (codec=vp9,h264): Linux picks VP9 when libvp9enc is present, macOS falls back to H.264."""
    print("  -- multi-codec stream (codec=vp9,h264)")
    s = Session(url, token, app, a.device, codec="vp9,h264")
    got = s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0)
    want = ("vp9",) if a.vp9 == "required" else ("vp9", "h264")
    check(got and s.codec in want,
          f"codec=vp9,h264 negotiates {'vp9' if a.vp9 == 'required' else 'vp9 or h264'} (got {s.codec!r}, {len(s.frames)} frames)")
    if not got or s.codec not in ("vp9", "h264"):
        s.ws.s.close()
        return
    check(s.frames[0][7], f"{s.codec}: first frame is a keyframe (flag {s.frames[0][9]})")
    if s.codec == "vp9":
        check(b"\x49\x83\x42" in s.frames[0][8][:16],
              f"vp9: first frame carries VP9 keyframe sync code ({s.frames[0][8][:8].hex()})")
    s.pump(2)
    s.ws.send("touch down 400 1300")
    s.pump(0.1)
    n0, t_drag, turns = len(s.frames), time.time(), []
    for i in range(1, 61):
        t = time.time()
        s.ws.send(f"touch move 400 {1300 - i * 10}")
        s.pump(0.01)
        turns.append(time.time() - t)
    drag_s = time.time() - t_drag
    drag = s.frames[n0:]
    s.ws.send("touch up 400 700")
    s.pump(0.5)
    print_drag(t_drag, drag, turns)
    check(len(drag) > 5 and (ACK_DELAY_MS or not any(f[7] for f in drag)),
          f"{s.codec}: delta frames while dragging ({len(drag)}, no keyframes)")
    s.pump(1)
    check(any(f[7] for f in s.after(["key"], 1.0)), f"{s.codec}: keyframe after tab asks on a still screen")
    enc = median([f[2] for f in s.frames if f[9] != 2])
    kb = sum(f[3] for f in s.frames) / len(s.frames) / 1024
    drag_mb_s = sum(f[3] for f in drag) / max(drag_s, 0.01) / 1e6
    print(f"     {s.codec}: encode {enc:.1f} ms median, {kb:.1f} KB/frame; drag {len(drag) / max(drag_s, 0.01):.0f} fps {drag_mb_s:.2f} MB/s")
    s.ws.s.close()


def png_size(png):
    """(w, h) of a PNG, or None if it is not one."""
    if png[:8] != b"\x89PNG\r\n\x1a\n" or png[12:16] != b"IHDR":
        return None
    return struct.unpack(">II", png[16:24])


def check_still(url, token, app, a):
    """Still frames (still=1, as the page asks when it can show them; docs/serve.md "Stream"): once the screen settles,
    after its last H.264 frame, one frame flagged 2 with the same pixels as a PNG. Outside the H.264 chain: motion goes
    on with delta frames (no keyframe), and it counts in neither the frame stats nor the pacer. Its pixels against
    `shot` are scripts/still-frame-check.py's (a tab cannot ask for a shot)."""
    s = Session(url, token, app, a.device, codec="h264", still=True)
    if not s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0) or s.codec != "h264":
        s.ws.s.close()
        return
    print("  -- still frames (still=1)")
    got = s.pump(6, until=lambda: bool(s.stills))
    check(got, f"a still frame once the screen settles ({len(s.frames)} frames, {len(s.stills)} stills)")
    if not got:
        s.ws.s.close()
        return
    # The test app's first screen changes again shortly after it settles (a second change, a second still): wait until
    # nothing has come for a second, so the last still is the settled screen's and the motion below is the tap's own.
    for _ in range(10):
        n = len(s.frames)
        s.pump(1.0)
        if len(s.frames) == n:
            break
    i, png = s.stills[-1]
    f = s.frames[i]
    size = png_size(png)
    check(size == (f[4] & 0xFFFF, f[5] & 0xFFFF), f"the still frame is a PNG of the frame's size ({size}, header {f[4] & 0xFFFF}x{f[5] & 0xFFFF})")
    check(i == len(s.frames) - 1 and any(g[9] in (0, 1) for g in s.frames[:i]),
          "it comes after the screen's H.264 frames, and nothing after it on a still screen")
    print(f"     still: {len(png) / 1024:.0f} KB, encoded in {f[2]:.1f} ms; the H.264 frames before it "
          f"{sum(g[3] for g in s.frames[:i]) / 1024:.0f} KB")
    # Motion: delta frames, no keyframe (a still is not part of the chain), then a still again.
    before = s.read_stats().get("keyDrops")
    n0, k0 = len(s.frames), len(s.stills)
    s.ws.send("touch down 515 1690")
    s.ws.send("touch up 515 1690")
    s.pump(6, until=lambda: len(s.stills) > k0)
    check(len(s.stills) > k0, "and a still again once it settles")
    s.pump(0.5)  # serve counts a still once its send has returned, which may be after the tab has it
    after = s.read_stats().get("keyDrops")
    drops = 0 if None in (before, after) else after - before  # not told: no keyframe is allowed
    moved = [g[9] for g in s.frames[n0:] if g[9] != 2]
    keys = [i for i, flag in enumerate(moved) if flag == 1]
    # (On a slow link, --ack-delay, or a busy machine, a tab switch can leave frames waiting past six: each such drop,
    # which the server counts, asks for one keyframe, with a still before it or not. It is never the first frame.)
    check(len(moved) >= 2 and not moved[0] and len(keys) <= drops,
          f"after a still, motion is H.264 delta frames, no keyframe but for a tab that fell behind"
          f" ({len(moved)} frames, keyframes at {keys}, {drops} drops)")
    sent, video = s.stats.get("stillsSent"), s.stats.get("framesSent")
    # (A frame may go out while the stats are being written, and a still that came be counted just after them: each
    # within one of what came.)
    check(sent is not None and len(s.stills) - 1 <= sent <= len(s.stills) and video is not None and abs(video - (len(s.frames) - len(s.stills))) <= 1,
          f"the stats count stills apart from video frames (stillsSent {sent} of {len(s.stills)}, framesSent {video},"
          f" key drops {s.stats.get('keyDrops')}, pace {s.stats.get('paceMs')})")
    s.ws.send("touch down 130 1690")
    s.ws.send("touch up 130 1690")
    s.pump(0.5)
    s.ws.s.close()


def rejoin_ws(url, token, sid, hold, codec=None):
    """A reloaded tab's socket: /ws?rejoin=ID&hold=TOKEN (issue 529)."""
    return Session(url, token, None, None, path=f"/ws?rejoin={sid}&hold={hold}" + (f"&codec={codec}" if codec else ""))


def session_state(url, token, sid):
    """The session's entry in /api/status, or None once it has gone."""
    status, body = http(url, "/api/status", token)
    if status != 200:
        return None
    return next((x for x in json.loads(body).get("sessions", []) if x.get("id") == sid), None)


def arm_hold(s):
    """Sends `hold`; the server's answer (the `d {"hold": ...}` message), or None. Only what comes after it counts: an
    earlier answer (`hold off`'s) is still in texts, and any other message that arrived first ended the wait with that one."""
    n = len(s.texts)
    s.ws.send("hold")
    s.pump(5, until=lambda: any(t.startswith('d {"hold"') for t in s.texts[n:]))
    return next((json.loads(t[2:]) for t in s.texts[n:] if t.startswith('d {"hold"')), None)


def close_ws(s):
    """Closes the tab's socket as a reloading browser does (a close frame, then the connection)."""
    try:
        s.ws.send("", op=8, raw=struct.pack(">H", 1001))
    except OSError:
        pass
    s.ws.s.close()


def wait_held(url, token, sid, want=True, seconds=10):
    end = time.time() + seconds
    while time.time() < end:
        st = session_state(url, token, sid)
        if (st or {}).get("held") == want:
            return st
        time.sleep(0.2)
    return session_state(url, token, sid)


def input_owner(s, action, expected):
    n = len(s.texts)
    s.ws.send("input " + action)
    prefix = 'd {"inputOwner"'
    s.pump(8, until=lambda: any(t.startswith(prefix) for t in s.texts[n:]))
    reply = next((json.loads(t[2:]) for t in s.texts[n:] if t.startswith(prefix)), {})
    check(reply == {"inputOwner": expected, "handoff": action != "status"},
          f"input {action}: expected {expected}, got {reply}")


def rejoin_check(url, token, app, device, first_frame_timeout):
    """Issue 529: `hold`, a closed socket, and /ws?rejoin=ID&hold=TOKEN taking the session back."""
    status, body = http(url, "/api/status", token)
    grace = json.loads(body).get("rejoinS", 0) if status == 200 else 0
    check(grace > 0, f"rejoin: /api/status says holds last {grace} s")
    # Asking for still frames, as the page does: the rejoining socket below does not, and so must get none.
    s = Session(url, token, app, device, codec="h264", still=True)
    got = s.pump(first_frame_timeout, until=lambda: len(s.frames) > 0)
    check(got, "rejoin: first frame")
    if not got:
        return
    info = next((json.loads(t[2:]) for t in s.texts if t.startswith("i ")), {})
    sid = info.get("id")
    check(info.get("rejoinS") == grace, f"rejoin: the i message says it too ({info.get('rejoinS')})")
    s.ws.send("stats")
    s.pump(5, until=lambda: s.stats.get("pid", -1) > 0)
    pid = s.stats.get("pid")

    # Armed, then `hold off`: a close ends the session as before.
    h = arm_hold(s)
    check(bool(h and h.get("hold")) and h.get("graceS") == grace, f"rejoin: `hold` is answered with a token ({h})")
    s.texts.clear()
    s.ws.send("hold off")
    s.pump(5, until=lambda: any(t.startswith('d {"hold"') for t in s.texts))
    off = next((json.loads(t[2:]) for t in s.texts if t.startswith('d {"hold"')), None)
    check(off is not None and off.get("hold") is None, f"rejoin: `hold off` disarms it ({off})")

    # Armed again, and the socket closes: the session waits (held), the app still running.
    old_hold = h.get("hold") if h else None
    h = arm_hold(s)
    hold = (h or {}).get("hold")
    check(bool(hold) and hold != old_hold, "rejoin: arming again gives a new token")
    s.ws.send("touch down 400 900")  # a finger left down: lifted when the socket goes
    time.sleep(0.2)
    close_ws(s)
    st = wait_held(url, token, sid)
    check(bool(st) and st.get("held") is True and st.get("pid") == pid, f"rejoin: the session is held, same instance ({st and {k: st.get(k) for k in ('held', 'pid')}})")

    bad = WS(url, f"/ws?rejoin={sid}&hold={'0' * 32}", {"Origin": parts(url)[2], **({"Cookie": "apksim_token=" + token} if token else {})})
    check(bad.status == 409, f"rejoin: a wrong token is refused before the upgrade ({bad.status})")
    bad.s.close()
    if token:
        nt = WS(url, f"/ws?rejoin={sid}&hold={hold}", {"Origin": parts(url)[2]})
        check(nt.status == 401, f"rejoin: without the server's token it is refused ({nt.status})")
        nt.s.close()
    check((session_state(url, token, sid) or {}).get("held") is True, "rejoin: refused tries leave it held")
    # The lift goes out when the session is marked held and reaches the log once the instance's loop has run it, so
    # it can land after the poll that saw `held` (it did on CI): wait for it.
    end = time.time() + 5
    while True:
        status, lg = http(url, f"/api/sessions/{sid}/log", token)
        if (status == 200 and b"touch up 400 900" in lg) or time.time() > end:
            break
        time.sleep(0.2)
    check(status == 200 and b"touch up 400 900" in lg, f"rejoin: the finger left down was lifted ({status})")

    t0 = time.time()
    r = rejoin_ws(url, token, sid, hold, codec="h264")
    check(r.ws.status == 101, f"rejoin: the token takes the session back ({r.ws.status})")
    got = r.pump(20, until=lambda: len(r.frames) > 0)
    check(got, f"rejoin: frames again after {1000 * (time.time() - t0):.0f} ms")
    ri = next((json.loads(t[2:]) for t in r.texts if t.startswith("i ")), {})
    check(ri.get("id") == sid and ri.get("rejoined") is True, f"rejoin: the i message names the same session, rejoined ({ri.get('id')}, {ri.get('rejoined')})")
    check(r.texts and r.texts[0].startswith("i "), f"rejoin: the i message comes first ({r.texts[:1]})")
    if r.codec == "h264" and r.frames:
        check(r.frames[0][7], "rejoin: the first H.264 frame is a keyframe")
    r.ws.send("stats")
    r.pump(5, until=lambda: r.stats.get("pid", -1) > 0)
    check(r.stats.get("pid") == pid, f"rejoin: the same instance runs (pid {r.stats.get('pid')} was {pid})")
    n = len(r.frames)
    r.after(["drag 400 1200 400 500 300"], wait=2)
    check(len(r.frames) > n, "rejoin: input from the new socket reaches the app (frames after a drag)")
    r.pump(1.0)  # settled: a tab that asked would have its still frame by now
    check(not r.stills, f"rejoin: a socket that did not ask (no still=1) gets no still frame (the first socket asked; {len(r.stills)})")
    again = WS(url, f"/ws?rejoin={sid}&hold={hold}", {"Origin": parts(url)[2], **({"Cookie": "apksim_token=" + token} if token else {})})
    check(again.status == 409, f"rejoin: the token works once ({again.status})")
    again.s.close()

    # A hold keeps the runtime's socket, but cannot give the next tab the previous one's claim.
    input_owner(r, "status", "free")
    input_owner(r, "take", "owned")
    input_owner(r, "release", "free")
    input_owner(r, "take", "owned")
    h = arm_hold(r)
    close_ws(r)
    wait_held(url, token, sid)
    r = rejoin_ws(url, token, sid, h["hold"])
    input_owner(r, "status", "free")

    # Held, and nobody comes back: the session ends once the grace is over.
    h = arm_hold(r)
    check(bool(h and h.get("hold")), "rejoin: the rejoined tab may hold again")
    close_ws(r)
    wait_held(url, token, sid)
    time.sleep(grace + 3)
    st = session_state(url, token, sid)
    check(st is None or st.get("stopping"), f"rejoin: with no rejoin it ends after {grace} s ({st and st.get('held')})")
    late = WS(url, f"/ws?rejoin={sid}&hold={h.get('hold') if h else 'x'}", {"Origin": parts(url)[2], **({"Cookie": "apksim_token=" + token} if token else {})})
    check(late.status == 409, f"rejoin: too late is refused ({late.status})")
    late.s.close()

    # A JPEG session on a still screen: the rejoined tab still gets a picture (the last one again).
    j = Session(url, token, app, device)
    j.pump(first_frame_timeout, until=lambda: len(j.frames) > 0)
    j.pump(3)  # the screen settles: no new frames come by themselves
    jid = next((json.loads(t[2:]) for t in j.texts if t.startswith("i ")), {}).get("id")
    jh = (arm_hold(j) or {}).get("hold")
    close_ws(j)
    wait_held(url, token, jid)
    jr = rejoin_ws(url, token, jid, jh)
    got = jr.pump(10, until=lambda: len(jr.frames) > 0)
    check(jr.ws.status == 101 and got and jr.codec == "jpeg", f"rejoin: a still JPEG screen is sent again ({jr.ws.status}, {len(jr.frames)} frames, {jr.codec})")
    close_ws(jr)

    # Without a hold, a close ends the session at once, as before.
    p = Session(url, token, app, device)
    p.pump(first_frame_timeout, until=lambda: len(p.frames) > 0)
    pid2 = next((json.loads(t[2:]) for t in p.texts if t.startswith("i ")), {}).get("id")
    close_ws(p)
    end = time.time() + 10
    while time.time() < end and (session_state(url, token, pid2) or {}).get("stopping") is False:
        time.sleep(0.2)
    st = session_state(url, token, pid2)
    check(st is None or st.get("stopping"), "rejoin: a close without a hold still ends the session")


def crash_check(url, token, app, device, expect=("uncaught exception", "native crash:"), want_rec=False):
    """A session whose app crashes: the tab gets the reason and the log's last lines, and the log endpoint the tail."""
    s = Session(url, token, app, device)
    check(s.ws.status == 101, "crash app: session WebSocket open")
    s.pump(120, until=lambda: any(t.startswith("x ") for t in s.texts))
    ended = [t for t in s.texts if t.startswith("x ")]
    check(bool(ended) and any(e in ended[0] for e in expect), f"the end message says why: {ended[:1]}")
    ej = [json.loads(t[2:]) for t in s.texts if t.startswith("e {")]
    check(len(ej) == 1 and ej[0].get("reason") == "crash" and bool(ended) and ej[0].get("text") == ended[0][2:],
          f"and the structured end message says it crashed: {ej[:1]}")
    if ended and "uncaught exception" in ended[0]:
        check(bool(ej) and "." in ej[0].get("exception", "") and ":" not in ej[0].get("exception", ""),
              f"with the exception's class: {ej[0].get('exception') if ej else None}")
    rid = ej[0].get("rec") if ej else None
    sid = str(next((json.loads(t[2:]) for t in s.texts if t.startswith("i ")), {}).get("id"))
    if want_rec:
        check(bool(rid) and len(rid) == 12, f"the end message names the crash bundle: {rid}")
        if rid:
            status, body = http(url, f"/api/sessions/{sid}/recordings/{rid}", token)
            import io, zipfile
            names = zipfile.ZipFile(io.BytesIO(body)).namelist() if status == 200 else []
            check(status == 200 and "manifest.json" in names, f"and GET recordings/RID serves it ({status}, {len(body)} bytes, {names[:3]})")
            if token:
                status, _ = http(url, f"/api/sessions/{sid}/recordings/{rid}")
                check(status == 401, f"which needs the token ({status})")
    else:
        check(rid is None, f"no crash bundle is named when none was asked for: {rid}")
    logs = [t for t in s.texts if t.startswith("r log: ")]
    check(0 < len(logs) <= 50 and any("FATAL EXCEPTION" in t for t in logs), f"the log's last lines reach the tab ({len(logs)})")
    i = next((json.loads(t[2:]) for t in s.texts if t.startswith("i ")), {})
    status, body = http(url, "/api/sessions/" + str(i.get("id")) + "/log", token)
    check(status == 200 and b"FATAL EXCEPTION" in body and len(body) <= 70000, f"GET /api/sessions/ID/log has the tail ({status}, {len(body)} bytes)")
    if token:
        status, _ = http(url, "/api/sessions/" + str(i.get("id")) + "/log")
        check(status == 401, f"the log needs the token ({status})")
    status, _ = http(url, "/api/sessions/../../etc/passwd/log", token)
    check(status == 404, f"the log path takes only a session id ({status})")
    left = [f for f in os.listdir(os.environ.get("APKSIM_SERVE_LOGS", ".")) if f.startswith(("core", "hs_err"))] \
        if os.environ.get("APKSIM_SERVE_LOGS") else []
    check(not left, f"no core files or crash reports left in the logs folder ({left})")
    s.ws.s.close()


def window_check(url, token, app, a):
    """A link with delay (--ack-delay holds acks and pongs): during a drag the window grows to cover the link, up to the
    server's --in-flight (24 by default), and a video stream never drops to a keyframe, its start included. A cap below
    what the link needs shows as one of the two: as a window under the need, or (once that drop has set a pace and the
    frames have slowed to what the window carries) as the drop itself. The default before, 8, failed the second."""
    print(f"  -- the window on a {ACK_DELAY_MS} ms link during a drag")
    s = Session(url, token, app, a.device, codec="vp9,h264")
    if not s.pump(a.first_frame_timeout, until=lambda: len(s.frames) > 0):
        check(False, "first frame")
        return
    s.pump(2)

    def stats():
        s.stats = {}
        s.ws.send("stats")
        s.pump(3, until=lambda: "window" in s.stats)
        return s.stats

    k0 = stats().get("keyDrops", 0)
    s.ws.send("touch down 400 1500")
    s.pump(0.1)
    n0, t0 = len(s.frames), time.time()
    for i in range(1, 121):
        s.ws.send(f"touch move 400 {1500 - i * 8}")
        s.pump(0.008)
    fps = (len(s.frames) - n0) / (time.time() - t0)
    st = stats()  # still dragging: after it, a settling screen's slower frames lengthen the interval
    s.ws.send("touch up 400 540")
    s.pump(0.5)
    w, ping, frame = st.get("window", 0), st.get("pingRttMs", -1), st.get("frameMs", 0)
    cap = a.in_flight or 24
    need = math.ceil(ping / max(frame, 4)) + 1 if ping > 0 else 2
    print(f"     {s.codec}: drag {fps:.0f} fps; window {w}, ping {ping} ms, frames every {frame} ms (needs {need}, cap {cap}),"
          f" key drops {k0} -> {st.get('keyDrops')}")
    check(ping >= ACK_DELAY_MS * 0.9, f"the ping round trip includes the link's delay ({ping} ms)")
    check(4 < w <= cap if cap > 4 else w == cap, f"the window grew past 4 during the drag, within the cap ({w}, cap {cap})")
    # Not below what the link needs (rounded stats: one frame of slack), unless the cap is.
    check(w >= min(need - 1, cap), f"the window covers the link ({w}, needs {need}, cap {cap})")
    if s.codec in ("vp9", "h264"):
        check(st.get("keyDrops", 0) == k0, f"{s.codec}: no drop to a keyframe during the drag ({k0} -> {st.get('keyDrops')})")
    s.ws.s.close()


def finish():
    if FAILED:
        print(f"{len(FAILED)} check(s) failed")
        sys.exit(1)
    print("serve check passed")


if __name__ == "__main__":
    main()
