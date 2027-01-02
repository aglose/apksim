#!/usr/bin/env python3
"""The app's sound in the page (docs/serve.md "Sound"), on a running `apksim serve`, in Chrome over the DevTools protocol.

    scripts/audio-page-check.py URL [--app ID] [--token FILE] [--headed]

Opens the page twice on the test app, one page at a time: with ?audiocodec=pcm (16-bit PCM, as before), then as it is
(it probes WebCodecs' AudioDecoder and asks for Opus). In each it ticks the Sound box, plays the Settings tab's clip (a
tone) and records what the page hands Web Audio (audioPlay): the page must have played PCM or Opus as asked (decoded
packets, no decoder error), few buffers dropped as late, and what it played must be the clip's tone: pitch within 1%
of the PCM page's, level within 1 dB, SINAD at least 20 dB, over a second of the longest run of buffers joined end to
end, past its first 200 ms (a new decoder's first packet starts from silence). How far ahead of the audio clock each
buffer was scheduled is printed for both. Needs Chrome (as still-page-check.py).
"""
import argparse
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


def tone(x, rate):
    """(pitch, level in dBFS, SINAD) of samples in -1..1: a sine fitted at the zero-crossing pitch."""
    z = [i for i in range(1, len(x)) if x[i - 1] < 0 <= x[i]]
    pitch = (len(z) - 1) * rate / (z[-1] - z[0]) if len(z) > 2 else 0
    hz = pitch or 1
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
    rms = math.sqrt(sum(v * v for v in x) / max(1, len(x)))
    return pitch, 20 * math.log10(rms + 1e-12), 10 * math.log10(fit / (res + 1e-12))


# Wraps the page's audioPlay: each buffer it schedules, its start (s, the context's clock), how far ahead of the context's
# time it was scheduled, its rate, and its first channel (at most 8 s of it kept).
RECORD = """(() => {
  window.played = [];
  const orig = audioPlay;
  audioPlay = function (ctx, track, presented, buf) {
    const before = audioTracks.get(track);
    orig(ctx, track, presented, buf);
    const at = audioTracks.get(track);
    if (at !== undefined && at !== before) {
      const kept = window.played.reduce((n, p) => n + p.n, 0);
      window.played.push({ start: at - buf.duration, ahead: Math.round((at - buf.duration - ctx.currentTime) * 1000), rate: buf.sampleRate,
        n: buf.length, s: kept < 8 * 48000 ? Array.from(buf.getChannelData(0)) : [] });
    }
  };
  return true;
})()"""
PLAY = """(async () => {
  const wait = ms => new Promise(r => setTimeout(r, ms));
  for (const [c, ms] of [["touch down 130 1690", 0], ["touch up 130 1690", 1000], ["touch down 515 1690", 0], ["touch up 515 1690", 1200],
                         ["wheel 411 900 -20", 1000], ["tap-text Play clip", 0]]) { send(c); await wait(ms); }
  return true;
})()"""


def longest_run(played):
    """The samples of the longest run of buffers each starting where the last one ended (within 1 ms), and its rate."""
    best, run = [], []
    for p in played:
        if run and (abs(p["start"] - (run[-1]["start"] + run[-1]["n"] / run[-1]["rate"])) > 0.001 or p["rate"] != run[-1]["rate"] or not p["s"]):
            run = []
        if p["s"]:
            run.append(p)
        if sum(q["n"] for q in run) > sum(q["n"] for q in best):
            best = list(run)
    return [v for p in best for v in p["s"]], (best[0]["rate"] if best else 48000)


ap = argparse.ArgumentParser()
ap.add_argument("url")
ap.add_argument("--app")
ap.add_argument("--token", help="the server's token file (a server not on loopback)")
ap.add_argument("--headed", action="store_true")
a = ap.parse_args()
url = a.url.rstrip("/")
token = open(a.token).read().strip() if a.token else None
auth = {"Authorization": "Bearer " + token} if token else {}
app = a.app or json.loads(urllib.request.urlopen(urllib.request.Request(url + "/api/apps", headers=auth)).read())[0]["id"]
tmp = tempfile.mkdtemp(prefix="audio-page-check-")
cp = bp.free_port()
chrome = subprocess.Popen([bp.CHROME, f"--remote-debugging-port={cp}", f"--user-data-dir={tmp}", "--no-first-run", "--no-default-browser-check",
                           "--autoplay-policy=no-user-gesture-required", "--window-size=1000,1400", *([] if a.headed else ["--headless=new"]), "about:blank"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
results = {}
try:
    until(lambda: urllib.request.urlopen(f"http://127.0.0.1:{cp}/json/version").status == 200, 20)
    cdp = bp.Cdp(cp)
    if token:
        t = cdp.call("Target.createTarget", {"url": f"{url}/?token={token}"})
        time.sleep(2)
        cdp.call("Target.closeTarget", {"targetId": t["targetId"]})
    for name, extra in (("pcm", "&audiocodec=pcm"), ("opus", "")):
        t = cdp.call("Target.createTarget", {"url": "about:blank", "newWindow": True})
        s = cdp.call("Target.attachToTarget", {"targetId": t["targetId"], "flatten": True})["sessionId"]
        cdp.call("Page.navigate", {"url": f"{url}/?app={app}{extra}"}, s)
        audio = lambda: json.loads(cdp.ev(s, "JSON.stringify(window.apksimAudio())"))
        ok = until(lambda: json.loads(cdp.ev(s, "JSON.stringify(window.apksimStats())"))["frames"] > 0, 120)
        check(bool(ok), f"{name}: the page streams the session")
        print(f"     {name}: the page {'decodes' if audio()['opus'] else 'does not decode'} Opus")
        cdp.ev(s, RECORD)
        cdp.ev(s, "(() => { const b = document.getElementById('sound'); b.checked = true; b.dispatchEvent(new Event('change')); return true; })()")
        until(lambda: audio()["state"] == "running", 10)
        cdp.ev(s, PLAY, timeout=30)
        time.sleep(6)
        st = audio()
        played = json.loads(cdp.ev(s, "JSON.stringify(window.played)"))
        print(f"     {name}: {json.dumps(st)}; {len(played)} buffers played")
        results[name] = (st, played)
        cdp.call("Target.closeTarget", {"targetId": t["targetId"]})
        time.sleep(1)
    st, played = results["pcm"]
    check(st["codec"] == "pcm" and st["chunks"] > 50 and st["packets"] == 0, "the page with ?audiocodec=pcm plays PCM chunks and no Opus")
    pcm_x, pcm_rate = longest_run(played)
    pp, pl, ps = tone(pcm_x[pcm_rate // 5: pcm_rate // 5 + pcm_rate], pcm_rate)
    print(f"     PCM page: the tone at {pp:.1f} Hz, {pl:.2f} dBFS, SINAD {ps:.1f} dB over {len(pcm_x) / pcm_rate:.2f} s joined")
    st, played = results["opus"]
    check(st["opus"] and st["codec"] == "opus" and st["packets"] > 50 and st["decoded"] >= st["packets"] - 5 and st["decodeErrors"] == 0,
          f"the page plays Opus: {st['packets']} packets, {st['decoded']} decoded, {st['decodeErrors']} errors")
    check(st["dropped"] <= max(3, st["packets"] // 20), f"few late ({st['dropped']} dropped)")
    ox, orate = longest_run(played)
    op_, ol, os_ = tone(ox[orate // 5: orate // 5 + orate], orate)
    print(f"     Opus page: the tone at {op_:.1f} Hz, {ol:.2f} dBFS, SINAD {os_:.1f} dB over {len(ox) / orate:.2f} s joined")
    check(pp > 0 and abs(op_ - pp) < pp * 0.01, f"the Opus page plays the PCM page's tone ({op_:.1f} against {pp:.1f} Hz)")
    check(abs(ol - pl) < 1, f"at its level within 1 dB ({ol:.2f} against {pl:.2f} dBFS)")
    check(os_ >= 20, f"SINAD at least 20 dB ({os_:.1f})")
    for name in ("pcm", "opus"):
        ahead = sorted(p["ahead"] for p in results[name][1])
        if ahead:
            print(f"     {name}: scheduled ahead of the context's time (ms): min {ahead[0]}, p10 {ahead[len(ahead) // 10]}, p50 {ahead[len(ahead) // 2]}")
finally:
    chrome.terminate()
    try:
        chrome.wait(10)
    except subprocess.TimeoutExpired:
        chrome.kill()
    shutil.rmtree(tmp, ignore_errors=True)
sys.exit(0 if OK else 1)
