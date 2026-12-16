#!/usr/bin/env python3
"""Getting apksim from the serve page (`serve --allow-beam --offer-install`, docs/serve.md "Run on this Mac"), in Chrome
over the DevTools protocol:

    scripts/beam-onboard-check.py [APK] [--ports N]   (default work/testapp.apk; N..N+4, default free ports)

A Mac visitor with no apksim, on a page whose browser has not been asked for apps on this device: the "Run it on your
Mac" card is hidden at first and shown once the server's session has run a while, with the install commands the README
documents, and nothing reaches the agent's port meanwhile (a listener there counts connections); "shown" is drawn (not
just without the hidden attribute), and nothing the page hides is drawn. Not shown with `?install=0`, in an embedded
page, to a browser that says it is not on a Mac or does not know the loopback-network permission (Safari, Firefox: the
query made to throw), to a visitor who refused that permission after the page loaded (the query made to say so), nor by
a server without `--offer-install` (whose /api/beam says so). "Not now" keeps it hidden after a reload. Then a visitor
whose browser allows the agent's port but who has no agent yet: picking "On this Mac" shows the card at once; Continue
turns its button off before its first wait, and "Not now" while the browser would ask (the page's hello held back)
starts no wait once it answers; a double click starts one hello, not two; Continue waits; an agent started meanwhile
(the install) is found, and the session moves there, once, with its data (the test app's slot screen: what it wrote on
the server is there at its start on this Mac). A page that finds an agent shows no card.
Two serves (one with the option, one without), the agent and Chrome's debugging port on N..N+3, and a serve that must
refuse to start on N+4; Chrome with a fresh profile; the page's origin is allowed for the run and revoked after.
"""
import argparse
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("bp", os.path.join(ROOT, "scripts/beam-parity.py"))
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)
OK = True
# What the card must say: the README's install line, then the launchd agent (website/pages/beam.md).
COMMANDS = "brew tap aglose/apksim && brew trust aglose/apksim && brew install apksim\napksim beam install"
# Drawn, not just without its hidden attribute: the card is a flex .card, shown whatever the attribute says unless the
# page's [hidden] rule hides it.
SHOWN = 'document.getElementById("getMac").checkVisibility()'
# Every element the page hides (the card, the menu, rows and cards for later) is not drawn: the [hidden] rule holds.
HIDDEN_HIDDEN = '[...document.querySelectorAll("[hidden]")].filter(e => e.checkVisibility()).map(e => e.id || e.tagName).join(",")'
# A browser without the loopback-network permission (Safari, Firefox, an older Chrome): the query throws.
# A visitor who refused it after the page loaded (the browser's prompt, the site's settings): asked then, it was not.
REFUSED_LATER = ('{ const q = navigator.permissions.query.bind(navigator.permissions); let n = 0; navigator.permissions.query = d =>'
                 ' d && d.name === "loopback-network" ? Promise.resolve({ state: n++ ? "denied" : "prompt" }) : q(d); }')
# Counts the page's hellos to the agent's port, and holds them back while hold is set, as a browser asking its visitor
# would (the fetch pending until they answer); release lets them go.
HELLO_HOOK = ('(() => { if (window.__hello) return 1; const f = window.fetch; window.__hello = { n: 0, hold: false, held: [] };'
              ' window.fetch = (u, o) => { if (!String(u).endsWith("/beam/hello")) return f(u, o); __hello.n++;'
              ' return __hello.hold ? new Promise((ok, no) => __hello.held.push(() => f(u, o).then(ok, no))) : f(u, o); }; return 1; })()')
RELEASE = '__hello.hold = false; __hello.held.splice(0).forEach(go => go()); 1'
NO_LOOPBACK = ('{ const q = navigator.permissions.query.bind(navigator.permissions); navigator.permissions.query = d =>'
               ' d && d.name === "loopback-network" ? Promise.reject(new TypeError("unknown permission")) : q(d); }')


def check(c, what):
    global OK
    OK &= bool(c)
    print(("ok   " if c else "FAIL ") + what, flush=True)


def until(f, seconds, step=0.2):
    end = time.time() + seconds
    while time.time() < end:
        v = f()
        if v:
            return v
        time.sleep(step)
    return f()


def up(port, path):
    try:
        urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=2)
        return True
    except OSError:
        return False


def counter(port):
    """A listener on the agent's port that counts connections and closes them: how many times a page probed it."""
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(16)
    hits = [0]

    def accept():
        while True:
            try:
                c, _ = srv.accept()
            except OSError:
                return
            hits[0] += 1
            c.close()
    threading.Thread(target=accept, daemon=True).start()
    return srv, hits


def close(srv):
    try:
        srv.shutdown(socket.SHUT_RDWR)  # wakes the accepting thread: the port is free for the agent
    except OSError:
        pass
    srv.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apk", nargs="?", default=os.path.join(ROOT, "work/testapp.apk"))
    ap.add_argument("--ports", type=int, default=0, help="first of five ports to use, N..N+4 (default: free ones)")
    a = ap.parse_args()
    apk = os.path.abspath(a.apk)
    apksim = os.path.join(ROOT, "apksim")
    sp, sp2, gp, cp, rp = range(a.ports, a.ports + 5) if a.ports else [bp.free_port() for _ in range(5)]
    page = f"http://localhost:{sp}"     # not allowed to reach apps on this device: the browser has not asked
    granted = f"http://127.0.0.1:{sp}"  # allowed (as the prompt's Allow would)
    plain = f"http://127.0.0.1:{sp2}"   # a server without --offer-install
    subprocess.run([apksim, "beam", "trust", "allow", granted], capture_output=True, check=True)
    prof = tempfile.mkdtemp(prefix="beam-onboard-chrome-")
    procs = [subprocess.Popen([apksim, "serve", "--port", str(sp), "--allow-beam", "--offer-install", "--beam-port", str(gp),
                               "--apps", apk, "--max", "8"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL),
             subprocess.Popen([apksim, "serve", "--port", str(sp2), "--allow-beam", "--beam-port", str(gp), "--apps", apk],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)]
    listener, hits = counter(gp)
    agent = None
    try:
        check(until(lambda: up(sp, "/api/health") and up(sp2, "/api/health"), 30), "both servers answer")
        cfg = json.load(urllib.request.urlopen(granted + "/api/beam"))
        cfg2 = json.load(urllib.request.urlopen(plain + "/api/beam"))
        check(cfg.get("offerInstall") is True and cfg2.get("offerInstall") is False,
              f"/api/beam says offerInstall with the option and not without ({cfg.get('offerInstall')}, {cfg2.get('offerInstall')})")
        r = subprocess.run([apksim, "serve", "--port", str(rp), "--offer-install"], capture_output=True, text=True, timeout=60)
        check(r.returncode == 2 and "--allow-beam" in r.stderr, "serve refuses --offer-install without --allow-beam")
        app = json.load(urllib.request.urlopen(granted + "/api/apps"))[0]["id"]
        procs.append(subprocess.Popen([bp.CHROME, f"--remote-debugging-port={cp}", f"--user-data-dir={prof}", "--no-first-run",
                                       "--no-default-browser-check", "--disable-backgrounding-occluded-windows",
                                       "--disable-renderer-backgrounding", "--window-size=1100,1000", "about:blank"],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        until(lambda: up(cp, "/json/version"), 20)
        cdp = bp.Cdp(cp)

        def tab(url, ua=None, script=None):
            # A window each: a tab behind another is hidden, and a hidden page draws no frame (nor arms the card).
            t = cdp.call("Target.createTarget", {"url": "about:blank", "newWindow": True})
            s = cdp.call("Target.attachToTarget", {"targetId": t["targetId"], "flatten": True})["sessionId"]
            if ua:
                cdp.call("Emulation.setUserAgentOverride", ua, s)
            if script:
                cdp.call("Page.enable", {}, s)
                cdp.call("Page.addScriptToEvaluateOnNewDocument", {"source": script}, s)
            cdp.call("Page.navigate", {"url": url}, s)
            return s, t["targetId"]

        def frames(s):
            return cdp.ev(s, "!!(window.apksimStats && window.apksimStats().frames > 0)")

        # 1. Visitors on a page that may offer it: shown only to the first, after its session ran a while.
        win = {"userAgent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
               "platform": "Win32", "userAgentMetadata": {"platform": "Windows", "platformVersion": "15.0.0", "architecture": "x86",
                                                          "model": "", "mobile": False}}
        tabs = {"offered": tab(f"{page}/?app={app}"), "install=0": tab(f"{page}/?app={app}&install=0"),
                "embedded": tab(f"{page}/?embed=1&app={app}"), "not a Mac": tab(f"{page}/?app={app}", win),
                "no --offer-install": tab(f"{plain}/?app={app}"),
                "a browser without the loopback permission": tab(f"{page}/?app={app}", script=NO_LOOPBACK),
                "refused after the page loaded": tab(f"{page}/?app={app}", script=REFUSED_LATER)}
        check(until(lambda: all(frames(s) for s, _ in tabs.values()), 60), f"a session on the server in each of {len(tabs)} tabs")
        s1 = tabs["offered"][0]
        drawn = cdp.ev(s1, HIDDEN_HIDDEN)
        check(drawn == "", f"nothing with the hidden attribute is drawn ({drawn or 'none'})")
        perm = cdp.ev(s1, '(async () => { try { return (await navigator.permissions.query({name: "loopback-network"})).state; } catch (e) { return "n/a"; } })()')
        time.sleep(8)
        check(not cdp.ev(s1, SHOWN), f"not shown in the first seconds of the session (the browser's permission: {perm})")
        shown = until(lambda: cdp.ev(s1, SHOWN), 30, 0.5)
        check(shown, "shown once the session has run a while")
        check(cdp.ev(s1, 'document.getElementById("getMacCmd").textContent') == COMMANDS, "  with the README's install commands")
        check(cdp.ev(s1, 'document.getElementById("getMac").getAttribute("aria-labelledby") === "getMacTitle" '
                         '&& document.getElementById("getMacState").getAttribute("role") === "status" '
                         '&& getComputedStyle(document.getElementById("getMacState")).display !== "none"'),
              "  a labelled region with a status line (in the accessibility tree while empty: not display:none)")
        # Its session's timer ran (armed at its first frame, 20 s on): it found the permission refused, and showed nothing.
        sr = tabs["refused after the page loaded"][0]
        check(until(lambda: cdp.ev(sr, "getMac.gen > 0 && getMac.timer === 0"), 30, 0.5)
              and cdp.ev(sr, "!(" + SHOWN + ") && !getMac.on"), "not shown once the timer runs: refused after the page loaded")
        check(cdp.ev(s1, "!document.getElementById('getMacGo').disabled && document.activeElement !== document.getElementById('getMacGo')"),
              "  Continue enabled, and focus not taken")
        for name in ("install=0", "embedded", "not a Mac", "no --offer-install", "a browser without the loopback permission"):
            check(not cdp.ev(tabs[name][0], SHOWN), f"not shown: {name}")
        for name in ("not a Mac", "a browser without the loopback permission"):
            check(not cdp.ev(tabs[name][0], 'document.getElementById("runOn").checkVisibility() || getMac.on'),
                  f"  (nor the menu, nor offered at all: {name})")
        check(hits[0] == 0, f"nothing reached the agent's port before a click ({hits[0]} connections)")

        # "Not now" keeps it hidden in this browser, a reload included.
        cdp.ev(s1, 'document.getElementById("getMacClose").click(); 1')
        check(cdp.ev(s1, "!(" + SHOWN + ")"), "Not now hides it")
        cdp.call("Page.reload", {}, s1)
        for name, (s, t) in tabs.items():
            if name != "offered":
                cdp.ev(s, 'document.getElementById("stop") && document.getElementById("stop").click(); 1')
                cdp.call("Target.closeTarget", {"targetId": t})
        until(lambda: frames(s1), 40)
        time.sleep(25)
        f1, sh1 = frames(s1), cdp.ev(s1, SHOWN)
        check(f1 and not sh1, f"and after a reload, past the delay (frames: {f1}, shown: {sh1}, "
              + str(cdp.ev(s1, 'document.getElementById("log").textContent.slice(-160)')).replace(chr(10), " | ") + ")")
        cdp.ev(s1, 'document.getElementById("stop").click(); 1')
        cdp.call("Target.closeTarget", {"targetId": tabs["offered"][1]})

        # 2. A browser that may reach the agent's port, and no agent yet: the menu's "On this Mac" shows it at once;
        # Continue waits; the agent starts (the install), and the session moves there with its data.
        close(listener)
        cdp.call("Browser.grantPermissions", {"permissions": ["loopbackNetwork"], "origin": granted})
        s, t = tab(f"{granted}/?app={app}")
        check(until(lambda: frames(s), 60), "allowed, no agent: a session on the server")
        check(not cdp.ev(s, SHOWN), "  no card yet")
        sid = cdp.ev(s, "sessionId")
        cdp.ev(s, 'document.getElementById("runOn").value = "mac"; document.getElementById("runOn").onchange(); 1')
        check(until(lambda: cdp.ev(s, SHOWN), 10), "picking On this Mac with no agent shows it at once ("
              + str(cdp.ev(s, 'document.getElementById("getMacState").textContent')) + ")")
        time.sleep(3)
        check(cdp.ev(s, 'document.getElementById("runOn").value') == "server" and cdp.ev(s, "sessionId") == sid
              and "moved to the server" not in cdp.ev(s, 'document.getElementById("log").textContent'),
              "  and the session goes on as it was, on the server (not moved to a new one there)")
        cdp.ev(s, 'document.getElementById("url").value = "apksim://slot"; document.getElementById("go").click(); 1')
        port, _ = bp.session_port(cdp, s, bp.state_dir())
        ctl = bp.Control(port)
        until(lambda: 'text="Write"' in ctl("nodes"), 20)
        ctl("tap-text Write")
        wrote = until(lambda: "now: setting=written" in ctl("nodes"), 10)
        ctl.close()
        check(wrote, "  the app on the server wrote a setting and an /sdcard file (its slot screen's Write)")
        # Continue while the browser asks (its hello held back), then Not now: once it answers, nothing goes on.
        cdp.ev(s, HELLO_HOOK)
        cdp.ev(s, '__hello.hold = true; __hello.n = 0; document.getElementById("getMacGo").click(); 1')
        check(cdp.ev(s, 'document.getElementById("getMacGo").disabled && __hello.n === 1'),
              "Continue turns its button off at once, while the browser asks")
        cdp.ev(s, 'document.getElementById("getMacClose").click(); ' + RELEASE)
        time.sleep(5)  # past the wait's first look (every 3 s)
        st = cdp.ev(s, 'JSON.stringify([__hello.n, getMac.waiting, getMac.claim])')
        check(st == "[1,0,0]", f"  Not now meanwhile: no wait starts once the browser answers (hellos, waiting, claim: {st})")
        # Shown again by the menu; a double click (and the handler called again) while the browser asks: one hello.
        cdp.ev(s, 'localStorage.removeItem("apksim.getMac"); document.getElementById("runOn").value = "mac"; '
                  'document.getElementById("runOn").onchange(); 1')
        check(until(lambda: cdp.ev(s, SHOWN), 10), "  shown again by the menu")
        cdp.ev(s, '__hello.hold = true; __hello.n = 0; { const b = document.getElementById("getMacGo"); b.click(); b.click(); b.onclick(); } 1')
        time.sleep(0.5)
        n = cdp.ev(s, "__hello.n")
        check(n == 1, f"a double click while the browser asks starts one hello ({n})")
        cdp.ev(s, RELEASE)
        waiting = until(lambda: cdp.ev(s, 'document.getElementById("getMacGo").disabled && /Waiting/.test(document.getElementById("getMacState").textContent)'), 10)
        check(waiting, "Continue with no agent waits for one")
        time.sleep(4)
        check(cdp.ev(s, 'getMac.waiting > 0 && !ws.onMac'), "  still on the server while it waits")
        cdp.ev(s, 'window.__logFrom = document.getElementById("log").textContent.length; 1')
        agent = subprocess.Popen([apksim, "beam", "--port", str(gp), "--max", "1"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                 start_new_session=True)
        t0 = time.time()
        moved = until(lambda: "moved to this Mac" in cdp.ev(s, 'document.getElementById("log").textContent.slice(window.__logFrom)'), 90, 0.5)
        tail = cdp.ev(s, 'document.getElementById("log").textContent.slice(window.__logFrom)')
        check(moved and tail.count("moved to this Mac") == 1 and "could not move" not in tail and "without" not in tail,
              f"the agent started: found and moved there with its data in {time.time() - t0:.1f} s ({tail.replace(chr(10), ' | ')[-200:]})")
        check(cdp.ev(s, "!(" + SHOWN + ") && ws.onMac && getMac.waiting === 0"), "  the card gone, the session on this Mac")
        check(until(lambda: len(json.load(urllib.request.urlopen(granted + "/api/status"))["sessions"]) == 0, 10), "  the server's session ended")
        port, _ = bp.session_port(cdp, s, bp.state_dir())
        ctl = bp.Control(port)
        seen = until(lambda: next((x for x in ctl("nodes").split(";") if "at app start" in x), None), 20) or ""
        ctl.close()
        check("setting=written" in seen and "sdcard=written" in seen, f"  the app here started with what it wrote on the server ({seen.strip()[:90]})")
        cdp.ev(s, 'document.getElementById("stop").click(); 1')
        cdp.call("Target.closeTarget", {"targetId": t})
        time.sleep(4)  # the agent's one place is free once that session's instance has gone

        # 3. With an agent there, on the server by choice: no card.
        s, t = tab(f"{granted}/?app={app}")
        until(lambda: cdp.ev(s, "beam.ok") or frames(s), 30)
        cdp.ev(s, 'document.getElementById("stop").click(); document.getElementById("runOn").value = "server"; pref("server"); start(); 1')
        check(until(lambda: frames(s) and cdp.ev(s, "!ws.onMac"), 40), "an agent found, a session on the server by choice")
        time.sleep(24)
        check(cdp.ev(s, "beam.ok && !(" + SHOWN + ")"), "  no card")
        cdp.ev(s, 'document.getElementById("stop").click(); 1')
        time.sleep(1)
    finally:
        close(listener)
        if agent:
            agent.terminate()
            procs.append(agent)
        for p in procs:
            if p.poll() is None:
                p.terminate()
        for p in procs:
            try:
                p.wait(15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(10)
        subprocess.run([apksim, "beam", "trust", "revoke", granted], capture_output=True)
        shutil.rmtree(prof, ignore_errors=True)
    print("beam onboard check", "passed" if OK else "FAILED")
    sys.exit(0 if OK else 1)


if __name__ == "__main__":
    main()
