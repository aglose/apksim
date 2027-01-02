#!/usr/bin/env python3
"""Times beamed sessions from the page's start to the first frame in the tab (docs/beam.md "Measurements to keep").

    scripts/beam-bench.py APK [APK...] [--runs 3] [--mode new|same|sibling] [--apksim ./apksim] [--state DIR]
                          [--no-startup-cache] [--json FILE]

Starts an agent of its own on a free port and acts as a trusted page: `POST /beam/start`, the upload when the agent asks
for the build, then the session's WebSocket read to its first frame. The agent runs in a state folder of the bench's own
(APKSIM_HOME): a temporary one with clones of the launcher's startup cache and framework table, so its instances start
as the launcher's do, removed at the end with its standbys, or `--state DIR`. A startup cache the launcher would not use
(built for another folder or release, or none) stops the bench, as its instances would start without one (and an
installed release's agent would build one meanwhile): `--no-startup-cache` times them so. The Mac's own agent, its kept builds and
the sites it trusts are left alone: the bench trusts its own origin in that folder (revoked at the end in a `--state`
folder that did not trust it before) and refuses any other (`APKSIM_BEAM_CONSENT=deny`). A `new` run sweeps the
folder's kept builds (keep-days 0), which is why a `--state` folder should be one of its own too. Each run prints the start (request and upload), the launch (the
socket's opening to the first frame), the total, and what the instance's log says: its own first-frame mark, how many
classes it translated ahead, how many it saved (translated in this session, not found in a cache; and of those, found by
content in another build's pack), and a cold launch.

Modes:
- `new`: every run a build the agent has never seen (the agent runs with `--keep-days 0`, so a build and its caches go
  when its session ends): the APK's first visit, every class translated.
- `same`: the build kept between runs; a first, uncounted run fills its caches. What a returning visitor gets.
- `sibling`: a second build of the same app after a first one (the first build's caches are its siblings', docs/beam.md
  "The beam sandbox"): the APK given again with a file added and signed with a key of the bench's own (both builds), so
  its DEX files are the first build's. Needs the Android SDK's apksigner and keytool.
"""
import argparse
import glob
import hashlib
import json
import os
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import importlib.util  # noqa: E402

_spec = importlib.util.spec_from_file_location("beamcheck", os.path.join(HERE, "beam-check.py"))

ORIGIN = "http://bench.beam-bench.test"


def load_beamcheck():
    m = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(m)
    return m


def sh(*args, env=None, timeout=120):
    return subprocess.run(list(args), capture_output=True, text=True, env=env, timeout=timeout)


def launcher_root(apksim):
    """The install folder as the launcher works it out (ROOT): links to the file followed, the folder's path as given."""
    src = apksim
    while os.path.islink(src):
        link = os.readlink(src)
        src = link if link.startswith("/") else os.path.join(os.path.dirname(src), link)
    return os.path.abspath(os.path.dirname(src) or ".")


def installed_state():
    """An installed release's state folder, as the launcher chooses it: ~/Library/Application Support/apksim on a Mac,
    $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere."""
    if sys.platform == "darwin":
        return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "apksim")
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"), "apksim")


def launcher_state(apksim):
    """The state folder the launcher uses by itself: APKSIM_HOME, else the install's own for a release, else work/."""
    if os.environ.get("APKSIM_HOME"):
        return os.environ["APKSIM_HOME"]
    root = launcher_root(apksim)
    return installed_state() if os.path.isfile(os.path.join(root, "work", "release")) else os.path.join(root, "work")


def first_line(path):
    try:
        with open(path) as f:
            return f.readline().strip()
    except OSError:
        return ""


def startup_cache_ok(apksim, state):
    """Whether the launcher would use this folder's startup cache (its read_aot_root): built for this install folder and,
    for an installed release, for this release and since its jar."""
    root = launcher_root(apksim)
    aot = os.path.join(state, "app.aot")
    if os.environ.get("APKSIM_NOCACHE") or not os.path.isfile(aot) or first_line(os.path.join(state, "app.aot.root")) != root:
        return False
    if not os.path.isfile(os.path.join(root, "work", "release")):
        return True
    built = first_line(os.path.join(state, "app.aot.release"))
    return bool(built) and built == first_line(os.path.join(root, "work", "release")) and \
        os.path.getmtime(os.path.join(root, "work", "apksim.jar")) <= os.path.getmtime(aot)


def scratch_state(apksim):
    """A temporary state folder with clones (APFS: no space; a copy elsewhere) of the launcher's startup cache and the
    framework's resource table, which a fresh folder would build at its first launches."""
    src = launcher_state(apksim)
    state = tempfile.mkdtemp(prefix="beam-bench-")
    for name in ("app.aot", "app.aot.root", "app.aot.release", os.path.join("cache", "framework")):
        p = os.path.join(src, name)
        if os.path.exists(p):
            dst = os.path.join(state, name)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if sh("/bin/cp", "-Rc", p, dst).returncode:
                subprocess.run(["cp", "-R", p, dst], check=True)
    return state


def trusted(state):
    try:
        with open(os.path.join(state, "beam", "trust.json")) as f:
            return json.load(f).get(ORIGIN) == "always"
    except (OSError, ValueError):
        return False


def stop_standbys(apksim, state):
    """The standbys of the bench's own folder: those --stop-standbys lists, and the beam one (its name carries a tag),
    and their logs, which --stop-standbys leaves (beside their sockets, named after the folder: new for each bench)."""
    env = dict(os.environ, APKSIM_HOME=state)
    try:
        sh(apksim, "--stop-standbys", env=env)
        ps = sh("ps", "eww", "-ax", "-o", "pid,command").stdout
        for line in ps.split("\n"):
            if f"APKSIM_HOME={state}" in line and "dev.apksim.Main" in line:
                try:
                    os.kill(int(line.split()[0]), signal.SIGTERM)
                except (OSError, ValueError):
                    pass
    finally:
        root = launcher_root(apksim)
        client = os.path.join(root, "work", "runtime", "apksim-client")
        key = root if state == os.path.join(root, "work") else f"{root}:{state}"
        for flags in ("", "n", "s", "ns", "k", "nk", "sk", "nsk", "b", "nb", "kb", "nkb"):
            try:
                socks = sh(client, "sock", key, flags, "8").stdout.split()
            except OSError:
                break
            for sock in socks:
                try:
                    os.remove(sock + ".log")
                except OSError:
                    pass


def build_tools():
    home = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or os.path.expanduser("~/Library/Android/sdk")
    signers = sorted(glob.glob(os.path.join(home, "build-tools", "*", "apksigner")))
    keytool = shutil.which("keytool") or os.path.join(os.environ.get("JAVA_HOME", ""), "bin", "keytool")
    return (signers[-1] if signers else None), (keytool if keytool and os.path.exists(keytool) else None)


def signed_variants(apk, folder):
    """Two builds of the APK signed with one key of the bench's own: the APK as it is (re-signed) and with a file added."""
    apksigner, keytool = build_tools()
    if not apksigner or not keytool:
        sys.exit("sibling mode needs the Android SDK's apksigner and a keytool")
    ks = os.path.join(folder, "bench.jks")
    r = sh(keytool, "-genkeypair", "-keystore", ks, "-storepass", "benchpass", "-keypass", "benchpass", "-alias", "b",
           "-keyalg", "RSA", "-keysize", "2048", "-validity", "3650", "-dname", "CN=beam-bench")
    if r.returncode:
        sys.exit("keytool: " + r.stderr)
    out = []
    for n, extra in ((1, None), (2, b"beam-bench second build\n")):
        unsigned = os.path.join(folder, f"u{n}.apk")
        with zipfile.ZipFile(apk) as zin, zipfile.ZipFile(unsigned, "w") as zout:
            for info in zin.infolist():
                if info.filename.startswith("META-INF/") and info.filename.split("/")[-1].upper().endswith((".SF", ".RSA", ".EC", ".DSA", ".MF")):
                    continue
                zout.writestr(info, zin.read(info.filename))
            if extra:
                zout.writestr(zipfile.ZipInfo("assets/beam-bench.txt"), extra)
        signed = os.path.join(folder, f"b{n}.apk")
        r = sh(apksigner, "sign", "--ks", ks, "--ks-pass", "pass:benchpass", "--key-pass", "pass:benchpass",
               "--alignment-preserved", "--out", signed, unsigned, timeout=600)
        if r.returncode:
            sys.exit("apksigner: " + r.stderr + r.stdout)
        out.append(signed)
    return out


class Agent:
    def __init__(self, bc, apksim, state, keep_days, no_cache):
        self.bc, self.apksim, self.state = bc, apksim, state
        self.env = dict(os.environ, APKSIM_HOME=state, APKSIM_BEAM_CONSENT="deny")
        if no_cache:
            self.env["APKSIM_NOCACHE"] = "1"  # nor does an installed release's agent build one meanwhile
        self.port = bc.free_port()
        sh(apksim, "beam", "trust", "allow", ORIGIN, env=self.env)
        self.log = tempfile.NamedTemporaryFile("w", prefix="beam-bench-agent-", suffix=".log", delete=False)
        args = [apksim, "beam", "--port", str(self.port)]
        if keep_days is not None:
            args += ["--keep-days", str(keep_days)]
        self.p = subprocess.Popen(args, env=self.env, stdout=subprocess.DEVNULL, stderr=self.log, text=True)
        if not bc.wait_up(self.port, "/beam/hello"):
            tail = open(self.log.name).read()[-2000:]
            self.stop()
            sys.exit("the agent did not come up: " + tail)
        # A trusted page's hello boots the beam standby; give it time, so runs measure warm hand-offs.
        bc.req(self.port, "GET", "/beam/hello", ORIGIN)
        time.sleep(4)

    def stop(self):
        self.p.terminate()
        try:
            self.p.wait(20)
        except subprocess.TimeoutExpired:
            self.p.kill()
        self.log.close()
        try:
            os.remove(self.log.name)
        except OSError:
            pass

    def run(self, body, sha, name):
        bc = self.bc
        start = {"sha256": sha, "name": name, "size": len(body), "options": []}
        t0 = time.time()
        grant, sent = bc.begin(self.port, ORIGIN, start, body)
        t1 = time.time()
        if "token" not in grant:
            return {"error": f"no grant: {grant}"}
        s = bc.open_session(self.port, grant, ORIGIN)
        t2 = time.time()
        first = s.frames[0][0] / 1000 if s.frames else None
        info = bc.session_info(s)
        pid = s.stats.get("pid", 0)
        bc.close_session(s)
        r = {"start": t1 - t0, "uploaded": sent, "launch": (first - t1) if first else None,
             "total": (first - t0) if first else None, "pid": pid, "session": info.get("session") or info.get("id")}
        # The agent moves the instance's caches into the build's once it has exited: wait for that before the next run.
        time.sleep(2.5)
        r.update(self.instance_log(t0))
        return r

    def instance_log(self, since):
        """What the newest session log written since the run started says about the instance's start."""
        logs = sorted((p for p in glob.glob(os.path.join(self.state, "beam", "logs", "*.log")) if os.path.getmtime(p) >= since),
                      key=os.path.getmtime)
        if not logs:
            return {}
        text = open(logs[-1], errors="replace").read()
        out = {"log": logs[-1]}
        m = re.findall(r"first-frame\s+(\d+) ms", text)
        if m:
            out["own_first_frame"] = int(m[-1]) / 1000
        # The launcher's and the runtime's own lines, not the app's (its output is in the same log).
        m = re.search(r"^\[apksim\] translated (\d+) of (\d+) classes missing from their pack ahead", text, re.M)
        if m:
            out["ahead"] = int(m.group(1))
        # The saver may write more than once (when idle, then at the quit).
        saves = re.findall(r"^\[apksim\] saved (\d+) translated classes(?: \((\d+) found by content)?", text, re.M)
        if saves:
            out["saved"] = sum(int(n) for n, _ in saves)
            out["by_content"] = sum(int(c or 0) for _, c in saves)
        m = re.search(r"^\[apksim\] cold launch: .*$", text, re.M)
        if m:
            out["cold"] = m.group(0)[:160]
        return out


def fmt(x):
    return "-" if x is None else f"{x:6.2f}"


def report(label, rows):
    print(f"\n{label}")
    print("  run  start  launch   total  own-ff  ahead  saved  content  cold")
    for i, r in enumerate(rows, 1):
        if "error" in r:
            print(f"  {i:3d}  {r['error']}")
            continue
        # No line, no number: nothing translated ahead or saved (a build whose classes were all cached saves none).
        extra = f"  {r.get('ahead', 0):>5}  {r.get('saved', 0):>5}  {r.get('by_content', 0):>7}"
        print(f"  {i:3d} {fmt(r['start'])} {fmt(r['launch'])} {fmt(r['total'])} {fmt(r.get('own_first_frame'))}{extra}"
              f"  {'cold' if r.get('cold') else ''}")
    ok = [r for r in rows if r.get("total") is not None]
    if ok:
        print(f"  median: start {statistics.median(r['start'] for r in ok):.2f} s, launch {statistics.median(r['launch'] for r in ok):.2f} s,"
              f" total {statistics.median(r['total'] for r in ok):.2f} s")
    for r in rows:
        if r.get("cold"):
            print("  " + r["cold"])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apks", nargs="+")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--mode", choices=["new", "same", "sibling"], default="new")
    ap.add_argument("--apksim", default=os.path.join(os.path.dirname(HERE), "apksim"))
    ap.add_argument("--state", help="a state folder of the bench's own (APKSIM_HOME): `new` runs sweep its kept builds;"
                    " default: a temporary one")
    ap.add_argument("--no-startup-cache", action="store_true",
                    help="time instances that start without the startup cache, when the launcher's would not be used")
    ap.add_argument("--json", help="write the runs here")
    a = ap.parse_args()
    bc = load_beamcheck()
    shutil.rmtree(bc.STATE, ignore_errors=True)  # beam-check makes a folder of its own as it is read; the bench needs none
    if not a.no_startup_cache and not startup_cache_ok(a.apksim, a.state or launcher_state(a.apksim)):
        sys.exit(f"beam-bench: the startup cache in {a.state or launcher_state(a.apksim)} is not one the launcher would use"
                 " (none, or built for another folder or release): instances would start without it. Build it"
                 " (scripts/train.sh, or apksim --train), or pass --no-startup-cache to time them so.")
    state = a.state or scratch_state(a.apksim)
    was_trusted = trusted(state)
    try:
        run_all(a, bc, state)
    finally:
        if not a.state:
            try:
                stop_standbys(a.apksim, state)
            finally:
                shutil.rmtree(state, ignore_errors=True)
        elif not was_trusted:
            sh(a.apksim, "beam", "trust", "revoke", ORIGIN, env=dict(os.environ, APKSIM_HOME=state))


def run_all(a, bc, state):
    results = {}
    for apk in a.apks:
        if a.mode == "sibling":
            folder = tempfile.mkdtemp(prefix="beam-bench-sign-")
            try:
                rows = []
                for n in range(a.runs):
                    # A fresh pair each run (a new key: no earlier build of the pair's identity is kept), in an agent that
                    # keeps builds: the first build's session leaves its caches, the second build's is what is timed.
                    b1, b2 = signed_variants(apk, folder)
                    agent = Agent(bc, a.apksim, state, None, a.no_startup_cache)
                    try:
                        for b in (b1,):
                            body = open(b, "rb").read()
                            agent.run(body, hashlib.sha256(body).hexdigest(), os.path.basename(apk))
                        body = open(b2, "rb").read()
                        rows.append(agent.run(body, hashlib.sha256(body).hexdigest(), os.path.basename(apk)))
                    finally:
                        agent.stop()
                        for b in (b1, b2):
                            body = open(b, "rb").read()
                            forget_build(state, hashlib.sha256(body).hexdigest())
                    for f in os.listdir(folder):
                        os.remove(os.path.join(folder, f))
            finally:
                shutil.rmtree(folder, ignore_errors=True)
        else:
            body = open(apk, "rb").read()
            sha = hashlib.sha256(body).hexdigest()
            agent = Agent(bc, a.apksim, state, 0 if a.mode == "new" else None, a.no_startup_cache)
            try:
                if a.mode == "same":
                    agent.run(body, sha, os.path.basename(apk))  # fills the build's caches; not counted
                rows = [agent.run(body, sha, os.path.basename(apk)) for _ in range(a.runs)]
            finally:
                agent.stop()
                if a.mode == "same":
                    forget_build(state, sha)
        results[apk] = rows
        report(f"{os.path.basename(apk)} ({a.mode})", rows)
    if a.json:
        with open(a.json, "w") as f:
            json.dump(results, f, indent=1)


def forget_build(state, sha):
    """Deletes a build the bench kept (its APK and caches), so a later `new` run starts without them."""
    for p in [os.path.join(state, "beam", "cache", sha), os.path.join(state, "beam", "uploads", sha + ".apk")] + \
            glob.glob(os.path.join(state, "cache", sha + ".apk-*")):
        if os.path.isdir(p):
            shutil.rmtree(p, ignore_errors=True)
        elif os.path.exists(p):
            os.remove(p)


if __name__ == "__main__":
    main()
