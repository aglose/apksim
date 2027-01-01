#!/usr/bin/env python3
"""A session moved to apksim's window and back into a tab, by the serve page itself (docs/beam.md "Out of the tab and
back"), in headless Chrome over the DevTools protocol:

    scripts/beam-attach-page-check.py [APK] [--shots DIR]   (default: the test app built in this checkout)

"Keep it in apksim's window" on a running session, the tab closed, the site opened again: the page offers the running
app instead of starting a second one, and takes it back with its state (the same process, its screen) and its frames; the
button then says so and `Stop` ends it. Out and back without leaving the tab. Stop on a session the window has: the app
runs on and the page offers it again; Start starts another beside it, and the card lists the first; a refusal leaves the
tab's own session running. A browser that cannot decode the video after all gets the same app in JPEG. A page opened with
a link, or that fills its page, leaves the app as it is; a socket refused is said to be that; an app chosen in the menu
while the page asks is not started. From the visit after that one on the browser reports the permission as not given, as it does for a
page at localhost. A state folder,
an agent and a server of its own; the window opens behind the others (APKSIM_BEAM_WINDOW, for checks only).
"""
import argparse
import base64
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, path))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


bp, pc = load("bp", "scripts/beam-parity.py"), load("pc", "scripts/beam-page-check.py")
check, until, up = pc.check, pc.until, pc.up


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apk", nargs="?", default=os.path.join(ROOT, "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
    ap.add_argument("--shots", help="a folder for a screenshot of each state")
    a = ap.parse_args()
    apksim = os.path.join(ROOT, "apksim")
    state, prof = tempfile.mkdtemp(prefix="beam-attach-page-"), tempfile.mkdtemp(prefix="beam-attach-chrome-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow", APKSIM_BEAM_WINDOW="background")
    sp, gp, cp = bp.free_port(), bp.free_port(), bp.free_port()
    url = f"http://127.0.0.1:{sp}"
    subprocess.run([apksim, "beam", "trust", "allow", url], capture_output=True, check=True, env=env)
    quiet = {"stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL, "env": env}
    procs = [subprocess.Popen([apksim, "serve", "--port", str(sp), "--allow-beam", "--beam-port", str(gp), "--apps", os.path.abspath(a.apk)], **quiet),
             subprocess.Popen([apksim, "beam", "--port", str(gp)], **quiet)]

    def sessions():
        with urllib.request.urlopen(f"http://127.0.0.1:{gp}/beam/status") as r:
            return json.load(r)["sessions"]

    try:
        check(until(lambda: up(sp, "/api/health") and up(gp, "/beam/hello"), 60), "the server and the agent answer")
        app = json.load(urllib.request.urlopen(url + "/api/apps"))[0]["id"]
        procs.append(subprocess.Popen([bp.CHROME, "--headless=new", f"--remote-debugging-port={cp}", f"--user-data-dir={prof}", "--no-first-run",
                                       "--no-default-browser-check", "--window-size=1200,1000", "about:blank"], **quiet))
        until(lambda: up(cp, "/json/version"), 30)
        cdp = bp.Cdp(cp)
        cdp.call("Browser.grantPermissions", {"permissions": ["loopbackNetwork"], "origin": url})

        def tab(query=f"?app={app}", first=""):
            t = cdp.call("Target.createTarget", {"url": "about:blank"})["targetId"]
            s = cdp.call("Target.attachToTarget", {"targetId": t, "flatten": True})["sessionId"]
            if first:  # a script that runs before the page's own
                cdp.call("Page.enable", {}, s)
                cdp.call("Page.addScriptToEvaluateOnNewDocument", {"source": first}, s)
            cdp.call("Page.navigate", {"url": f"{url}/{query}"}, s)
            return t, s

        def text(s, i):
            return cdp.ev(s, f'(e => e && !e.hidden && e.offsetParent ? e.textContent : "")(document.getElementById("{i}"))') or ""

        def click(s, i):
            cdp.ev(s, f'document.getElementById("{i}").click(); 1')

        def frames(s, more=0):
            return until(lambda: (cdp.ev(s, "typeof apksimStats === 'function' ? apksimStats().frames : 0") or 0) > more, 60)

        def shot(s, name):
            if a.shots:
                os.makedirs(a.shots, exist_ok=True)
                with open(os.path.join(a.shots, name + ".png"), "wb") as f:
                    f.write(base64.b64decode(cdp.call("Page.captureScreenshot", {"format": "png"}, s)["data"]))

        t1, s1 = tab()
        check(frames(s1) and cdp.ev(s1, "ws.onMac === true"), "the site's app starts on this Mac")
        until(lambda: sessions() and sessions()[0]["pid"] > 0, 10)
        pid = sessions()[0]["pid"]
        check(text(s1, "toWindow") == "Keep it in apksim's window", f"a session on this Mac may go to its window ({text(s1, 'toWindow')!r})")
        cdp.ev(s1, 'send("open apksim://network"); 1')
        time.sleep(1)

        click(s1, "toWindow")
        check(until(lambda: text(s1, "toWindow") == "Take it back into this tab", 10) and sessions()[0]["detached"], "it goes, and the button turns round")
        shot(s1, "1-in-window")
        click(s1, "toWindow")
        check(until(lambda: text(s1, "toWindow") == "Keep it in apksim's window", 10) and not sessions()[0]["detached"], "and comes back in the same tab")
        click(s1, "toWindow")
        until(lambda: sessions()[0]["detached"], 10)
        cdp.call("Target.closeTarget", {"targetId": t1})
        check(until(lambda: sessions() and not sessions()[0]["tab"], 10) and sessions()[0]["pid"] == pid, "with the tab closed the app runs on")

        # A browser that says it decodes the video and then does not: what it could not show must not count as shown.
        t0, s0 = tab()
        until(lambda: "running in apksim's window" in text(s0, "overlayText"), 20)
        cdp.ev(s0, """window.VideoDecoder = class { constructor(i) { this.i = i; this.state = "unconfigured"; } configure() { this.state = "configured"; }
          decode() { setTimeout(() => { if (this.state === "closed") return; this.state = "closed"; this.i.error(new DOMException("no", "NotSupportedError")); }, 50); }
          close() { this.state = "closed"; } }; 1""")
        click(s0, "overlayBtn")
        check(frames(s0) and until(lambda: not sessions()[0]["detached"], 10) and cdp.ev(s0, "mode") == "jpeg" and len(sessions()) == 1 and sessions()[0]["pid"] == pid,
              f"a tab that cannot decode the video takes the same app back in JPEG ({cdp.ev(s0, 'mode')}, {[x['pid'] == pid for x in sessions()]})")
        click(s0, "toWindow")
        until(lambda: sessions()[0]["detached"], 10)
        cdp.call("Target.closeTarget", {"targetId": t0})
        until(lambda: not sessions()[0]["tab"], 10)

        # Another app chosen while the page still asks what is in the window: that starts nothing by itself.
        t0, s0 = tab(first="""const plain = window.fetch; window.fetch = (u, o) => String(u).endsWith("/beam/detached")
          ? (window.asked = true, new Promise(r => setTimeout(r, 2000)).then(() => plain(u, o))) : plain(u, o);""")
        until(lambda: cdp.ev(s0, "window.asked === true"), 20)
        cdp.ev(s0, '$("app").add(new Option("other", "other")); $("app").value = "other"; $("app").onchange(); 1')
        time.sleep(3)
        check(cdp.ev(s0, "startGen === 0 && !ws") and len(sessions()) == 1, "another app chosen while the page asks is not started without Start")
        cdp.call("Target.closeTarget", {"targetId": t0})

        # Opened with a link, by a browser that fills its page: neither changes the app that is taken back. Refused at the
        # socket (another tab had it first, say), the page says that, not that the app runs on.
        t0, s0 = tab(f"?app={app}&open=apksim%3A%2F%2Fslot")
        check(until(lambda: "Open goes to the link" in text(s0, "overlayText"), 20), f"a page opened with a link says how to go there ({text(s0, 'overlayText')!r})")
        device = sessions()[0]["device"]
        cdp.ev(s0, """prefFit("fill"); window.plain = window.fetch; window.fetch = (u, o) => String(u).endsWith("/beam/start")
          ? Promise.resolve(new Response('{"token":"none"}')) : plain(u, o); 1""")
        click(s0, "overlayBtn")
        check(until(lambda: "Could not take it back" in text(s0, "overlayText"), 10) and text(s0, "overlayBtn") == "Try again" and sessions()[0]["detached"],
              f"a socket the agent refuses is said to be that ({text(s0, 'overlayText')!r})")
        cdp.ev(s0, "window.fetch = plain; 1")
        if text(s0, "overlayBtn"):
            click(s0, "overlayBtn")
        check(frames(s0) and until(lambda: not sessions()[0]["detached"], 10) and sessions()[0]["pid"] == pid, "and Try again takes it back")
        time.sleep(1)
        check(cdp.ev(s0, "apksimFill().sends") == 0 and text(s0, "fitMode") and cdp.ev(s0, '$("fitMode").value') == "device" and sessions()[0]["device"] == device,
              f"in the size it had, not the page's ({cdp.ev(s0, 'JSON.stringify(apksimFill())')})")
        cdp.ev(s0, 'localStorage.removeItem("apksim.fit"); 1')
        click(s0, "toWindow")
        until(lambda: sessions()[0]["detached"], 10)
        cdp.call("Target.closeTarget", {"targetId": t0})
        until(lambda: not sessions()[0]["tab"], 10)

        # A page served from this Mac (localhost, a tunnel) is never asked for the permission: it stays "prompt" for good.
        t0, s0 = tab("")
        until(lambda: "Take" in text(s0, "detachedList"), 20)
        cdp.ev(s0, 'pref("mac"); 1')
        cdp.call("Target.closeTarget", {"targetId": t0})
        cdp.call("Browser.resetPermissions")
        t2, s2 = tab()
        permission = cdp.ev(s2, "navigator.permissions.query({name: 'loopback-network'}).then(p => p.state)")
        check(permission == "prompt", f"from here on the browser has not been given the permission, as on a page at localhost ({permission})")
        check(until(lambda: "running in apksim's window" in text(s2, "overlayText"), 20), f"the site opened again offers it ({text(s2, 'overlayText')!r})")
        time.sleep(1)
        check(len(sessions()) == 1 and cdp.ev(s2, "ws === undefined || ws === null"), "and starts no second one")
        check("Take" in text(s2, "detachedList"), f"a card lists it too ({text(s2, 'detachedList')!r})")
        shot(s2, "2-offered")
        click(s2, "overlayBtn")
        check(frames(s2) and until(lambda: not sessions()[0]["detached"], 10), "taken back, its frames are in the tab")
        check(len(sessions()) == 1 and sessions()[0]["pid"] == pid, "the same process")
        check(until(lambda: text(s2, "toWindow") == "Keep it in apksim's window", 5) and not text(s2, "detachedList"), "the button and the card say so")
        check(cdp.ev(s2, "mode") == "h264", f"in H.264, as at a start ({cdp.ev(s2, 'mode')})")
        time.sleep(1)
        shot(s2, "3-back")
        n = cdp.ev(s2, "apksimStats().frames")
        cdp.ev(s2, 'send("open apksim://slot"); 1')
        check(frames(s2, n), "it takes input and shows what changes")

        click(s2, "toWindow")
        until(lambda: sessions()[0]["detached"], 10)
        click(s2, "stop")
        check("Running on in apksim's window" in text(s2, "overlayText") and until(lambda: "Take" in text(s2, "detachedList"), 10),
              f"Stop in the tab leaves it to the window, and says so ({text(s2, 'overlayText')!r})")
        shot(s2, "4-left")
        click(s2, "start")
        check(until(lambda: len(sessions()) == 2, 30) and frames(s2), "Start starts another beside it")
        subprocess.run([apksim, "beam", "trust", "deny", url], capture_output=True, check=True, env=env)
        n = cdp.ev(s2, "apksimStats().frames")
        cdp.ev(s2, 'document.querySelector("#detachedList button").click(); 1')
        time.sleep(2)
        cdp.ev(s2, 'send("open apksim://slot"); 1')
        check(len(sessions()) == 2 and frames(s2, n) and cdp.ev(s2, "!ended"), "one the Mac's owner refuses leaves the tab's own session running")
        subprocess.run([apksim, "beam", "trust", "allow", url], capture_output=True, check=True, env=env)
        cdp.ev(s2, "listDetached(); 1")
        until(lambda: "Take" in text(s2, "detachedList"), 10)
        cdp.ev(s2, 'document.querySelector("#detachedList button").click(); 1')
        check(until(lambda: len(sessions()) == 1 and sessions()[0]["pid"] == pid and not sessions()[0]["detached"], 40),
              f"the card's button takes the first back, in place of that one ({[(x['pid'] == pid, x['detached']) for x in sessions()]})")
        # The site opened with no app named: the card alone, and what it takes back is the page's app from then on.
        until(lambda: text(s2, "toWindow") == "Keep it in apksim's window", 10)
        click(s2, "toWindow")
        until(lambda: sessions()[0]["detached"], 10)
        cdp.call("Target.closeTarget", {"targetId": t2})
        until(lambda: not sessions()[0]["tab"], 10)
        _, s3 = tab("")
        check(until(lambda: "Take" in text(s3, "detachedList"), 20) and cdp.ev(s3, "state.app") == "", "a page with no app chosen lists it")
        subprocess.run([apksim, "beam", "trust", "deny", url], capture_output=True, check=True, env=env)
        cdp.ev(s3, 'document.querySelector("#detachedList button").click(); 1')
        until(lambda: "Could not take it back" in text(s3, "overlayText"), 10)
        box = cdp.ev(s3, """(() => { const b = $("bezel").getBoundingClientRect(), s = $("stage").getBoundingClientRect();
          return [b.top - s.top, b.left - s.left, s.bottom - b.bottom, s.right - b.right].map(Math.round); })()""")
        check(text(s3, "overlayText") and min(box) >= 0, f"refused before anything was shown: the empty screen stays in its place (room around it: {box})")
        subprocess.run([apksim, "beam", "trust", "allow", url], capture_output=True, check=True, env=env)
        cdp.ev(s3, "listDetached(); 1")
        until(lambda: "Take" in text(s3, "detachedList"), 10)
        cdp.ev(s3, 'document.querySelector("#detachedList button").click(); 1')
        check(frames(s3) and until(lambda: not sessions()[0]["detached"], 10) and cdp.ev(s3, "state.app") == app, "and has its app chosen once it is back")
        click(s3, "stop")
        check(until(lambda: not sessions(), 30) and text(s3, "overlayBtn") == "Start again", "Stop then ends it, as for any session in a tab")
    finally:
        for p in reversed(procs):
            p.terminate()
        for p in procs:
            try:
                p.wait(15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(10)
        subprocess.run([apksim, "--stop-standbys"], capture_output=True, env=env)
        shutil.rmtree(prof, ignore_errors=True)
        shutil.rmtree(state, ignore_errors=True)
    print("beam attach page check", "passed" if pc.OK else "FAILED")
    sys.exit(0 if pc.OK else 1)


if __name__ == "__main__":
    main()
