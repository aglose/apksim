#!/usr/bin/env python3
"""Record Home -> Trips -> rename on a token-protected serve, then take control before the rename.

    scripts/takeover-check.py URL --token FILE [--chrome]

The first app must be the test app. Needs --allow-rec. The source session closes first, as it does when
opening the trace in the same tab, so even --max 1 suffices.
"""
import argparse
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tempfile
import time
import urllib.parse
import zipfile


def module(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


sc = module("serve-check")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("url")
parser.add_argument("--token", required=True)
parser.add_argument("--disabled-url", help="a second server with the same token and recording disabled")
parser.add_argument("--chrome", action="store_true", help="also check the report and viewer in headless Chrome")
args = parser.parse_args()
url = args.url.rstrip("/")
token = Path(args.token).read_text().strip()
app = json.loads(sc.http(url, "/api/apps", token)[1])[0]["id"]


def reply(s, cmd, prefix, seconds=15):
    start = len(s.texts)
    s.ws.send(cmd)
    if not s.pump(seconds, lambda: any(t.startswith(prefix) for t in s.texts[start:])):
        raise RuntimeError(f"{cmd}: {s.texts[-4:]}")
    return next(t for t in s.texts[start:] if t.startswith(prefix))


def tap(s, name):
    for _ in range(30):
        if reply(s, "tap-text " + name, "r tap-text: ").startswith("r tap-text: tapped "):
            print("tapped", name, flush=True)
            return
        s.pump(0.2)
    raise RuntimeError("did not find " + name)


def wait_end(sid):
    for _ in range(120):
        if not sc.session_state(url, token, sid):
            return
        time.sleep(0.25)
    raise RuntimeError("previous session did not exit")


def record():
    s = sc.Session(url, token, app, "phone")
    try:
        assert s.pump(90, lambda: len(s.frames) > 0), s.texts[-4:]
        sid = next(json.loads(t[2:])["id"] for t in s.texts if t.startswith("i "))
        s.pump(1)
        reply(s, "rec on input net", "r rec:")
        s.pump(1)
        s.ws.send("touch down 300 1690")
        s.ws.send("touch up 300 1690")
        s.pump(1)
        tap(s, "Italian vacation")
        s.pump(1)
        rid = reply(s, "rec save 60", "r rec: saved ").split()[-1]
        for _ in range(60):
            st, data = sc.http(url, f"/api/sessions/{sid}/recordings/{rid}", token)
            if st == 200:
                return sid, rid, data
            time.sleep(0.25)
        raise RuntimeError("the recording did not arrive")
    finally:
        sc.close_ws(s)


def cutoff(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        man = json.loads(z.read("manifest.json"))
        down = [e["w"] for e in map(json.loads, z.read("input.jsonl").splitlines()) if e.get("ev") == "down"]
        assert len(down) == 2, down
        return down[-1] - 1, man["checkpoint"]["wall"], "network.har" in z.namelist()


def check():
    if args.disabled_url:
        assert sc.http(args.disabled_url, "/trace", token)[0] == 403
        blocked = sc.Session(args.disabled_url, token, app, None, path=f"/ws?app={app}&replay=invalid")
        assert blocked.ws.status == 403
        blocked.ws.s.close()
    assert sc.http(url, "/trace")[0] == 401
    assert sc.http(url, "/trace", token)[0] == 200
    sid, rid, data = record()
    selected, start, har = cutoff(data)
    assert har
    until = selected - start
    path = f"/ws?app={app}&replay={sid}.{rid}&replayNetwork=recorded&until="
    wait_end(sid)
    refused = sc.Session(url, None, app, None, path=path + "0")
    assert refused.ws.status == 401
    refused.ws.s.close()
    for value, why in [("-1", "invalid recording"), ("9999999999", "past the recording")]:
        s = sc.Session(url, token, app, None, path=path + value)
        try:
            s.pump(30)
            assert not s.frames and any(why in t for t in s.texts), s.texts[-4:]
        finally:
            sc.close_ws(s)
        for t in s.texts:
            if t.startswith("i "):
                wait_end(json.loads(t[2:])["id"])
    for network in ("recorded", "handoff"):
        s = sc.Session(url, token, app, None, path=path.replace("recorded", network) + str(until))
        try:
            # Even a command sent before launch cannot navigate away from the recorded screen.
            s.ws.send("home")
            assert s.pump(90, lambda: len(s.frames) > 0), s.texts[-4:]
            assert "r replay complete, live input enabled" in s.texts, s.texts[-4:]
            net = reply(s, "rec on net", "r rec:")
            assert ("replaying" if network == "recorded" else "capturing") in net, net
            tap(s, "Italian vacation")
            tap(s, "Roman vacation")
            print(f"ok ({network}): reached Trips before the recorded rename and renamed the trip with live input")
        finally:
            sc.close_ws(s)
        wait_end(next(json.loads(t[2:])["id"] for t in s.texts if t.startswith("i ")))


def page(profile):
    bp = module("beam-parity")
    port = bp.free_port()
    proc = subprocess.Popen([bp.CHROME, f"--remote-debugging-port={port}", f"--user-data-dir={profile}",
                             "--no-first-run", "--no-default-browser-check", "--headless=new", "--window-size=1300,980",
                             "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(80):
            try:
                cdp = bp.Cdp(port)
                break
            except OSError:
                time.sleep(0.25)
        else:
            raise RuntimeError("Chrome did not start")
        cdp.call("Browser.setDownloadBehavior", {"behavior": "deny"})
        target = cdp.call("Target.createTarget", {"url": "about:blank"})
        tab = cdp.call("Target.attachToTarget", {"targetId": target["targetId"], "flatten": True})["sessionId"]

        def ev(js):
            return cdp.ev(tab, js)

        def wait(js, seconds=30):
            end = time.time() + seconds
            while time.time() < end:
                try:
                    if ev(js):
                        return
                except RuntimeError:
                    pass  # navigating
                time.sleep(0.2)
            raise RuntimeError(js + ": " + ev("document.body.innerText.slice(-500)"))

        cdp.call("Page.navigate", {"url": f"{url}/?token={token}&app={app}&codec=jpeg"}, tab)
        wait("window.apksimStats().frames > 0", 90)
        time.sleep(1.5)
        ev("send('touch down 300 1690'); send('touch up 300 1690')")
        time.sleep(1.5)
        ev("send('tap-text Italian vacation')")
        wait("$('log').textContent.includes('tap-text: tapped')")
        time.sleep(1)
        ev("$('reportBtn').click()")
        wait("!$('reportTrace').hidden")
        q = urllib.parse.parse_qs(urllib.parse.urlsplit(ev("$('reportTrace').href")).query)
        data = sc.http(url, f"/api/sessions/{q['session'][0]}/recordings/{q['rec'][0]}", token)[1]
        selected, _, har = cutoff(data)
        ev("$('reportTrace').click()")
        wait("window.__trace && window.__trace.summary().input >= 4")
        ev(f"window.__trace.setTime({selected})")
        assert ev("document.getElementById('goLive').disabled") == (not har)
        if not har:
            ev("const net = document.getElementById('replayNet'); net.value = 'live'; net.onchange()")
        ev("document.getElementById('goLive').click()")
        wait("window.apksimStats().frames > 0 && $('log').textContent.includes('replay complete')", 90)
        ev("send('tap-text Italian vacation')")
        wait("$('log').textContent.includes('tap-text: tapped')")
        time.sleep(1)
        ev("send('tap-text Roman vacation')")
        wait("$('log').textContent.split('tap-text: tapped').length === 3")
        print("ok: downloaded a report, scrubbed in Chrome, took control in the same tab and renamed the trip")
    finally:
        proc.terminate()
        proc.wait(timeout=15)


check()
if args.chrome:
    with tempfile.TemporaryDirectory(prefix="apksim-takeover-") as profile:
        page(profile)
