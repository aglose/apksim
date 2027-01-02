#!/usr/bin/env python3
"""Checks the flight recorder (docs/flight-recorder.md) against the test app and the network fixture.

Usage: rec-check.py APP.apk [OUT]

Launches the app headless with `--rec all` and the fixture server mapped in, then: switches to the Trips tab (SQLite),
opens the network screen and fetches over OkHttp and HttpURLConnection, sets the clipboard (left out of the
recording), turns the screen channel off and on again, takes a checkpoint and reads it back (`rec checkpoint
verify`), saves the last 60 s and checks the bundle: manifest (format, package, APK hash, checkpoint and its device),
input (the taps as down/up events, the `open` commands, the clipboard text left out), logcat lines, the HAR (both
fetches, Authorization redacted), db calls (the trips table, no values), a well-formed Motion-JPEG AVI, and the
checkpoint (state.bin, data.zip in SlotPack's format with the trips database). Then the last launch crashes on
purpose (apksim://crash?kind=post) and must leave a `-crash.apkrec` whose manifest has the exception. OUT (default
work/rec-check) is emptied first.

Also: pasted text is left out, the checkpoint holds the databases in a read transaction (no "cloned as a file" note,
no -shm in data.zip), a rotation keeps the movie's length (one frame per slot, fitted), two saves at once write two
files, `rec clear` and `rec off logcat` keep what came before out of the next save, and a save followed at once by
`quit` is still written. A launch with `--rec input --rec-checkpoint 5` checks when periodic checkpoints are taken:
none while the screen animates (the Shader tab), one once it is still, and one before the next input after the
interval rather than after it (issue 320).
"""
import argparse, json, os, re, shutil, socket, struct, subprocess, sys, tempfile, time, zipfile, io
from pathlib import Path

ROOT = os.path.abspath(os.path.dirname(os.path.abspath(sys.argv[0])) + "/..")
PORT = int(os.environ.get("RECCHECK_PORT", "7493"))
problems = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        problems.append(what)
    return ok


class Drive:
    def __init__(self, port):
        for _ in range(600):
            try:
                self.s = socket.create_connection(("127.0.0.1", port), timeout=1)
                break
            except OSError:
                time.sleep(0.1)
        else:
            raise SystemExit("the app never opened its control port")
        self.s.settimeout(60)
        self.f = self.s.makefile("rw")

    def __call__(self, cmd):
        self.f.write(cmd + "\n")
        self.f.flush()
        return self.f.readline().strip()

    def nodes(self):
        return self("nodes")

    def tap_text(self, text):
        for m in re.finditer(r'\[(\d+),(\d+),(\d+),(\d+)\] text="((?:[^"\\]|\\.)*)"', self.nodes()):
            if m.group(5) == text:
                x1, y1, x2, y2 = map(int, m.groups()[:4])
                return self(f"tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
        raise SystemExit(f'no "{text}" on screen')

    def wait_text(self, prefix, bad=("idle", "fetching"), seconds=30):
        t = ""
        for _ in range(seconds * 2):
            time.sleep(0.5)
            for m in re.finditer(r'text="((?:[^"\\]|\\.)*)"', self.nodes()):
                if m.group(1).startswith(prefix):
                    t = m.group(1)
            if t and not any(t.endswith(b) for b in bad):
                return t
        return t


def avi(data):
    if data[:4] != b"RIFF" or data[8:12] != b"AVI " or struct.unpack("<I", data[4:8])[0] != len(data) - 8:
        return "bad RIFF header or size"
    i = data.index(b"avih")
    usec, _, _, _, frames, _, _, _, w, h = struct.unpack("<10I", data[i + 8:i + 48])
    if b"MJPG" not in data[:300]:
        return "not MJPG"
    i = data.index(b"idx1")
    n = struct.unpack("<I", data[i + 4:i + 8])[0] // 16
    first = struct.unpack("<I", data[i + 16:i + 20])[0] if n else 0
    movi = data.index(b"movi")
    jpeg_ok = n == 0 or data[movi + first + 8:movi + first + 10] == b"\xff\xd8"
    return w, h, round(1_000_000 / usec), frames, n, jpeg_ok


def saved_pair(first, second, folder):
    """Parse FlightRecorder's two replies without splitting the paths at spaces."""
    paths = []
    for reply in (first, second):
        match = re.fullmatch(r"saving (.+\.apkrec) \(\d+ s, (?:no checkpoint|from checkpoint #\d+)\)", reply)
        if not match:
            return []
        path = Path(match.group(1))
        if path.parent != folder or path.resolve() != path or path in paths:
            return []
        paths.append(path)
    return paths


def launch(out, env, log, *extra):
    # Control splits arguments on whitespace. Send relative save names from the private state folder.
    os.makedirs(env["APKSIM_HOME"], exist_ok=True)
    p = subprocess.Popen([os.path.join(ROOT, "apksim"), "--headless", "--fresh", "--no-autofill",
                          "--control", str(PORT), *extra, a.app],
                         stdout=open(os.path.join(out, log), "w"), stderr=subprocess.STDOUT, cwd=env["APKSIM_HOME"], env=env)
    return p


def main():
    global a
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("app")
    ap.add_argument("out", nargs="?", default=os.path.join(ROOT, "work/rec-check"))
    a = ap.parse_args()
    a.app = os.path.abspath(a.app)
    out = os.path.abspath(a.out)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(os.path.join(out, "fixture"))
    try:
        socket.create_connection(("127.0.0.1", PORT), timeout=0.5).close()
        raise SystemExit(f"port {PORT} already has something on it; set RECCHECK_PORT")
    except OSError:
        pass
    # Keep HOME for the Mac sandbox's read and write restrictions. Skip the user's saved settings.
    with tempfile.TemporaryDirectory(prefix="rec-check-") as scratch:
        scratch = os.path.realpath(scratch)
        env = dict(os.environ, TMPDIR=scratch, APKSIM_HOME=os.path.join(scratch, "state"),
                   APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1", APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE="")
        env.pop("APKSIM_SECRETS_KEY_FILE", None)
        run(out, env)


def run(out, env):
    fixture_py = os.path.join(ROOT, "scripts/network-fixture.py")
    subprocess.run([sys.executable, fixture_py, os.path.join(out, "fixture"), "--cert-only"], check=True)
    fixture = subprocess.Popen([sys.executable, fixture_py, os.path.join(out, "fixture")],
                               stdout=open(os.path.join(out, "fixture.log"), "w"), stderr=subprocess.STDOUT)
    app = None
    try:
        fport = None
        for _ in range(100):
            m = re.search(r"^ready (\d+)", (Path(out) / "fixture.log").read_text(), re.M)
            if m:
                fport = m.group(1)
                break
            time.sleep(0.1)
        if not fport:
            raise SystemExit("the fixture server did not start")
        # A Mac launch can write under APKSIM_HOME. Publish the saves where trace-viewer-check expects them.
        state = Path(env["APKSIM_HOME"])
        bundle_dir = str(state / "bundles")
        app = launch(out, env, "rec.log", "--rec", "all", "--rec-checkpoint", "5",
                     "--network-host", f"api.apksim.test=127.0.0.1:{fport}",
                     "--network-trust", os.path.join(out, "fixture/cert.pem"))
        d = Drive(PORT)
        time.sleep(2.5)
        print("== channels")
        status = d("rec")
        check(status.startswith("rec: input logcat net db screen"), f"all channels on at launch: {status[:80]}")
        d("tap 300 1690")  # Trips
        time.sleep(1.5)
        d("open apksim://network")
        time.sleep(2.5)
        d.tap_text("Fetch")
        r1 = d.wait_text("okhttp:")
        check(r1.startswith("okhttp: 200"), f"OkHttp fetch through the capture: {r1}")
        d.tap_text("URL")
        r2 = d.wait_text("urlconnection:")
        check(r2.startswith("urlconnection: 200"), f"HttpURLConnection fetch through the capture: {r2}")
        check(d("clipboard set a-secret-clipboard-value").startswith("ok"), "clipboard set")
        d("notifications reply 1 a-secret-reply")  # kept whether or not there is one to reply to
        pasted = d("paste")
        print("  ..    " + pasted)
        check(d("rec off screen") == "screen: off", "screen off on the fly")
        time.sleep(0.5)
        check(d("rec on screen") == "screen: on", "screen on again")
        d("back")
        time.sleep(1.5)
        print("== checkpoint")
        cp = d("rec checkpoint now")
        check(cp.startswith("checkpoint #"), f"checkpoint now: {cp}")
        check("cloned as a file" not in cp and "cloned as files" not in cp, "databases held in a read transaction while cloned")
        v = d("rec checkpoint verify")
        check(" ok: " in v and "MainActivity" in v and "data " in v, f"checkpoint reads back: {v}")
        d("rotate landscape")
        time.sleep(2)
        d("rotate portrait")
        time.sleep(2)
        d("tap 733 1533")
        time.sleep(1)
        print("== save")
        s = d("rec save 60 bundles/window.apkrec")
        check(s.startswith("saving "), f"save: {s}")
        status = ""
        for _ in range(60):
            time.sleep(0.5)
            status = d("rec")
            if "last save:" in status and "writing" not in status.split("last save:")[1]:
                break
        check("KB in" in status.split("last save:")[-1], "saved: " + status.split("last save:")[-1].strip())

        print("== two saves at once")
        s1, s2 = d("rec save 20"), d("rec save 20")
        files = saved_pair(s1, s2, state / "screenshots")
        if check(bool(files), f"two files in this run's screenshots folder: {s1[:90]} / {s2[:90]}"):
            for _ in range(60):
                # Each name is reserved as an empty file at once and replaced when the bundle is written.
                if all(f.is_file() and f.stat().st_size > 0 for f in files):
                    break
                time.sleep(0.5)
            for f in files:
                ok = f.is_file() and zipfile.is_zipfile(f) and "manifest.json" in zipfile.ZipFile(f).namelist()
                check(ok, "a whole bundle: " + f.name)
                if f.is_file():
                    shutil.move(str(f), os.path.join(bundle_dir, f.name))
            leftovers = [f for f in os.listdir(state / "screenshots") if f.endswith(".part") or f.endswith(".tmp")]
            check(not leftovers, f"no part files left: {leftovers}")

        print("== clear, logcat off")
        check(d("rec off logcat") == "logcat: off", "logcat off")
        check(d("rec clear") == "cleared", "clear")
        d("tap 130 1690")
        time.sleep(1.5)
        s = d("rec save 60 bundles/cleared.apkrec")
        check(s.startswith("saving "), f"save after clear: {s}")
        # The normal one-second window would select the older of these two.
        d("rec checkpoint now")
        latest = d("rec checkpoint now").split()[1]
        saved = d("rec save 0 bundles/latest.apkrec")
        check(saved.endswith("from checkpoint " + latest + ")"), "save 0 selects the newest checkpoint")
        print("== save, then quit at once")
        s = d("rec save 60 bundles/quit.apkrec")
        d("quit")
        app.wait(60)
        app = None
        bundle_dir = shutil.move(bundle_dir, os.path.join(out, "bundles"))
        check(os.path.isfile(os.path.join(bundle_dir, "quit.apkrec")), "the save before quit was written")
        check(not [f for f in os.listdir(bundle_dir) if f.endswith(".part") or f.endswith(".tmp")], "no part file left behind")
        check_bundle(os.path.join(bundle_dir, "window.apkrec"))
        print("== bundle cleared.apkrec")
        z = zipfile.ZipFile(os.path.join(bundle_dir, "cleared.apkrec"))
        check(z.read("logcat.txt") == b"", "no logcat from before the clear or while it was off")
        har = json.loads(z.read("network.har"))["log"]["entries"] if "network.har" in z.namelist() else []
        check(har == [], f"no network exchanges from before the clear ({len(har)})")
        cmds = [json.loads(l).get("cmd") for l in z.read("input.jsonl").decode().splitlines()]
        check(["open", "apksim://network"] not in cmds and "db.jsonl" not in z.namelist(), "no input or db calls from before the clear")

        print("== checkpoints wait until the app is at rest (issue 320)")
        app = launch(out, env, "rest.log", "--rec", "input", "--rec-checkpoint", "5")
        d = Drive(PORT)

        def taken():
            return re.findall(r"#\d+ \d+s ago \((\w[\w ]*)\)", d("rec"))

        for _ in range(20):
            time.sleep(0.5)
            if taken():
                break
        check(taken() == ["first"], f"a first checkpoint once the app is up and still: {taken()}")
        d("tap 720 1690")  # the Shader tab never stops drawing
        time.sleep(8)
        check(taken() == ["first"], f"none while the screen is animating, though one is due: {taken()}")
        check("one is due, waiting" in d("rec") and "the screen is drawing" in d("rec"), "and the status says what it waits for")
        d("tap 130 1690")  # Home: still
        for _ in range(16):
            time.sleep(0.5)
            if len(taken()) > 1:
                break
        check(taken()[-1:] == ["periodic"], f"taken once the screen has come to rest: {taken()}")
        n = len(taken())
        time.sleep(7)
        check(len(taken()) == n, f"none without input since the last one: {taken()}")
        d("tap 300 1690")
        time.sleep(0.5)
        check(taken()[-1:] == ["before input"], f"the next input after the interval: the checkpoint comes before it, not after: {taken()}")
        log = (Path(out) / "rest.log").read_text()
        check("(before input" in log, "and the log names it")
        check('text="Trips"' in d.nodes() or "Trip" in d.nodes(), "the tap still did its work")
        d("quit")
        app.wait(60)
        app = None

        print("== crash")
        # Exercise the default crash naming in a fresh state, even if a previous phase crashed.
        env = dict(env, APKSIM_HOME=os.path.join(env["TMPDIR"], "crash-state"))
        started = int(time.time())
        app = launch(out, env, "crash.log", "--rec", "input,logcat,screen")
        d = Drive(PORT)
        time.sleep(2.5)
        d("tap 300 1690")
        time.sleep(1.5)
        try:
            d("open apksim://crash?kind=post")
        except OSError:
            pass
        code = app.wait(60)
        app = None
        if check(code == 10, f"the crash ended the app with exit 10 (got {code})"):
            check_crash(Path(env["APKSIM_HOME"]) / "screenshots", started, bundle_dir)
    finally:
        if app is not None and app.poll() is None:
            # On an interrupted run the port may already belong to another instance.
            app.kill()
            app.wait(timeout=10)
        fixture.kill()
    print()
    if problems:
        print(f"{len(problems)} problem(s):")
        for p in problems:
            print("  " + p)
        sys.exit(1)
    print("all ok")


def check_crash(folder, started, bundle_dir):
    crashes = list(folder.glob("*-crash.apkrec")) if folder.resolve() == folder else []
    if not check(len(crashes) == 1, f"one crash bundle was saved (got {len(crashes)})"):
        return
    path, = crashes
    if not check(not path.is_symlink() and path.is_file(), "a regular crash bundle"):
        return
    if not check(path.stat().st_mtime >= started, "the bundle was written after launch"):
        return
    with zipfile.ZipFile(path) as z:
        man = json.loads(z.read("manifest.json"))
        if not check(man.get("package") == "dev.apksim.composeapp", "the test app crashed"):
            return
        crash = man.get("crash", "")
        if not check("Exception" in crash, "its manifest has the exception: " + crash.partition("\n")[0][:100]):
            return
        if not check("checkpoint" in man and "checkpoint/data.zip" in z.namelist(), "and a checkpoint to replay from"):
            return
    shutil.move(str(path), bundle_dir)


def check_bundle(path):
    print("== bundle " + os.path.basename(path))
    if not check(os.path.isfile(path), "the bundle exists"):
        return
    z = zipfile.ZipFile(path)
    names = set(z.namelist())
    for n in ["manifest.json", "input.jsonl", "logcat.txt", "network.har", "db.jsonl", "screen.avi",
              "checkpoint/state.bin", "checkpoint/stack.json", "checkpoint/data.zip"]:
        check(n in names, "has " + n)
    man = json.loads(z.read("manifest.json"))
    check(man.get("format") == "apksim-flight-recording/1", "format")
    check(man.get("package") == "dev.apksim.composeapp", "package")
    check(re.fullmatch(r"[0-9a-f]{64}", man.get("apkSha256", "")) is not None, "APK hash")
    cp = man.get("checkpoint", {})
    check(cp.get("activities") == ["dev.apksim.composeapp.MainActivity"], f"checkpoint stack {cp.get('activities')}")
    check("qualifiers" in cp.get("device", {}), "checkpoint has the device's qualifiers")
    events = [json.loads(l) for l in z.read("input.jsonl").decode().splitlines()]
    evs = [e.get("ev") for e in events]
    check(evs.count("down") >= 3 and evs.count("up") >= 3, f"taps as down/up events ({evs.count('down')} down)")
    check(all(e["t"] >= cp.get("uptime", 0) for e in events), "input starts at the checkpoint")
    cmds = [e["cmd"] for e in events if "cmd" in e]
    check(any(c[:2] == ["open", "apksim://network"] for c in cmds) or cp.get("uptime", 0) > 0, f"device commands kept: {cmds}")
    raw = z.read("input.jsonl").decode()
    check("a-secret-clipboard-value" not in raw, "clipboard text left out of the input")
    check("a-secret-reply" not in raw and ["notifications", "reply", "1", "<14 characters>"] in cmds, "a reply's text left out of the input")
    chars = [e for e in events if e.get("ev") == "char"]
    pasted = [e for e in chars if e.get("pasted")]
    check(all(e.get("redacted") and "v" not in e for e in pasted) and not [e for e in chars if "v" in e and e["v"] in map(ord, "a-secret")],
          f"pasted characters left out ({len(pasted)} pasted)")
    log = z.read("logcat.txt").decode()
    check(len(log.splitlines()) > 5, f"logcat lines ({len(log.splitlines())})")
    har = json.loads(z.read("network.har"))["log"]["entries"]
    urls = sorted(e["request"]["url"] for e in har)
    check("https://api.apksim.test/v1/greeting" in urls and "https://api.apksim.test/v1/plain" in urls, f"HAR has both fetches: {urls}")
    for e in har:
        auth = [h["value"] for h in e["request"]["headers"] if h["name"].lower() == "authorization"]
        check(auth in ([], ["REDACTED"]), f"Authorization redacted in {e['request']['url']}")
    check(b"test-token-123" not in z.read("network.har"), "no token in the HAR")
    db = [json.loads(l) for l in z.read("db.jsonl").decode().splitlines()]
    check(any(r.get("db") == "trips.db" and "trips" in r.get("sql", "") for r in db), f"db calls on trips.db ({len(db)})")
    check(not any("Italian vacation" in json.dumps(r) or "Roman vacation" in json.dumps(r) for r in db), "no values in db calls")
    v = avi(z.read("screen.avi"))
    if check(isinstance(v, tuple), f"screen.avi is a Motion-JPEG AVI: {v}"):
        w, h, fps, frames, n, jpeg_ok = v
        check(frames == n and frames > 10 and jpeg_ok, f"{w}x{h} at {fps} fps, {frames} frames, index {n}")
        check(max(w, h) <= 960, "scaled down")
        times = [int(t) for t in z.read("screen-times.txt").decode().split()]
        t0 = max(man["window"]["from"], times[0])
        slots = (man["window"]["to"] - t0) // (1000 // fps) + 1
        check(frames == slots, f"one movie frame per slot through the rotation ({frames} of {slots})")
    data = zipfile.ZipFile(io.BytesIO(z.read("checkpoint/data.zip")))
    dn = data.namelist()
    check("package" in dn and data.read("package") == b"dev.apksim.composeapp", "data.zip names the package")
    check(any(n.startswith("slot/") and n.endswith("trips.db") for n in dn), "data.zip has the trips database")
    check(not any(n.endswith("-shm") or n.endswith("-journal") for n in dn), "and no -shm or -journal files")
    st = z.read("checkpoint/state.bin")
    check(struct.unpack(">i", st[:4])[0] == 1, "state.bin has one activity")


if __name__ == "__main__":
    main()
