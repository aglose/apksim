#!/usr/bin/env python3
"""A page switching this Mac's apksim (docs/beam.md "Switching the version from a page", issue 768), end to end:

    scripts/beam-version-check.py [APK] [--page]
        (with an APK, also: switches before and after running sessions; builds and saves survive. --page: the built-in
        page's button too, in Chrome)

A HOME of its own (removed after) holds an install.sh-style install of this checkout called 5.0.0; releases 4.0.0 and
6.0.0 of it come from a local server in place of GitHub. The agent runs as launchd runs it (beam-launchd-check.py's
stand-in), and a stand-in `osascript` first on PATH answers the dialogs and keeps their text, so nothing is shown and
the real ~/.apksim-versions is never touched. Mac only.
"""
import hashlib
import http.server
import importlib.util
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
spec = importlib.util.spec_from_file_location("blc", os.path.join(HERE, "beam-launchd-check.py"))
blc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(blc)
bc, check, until = blc.bc, blc.check, blc.until
SITE, OTHER = "https://version-check.example", "https://other.version-check.example"

T = os.path.realpath(tempfile.mkdtemp(prefix="beam-version-"))
HOME, STATE, BIN = os.path.join(T, "home"), os.path.join(T, "state"), os.path.join(T, "bin")
INSTALL = os.path.join(HOME, ".local/share/apksim/5.0.0")
VERSIONS = os.path.join(HOME, ".apksim-versions")
ANSWER, ASKED = os.path.join(T, "answer"), os.path.join(T, "asked")


def tree(d, version):
    """This checkout laid out as a release: its own launcher and scripts, the large folders linked."""
    os.makedirs(os.path.join(d, "work"))
    shutil.copy(os.path.join(ROOT, "apksim"), d)
    shutil.copytree(HERE, os.path.join(d, "scripts"), ignore=shutil.ignore_patterns("__pycache__"))
    for f in ("lib", "runtime", "apksim.jar", "jdk.path", "jdk"):
        src = os.path.join(ROOT, "work", f)
        if os.path.exists(src):
            os.symlink(os.path.realpath(src), os.path.join(d, "work", f))
    with open(os.path.join(d, "work/release"), "w") as f:
        f.write(version + "\n")


class Mirror(http.server.BaseHTTPRequestHandler):
    files, sums, slow = {}, "", threading.Event()

    def log_message(self, *a):
        pass

    def do_HEAD(self):
        self.send_response(500 if "8.8.8" in self.path else 200 if self.path.lstrip("/") in Mirror.files else 404)
        self.end_headers()

    def do_GET(self):
        name = self.path.lstrip("/")
        if name == "SHA256SUMS":
            body, st = Mirror.sums.encode(), 200
        elif "8.8.8" in name:
            body, st = b"broken", 500
        else:
            body = Mirror.files.get(name)
            st = 200 if body is not None else 404
        if "6.1.0" in name:
            Mirror.slow.wait(60)
        self.send_response(st)
        self.send_header("Content-Length", str(len(body or b"")))
        self.end_headers()
        self.wfile.write(body or b"")


def release(version, inside=None, good=True):
    name = f"apksim-{version}-macos-arm64"
    d = os.path.join(T, "mirror", name)
    tree(d, inside or version)
    kind = "xz" if version == "6.1.0" else "gz"  # releases after 0.112.0 have a .tar.xz, which is the one to fetch
    tar = f"{d}.tar.{kind}"
    with tarfile.open(tar, "w:" + kind) as t:
        t.add(d, name)
    data = open(tar, "rb").read()
    Mirror.files[f"{name}.tar.{kind}"] = data
    Mirror.sums += f"{hashlib.sha256(data).hexdigest() if good else '0' * 64}  {name}.tar.{kind}\n"


def answer(a):
    with open(ANSWER, "w") as f:
        f.write(a)


def asked():
    """The dialogs shown so far (the notifications beside them left out)."""
    if not os.path.exists(ASKED):
        return []
    return [x for x in open(ASKED).read().split("\0") if "display dialog" in x]


def page(apk, env, port, running, cli):
    """The built-in page's button, in Chrome: the site on 6.0.0 during a session, then on 6.1.0 between sessions, and an older one."""
    sp = importlib.util.spec_from_file_location("bp", os.path.join(HERE, "beam-parity.py"))
    bp = importlib.util.module_from_spec(sp)
    sp.loader.exec_module(bp)
    prof, procs = os.path.join(T, "chrome"), []
    real = dict(os.environ)
    try:
        cp = bc.free_port()
        procs.append(subprocess.Popen([bp.CHROME, "--headless=new", f"--remote-debugging-port={cp}", f"--user-data-dir={prof}", "--no-first-run",
                                       "--no-default-browser-check", "--window-size=1100,1000", "about:blank"],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=real))
        time.sleep(3)
        cdp = bp.Cdp(cp)
        for version in ("6.0.0", "6.1.0"):
            wp = bc.free_port()
            url = f"http://127.0.0.1:{wp}"
            cli("beam", "trust", "allow", url)
            procs.append(subprocess.Popen([os.path.join(T, "mirror", f"apksim-{version}-macos-arm64", "apksim"), "serve", "--port", str(wp),
                                           "--allow-beam", "--beam-port", str(port), "--apps", apk],
                                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=dict(env, APKSIM_HOME=os.path.join(T, "serve-" + version))))
            check(until(lambda: _up(wp), 60), f"page: a site on {version}")
            app = json.loads(bc.req(wp, "GET", "/api/apps")[2])[0]["id"]
            cdp.call("Browser.grantPermissions", {"permissions": ["loopbackNetwork"], "origin": url})
            t = cdp.call("Target.createTarget", {"url": f"{url}/?app={app}"})
            s = cdp.call("Target.attachToTarget", {"targetId": t["targetId"], "flatten": True})["sessionId"]

            def ev(x):
                try:
                    return cdp.ev(s, x)
                except RuntimeError as e:  # the page (re)loads: its script has not run yet
                    if "is not defined" in str(e) or "null" in str(e):
                        return None
                    raise

            def live():
                return ev("!!(ws && ws.onMac && !ended && frameW)")

            def label():
                return ev('document.getElementById("macVersion").hidden ? null : document.getElementById("macVersion").textContent')

            check(until(live, 60), "page: the app runs on this Mac")
            if version == "6.0.0":
                check(until(lambda: label() == "Use apksim 6.0.0 after this session", 10), f"page: the button offers the switch after the session ({label()})")
                ev('document.getElementById("macVersion").click(); 1')
                check(until(lambda: label() == "apksim 6.0.0 after the sessions on this Mac", 60) and live(), f"page: it waits, the session goes on ({label()})")
                cdp.call("Page.reload", {}, s)
                check(until(lambda: label() == "apksim 6.0.0 after the sessions on this Mac" or running() == "6.0.0", 60), f"page: reloaded, it still follows the switch ({label()}, {running()})")
                until(lambda: live() or running() == "6.0.0", 60)
                ev('document.getElementById("stop").click(); 1')
            else:
                ev('document.getElementById("stop").click(); 1')
                check(until(lambda: label() == "Use apksim 6.1.0 on this Mac", 10), f"page: with no session it offers the switch now ({label()})")
                time.sleep(8)  # the stopped session's instance ends
                ev('document.getElementById("macVersion").click(); 1')
                until(lambda: ev("beam.phase") not in ("asking", ""), 20)
            time.sleep(0.3)
            ev('document.getElementById("start").click(); 1')  # at once: it waits for the new version, never the server
            ok = until(live, 90) and running() == version
            said = ev('document.getElementById("log").textContent')[-300:]
            check(ok, f"page: Start runs on this Mac, on {version} ({running()}, {said!r})")
            check(until(lambda: label() is None, 10), "page: and the button is gone")
            ev('document.getElementById("stop").click(); 1')
            time.sleep(3)
        ev('offerVersion({apksim: "9.0.0", switchVersion: true, trusted: true, protocol: beam.max, minProtocol: 1}); 1')
        check(label() is None, "page: an older site is no reason to go back")
        ev('offerVersion({apksim: "9.0.0", switchVersion: true, trusted: true, protocol: 99, minProtocol: 98}); 1')
        check(label() == "Use apksim 6.1.0 on this Mac", "page: unless the two have no protocol in common")
    finally:
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(20)
            except subprocess.TimeoutExpired:
                p.kill()


def _up(p):
    try:
        return bc.req(p, "GET", "/api/health")[0] == 200
    except OSError:
        return False


def main():
    args = [a for a in sys.argv[1:] if a != "--page"]
    apk = os.path.abspath(args[0]) if args else None
    os.makedirs(BIN)
    tree(INSTALL, "5.0.0")
    with open(os.path.join(BIN, "osascript"), "w") as f:
        f.write(f"""#!/bin/bash
printf '%s\\0' "$2" >> "{ASKED}"
[[ "$2" == *"display dialog"* ]] || exit 0
case "$(cat "{ANSWER}")" in
  yes) echo "button returned:Switch, gave up:false" ;;
  slow) sleep 3; echo "button returned:Switch, gave up:false" ;;
  nobody) echo "button returned:, gave up:true" ;;
  *) echo "execution error: User canceled. (-128)" >&2; exit 1 ;;
esac
""")
    os.chmod(os.path.join(BIN, "osascript"), 0o755)
    for v in ("4.0.0", "6.0.0", "6.1.0"):
        release(v)
    release("7.0.0", good=False)
    release("7.1.0", inside="6.0.0")
    mirror = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Mirror)
    threading.Thread(target=mirror.serve_forever, daemon=True).start()
    env = {k: v for k, v in os.environ.items() if not k.startswith("APKSIM_")}
    env.update(HOME=HOME, PATH=BIN + ":" + env["PATH"], APKSIM_HOME=STATE, APKSIM_NOCACHE="1", APKSIM_STANDBY="0",
               APKSIM_DOWNLOAD_URL=f"http://127.0.0.1:{mirror.server_address[1]}")
    blc.ENV, blc.STATE = env, T
    launcher = os.path.join(INSTALL, "apksim")

    def cli(*args):
        return subprocess.run([launcher, *args], capture_output=True, text=True, env=env, timeout=120)

    port = bc.free_port()

    def hello(origin=SITE):
        return json.loads(bc.req(port, "GET", "/beam/hello", origin)[2])

    def status():
        return json.loads(bc.req(port, "GET", "/beam/version", SITE)[2])

    def ask(version, origin=SITE, body=None, when=None):
        st, _, b = bc.req(port, "POST", "/beam/version", origin,
                          body if body is not None else {"version": version, **({"when": when} if when else {})})
        return st, json.loads(b)

    def running():
        try:
            return hello().get("apksim")
        except (OSError, ValueError):
            return None

    def pin():
        try:
            return open(os.path.join(VERSIONS, "use")).read().strip()
        except FileNotFoundError:
            return None

    def switched(version, what):
        st, a = ask(version)
        check(st == 202 and a.get("result") == "accepted", f"{what}: accepted ({st} {a})")
        check(until(lambda: running() == version, 60), f"{what}: hello says {version} after the restart ({running()})")

    def ended(state, version, what):
        st, a = ask(version)
        check(st == 202, f"{what}: accepted ({st} {a})")
        check(until(lambda: status()["state"] not in ("fetching", "restarting"), 60) and status()["state"] == state, f"{what}: the page is told {state} ({status()})")
        check(status()["version"] == before and pin() == pinned, f"{what}: still on {before}, the pin unchanged ({pin()})")

    stand_in = None
    try:
        cli("beam", "trust", "allow", SITE)
        r = cli("beam", "install", "--label", blc.LABEL, "--port", str(port), "--agent-idle", "600", "--dry-run", os.path.join(T, "jobs"))
        check(r.returncode == 0, f"the jobs written ({r.stderr.strip()[:200]})")
        with open(os.path.join(T, "jobs", blc.LABEL + ".plist"), "rb") as f:
            stand_in = blc.StandIn(port, 600, plistlib.load(f)["ProgramArguments"])
        check(until(lambda: running() == "5.0.0", 60), "the agent runs the install")
        h = hello()
        check(h.get("switchVersion") is True and h.get("trusted") is True, f"hello offers the switch ({h.get('switchVersion')})")
        before, pinned = "5.0.0", None

        # What never reaches a dialog.
        for bad in ("latest", "default", "v6.0.0", "6.0", "6.0.0 ", "06.0.0", "../6.0.0", "https://evil.example/6.0.0", "6.0.0;id", "", 6):
            st, a = ask(bad)
            check(st == 400 and a.get("result") == "invalid", f"{bad!r} is refused ({st} {a.get('result')})")
        st, a = ask(None, body={"version": "6.0.0", "url": "https://evil.example"})
        check(st == 400, "so is a request that says more than a version and when")
        check(ask("6.0.0", when="now")[0] == 400, "or another when")
        st, a = ask("0.70.9")
        check(st == 409 and a.get("result") == "unsupported", f"a release too old to be used ({st} {a})")
        st, a = ask("5.0.0")
        check(st == 200 and a.get("result") == "same", f"the version in use needs no switch ({st} {a})")
        st, a = ask("6.0.0", origin=OTHER)
        check(st == 403 and a.get("result") == "untrusted", f"an untrusted site is refused ({st} {a.get('result')})")
        st, _, _ = bc.req(port, "GET", "/beam/version", OTHER)
        check(st == 403, "and is not told of a switch")
        check(asked() == [] and pin() is None, f"none of these asked the owner or changed anything, nor did hello ({len(asked())} dialogs)")

        # The owner's answers.
        answer("nobody")
        st, a = ask("6.0.0")
        check(st == 403 and a.get("result") == "no-answer", f"a dialog nobody answers ({st} {a})")
        answer("slow")
        res = []
        t = threading.Thread(target=lambda: res.append(ask("7.0.0")))
        t.start()
        check(until(lambda: status()["state"] == "asking" and hello().get("asking") is True, 2.5), "status and hello say the dialog is up")
        st, a = ask("6.0.0")
        check(st == 409 and a.get("result") == "busy", f"a second request meanwhile is busy ({st} {a})")
        t.join(30)
        check(until(lambda: status()["state"] == "verify-failed", 30), f"a checksum mismatch is told apart ({status()})")
        check(pin() is None and running() == "5.0.0" and not os.path.exists(os.path.join(VERSIONS, "7.0.0")), "and leaves the working version")
        answer("yes")
        ended("verify-failed", "7.1.0", "an archive of another release")
        ended("download-failed", "8.8.8", "a server error")
        n = len(asked())
        st, a = ask("9.9.9")
        check(st == 409 and a.get("result") == "unsupported" and len(asked()) == n, f"a release that does not exist is refused with no dialog ({st} {a})")
        d = asked()[0]
        check(all(x in d for x in (SITE, "from 5.0.0 to 6.0.0", "newer release", "every later session", "any site", "apksim use default"))
              and 'default button "Don\'t Switch"' in d, f"the dialog names the site, both versions, the reach and the way back ({d!r})")

        # Busy: a start under way, then one that begins during the download.
        start = {"sha256": "0" * 64, "name": "never-sent.apk", "size": 1000, "options": []}
        answer("yes")
        st, a = ask("6.1.0")
        check(st == 202 and until(lambda: status()["state"] == "fetching", 10), "a slow download is under way")
        st, _, g = bc.req(port, "POST", "/beam/start", SITE, start)
        check(st == 200 and "upload" in json.loads(g), f"a session may start meanwhile ({st})")
        Mirror.slow.set()
        check(until(lambda: status()["state"] == "busy", 30) and pin() is None, f"and then the switch gives way to it ({status()})")
        n = len(asked())
        st, a = ask("6.1.0")
        check(st == 409 and a.get("result") == "busy" and len(asked()) == n, f"a start under way is busy, with no dialog ({st} {a})")
        token = json.loads(g)["upload"]
        bc.req(port, "POST", f"/beam/upload?upload={token}", OTHER, b"x")  # used up by a request it was not for

        saves = None
        if apk:
            data = open(apk, "rb").read()
            start = {"sha256": hashlib.sha256(data).hexdigest(), "name": "version-check.apk", "size": len(data), "options": []}
            cli("beam", "config", "save-sessions", "on")
            stop = cli("beam", "stop", "--force")  # the setting is read at the agent's start
            check(stop.returncode == 0 and until(lambda: running() == "5.0.0", 60), "the agent started again with saved sessions on")
            g, _ = bc.begin(port, SITE, start, data)
            sess = bc.open_session(port, g, SITE)
            check(len(sess.frames) > 0, "a session runs")
            n = len(asked())
            st, a = ask("6.0.0")
            check(st == 409 and a.get("result") == "busy" and len(asked()) == n, f"a running session is busy, with no dialog ({st} {a})")
            bc.close_session(sess)
            check(until(lambda: len(json.loads(bc.req(port, "GET", "/beam/saved", SITE)[2])) == 1, 30), "and is saved when it ends")
            saves = json.loads(bc.req(port, "GET", "/beam/saved", SITE)[2])
            until(lambda: "\"sessions\":[]" in bc.req(port, "GET", "/beam/status", None)[2].decode(), 30)

            # After the session: confirmed and fetched during it, which goes on; the switch happens at its end.
            g, _ = bc.begin(port, SITE, start, data)
            sess = bc.open_session(port, g, SITE)
            st, a = ask("6.0.0", when="after")
            check(st == 202 and until(lambda: status()["state"] == "waiting", 60), f"after: accepted during a session, and waits for it ({st} {a} {status()})")
            check("Sessions running now go on as they are" in asked()[-1], "after: the dialog says so")
            n = len(sess.frames)
            ws_alive = until(lambda: len(sess.frames) > n or "\"detached\":false" in bc.req(port, "GET", "/beam/status", None)[2].decode(), 10)
            check(ws_alive and running() == "5.0.0" and pin() is None, "after: the session goes on, on the version it started on")
            check(ask("4.0.0", when="after")[1].get("result") == "busy", "after: another switch meanwhile is busy")
            bc.close_session(sess)
            check(until(lambda: running() == "6.0.0", 60), f"after: the session's end switches to 6.0.0 ({running()})")
            now = json.loads(bc.req(port, "GET", "/beam/saved", SITE)[2])
            check(len(now) == 2 and all(x["build"] for x in now), f"after: what that session saved is kept ({len(now)})")
            # The owner's setting: the default when a page does not say, and off.
            r = cli("beam", "config", "switch-version", "after")
            check(r.returncode == 0 and "switch-version after" in r.stdout and hello().get("switchWhen") == "after", f"config switch-version after, with no restart ({r.stdout.strip()[-40:]})")
            g, _ = bc.begin(port, SITE, start, data)
            sess = bc.open_session(port, g, SITE)
            check(ask("5.0.0", when="before")[1].get("result") == "busy", "a page that says before is still refused during a session")
            st, a = ask("5.0.0")
            check(st == 202 and until(lambda: status()["state"] == "waiting", 60), f"one that does not say waits for it ({st} {a})")
            cli("beam", "config", "switch-version", "off")
            check(until(lambda: status()["state"] == "cancelled", 10), f"off calls a waiting switch off ({status()})")
            st, a = ask("5.0.0")
            check(hello().get("switchVersion") is False and st == 409 and a.get("result") == "unavailable", f"and no page may ask ({st} {a})")
            check(cli("beam", "config", "switch-version", "maybe").returncode == 2, "config refuses another value")
            cli("beam", "config", "switch-version", "before")
            bc.close_session(sess)
            until(lambda: "\"sessions\":[]" in bc.req(port, "GET", "/beam/status", None)[2].decode(), 30)
            check(running() == "6.0.0", "the session's end then switches nothing")
            switched("5.0.0", "before: between sessions")
            saves = json.loads(bc.req(port, "GET", "/beam/saved", SITE)[2])
            if "--page" in sys.argv:
                page(apk, env, port, running, cli)
                cli("use", "5.0.0")
                until(lambda: running() == "5.0.0", 60)

        # Up, down, and back to the install.
        switched("6.0.0", "upgrade")
        check(pin() == "6.0.0" and hello().get("switchVersion") is True, "pinned, and the pinned release offers the switch too")
        cli("beam", "stop", "--force")
        check(until(lambda: running() == "6.0.0", 60), "the switch survives another restart of the agent")
        if apk:
            now = json.loads(bc.req(port, "GET", "/beam/saved", SITE)[2])
            check([x["id"] for x in now] == [x["id"] for x in saves] and all(x["build"] for x in now), f"the saved session is still there, with its build ({now})")
            st, _, g = bc.req(port, "POST", "/beam/start", SITE, start)
            check(json.loads(g).get("via") == "cache", "and the build is started from the cache")
            stop = cli("beam", "stop", "--force")  # drops that grant
            until(lambda: running() == "6.0.0", 60)
        switched("4.0.0", "downgrade")
        check("from 6.0.0 to 4.0.0, an older release (a downgrade)" in asked()[-1], "the dialog said it is a downgrade")
        switched("5.0.0", "back to the install")
        check(pin() is None, "which needs no pin")
        answer("no")
        st, a = ask("6.0.0")
        check(st == 403 and a.get("result") == "declined" and pin() is None and running() == "5.0.0", f"a closed dialog changes nothing ({st} {a})")
        n = len(asked())
        answer("yes")
        st, a = ask("6.0.0")
        check(st == 403 and a.get("result") == "declined" and len(asked()) == n, "and the site cannot ask again at once")
        r = cli("use", "6.0.0")
        check(r.returncode == 0 and until(lambda: running() == "6.0.0", 60), f"apksim use in a terminal still switches ({r.stderr.strip()[:200]})")
        r = cli("use", "default")
        check(r.returncode == 0 and until(lambda: running() == "5.0.0", 60), "and apksim use default goes back")
    finally:
        Mirror.slow.set()
        if stand_in:
            stand_in.close()
        mirror.shutdown()
        if bc.sc.FAILED and os.path.exists(os.path.join(T, "agent.log")):
            print("-- the agent's log", *open(os.path.join(T, "agent.log")).read().splitlines()[-40:], sep="\n   ")
        shutil.rmtree(T, ignore_errors=True)
    if bc.sc.FAILED:
        print(f"{len(bc.sc.FAILED)} check(s) failed")
        sys.exit(1)
    print("beam version check passed")


if __name__ == "__main__":
    main()
