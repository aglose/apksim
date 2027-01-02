#!/usr/bin/env python3
"""Checks `apksim replay` (docs/replay.md) against the test app and the network fixture.

Usage: replay-check.py APP.apk [OUT] [--image IMAGE] [--changed APK] [--part basic|crash|signin]...

Records a session with `--rec all`: the Trips tab, a checkpoint, the network screen opened with `open` and its OkHttp
fetch against scripts/network-fixture.py, Back, then the Trips rename ("Italian vacation" -> "Roman vacation"). Then,
with the fixture server stopped, so every answer must come from the bundle's HAR:

  1. replays it with --control: the replay must match at every compared point, and once it is done the app must be
     on the Trips tab with the renamed trip, and still answer (a person can take over);
     also stop on the final touch down, cancel it, then rename the trip with a live tap;
  2. replays it without --control, and with Java saying something of its own: exit 0;
  3. replays it as a changed build (`--feature dev.apksim.testapp.rename_v2`: the rename writes "Roman holiday"):
     exit 3, the first divergence at the end (after the rename) and none before it, with the difference map written;
     with --changed APK, also that build (`--apk`, same signer) must diverge;
  4. records a crash (apksim://crash?kind=post, which saves a crash bundle by itself) and replays it: exit 10, and
     the report says the app crashed;
     Also Back and text sent right after an `open`, all due at once in the replay, reach the new screen (issue 1178);
  With --secrets only: passwords kept apart from a recording (apksim rec secrets), with a temporary state folder
     and key pair: typed again, matched exactly, in no report, log or journey; from a file; off; without the key.
  5. first records a password typed, a checkpoint, the sign-in sent and a 5 s window saved once the typing is older
     than it (the password must not be in the HAR); then records a session with a typed sign-in (apksim://network?signin=1: a user and a password typed into fields, a
     POST with both in its body, a GET with an id made at run time in its query, and a connect to a mapped host
     nothing listens on). The bundle must not hold the password anywhere, its sign-in request must hold the
     placeholder a replay types and be marked, and the failed connect must be an entry. Replayed as it is: the sign-in
     and the failed connect come out as recorded, the GET is unmatched, and the report and stderr name
     `--network-ignore-query device`; with `--loose`, and with that option, the replay matches at every point and
     every recorded request is asked again. A copy of the bundle whose sign-in entry is not marked and holds another
     body is unmatched there, with a note naming `--network-match method,url`.

Each replay's report.json `requests` and the summary line on stderr ("N of M recorded requests asked again, K
unmatched") are checked too.

--part runs only that part, or those (1 to 3 are `basic`, 4 is `crash`, 5 is `signin`): each records for itself, so CI runs
them side by side, with an OUT and a REPLAYCHECK_PORT (`basic` also takes the next one) of its own each.
--image IMAGE runs every launch in the Linux image (the fixture inside the recording's container). OUT (default
work/replay-check) is emptied first. Prints each replay's wall time and its points' pixel counts.
"""
import argparse, json, os, re, shutil, socket, subprocess, sys, tempfile, threading, time, zipfile
from pathlib import Path

ROOT = os.path.abspath(os.path.dirname(os.path.abspath(sys.argv[0])) + "/..")
PORT = int(os.environ.get("REPLAYCHECK_PORT", "7611"))  # the image's control port; the Mac uses --control auto
# The sign-in replays' threshold: a text field's caret in the other blink phase (44 pixels) and a frame the recorder kept
# a few characters into the typing (10 a password dot) are not divergences; a changed line of text is (868 above).
CARET = ["--threshold", "300"]
PASSWORD = "correct horse"  # what the fixture's /v1/signin takes; typed into a password field, so left out of recordings
# The parts --part takes, and their containers.
PARTS = {"basic": ["rec", "selection", "replay-a", "iso-1", "iso-2", "iso-3", "takeover", "quiet", "zero", "past-end", "no-input", "undated",
                   "replay-b", "replay-c", "replay-d"],
         "crash": ["crash", "replay-crash", "keys"],
         "signin": ["rec2", "rec3", "signin-a", "signin-b", "signin-c", "signin-d"]}
problems = []
a = None
procs = []


def read(path):
    with open(path, errors="replace") as f:
        return f.read()


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        problems.append(what)
    return ok


def wpath(p):
    """A path under OUT as the launched apksim sees it (/work inside the image)."""
    p = os.path.abspath(p)
    return "/work" + p[len(a.out):] if a.image else p


class Drive:
    def __init__(self, port, log=None, tries=900):
        for _ in range(tries):
            try:
                self.s = socket.create_connection(("127.0.0.1", port), timeout=1)
                self.s.settimeout(60)
                self.f = self.s.makefile("rw")
                if self("ping") == "pong":
                    return
            except OSError:
                pass
            time.sleep(0.2)
        raise SystemExit("the app never answered on its control port" + (": " + read(log)[-3000:] if log else ""))

    def __call__(self, cmd):
        self.f.write(cmd + "\n")
        self.f.flush()
        return self.f.readline().strip()

    def texts(self):
        return [m.group(1) for m in re.finditer(r'text="((?:[^"\\]|\\.)*)"', self("nodes"))]

    def tap_text(self, text, seconds=20):
        for _ in range(seconds * 4):
            for m in re.finditer(r'\[(\d+),(\d+),(\d+),(\d+)\] text="((?:[^"\\]|\\.)*)"', self("nodes")):
                if m.group(5) == text:
                    x1, y1, x2, y2 = map(int, m.groups()[:4])
                    return self(f"tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
            time.sleep(0.25)
        raise SystemExit(f'no "{text}" on screen: {self.texts()}')

    def wait_text(self, pred, seconds=30):
        for _ in range(seconds * 4):
            for t in self.texts():
                if pred(t):
                    return t
            time.sleep(0.25)
        return None


def launch(name, args, log, port=None, pre="", detach=True, env=None, cwd=None):
    """apksim ARGS on this Mac or in the image; returns (Popen, control port or None)."""
    logp = os.path.join(a.out, log)
    if not a.image:
        at = 1 if args[:1] == ["replay"] else 0  # options after the subcommand
        cmd = [os.path.join(ROOT, "apksim")] + args[:at] + (["--control", "auto"] if port is not None else []) + args[at:]
        p = subprocess.Popen(cmd, stdout=open(logp, "w"), stderr=subprocess.STDOUT, cwd=cwd or a.out,
                             env=env if env is not None else dict(os.environ, APKSIM_STANDBY="0"))
        procs.append(p)
        if port is None:
            return p, None
        for _ in range(1200):
            m = re.search(r"\[apksim\] control port (\d+)", read(logp))
            if m:
                return p, int(m.group(1))
            if p.poll() is not None:
                break
            time.sleep(0.1)
        raise SystemExit(f"{name}: no control port: " + read(logp)[-3000:])
    subprocess.run(["docker", "rm", "-f", name], capture_output=True)
    at = 1 if args[:1] == ["replay"] else 0
    cport = None if port is None else (PORT if port is True else int(port))
    if cport is not None:
        args = args[:at] + ["--control", str(cport), "--control-bind", "0.0.0.0"] + args[at:]
    quoted = " ".join("'" + x.replace("'", "'\\''") + "'" for x in args)
    script = f"{pre}exec apksim {quoted} > /work/{log} 2>&1"
    cmd = ["docker", "run", "--name", name, "--platform", a.platform, "-v", f"{a.out}:/work"]
    if cport is not None:
        cmd += ["-p", f"127.0.0.1:{cport}:{cport}"]
    cmd += ["--entrypoint", "bash", a.image, "-c", script]
    p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    procs.append(p)
    return p, cport


def finish(p, seconds=240):
    try:
        return p.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        p.kill()
        return None


def report(name):
    path = os.path.join(a.out, name, "report.json")
    return json.load(open(path)) if os.path.exists(path) else {}


def show(r):
    pts = r.get("points", [])
    return ", ".join(f"{p['n']}:{p['pixels']}{'!' if p['diverged'] else ''}" for p in pts) + f" (threshold {r.get('threshold')})"


def still(d, ms=10000):
    """After each step of a recording, before the next: the step's last frame is what a replay is compared with before the
    next one, so it must be a still screen (a text field's focus animation takes 150 ms, and seconds on a full machine),
    and in the recording: FlightRecorder keeps 5 frames a second and draws the one it skipped again 200 ms later. The
    first settle can answer just before that frame, and the loop may then sleep 250 ms before it draws it: the second
    waits for it, and for messages due within 600 ms only, as the first has waited for the others."""
    for cmd in (f"settle {ms}", "settle 10000 400 600"):
        r = d(cmd)
        if not r.startswith("settled"):
            print(f"  ..    {cmd}: {r}")  # the reason, should the next point diverge


def record(fport):
    print("== record")
    pre = ""
    if a.image:
        pre = ("python3 /work/network-fixture.py /work/fixture 8443 > /work/fixture.log 2>&1 & "
               "until grep -q ready /work/fixture.log 2>/dev/null; do sleep 0.2; done; ")
        fport = 8443
    # no_timings: the network screen leaves out how long a fetch took, real time a replay cannot repeat (the
    # recording keeps --feature flags, so the replays get it too).
    p, port = launch("replaycheck-rec", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                         "--feature", "dev.apksim.testapp.no_timings",
                                         "--network-host", f"api.apksim.test=127.0.0.1:{fport}",
                                         "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")), wpath(a.apk)],
                     "record.log", port=True, pre=pre)
    d = Drive(port, os.path.join(a.out, "record.log"))
    still(d, 20000)
    d("tap 300 1690")  # Trips
    check(d.wait_text(lambda t: t == "Italian vacation") is not None, "Trips shows Italian vacation")
    d("settle 5000")
    for _ in range(20):
        cp = d("rec checkpoint now")
        if cp.startswith("checkpoint #"):
            break
        time.sleep(0.5)
    check(cp.startswith("checkpoint #"), f"checkpoint: {cp}")
    time.sleep(1)
    d("open apksim://network")
    still(d)
    d.tap_text("Fetch")
    r = d.wait_text(lambda t: t.startswith("okhttp:") and not t.endswith(("idle", "fetching")))
    check(r is not None and r.startswith("okhttp: 200"), f"fetched from the fixture: {r}")
    time.sleep(4)  # (every replay gives the answer as long to arrive: with 1 s, two replays on a loaded machine were late)
    d("back")
    still(d)
    d.tap_text("Italian vacation")
    check(d.wait_text(lambda t: t == "Roman vacation") is not None, "renamed to Roman vacation")
    still(d)
    time.sleep(1)
    end = d.texts()
    bundle = os.path.join(a.out, "rec.apkrec")
    s = d("rec save 60 " + wpath(bundle))
    check(s.startswith("saving"), f"saved: {s}")
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    # Reuse the live source after the Trips recording is complete.
    record_selection(d)
    d("quit")
    finish(p, 60)
    z = zipfile.ZipFile(bundle)
    man = json.loads(z.read("manifest.json"))
    har = json.loads(z.read("network.har"))["log"]["entries"]
    events = z.read("input.jsonl").decode().splitlines()
    check(man.get("checkpoint", {}).get("device", {}).get("name") == "phone", "the checkpoint names its device")
    check(any("greeting" in e["request"]["url"] or "api.apksim.test" in e["request"]["url"] for e in har), f"the fetch is in the HAR ({len(har)} entries)")
    print(f"  ..    {len(events)} input lines, {man['counts'].get('screenFrames')} frames, end screen {end[:8]}")
    return bundle, end


BATTERY = "battery: 9%, unplugged, saver on"


def record_selection(d):
    """A synchronous setText on resume must not lose the range covering bc in abcd."""
    d("open apksim://edittext?resume=rebind")
    check(d.wait_text(lambda t: t == "abcd") is not None, "editor ready for checkpoint")
    check(d("battery 9 unplugged saver on") == BATTERY, "the battery is low before the checkpoint")
    d("settle 5000")
    cp = d("rec checkpoint now")
    check(cp.startswith("checkpoint #"), f"editor checkpoint: {cp}")
    bundle = os.path.join(a.out, "selection.apkrec")
    saved = d("rec save 0 " + wpath(bundle))
    check(saved.startswith("saving ") and saved.endswith("from " + cp.split(" (")[0] + ")"),
          f"saved the editor checkpoint: {saved}")
    for _ in range(100):
        if os.path.isfile(bundle):
            break
        time.sleep(0.2)
    check(os.path.isfile(bundle), "editor bundle written")
    d("type z")
    check(d.wait_text(lambda t: t == "azd") is not None, "source replaced the selected range after capture")


def replay_selection():
    p, port = launch("replaycheck-selection", ["replay", "--out", wpath(os.path.join(a.out, "selection")),
                      "--headless", "--input", "none", "--compare", "none",
                      wpath(os.path.join(a.out, "selection.apkrec"))], "selection.log", port=True)
    d = Drive(port, os.path.join(a.out, "selection.log"))
    for _ in range(600):
        status = d("replay")
        if re.match(r"replay: (matched|diverged|crashed|done)", status):
            break
        time.sleep(0.2)
    check(status.startswith(("replay: done", "replay: matched")), f"editor restored: {status[:160]}")
    check(d("battery") == BATTERY, f"and the battery: {d('battery')}")
    d("type z")
    check(d.wait_text(lambda t: t == "azd") is not None, "restore replaced the selected range")
    d("quit")
    finish(p, 60)


def replay_isolation(bundle):
    """Two concurrent replays from one checkpoint keep edits separate and leave the bundle intact (#1021)."""
    print("== two replays from one checkpoint stay isolated")
    t0 = time.time()
    p1, port1 = launch("replaycheck-iso-1", ["replay", "--out", wpath(os.path.join(a.out, "iso-1")), "--headless",
                                             "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")),
                                             wpath(bundle)], "iso-1.log", port=PORT)
    p2, port2 = launch("replaycheck-iso-2", ["replay", "--out", wpath(os.path.join(a.out, "iso-2")), "--headless",
                                             "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")),
                                             wpath(bundle)], "iso-2.log", port=PORT + 1)
    d1 = Drive(port1, os.path.join(a.out, "iso-1.log"))
    d2 = Drive(port2, os.path.join(a.out, "iso-2.log"))
    for label, d in (("iso-1", d1), ("iso-2", d2)):
        st = ""
        for _ in range(600):
            st = d("replay")
            if re.match(r"replay: (matched|diverged|crashed)", st):
                break
            time.sleep(0.2)
        check(st.startswith("replay: matched"), f"{label} matched: {st[:160]}")
        check("Roman vacation" in d.texts(), f"{label} starts on Roman vacation")
    print(f"  ..    two replays restored in {time.time() - t0:.1f} s")
    # Mutate different SQLite rows in each concurrent replay, then switch tabs so Trips re-reads db.all() from disk.
    d1.tap_text("Roman vacation")   # row 0 -> "Italian vacation"; "Tokyo weekend" unchanged
    d2.tap_text("Tokyo weekend")    # row 1 -> "Roman vacation"; "Italian vacation" absent
    for d in (d1, d2):
        d("settle 3000")
        d("tap 130 1690")  # Home
        d("settle 3000")
        d("tap 300 1690")  # Trips
        d("settle 3000")
    t1, t2 = d1.texts(), d2.texts()
    check("Italian vacation" in t1 and "Tokyo weekend" in t1, f"iso-1 kept only its own SQLite edit: {t1[:6]}")
    check("Roman vacation" in t2 and "Italian vacation" not in t2 and "Tokyo weekend" not in t2,
          f"iso-2 kept only its own SQLite edit: {t2[:6]}")
    d1("quit")
    d2("quit")
    finish(p1, 60)
    finish(p2, 60)
    # Replay the original bundle again and verify neither edit leaked into the checkpoint.
    p3, port3 = launch("replaycheck-iso-3", ["replay", "--out", wpath(os.path.join(a.out, "iso-3")), "--headless",
                                             "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")),
                                             wpath(bundle)], "iso-3.log", port=True)
    d3 = Drive(port3, os.path.join(a.out, "iso-3.log"))
    st3 = ""
    for _ in range(600):
        st3 = d3("replay")
        if re.match(r"replay: (matched|diverged|crashed)", st3):
            break
        time.sleep(0.2)
    check(st3.startswith("replay: matched"), f"iso-3 matched: {st3[:160]}")
    t3 = d3.texts()
    check("Roman vacation" in t3 and "Tokyo weekend" in t3 and "Italian vacation" not in t3,
          f"original checkpoint intact after both replays: {t3[:6]}")
    d3("quit")
    finish(p3, 60)


def replay_control(bundle, until=None):
    name = "replay-a" if until is None else "takeover"
    print(f"== replay with --control (fixture stopped, {name})")
    t0 = time.time()
    extra = [] if until is None else ["--until-ms", str(until), "--compare", "end", "--secrets", "off"]
    p, port = launch("replaycheck-" + name, ["replay", "--out", wpath(os.path.join(a.out, name)), "--headless",
                                             "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")),
                                             *extra, wpath(bundle)], name + ".log", port=True)
    d = Drive(port, os.path.join(a.out, name + ".log"))
    status = ""
    for _ in range(600):
        status = d("replay")
        if re.match(r"replay: (matched|diverged|crashed)", status):
            break
        time.sleep(0.2)
    took = time.time() - t0
    check(status.startswith("replay: matched"), f"replay matched: {status[:160]}")
    r = report(name)
    if until is not None:
        check([p["label"] for p in r.get("points", [])] == ["cutoff"], "compared the active touch exactly once")
        check(r.get("untilMs") == until and any("cancelled the active touch" in n for n in r.get("notes", [])),
              "replayed through the selected down and cancelled it")
        check(r.get("requests", {}).get("asked", 0) > 0 and r["requests"]["unmatched"] == 0,
              "the fetch before the cutoff was answered from the HAR")
        d("settle 5000")
        texts = d.texts()
        if check("Italian vacation" in texts and "Roman vacation" not in texts, "the recorded up never renamed the trip"):
            d.tap_text("Italian vacation")
            check(d.wait_text(lambda t: t == "Roman vacation") is not None, "a live tap renamed the trip")
    texts = d.texts()
    check("Roman vacation" in texts and "Italian vacation" not in texts, f"the app is on Trips with the renamed trip: {texts[:6]}")
    check(d("ping") == "pong", "the app answers after the replay (taken over)")
    print(f"  ..    {took:.1f} s from launch to the result; points {show(r)}; network {r.get('network')}")
    d("quit")
    finish(p, 60)
    return r


def replay_exit(name, bundle, extra, want, what, env=None, java=None):
    """JAVA: options for every JVM of the launch (JAVA_TOOL_OPTIONS)."""
    print(f"== {what}")
    if java:
        env = dict(env or dict(os.environ, APKSIM_STANDBY="0"), JAVA_TOOL_OPTIONS=java)
    t0 = time.time()
    p, _ = launch(f"replaycheck-{name}", ["replay", "--out", wpath(os.path.join(a.out, name)), "--headless",
                                          "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem"))] + extra + [wpath(bundle)],
                  f"{name}.log", pre=f"export JAVA_TOOL_OPTIONS='{java}'; " if java else "", detach=False, env=env)
    code = finish(p)
    if a.image and code is not None:
        subprocess.run(["docker", "rm", "-f", f"replaycheck-{name}"], capture_output=True)
    took = time.time() - t0
    log = read(os.path.join(a.out, f"{name}.log"))
    check(code == want, f"exit {code} (want {want}) in {took:.1f} s" + ("" if code == want else ": " + log[-1500:]))
    r = report(name)
    print(f"  ..    points {show(r)}")
    return r


def cutoff_checks(bundle):
    with zipfile.ZipFile(bundle) as z:
        manifest = json.loads(z.read("manifest.json"))
        journal = [json.loads(line) for line in z.read("input.jsonl").splitlines()]
    start = manifest["checkpoint"]["wall"]
    end = manifest["window"]["to"] - start
    down = next(e for e in reversed(journal) if e.get("ev") == "down")
    replay_control(bundle, down["w"] - start)
    # The Trips screen was quiet for a second before opening the network screen.
    opened = next(e for e in journal if e.get("cmd", [])[:1] == ["open"])
    quiet = replay_exit("quiet", bundle, ["--until-ms", str(opened["w"] - start - 1)], 0,
                        "default comparisons just before the open command")
    labels = [p["label"] for p in quiet.get("points", [])]
    check(labels[-1:] == ["cutoff"] and labels.count("cutoff") == 1
          and quiet["events"] == sum(e["w"] < opened["w"] for e in journal),
          "compared the quiet screen once at the cutoff without running the command")
    zero = replay_exit("zero", bundle, ["--until-ms", "0", "--compare", "none"], 0, "checkpoint boundary")
    check(zero.get("untilMs") == 0 and zero.get("done") == sum(e["w"] <= start for e in journal),
          "zero includes only input at the checkpoint")
    replay_exit("past-end", bundle, ["--until-ms", str(end + 1)], 2, "a position after the save is refused")
    replay_exit("no-input", bundle, ["--until-ms", "0", "--input", "none"], 2, "conflicting input mode refused")
    undated = os.path.join(a.out, "undated.apkrec")
    with zipfile.ZipFile(bundle) as src, zipfile.ZipFile(undated, "w") as dst:
        for name in ("manifest.json", "checkpoint/state.bin"):
            dst.writestr(name, src.read(name))
        journal[0].pop("w")
        dst.writestr("input.jsonl", json.dumps(journal[0]))
    replay_exit("undated", undated, ["--until-ms", "0"], 2, "missing event date refused before launch")
    check("needs dated input events" in read(os.path.join(a.out, "undated.log")), "diagnostic names the missing dates")


def requests_line(name):
    m = re.search(r"(\d+) of (\d+) recorded requests asked again, (\d+) unmatched", read(os.path.join(a.out, f"{name}.log")))
    return tuple(map(int, m.groups())) if m else None


def record_signin(fport):
    print("== record a session with a typed sign-in")
    pre = ""
    if a.image:
        pre = ("python3 /work/network-fixture.py /work/fixture 8443 > /work/fixture2.log 2>&1 & "
               "until grep -q ready /work/fixture2.log 2>/dev/null; do sleep 0.2; done; ")
        fport = 8443
    p, port = launch("replaycheck-rec2", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                          "--feature", "dev.apksim.testapp.no_timings",
                                          "--network-host", f"api.apksim.test=127.0.0.1:{fport}",
                                          "--network-host", "down.apksim.test=127.0.0.1:1",  # nothing listens there
                                          "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")), wpath(a.apk)],
                     "record-signin.log", port=True, pre=pre)
    d = Drive(port, os.path.join(a.out, "record-signin.log"))
    still(d, 20000)
    d("tap 300 1690")  # Trips
    check(d.wait_text(lambda t: t == "Italian vacation") is not None, "Trips shows Italian vacation")
    d("settle 5000")
    for _ in range(20):
        cp = d("rec checkpoint now")
        if cp.startswith("checkpoint #"):
            break
        time.sleep(0.5)
    check(cp.startswith("checkpoint #"), f"checkpoint: {cp}")
    time.sleep(1)
    d("open apksim://network?signin=1")
    still(d)
    # CARET above allows for the 44-pixel caret blink phase.
    d.tap_text("User")
    still(d)
    d("type ada")
    still(d)
    d.tap_text("Password")
    still(d)
    d("type " + PASSWORD)
    still(d)
    d.tap_text("Sign in")
    r = d.wait_text(lambda t: t.startswith("signin:") and not t.endswith(("idle", "fetching")))
    check(r == "signin: 200 Welcome, ada", f"signed in at the fixture: {r}")
    r = d.wait_text(lambda t: t.startswith("profile:") and not t.endswith(("idle", "fetching")))
    check(r == "profile: 200 Profile (en)", f"the profile, asked for with an id made at run time: {r}")
    still(d)
    time.sleep(3)  # (as after record's fetch: a replay's two answers were later than 0.5 s on a full machine)
    d.tap_text("Ping down")
    r = d.wait_text(lambda t: t.startswith("down:") and not t.endswith(("idle", "fetching")))
    check(r == "down: ConnectException", f"the connect to a port nothing listens on failed: {r}")
    still(d)
    time.sleep(1)
    bundle = os.path.join(a.out, "signin.apkrec")
    s = d("rec save 60 " + wpath(bundle))
    check(s.startswith("saving"), f"saved: {s}")
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    if a.image:
        subprocess.run(["docker", "rm", "-f", "replaycheck-rec2"], capture_output=True)
    z = zipfile.ZipFile(bundle)
    man = json.loads(z.read("manifest.json"))
    har = json.loads(z.read("network.har"))["log"]["entries"]
    held = [n for n in z.namelist() if PASSWORD.encode() in z.read(n)]
    check(not held, f"the password is nowhere in the bundle: {held}")
    check(man["counts"].get("redactedInput") == len(PASSWORD) and man["counts"].get("harRedactedInput") == 1,
          f"the manifest counts the characters left out and the request that carried them: {man['counts']}")
    si = [e for e in har if e["request"]["url"].endswith("/v1/signin")]
    check(len(si) == 1 and si[0].get("_apksimRedactedInput") is True
          and json.loads(si[0]["request"]["postData"]["text"]) == {"user": "ada", "password": "x" * len(PASSWORD)},
          f"the sign-in request holds the placeholder and is marked: {si and si[0]['request'].get('postData')}")
    down = [e for e in har if e["request"]["method"] == "CONNECT" and e["request"]["url"] == "down.apksim.test:9"]
    check(bool(down) and all(str(e.get("_apksimError", "")).startswith("connect failed: ") for e in down),
          f"the failed connect is in the HAR ({len(down)} entries): {down and down[0].get('_apksimError')}")
    return bundle, len(har)


def keys_checks():
    """A replay late with an `open` has the keys sent after it due at the same moment: they wait for the new screen's
    window, as they did when they were recorded (issue 1178)."""
    print("== Back and text recorded right after an open")
    p, port = launch("replaycheck-keys", ["--headless", "--fresh", "--rec", "all", wpath(a.apk)], "keys-rec.log", port=True)
    d = Drive(port, os.path.join(a.out, "keys-rec.log"))
    d("settle 20000")
    for _ in range(40):
        if d("rec").find("checkpoints: #") >= 0:
            break
        time.sleep(0.25)
    for c in ("open apksim://timezone", "back", "open apksim://edittext", "type abc"):
        d(c)
    check(d.wait_text(lambda t: t == "abc") is not None, "recorded: the text is in the field")
    uid = json.loads(d("ui find field=true"))["nodes"][0]["id"]
    check(d("clear-text stale").startswith("error:"), "refuse a stale editor before recording a clear")
    check(d("type64 " + "YWJj" * 24) == "ok" and d("clear-text " + uid) == "ok",
          "clear by UI id after the entire queued type, without waiting between commands")
    check(d.wait_text(lambda t: t == "Type here", seconds=2) is not None, "clear left only the hint")
    d("type abc")
    check(d("checked replace64 eHl6 stale").startswith("failed error:"), "refuse replacement in a stale editor")
    check(d("checked replace64 /w== " + uid).startswith("failed error:") and "abc" in d.texts(),
          "invalid UTF-8 fails before clearing")
    check(d("checked replace64 eHl6 " + uid) == "ok ok", "guarded replacement completes before replying")
    check(d.wait_text(lambda t: t == "xyz") is not None, "recorded: replacement text only")
    time.sleep(0.5)
    bundle, due = os.path.join(a.out, "keys.apkrec"), os.path.join(a.out, "keys-due.apkrec")
    d("rec save 60 " + wpath(bundle))
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    if a.image:
        subprocess.run(["docker", "rm", "-f", "replaycheck-keys"], capture_output=True)
    with zipfile.ZipFile(bundle) as src, zipfile.ZipFile(due, "w") as dst:
        for name in src.namelist():
            data = src.read(name)
            if name == "input.jsonl":
                journal, at = [json.loads(line) for line in data.splitlines()], None
                clears = [e["cmd"] for e in journal if e.get("cmd", [])[:1] == ["clear-text"]]
                check(clears == [["clear-text"], ["clear-text"]] and b"replace64" not in data and b"eHl6" not in data,
                      "only successful clears recorded, without ids or replacement payloads")
                for e in journal:
                    at = e if "cmd" in e else at
                    if at:
                        e["t"], e["w"] = at["t"], at["w"]
                data = "".join(json.dumps(e) + "\n" for e in journal)
            dst.writestr(name, data)
    p, port = launch("replaycheck-keys", ["replay", "--out", wpath(os.path.join(a.out, "keys")), "--headless", "--compare", "none",
                                          wpath(due)], "keys.log", port=True)
    d = Drive(port, os.path.join(a.out, "keys.log"))
    for _ in range(600):
        if re.match(r"replay: (matched|diverged|crashed|done)", d("replay")):
            break
        time.sleep(0.2)
    stack = re.sub(r"[\w.]*\.(\w+)Activity=", r"\1=", d("stack"))
    check(stack == "EditText=resumed; Main=stopped" and "xyz" in d.texts(), f"replayed: Back and replacement text reached their screens: {stack}, {d.texts()}")
    d("quit")
    finish(p, 60)
    if a.image:
        subprocess.run(["docker", "rm", "-f", "replaycheck-keys"], capture_output=True)


def late_checkpoint(fport):
    """A checkpoint between typing a password and sending it, saved once the typing is older than the window."""
    print("== a password typed before the saved window, sent inside it")
    pre = ""
    if a.image:
        pre = ("python3 /work/network-fixture.py /work/fixture 8443 > /work/fixture3.log 2>&1 & "
               "until grep -q ready /work/fixture3.log 2>/dev/null; do sleep 0.2; done; ")
        fport = 8443
    p, port = launch("replaycheck-rec3", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                          "--feature", "dev.apksim.testapp.no_timings",
                                          "--network-host", f"api.apksim.test=127.0.0.1:{fport}",
                                          "--network-trust", wpath(os.path.join(a.out, "fixture/cert.pem")), wpath(a.apk)],
                     "record-late.log", port=True, pre=pre)
    d = Drive(port, os.path.join(a.out, "record-late.log"))
    d("settle 20000")
    d("open apksim://network?signin=1")
    still(d)
    d.tap_text("User")
    still(d)
    d("type ada")
    still(d)
    d.tap_text("Password")
    still(d)
    d("type " + PASSWORD)
    d("key A 1 ctrl")  # a shortcut in the password field: not part of the text
    time.sleep(1)
    for _ in range(20):
        cp = d("rec checkpoint now")
        if cp.startswith("checkpoint #"):
            break
        time.sleep(0.5)
    check(cp.startswith("checkpoint #"), f"checkpoint after typing: {cp}")
    d.tap_text("Sign in")
    r = d.wait_text(lambda t: t.startswith("signin:") and not t.endswith(("idle", "fetching")))
    check(r == "signin: 200 Welcome, ada", f"signed in at the fixture: {r}")
    d("rec window 5")
    time.sleep(8)  # the window's start passes the checkpoint: nothing from before it is kept
    bundle = os.path.join(a.out, "late.apkrec")
    s = d("rec save 5 " + wpath(bundle))
    check(s.startswith("saving"), f"saved: {s}")
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    if a.image:
        subprocess.run(["docker", "rm", "-f", "replaycheck-rec3"], capture_output=True)
    z = zipfile.ZipFile(bundle)
    har = z.read("network.har")
    si = [e for e in json.loads(har)["log"]["entries"] if e["request"]["url"].endswith("/v1/signin")]
    check(len(si) == 1 and si[0].get("_apksimRedactedInput") is True, f"the sign-in is in the HAR and marked ({len(si)})")
    check(PASSWORD.encode() not in har and PASSWORD.replace(" ", "+").encode() not in har
          and PASSWORD.replace(" ", "%20").encode() not in har, "the password is nowhere in the HAR")


def by_url(r, part):
    return [e for e in r.get("requests", {}).get("entries", []) if part in e["url"]]


def secrets_checks(fport, stop):
    """Passwords kept apart from the recording (apksim rec secrets), on this Mac or a Linux host: no container's home."""
    print("== a sign-in whose password is kept for replays")
    with tempfile.TemporaryDirectory(prefix="replay-check-") as scratch:
        scratch = os.path.realpath(scratch)
        env = dict(os.environ, TMPDIR=scratch, APKSIM_HOME=os.path.join(scratch, "state"),
                   APKSIM_SECRETS_KEY_FILE=os.path.join(scratch, "secrets.key"),
                   APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1", APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE="")
        start = len(procs)
        try:
            check_passwords(fport, stop, env)
        finally:
            # Finish any interrupted launch before removing its state and key.
            for p in procs[start:]:
                if p.poll() is None:
                    p.kill()
                    p.wait(timeout=10)


def check_passwords(fport, stop, env):
    apksim = os.path.join(ROOT, "apksim")
    state = Path(env["APKSIM_HOME"])

    # Only the key management command gets a temporary HOME. The Mac sandbox protects the launcher's HOME.
    key_env = dict(env, HOME=env["TMPDIR"])

    def secrets(command):
        return subprocess.run([apksim, "rec", "secrets", command], capture_output=True, text=True, timeout=90, env=key_env)

    on = secrets("on")
    if not check(on.returncode == 0 and on.stdout.startswith("on:") and env["APKSIM_SECRETS_KEY_FILE"] in on.stdout
                 and str(state / "secrets") in on.stdout, f"apksim rec secrets on, with the key file: {on.stdout}{on.stderr}"):
        return
    before = secrets("list")
    if not check(before.returncode == 0 and before.stdout.strip() == "none", "the private store starts empty"):
        return
    # The launcher adds the user's public key after --jvm options. HotSpot reads _JAVA_OPTIONS last,
    # so the three recorders use only the test key even if the user has enabled password recording.
    public = Path(key_env["HOME"]) / ".apksim-secrets/public.key"
    if '"' in str(public):
        raise SystemExit('use a TMPDIR without double quotes')
    # Control splits at whitespace, so record from the private state folder and send only the filename.
    state.mkdir(exist_ok=True)
    record_env = dict(env, _JAVA_OPTIONS=f'-Dapksim.rec.seal="{public}"')
    host = ["--network-host", f"api.apksim.test=127.0.0.1:{fport}", "--network-trust", os.path.join(a.out, "fixture/cert.pem")]
    p, port = launch("secrets-rec", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                     "--feature", "dev.apksim.testapp.no_timings"] + host + [a.apk], "record-secrets.log", port=True, env=record_env, cwd=state)
    d = Drive(port, os.path.join(a.out, "record-secrets.log"))
    d("settle 20000")
    for _ in range(20):
        if d("rec checkpoint now").startswith("checkpoint #"):
            break
        time.sleep(0.5)
    time.sleep(1)
    d("open apksim://network?signin=1")
    still(d)
    d.tap_text("User")
    still(d)
    d("type ada")
    still(d)
    d.tap_text("Password")
    still(d)
    d("type " + PASSWORD[:-2] + "zz")  # a slip, deleted and typed again
    d("key DEL 2")
    d("type " + PASSWORD[-2:])
    still(d)
    d.tap_text("Sign in")
    r = d.wait_text(lambda t: t.startswith("signin:") and not t.endswith(("idle", "fetching")))
    check(r == "signin: 200 Welcome, ada", f"signed in at the fixture: {r}")
    d("rec clear")  # what was typed is still known
    time.sleep(0.5)
    d.tap_text("Sign in")
    time.sleep(2)
    # The Mac sandbox allows rec save under the private state. Keep the finished bundles beside the APK.
    cleared = str(state / "secrets-cleared.apkrec")
    d("rec save 60 " + os.path.basename(cleared))
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    cleared = shutil.move(cleared, a.out)
    har = zipfile.ZipFile(cleared).read("network.har")
    check(b"/v1/signin" in har and PASSWORD.encode() not in har, "a sign-in sent after `rec clear` does not hold the password typed before it")

    p, port = launch("secrets-paste", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                       "--feature", "dev.apksim.testapp.no_timings"] + host + [a.apk],
                     "record-paste.log", port=True, env=record_env, cwd=state)
    d = Drive(port, os.path.join(a.out, "record-paste.log"))
    d("settle 20000")
    d("open apksim://network?signin=1")
    still(d)
    d.tap_text("User")
    still(d)
    d("type ada")
    d.tap_text("Password")
    still(d)
    d("clipboard set " + PASSWORD)
    d("key V 1 ctrl")
    still(d)
    d.tap_text("Sign in")
    r = d.wait_text(lambda t: t.startswith("signin:") and not t.endswith(("idle", "fetching")))
    check(r == "signin: 200 Welcome, ada", f"signed in with a pasted password: {r}")
    time.sleep(1)
    pasted = str(state / "secrets-pasted.apkrec")
    d("rec save 60 " + os.path.basename(pasted))
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    pasted = shutil.move(pasted, a.out)
    z = zipfile.ZipFile(pasted)
    check(not [n for n in z.namelist() if PASSWORD.encode() in z.read(n)], "a password pasted with Ctrl+V is nowhere in the bundle")

    p, port = launch("secrets-rec2", ["--headless", "--fresh", "--rec", "all", "--rec-checkpoint", "0",
                                      "--feature", "dev.apksim.testapp.no_timings"] + host + [a.apk], "record-secrets2.log", port=True, env=record_env, cwd=state)
    d = Drive(port, os.path.join(a.out, "record-secrets2.log"))
    d("settle 20000")
    for _ in range(20):
        if d("rec checkpoint now").startswith("checkpoint #"):
            break
        time.sleep(0.5)
    time.sleep(1)
    d("open apksim://network?signin=1")
    still(d)
    d.tap_text("User")
    still(d)
    d("type ada")
    still(d)
    d.tap_text("Password")
    still(d)
    d("type " + PASSWORD[:-2] + "zz")
    d("key DEL 2")
    d("type " + PASSWORD[-2:])
    still(d)
    d.tap_text("Sign in")
    r = d.wait_text(lambda t: t.startswith("signin:") and not t.endswith(("idle", "fetching")))
    check(r == "signin: 200 Welcome, ada", f"signed in again: {r}")
    d.wait_text(lambda t: t.startswith("profile:") and not t.endswith(("idle", "fetching")))
    still(d)
    time.sleep(3)  # (each replay's answers have as long to arrive)
    bundle = str(state / "secrets.apkrec")
    d("rec save 60 " + os.path.basename(bundle))
    for _ in range(100):
        if "KB in" in d("rec"):
            break
        time.sleep(0.2)
    d("quit")
    finish(p, 60)
    bundle = shutil.move(bundle, a.out)
    z = zipfile.ZipFile(bundle)
    man = json.loads(z.read("manifest.json"))
    s = man.get("secrets", {})
    check(re.fullmatch("[0-9a-f]{32}", s.get("id", "")) is not None and s.get("items") == [{"name": "s1", "length": len(PASSWORD)}],
          f"the manifest names the secret and its length: {s}")
    check(not [n for n in z.namelist() if PASSWORD.encode() in z.read(n)], "the password is nowhere in the bundle")
    after = secrets("list")
    if not check(after.returncode == 0 and s.get("id") in after.stdout.split(), "it is kept, sealed"):
        return

    def replay(name, extra, want, what, launch_env=env):
        r = replay_exit(name, bundle, CARET + ["--loose"] + extra, want, what, env=launch_env)
        held = []
        for root, _, files in os.walk(os.path.join(a.out, name)):
            held += [f for f in files if PASSWORD.encode() in open(os.path.join(root, f), "rb").read()]
        check(not held and PASSWORD not in read(os.path.join(a.out, name + ".log")), f"{name}: its report and log do not hold the password {held}")
        return r

    r = replay("secrets-a", ["--journey"], 0, "the sign-in replayed with its kept password")
    si = by_url(r, "/v1/signin")
    check(len(si) == 1 and si[0]["matched"] == ["exact"] and r.get("secretInput", 0) >= len(PASSWORD) and not r.get("redactedInput"),
          f"the real password was typed and the request matched exactly: {si}, {r.get('secretInput')} typed, {r.get('redactedInput')} placeholders")
    f = os.path.join(a.out, "other.properties")
    with open(f, "w") as o:
        o.write("s1=another, longer pass phrase\n")
    r = replay("secrets-b", ["--secrets", f], 0, "another account's password, of another length, from a file")
    si = by_url(r, "/v1/signin")
    check(len(si) == 1 and si[0]["matched"] == ["exact"], f"it matched exactly too: {si}")
    r = replay("secrets-c", ["--secrets", "off"], 0, "with --secrets off")
    check(r.get("redactedInput", 0) >= len(PASSWORD) and not r.get("secretInput"), "x was typed")
    # Too short to be blanked (4 characters or more are): really typed, it is not the x the recording holds, so the body
    # differs and the entry answers by its mark. (Placeholders match exactly, so an exact match alone proves nothing.)
    with open(f, "w") as o:
        o.write("s1=abc\n")
    r = replay_exit("secrets-short", bundle, CARET + ["--loose", "--secrets", f], 0, "a password too short to blank", env=env)
    si = by_url(r, "/v1/signin")
    check(len(si) == 1 and si[0]["matched"] == ["redacted-input"], f"what was sent is what was given, not x: {si}")
    q = subprocess.run([apksim, "replay", "--live-network", "--headless", "--exit-after-first-frame", bundle],
                       capture_output=True, text=True, timeout=120, env=env)
    check("x is typed for passwords (a live replay" in q.stderr, "a live replay types none unless asked")
    stop()
    q = subprocess.run([apksim, "replay", "--headless", "--secrets", "store", "--network", "record",
                        os.path.join(a.out, "x.har"), bundle], capture_output=True, text=True, timeout=120, env=env)
    check(q.returncode == 2 and "cannot be used with --network" in q.stderr, f"refused with a recording of what is sent: {q.stderr.strip()}")
    # Another app may write what the plan unpacks (it is in the state folder): it is checked against the bundle.
    plans = state / "replay"
    seen = set(plans.glob("rp*"))
    stop_it = threading.Event()

    def tamper():
        while not stop_it.is_set():
            for f in plans.glob("rp*/input.jsonl"):
                if f.parent not in seen and f.resolve() == f and f.stat().st_size > 0:
                    if not stop_it.wait(0.02):
                        with f.open("r+b") as o:
                            o.seek(0, os.SEEK_END)
                            o.write(b"\n")
                    return
            stop_it.wait(0.002)

    t = threading.Thread(target=tamper)
    t.start()
    try:
        r = replay("secrets-tampered", [], 0, "its journal rewritten as the replay starts")
    finally:
        stop_it.set()
        t.join()
    check("input.jsonl changed after it was unpacked" in read(os.path.join(a.out, "secrets-tampered.log")) and not r.get("secretInput")
          and r.get("redactedInput", 0) >= len(PASSWORD), "no password was typed")
    # Another key: what is kept does not open, and the replay goes on with x.
    missing = dict(env, APKSIM_SECRETS_KEY_FILE=os.path.join(env["TMPDIR"], "none.key"))
    r = replay("secrets-d", [], 0, "without the key", missing)
    check(r.get("redactedInput", 0) >= len(PASSWORD) and "x is typed" in read(os.path.join(a.out, "secrets-d.log")), "x was typed, and stderr says why")


def signin_checks(fport, stop):
    late_checkpoint(fport)
    bundle, entries = record_signin(fport)
    stop()  # the fixture: from here every answer is the bundle's
    r = replay_exit("signin-a", bundle, CARET, 3, "the sign-in replayed as it is (an id made at run time is unmatched)")
    q = r.get("requests", {})
    log = read(os.path.join(a.out, "signin-a.log"))
    si = by_url(r, "/v1/signin")
    check(len(si) == 1 and si[0]["asked"] == 1 and si[0]["matched"] == ["exact"] and si[0]["status"] == 200,
          f"the sign-in was asked once and answered as recorded, by its placeholder body: {si}")
    down = by_url(r, "down.apksim.test:9")
    check(bool(down) and sum(e["asked"] for e in down) >= 1 and all(e.get("matched", ["connect-failed"]) == ["connect-failed"] for e in down),
          f"the failed connect failed again: {down}")
    un = q.get("unmatchedRequests", [])
    check(q.get("unmatched") == 1 and len(un) == 1 and "/v1/profile" in un[0]["url"] and un[0].get("ignoreQuery") == ["device"]
          and by_url(r, "/v1/profile")[0]["entry"] == un[0]["closest"]["entry"],
          f"the profile request is the one unmatched, its closest entry differing in device's value alone: {un}")
    line = requests_line("signin-a")
    check(line is not None and line == (q.get("asked"), q.get("recorded"), 1) and line[0] == line[1] - 1,
          f"stderr says how many recorded requests were asked again: {line}")
    check("--network-ignore-query device" in log and any("--network-ignore-query device" in n and "--loose" in n for n in r.get("notes", [])),
          "stderr and the report's notes name --network-ignore-query device and --loose")
    check(r.get("redactedInput") == len(PASSWORD), f"the report counts the characters typed as x: {r.get('redactedInput')}")

    r = replay_exit("signin-b", bundle, CARET + ["--loose"], 0, "the sign-in replayed with --loose")
    q = r.get("requests", {})
    pr = by_url(r, "/v1/profile")
    check(q.get("unmatched") == 0 and q.get("loose") is True and len(pr) == 1 and pr[0]["matched"] == ["loose-query: device"],
          f"the profile was answered by the entry that differs in device alone, and marked: {pr}")
    check(q.get("asked") == q.get("recorded") == entries and requests_line("signin-b") == (entries, entries, 0),
          f"every recorded request was asked again: {q.get('asked')} of {q.get('recorded')} ({entries} in the HAR), {requests_line('signin-b')}")

    r = replay_exit("signin-c", bundle, CARET + ["--network-ignore-query", "device"], 0, "the sign-in replayed with --network-ignore-query device")
    pr = by_url(r, "/v1/profile")
    check(r.get("requests", {}).get("unmatched") == 0 and len(pr) == 1 and pr[0]["matched"] == ["exact"], f"the profile matched without its device: {pr}")

    # An older bundle, or a body that carries the typed text in a form the recorder did not find (hashed): the entry is
    # not marked and its body is not what a replay sends.
    old = os.path.join(a.out, "signin-old.apkrec")
    with zipfile.ZipFile(bundle) as zin, zipfile.ZipFile(old, "w", zipfile.ZIP_DEFLATED) as zout:
        for item in zin.infolist():
            data = zin.read(item.filename)
            if item.filename == "network.har":
                h = json.loads(data)
                for e in h["log"]["entries"]:
                    if e["request"]["url"].endswith("/v1/signin"):
                        e.pop("_apksimRedactedInput", None)
                        e["request"]["postData"]["text"] = json.dumps({"user": "ada", "password": "sha256:0f3a"})
                        e["request"].pop("_bodySha256", None)
                data = json.dumps(h).encode()
            zout.writestr(item, data)
    r = replay_exit("signin-d", old, CARET + ["--loose"], 3, "a sign-in whose recorded body is not what a replay types")
    un = r.get("requests", {}).get("unmatchedRequests", [])
    check(len(un) == 1 and "/v1/signin" in un[0]["url"] and un[0].get("bodyOnly") is True, f"the sign-in is unmatched for its body alone: {un}")
    check(any("--network-match method,url" in n for n in r.get("notes", [])) and "--network-match method,url" in read(os.path.join(a.out, "signin-d.log")),
          f"a note names --network-match method,url: {r.get('notes')}")


def basic_checks(fport, stop):
    bundle, _ = record(fport)
    if a.image:
        subprocess.run(["docker", "rm", "-f", "replaycheck-rec"], capture_output=True)  # its port, for what follows
    stop()  # the fixture: from here every answer is the bundle's
    replay_selection()
    ra = replay_control(bundle)
    replay_isolation(bundle)
    check(any(p["label"].startswith("before back") for p in ra.get("points", [])),
          "a point on the network screen (its fetch answered from the HAR) was compared")
    qa = ra.get("requests", {})
    check(qa.get("unmatched") == 0 and qa.get("recorded", 0) >= 1 and qa.get("asked") == qa.get("recorded")
          and all(e["matched"] == ["exact"] for e in qa.get("entries", []) if e["asked"]),
          f"the report lists the recorded requests, each asked again: {qa.get('asked')} of {qa.get('recorded')}, {qa.get('unmatched')} unmatched")
    cutoff_checks(bundle)
    # With a line of Java's own on standard output, as a warning is: the launcher reads the replay's plan from there.
    replay_exit("replay-b", bundle, [], 0, "replay without --control", java="-Xlog:gc+init=info")
    line = requests_line("replay-b")
    check(line is not None and line[0] == line[1] >= 1 and line[2] == 0, f"stderr's summary counts them: {line}")
    rc = replay_exit("replay-c", bundle, ["--feature", "dev.apksim.testapp.rename_v2"], 3, "replay as a changed build (rename_v2)")
    pts = rc.get("points", [])
    first = next((p for p in pts if p["diverged"]), None)
    check(first is not None and first["label"] == "end" and not any(p["diverged"] for p in pts[:-1]),
          f"first divergence at the end, after the rename: {first and first['label']}")
    check(first is not None and "diff.png" in first["files"]
          and os.path.exists(os.path.join(a.out, "replay-c", first["files"].split()[-1])), "difference map written")
    if a.changed:
        replay_exit("replay-d", bundle, ["--apk", wpath(os.path.join(a.out, "changed.apk"))], 3, "replay against --changed (another build)")


def crash_checks():
    print("== a crash bundle replayed")
    p, port = launch("replaycheck-crash", ["--headless", "--fresh", "--rec", "all", wpath(a.apk)], "crash-rec.log", port=True)
    d = Drive(port, os.path.join(a.out, "crash-rec.log"))
    d("settle 20000")
    for _ in range(40):
        if d("rec").find("checkpoints: #") >= 0:
            break
        time.sleep(0.25)
    try:
        d("open apksim://crash?kind=post")
    except OSError:
        pass
    code = finish(p, 60)
    crash = re.search(r"saved (\S+-crash\.apkrec)", read(os.path.join(a.out, "crash-rec.log")))
    if check(code == 10 and crash is not None, f"the recording crashed (exit {code}) and saved {crash and crash.group(1)}"):
        src = crash.group(1)
        local = src if not a.image else None
        if a.image:
            subprocess.run(["docker", "cp", f"replaycheck-crash:{src}", os.path.join(a.out, "crash.apkrec")], check=True)
        else:
            shutil.copy(local, os.path.join(a.out, "crash.apkrec"))
        if a.image:
            subprocess.run(["docker", "rm", "-f", "replaycheck-crash"], capture_output=True)
        rd = replay_exit("replay-crash", os.path.join(a.out, "crash.apkrec"), [], 10, "the crash replayed")
        check(rd.get("result") == "crashed" and any("crashed after open" in n for n in rd.get("notes", [])),
              f"the report says it crashed after the open command: {rd.get('notes')}")


def start_fixture(log):
    """The fixture server on this machine (in the image each recording runs its own): (process, port)."""
    p = subprocess.Popen([sys.executable, os.path.join(ROOT, "scripts/network-fixture.py"), os.path.join(a.out, "fixture")],
                         stdout=open(os.path.join(a.out, log), "w"), stderr=subprocess.STDOUT)
    for _ in range(100):
        m = re.search(r"^ready (\d+)", read(os.path.join(a.out, log)), re.M)
        if m:
            return p, m.group(1)
        time.sleep(0.1)
    p.terminate()
    raise SystemExit("the fixture server did not start")


def main():
    global a
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("apk")
    ap.add_argument("out", nargs="?", default=os.path.join(ROOT, "work/replay-check"))
    ap.add_argument("--image")
    ap.add_argument("--changed")
    ap.add_argument("--part", action="append", choices=list(PARTS), help="only this part (repeatable)")
    ap.add_argument("--secrets", action="store_true", help="only the checks of kept passwords (not in the image)")
    a = ap.parse_args()
    if a.secrets and a.image:
        ap.error("--secrets runs on the host only")
    a.out = os.path.abspath(a.out)
    a.part = a.part or list(PARTS)
    for f in [a.apk] + ([a.changed] if a.changed else []):
        if os.path.abspath(f).startswith(a.out + os.sep):
            sys.exit(f"replay-check: {f} is inside OUT ({a.out}), which is emptied first; pass another OUT")
    shutil.rmtree(a.out, ignore_errors=True)
    os.makedirs(os.path.join(a.out, "fixture"))
    shutil.copy(a.apk, os.path.join(a.out, "app.apk"))
    a.apk = os.path.join(a.out, "app.apk")
    if a.changed:
        shutil.copy(a.changed, os.path.join(a.out, "changed.apk"))
    if a.image:
        arch = subprocess.run(["docker", "image", "inspect", "-f", "{{.Architecture}}", a.image], capture_output=True, text=True).stdout.strip()
        a.platform = "linux/" + arch
    fixture_py = os.path.join(ROOT, "scripts/network-fixture.py")
    shutil.copy(fixture_py, os.path.join(a.out, "network-fixture.py"))
    subprocess.run([sys.executable, fixture_py, os.path.join(a.out, "fixture"), "--cert-only"], check=True, capture_output=True)
    fixture = None
    try:
        fport = None
        if not a.image:
            fixture, fport = start_fixture("fixture.log")
        if a.secrets:
            secrets_checks(fport, lambda: (fixture.terminate(), fixture.wait()))
            return done()
        if "basic" in a.part:
            basic_checks(fport, lambda: fixture and (fixture.terminate(), fixture.wait()))
        if "crash" in a.part:
            crash_checks()
            keys_checks()
        if "signin" in a.part:
            if not a.image and fixture.poll() is not None:  # the first part stopped it
                fixture, fport = start_fixture("fixture2.log")
            signin_checks(fport, lambda: fixture and (fixture.terminate(), fixture.wait()))
    finally:
        if fixture:
            fixture.terminate()
        for p in procs:
            if p.poll() is None:
                p.kill()
        if a.image:
            for n in [n for part in a.part for n in PARTS[part]]:
                subprocess.run(["docker", "rm", "-f", f"replaycheck-{n}"], capture_output=True)
    done()


def done():
    print()
    if problems:
        print(f"replay-check: {len(problems)} problem(s):")
        for p in problems:
            print("  - " + p)
        sys.exit(1)
    print("replay-check: all good")


if __name__ == "__main__":
    main()
