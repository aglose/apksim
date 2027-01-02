#!/usr/bin/env python3
"""Checks that an app restarting its own process is launched again (docs/restart.md, issue 658).

    scripts/restart-check.py APK [--apksim ./apksim] [--only plain|serve|beam]
    scripts/restart-check.py --serve-url URL [--token FILE] [--app ID]      a running server's session only

APK is the test app (testapks/composeapp), whose `apksim://exit?kind=restart` screen starts its launcher activity and
calls Runtime.exit(0), as restart helpers do.

plain: a launch with `--control auto --fresh`, cold (APKSIM_STANDBY=0) and, on a Mac, from a standby: after the
restart the same control port answers, the app is at its launcher activity in a new process (a warm launch: another
JVM; a cold one: the same PID, a new JVM start), in the same data slot with a file written before the restart still
there (so `--fresh` did not empty it again), and reads the processors' files as before it and its open files in
/proc/self/fd (`apksim://slot`; a cold one finds the last JVM's scratch folder: devicepaths.c); `restart-kill` (Process.killProcess) does the same; the fourth restart
within a minute ends the instance with its exit line; `--no-relaunch-on-exit` ends it at the first.

serve: a session whose app restarts gets `d {"restart": 1}`, frames again and a first-frame line, takes input, and
ends as usual. beam (macOS): the same through an agent of its own (a state folder of its own, removed at the end).
Exits 1 on any failure.
"""
import argparse
import importlib.util
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", ""), os.path.join(HERE, name + ".py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


sc = load("serve-check")
check = sc.check
RESTART = "open apksim://exit?kind=restart"


def ctl(port, cmd, timeout=10):
    """One control command's answer, or None when nothing listens."""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
            s.sendall((cmd + "\n").encode())
            f = s.makefile("r")
            return (f.readline() or "").rstrip("\n")
    except OSError:
        return None


def until(pred, seconds, step=0.1):
    end = time.time() + seconds
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(step)
    return pred()


def stat(port, key):
    m = re.search(r"\b%s=(\S+)" % key, ctl(port, "stats") or "")
    return m.group(1) if m else None


def open_files(port):
    """Whether the app finds files it opens in /proc/self/fd: the "open files:" line of apksim://slot, read after processors()."""
    return (re.search(r'text="open files: ([^"]*)"', ctl(port, "nodes") or "") or [None, None])[1]


def processors(port):
    """What the app reads in /sys/devices/system/cpu/possible and /proc/cpuinfo: the "processors:" line of apksim://slot."""
    ctl(port, "open apksim://slot")
    return until(lambda: (re.search(r'text="processors: ([^"]*)"', ctl(port, "nodes") or "") or [None, None])[1], 15)


class Launch:
    def __init__(self, apksim, apk, out, name, env=None, args=()):
        self.log = os.path.join(out, name + ".log")
        self.f = open(self.log, "w")
        self.p = subprocess.Popen([apksim, "--headless", "--control", "auto", "--data-slots", "rchk", *args, apk],
                                  stdin=subprocess.DEVNULL, stdout=self.f, stderr=subprocess.STDOUT,
                                  env=dict(os.environ, **(env or {})))

    def text(self):
        with open(self.log, errors="replace") as f:
            return f.read()

    def ports(self):
        return [int(x) for x in re.findall(r"^\[apksim\] control port (\d+)$", self.text(), re.M)]

    def up(self, launches=1, seconds=90):
        """The control port once the app of launch number `launches` has drawn."""
        if not until(lambda: len(self.ports()) >= launches or self.p.poll() is not None, seconds) or self.p.poll() is not None:
            return None
        port = self.ports()[-1]
        return port if until(lambda: (ctl(port, "settle 15000 300") or "").startswith(("settled", "ok")) or ctl(port, "ping") == "pong", 60) else None

    def quit(self):
        ports = self.ports()
        if self.p.poll() is None and ports:
            ctl(ports[-1], "quit")
        try:
            self.p.wait(15)
        except subprocess.TimeoutExpired:
            self.p.kill()
        self.f.close()


def plain(apksim, apk, out, warm):
    how = "warm" if warm else "cold"
    env = {} if warm else {"APKSIM_STANDBY": "0"}
    if warm:
        # A standby for the launch, and one for the launch after the restart: instances start the next one after their
        # first frame.
        pre = Launch(apksim, apk, out, "plain-warm-pre", env)
        ok = pre.up()
        time.sleep(4)
        pre.quit()
        if not ok:
            check(False, "warm: the launch that starts a standby came up")
            return
        time.sleep(3)
    a = Launch(apksim, apk, out, "plain-" + how, env, ["--fresh"])
    try:
        port = a.up()
        check(port is not None, f"{how}: the app is up ({a.log})")
        if port is None:
            return
        if warm:
            check("[apksim] handoff" in a.text(), "warm: the launch came from a standby")
            time.sleep(3)  # the standby the restarted launch is handed to
        pid, slot = stat(port, "pid"), stat(port, "data")
        check(bool(slot) and slot.endswith("/rchk-0"), f"{how}: the instance holds a data slot ({slot})")
        marker = os.path.join(slot or out, "files", "restart-check-marker")
        os.makedirs(os.path.dirname(marker), exist_ok=True)
        with open(marker, "w") as f:
            f.write("written before the restart")
        cpus = processors(port)
        check(re.fullmatch(r"0(-\d+)?, [1-9]\d* in cpuinfo", cpus or "") is not None, f"{how}: the app reads the processors' files ({cpus})")
        check((ctl(port, RESTART) or "").startswith("opening"), f"{how}: the restart screen opens")
        check(until(lambda: len(a.ports()) >= 2, 60), f"{how}: a second launch announces its control port")
        check(a.up(2) == port, f"{how}: the same control port, {port} ({a.ports()})")
        text = a.text()
        check(re.search(r"\[apksim\] restart: the app started \.MainActivity \(NEW_TASK\|CLEAR_TASK\) \d+ ms before "
                        r"Runtime\.exit\(0\), restarting its process; launching it again", text) is not None,
              f"{how}: the restart line")
        check("[apksim] exit " not in text, f"{how}: no exit line for the restart")
        check((ctl(port, "activity") or "").endswith(".MainActivity"), f"{how}: back at the launcher activity")
        pid2 = stat(port, "pid")
        check(a.p.poll() is None, f"{how}: the launch's process is still the one its shell waits for")
        check(pid2 != pid if warm else pid2 == str(a.p.pid), f"{how}: {'another JVM' if warm else 'the same PID'} ({pid} -> {pid2})")
        check(stat(port, "data") == slot, f"{how}: the same data slot")
        check(os.path.exists(marker), f"{how}: what was written before the restart is there (--fresh did not empty the slot again)")
        again = processors(port)
        check(again == cpus, f"{how}: the processors' files read the same after the restart ({again})")
        files = open_files(port)
        check((files or "").startswith("own named, sdcard "), f"{how}: /proc/self/fd is this JVM's after the restart ({files})")
        if warm:
            check(text.count("[apksim] handoff") >= 2, "warm: the restarted launch came from a standby too")
        else:
            # Twice more by killProcess, then a fourth within the minute: the exit stands.
            for n in (3, 4):
                ctl(port, "open apksim://exit?kind=restart-kill")
                check(until(lambda: len(a.ports()) >= n, 60) and a.up(n) == port, f"cold: restart {n - 1} (killProcess) comes back on {port}")
            ctl(port, RESTART)
            check(until(lambda: a.p.poll() is not None, 30), "cold: the fourth restart within a minute ends the instance")
            text = a.text()
            check("not launched again (it restarted 4 times within 60 s)" in text and "[apksim] exit 0: the app called Runtime.exit(0)" in text,
                  "cold: its restart line says why, and the exit line follows")
            check(a.p.poll() == 0, f"cold: the instance exits with the app's own status ({a.p.poll()})")
    finally:
        a.quit()
    if not warm:
        b = Launch(apksim, apk, out, "plain-off", env, ["--no-relaunch-on-exit"])
        try:
            port = b.up()
            ctl(port, RESTART) if port else None
            check(port is not None and until(lambda: b.p.poll() is not None, 30), "--no-relaunch-on-exit: the restart ends the instance")
            check("not launched again (--no-relaunch-on-exit)" in b.text() and len(b.ports()) == 1, "--no-relaunch-on-exit: the line says so, and no second launch")
        finally:
            b.quit()


def session_restarts(s, what, inspect=False):
    """A session at its first frame: its app restarts and comes back for the same socket."""
    s.pump(10, until=lambda: s.stats.get("pid", 0) > 0)
    pid = s.stats.get("pid")
    n, t = len(s.frames), len(s.texts)
    rules = inspect and s.ws is not None
    if rules:
        # Issue 710: rules (and logcat) set before the restart are the session's to keep.
        s.ws.send("inspect rule add GET /kept/* 200 0 text/plain a2VwdA==")
        s.ws.send("logcat on")
        s.pump(10, until=lambda: any(x.startswith("n r rule {") for x in s.texts[t:]))
    s.ws.send(RESTART)
    check(s.pump(60, until=lambda: any(x.startswith('d {"restart":1') for x in s.texts[t:])), f"{what}: the tab hears d {{\"restart\":1}}")
    at = len(s.frames)
    ok = s.pump(120, until=lambda: any(x.startswith("p first frame after ") for x in s.texts[t:]) and len(s.frames) > at)
    check(ok, f"{what}: frames again and a first-frame line, on the same socket")
    check(not any(x.startswith("x ") for x in s.texts[t:]), f"{what}: the session did not end")
    s.stats = {}
    s.ws.send("stats")
    s.pump(15, until=lambda: s.stats.get("pid", 0) > 0)
    check(s.stats.get("pid", 0) > 0 and s.stats.get("pid") != pid, f"{what}: a new instance ({pid} -> {s.stats.get('pid')})")
    # Home, Trips, back: the app is at its launcher activity and takes input.
    got = s.after(["touch down 350 1690", "touch up 350 1690"], 3)
    check(len(got) > 0, f"{what}: a touch after the restart draws frames ({len(got)})")
    if rules:
        check(any(x.startswith('d {"restart":1,"kept":{"rules":1,"logcat":true}}') for x in s.texts[t:]), f"{what}: the restart says what was kept")
        u = len(s.texts)
        s.ws.send("inspect rule list")
        s.pump(10, until=lambda: any(x.startswith("n r rule [") for x in s.texts[u:]))
        lst = [x for x in s.texts[u:] if x.startswith("n r rule [")]
        check(bool(lst) and "/kept/*" in lst[0], f"{what}: the rule is in the new instance's list ({lst[:1]})")
    return pid


def serve_session(url, token, app, inspect=False):
    if app is None:
        st, body = sc.http(url, "/api/apps", token)
        apps = json.loads(body) if st == 200 else []
        app = apps[0]["id"] if apps else None
    if app is None:
        check(False, "serve: the server lists an app")
        return
    s = sc.Session(url, token, app, "phone")
    check(s.ws.status == 101 and s.pump(180, until=lambda: len(s.frames) > 0), "serve: a session's first frame")
    if not s.frames:
        return
    session_restarts(s, "serve", inspect)
    s.ws.send("", op=8, raw=b"")


def serve(apksim, apk, out):
    port = free_port()
    log = open(os.path.join(out, "serve.log"), "w")
    state = tempfile.mkdtemp(prefix="restart-check-serve-")
    p = subprocess.Popen([apksim, "serve", "--port", str(port), "--apps", apk, "--inspect-network", "--allow-logcat"], stdout=subprocess.DEVNULL, stderr=log,
                         env=dict(os.environ, APKSIM_HOME=state))
    try:
        url = f"http://127.0.0.1:{port}"
        up = until(lambda: p.poll() is None and sc.http(url, "/api/health")[0] == 200 if listening(port) else False, 60, 0.3)
        check(bool(up), f"serve: the server is up ({log.name})")
        if up:
            serve_session(url, None, None, True)
    finally:
        p.terminate()
        try:
            p.wait(20)
        except subprocess.TimeoutExpired:
            p.kill()
        shutil.rmtree(state, ignore_errors=True)


def beam(apksim, apk, out):
    import hashlib
    bc = load("beam-check")
    state = tempfile.mkdtemp(prefix="restart-check-beam-")
    env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="allow")
    gp, origin = free_port(), "http://restart.beam-check.test"
    log = open(os.path.join(out, "beam-agent.log"), "w")
    g = subprocess.Popen([apksim, "beam", "--port", str(gp)], stdout=subprocess.DEVNULL, stderr=log, env=env)
    try:
        if not bc.wait_up(gp, "/beam/hello"):
            check(False, f"beam: the agent is up ({log.name})")
            return
        with open(apk, "rb") as f:
            body = f.read()
        grant, _ = bc.begin(gp, origin, {"sha256": hashlib.sha256(body).hexdigest(), "name": "restart-check.apk", "size": len(body), "options": []}, body)
        s = bc.open_session(gp, grant, origin)
        check(len(s.frames) > 0, "beam: a session's first frame")
        if s.frames:
            session_restarts(s, "beam")
            s.ws.send("", op=8, raw=b"")
            time.sleep(2)
    finally:
        g.terminate()
        try:
            g.wait(30)
        except subprocess.TimeoutExpired:
            g.kill()
        shutil.rmtree(state, ignore_errors=True)
        shutil.rmtree(bc.STATE, ignore_errors=True)


def listening(port):
    try:
        socket.create_connection(("127.0.0.1", port), timeout=1).close()
        return True
    except OSError:
        return False


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apk", nargs="?")
    ap.add_argument("--apksim", default=os.path.join(os.path.dirname(HERE), "apksim"))
    ap.add_argument("--only", choices=["plain", "serve", "beam"])
    ap.add_argument("--out", help="where the logs go (default: a temporary folder)")
    ap.add_argument("--serve-url", help="check a session of this running server instead")
    ap.add_argument("--token", help="that server's token file")
    ap.add_argument("--inspect", action="store_true", help="that server runs --inspect-network and --allow-logcat: check they are kept")
    ap.add_argument("--app", help="that server's app id (default: the first listed)")
    a = ap.parse_args()
    if a.serve_url:
        token = open(a.token).read().strip() if a.token else None
        serve_session(a.serve_url.rstrip("/"), token, a.app, a.inspect)
    else:
        if not a.apk:
            ap.error("an APK, or --serve-url")
        apk = os.path.abspath(a.apk)
        out = a.out or tempfile.mkdtemp(prefix="restart-check-")
        os.makedirs(out, exist_ok=True)
        mac = sys.platform == "darwin"
        if a.only in (None, "plain"):
            plain(a.apksim, apk, out, False)
            if mac:
                plain(a.apksim, apk, out, True)
        if a.only in (None, "serve"):
            serve(a.apksim, apk, out)
        if a.only in (None, "beam") and mac:
            beam(a.apksim, apk, out)
        print("logs: " + out)
    if sc.FAILED:
        print(f"{len(sc.FAILED)} check(s) failed")
        sys.exit(1)
    print("restart check passed")


if __name__ == "__main__":
    main()
