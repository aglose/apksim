#!/usr/bin/env python3
"""Still frames in the page (docs/serve.md "Stream"), on a running `apksim serve`, in Chrome over the DevTools protocol.

    scripts/still-page-check.py URL [--app ID] [--token FILE] [--no-shot] [--headed]

Opens two pages on the same app in turn, shown 1:1 (so frames are full size): one with still=0 (H.264 alone), then one
as the page is (it asks for still frames). Once each has settled, reads its canvas: the page must have drawn a still frame,
and its canvas must be exactly the screen, `shot` read with ctl.py (the bars aside: `shot` has the app's pixels, the
stream has the bars drawn in), where the H.264 page's canvas is only close to it (its PSNR is printed). --no-shot (a
server in a container, which ctl.py cannot reach) compares the two canvases instead. Then a tap: the page goes on
with video and draws a still again once the screen settles. Needs Chrome (as viewport-page-check.py).
"""
import argparse
import base64
import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("bp", os.path.join(ROOT, "scripts", "beam-parity.py"))
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)
OK = True


def check(c, what):
    global OK
    print(("ok   " if c else "FAIL ") + what, flush=True)
    OK = OK and bool(c)


def until(f, seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            v = f()
            if v:
                return v
        except Exception:
            pass
        time.sleep(0.2)
    return None


def png_rgb(data):
    # still-frame-check.py's decoder, without running that script (it connects to an instance as it loads).
    src = open(os.path.join(ROOT, "scripts", "still-frame-check.py")).read()
    start, end = src.index("def png_rgb"), src.index("def psnr")
    ns = {}
    exec("import struct, zlib\n" + src[start:end], ns)
    return ns["png_rgb"](data)


def psnr(x, y, w, y0, y1):
    """PSNR of two RGB images of width w over rows y0..y1."""
    a, b = x[y0 * w * 3:y1 * w * 3], y[y0 * w * 3:y1 * w * 3]
    se = sum((p - q) ** 2 for p, q in zip(a, b))
    return math.inf if se == 0 else 10 * math.log10(255 ** 2 * len(a) / se)


ap = argparse.ArgumentParser()
ap.add_argument("url")
ap.add_argument("--app")
ap.add_argument("--token", help="the server's token file (a server not on loopback)")
ap.add_argument("--no-shot", action="store_true")
ap.add_argument("--headed", action="store_true")
a = ap.parse_args()
url = a.url.rstrip("/")
token = open(a.token).read().strip() if a.token else None
auth = {"Authorization": "Bearer " + token} if token else {}
app = a.app or json.loads(urllib.request.urlopen(urllib.request.Request(url + "/api/apps", headers=auth)).read())[0]["id"]
tmp = tempfile.mkdtemp(prefix="still-page-check-")
cp = bp.free_port()
chrome = subprocess.Popen([bp.CHROME, f"--remote-debugging-port={cp}", f"--user-data-dir={tmp}", "--no-first-run", "--no-default-browser-check",
                           "--window-size=1400,2100", *([] if a.headed else ["--headless=new"]), "about:blank"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
CANVAS = """(() => { const d = ctx.getImageData(0, 0, canvas.width, canvas.height).data; const rgb = new Uint8Array(d.length / 4 * 3);
  for (let i = 0, j = 0; i < d.length; i += 4) { rgb[j++] = d[i]; rgb[j++] = d[i + 1]; rgb[j++] = d[i + 2]; }
  let s = ""; for (let i = 0; i < rgb.length; i += 32768) s += String.fromCharCode.apply(null, rgb.subarray(i, i + 32768));
  return JSON.stringify([canvas.width, canvas.height, btoa(s)]); })()"""
# A cheap digest of the canvas (every 7th byte summed with its position), to tell when it stops changing.
DIGEST = """(() => { const d = ctx.getImageData(0, 0, canvas.width, canvas.height).data; let h = 0;
  for (let i = 0; i < d.length; i += 7) h = (h * 31 + d[i]) | 0; return canvas.width + "x" + canvas.height + ":" + h; })()"""
try:
    until(lambda: urllib.request.urlopen(f"http://127.0.0.1:{cp}/json/version").status == 200, 20)
    cdp = bp.Cdp(cp)
    pages = {}
    if token:  # the token link sets the page's cookie, for every tab of this browser
        t = cdp.call("Target.createTarget", {"url": f"{url}/?token={token}"})
        time.sleep(2)
        cdp.call("Target.closeTarget", {"targetId": t["targetId"]})
    stats = lambda n: json.loads(cdp.ev(pages[n], "JSON.stringify(window.apksimStats())"))

    def settled(n, quiet=1.5, limit=20):
        """Waits until the page's frame and still counts and its canvas have not changed for `quiet` seconds (a fixed
        wait read a canvas mid-settle), at most `limit` seconds."""
        last, since, end = None, time.time(), time.time() + limit
        while time.time() < end:
            st = stats(n)
            now = (st["frames"], st["stills"], st.get("stillsIn"), cdp.ev(pages[n], DIGEST))
            if now != last:
                last, since = now, time.time()
            elif time.time() - since >= quiet:
                return True
            time.sleep(0.25)
        print(f"     {n}: not settled after {limit} s: {stats(n)}")
        return False

    def counters(n):
        st = stats(n)
        return {k: st.get(k) for k in ("frames", "stills", "stillsIn", "stillsDropped", "stillsFailed", "stillsWaited")}
    img, targets = {}, {}
    # One page at a time: headless Chrome stops drawing (requestAnimationFrame) in a window another one covers.
    for name, extra in (("h264", "&still=0"), ("still", "")):
        t = cdp.call("Target.createTarget", {"url": "about:blank", "newWindow": True})
        s = cdp.call("Target.attachToTarget", {"targetId": t["targetId"], "flatten": True})["sessionId"]
        cdp.call("Emulation.setDeviceMetricsOverride", {"width": 1400, "height": 2100, "deviceScaleFactor": 1, "mobile": False}, s)
        cdp.call("Page.navigate", {"url": f"{url}/?app={app}&codec=h264{extra}"}, s)
        pages[name], targets[name] = s, t["targetId"]
        ok = until(lambda: stats(name)["frames"] > 0, 120)
        log = "" if ok else cdp.ev(s, "document.getElementById('log').textContent.slice(-300)")
        check(ok, f"{name}: the page streams the session" + ("" if ok else f" ({stats(name)}, {log!r})"))
        if name == "still":
            st = until(lambda: (lambda x: x if x["stills"] > 0 else None)(stats("still")), 20) or stats("still")
            print("   ", {k: st.get(k) for k in ("width", "height", "streamWidth", "streamHeight", "codec", "frames", "stills",
                                           "stillsIn", "stillsDropped", "stillsFailed", "stillsWaited")})
            check(st["codec"] == "h264" and st["stills"] > 0, f"the page draws a still frame once the screen settles ({st['stills']})")
        settled(name)
        if name == "h264":
            check(stats("h264")["stills"] == 0, "the page with still=0 draws none")
        w, h, b = json.loads(cdp.ev(s, CANVAS))
        img[name] = (w, h, base64.b64decode(b))
        if name == "h264":
            cdp.call("Target.closeTarget", {"targetId": t["targetId"]})
    W, H = img["still"][0], img["still"][1]
    # The bars are drawn into the stream, not into `shot`: rows between them only (status bar 24 dp, navigation 48 dp).
    density = W / 411 if W else 2
    y0, y1 = int(30 * density), H - int(56 * density)
    if not a.no_shot:
        pid = json.loads(cdp.ev(pages["still"], "JSON.stringify(window.apksimSession || {})")).get("pid")
        shot = os.path.join(tmp, "shot.png")
        out = subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "ctl.py"), f"@{pid}", f"shot {shot}"], capture_output=True, text=True)
        sw, sh, ref = png_rgb(open(shot, "rb").read())
        check((sw, sh) == (W, H), f"the canvas is the screen's size ({W}x{H}, shot {sw}x{sh})")
        p_still = psnr(img["still"][2], ref, W, y0, y1)
        p_video = psnr(img["h264"][2], ref, W, y0, y1) if img["h264"][:2] == (W, H) else float("nan")
        print(f"     against shot, rows {y0}-{y1}: still page {p_still:.2f} dB, H.264 page {p_video:.2f} dB")
        check(p_still == math.inf, f"the page shows the still exactly: every pixel as shot ({p_still:.2f} dB)")
        if p_still != math.inf:
            sess = json.loads(urllib.request.urlopen(urllib.request.Request(url + "/api/status", headers=auth)).read()).get("sessions", [])
            print("     page:", counters("still"), stats("still"), "server:", [{k: x.get(k) for k in ("stillsSent", "stillsDropped", "framesSent", "keyDrops", "window")} for x in sess])
    else:
        p = psnr(img["h264"][2], img["still"][2], W, y0, y1)
        print(f"     H.264 page against the still page, rows {y0}-{y1}: {p:.2f} dB")
    print("RESULT-STILL-PAGE " + json.dumps({"w": W, "h": H, "h264Db": None if a.no_shot else round(p_video, 2)}))
    # A tap (the Settings tab): video, then a still again.
    n0 = stats("still")["stills"]
    f0 = stats("still")["frames"]
    r = json.loads(cdp.ev(pages["still"], "JSON.stringify((b => [b.left, b.top, b.width, b.height])(canvas.getBoundingClientRect()))"))
    x, yy = r[0] + r[2] * 515 / 822, r[1] + r[3] * 1690 / 1782
    for kind in ("mousePressed", "mouseReleased"):
        cdp.call("Input.dispatchMouseEvent", {"type": kind, "x": x, "y": yy, "button": "left", "clickCount": 1}, pages["still"])
    st = until(lambda: (lambda x: x if x["stills"] > n0 else None)(stats("still")), 10) or stats("still")
    ok = st["frames"] > f0 and st["stills"] > n0
    check(ok, f"after a tap, video frames ({st['frames'] - f0}) and a still again ({st['stills'] - n0})"
          + ("" if ok else f" {counters('still')}"))
    print("RESULT-STILL-COUNTERS " + json.dumps(counters("still")))
finally:
    chrome.terminate()
    try:
        chrome.wait(10)
    except subprocess.TimeoutExpired:
        chrome.kill()
    shutil.rmtree(tmp, ignore_errors=True)
sys.exit(0 if OK else 1)
