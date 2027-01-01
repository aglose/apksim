#!/usr/bin/env python3
"""Check smoke runs and their artifacts with a stand-in launcher. No JVM or Android SDK needed."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FAKE = r'''#!/usr/bin/env python3
import json, os, resource, socket, sys, time
from pathlib import Path

args = sys.argv[1:]
assert {"--headless", "--no-defaults", "--no-autofill", "--fresh", "--no-relaunch-on-exit"} <= set(args)
assert args[args.index("--control")+1] == "auto"
assert os.environ["APKSIM_STANDBY"] == "0" and os.environ["APKSIM_DEVICE_PROFILE"] == ""
assert args[args.index("--jvm")+1] == "-XX:-CreateCoredumpOnCrash" and not os.environ["APKSIM_NO_CORE"]
assert resource.getrlimit(resource.RLIMIT_CORE)[0] == 0
home = Path(os.environ["APKSIM_HOME"])
assert home != Path(os.environ["CHECK_STATE"])
device = args[args.index("--device")+1]
mode = Path(args[-1]).read_text()
print(home, flush=True)
if mode == "plant" and device == "phone":
    for name in ("logs/instance-2.log", "screen-2.png", "layout-2.html", "results.json", "report.html"):
        Path("planted", name).symlink_to(Path("victim").resolve())
if mode == "crash": sys.exit(10)
if mode == "hang": time.sleep(15)
with socket.create_server(("127.0.0.1", 0)) as listener:
    print("[apksim] control port", listener.getsockname()[1], flush=True)
    listener.settimeout(10)
    conn, _ = listener.accept()
    with conn, conn.makefile("rw") as f:
        for line in f:
            cmd = line.strip()
            if cmd == "quit fast": sys.exit(10 if mode == "late" else 0)
            if cmd == "ping": reply = "pong"
            elif cmd == "stats": reply = "frames=1"
            elif cmd == "stack": reply = "Main=stopped" if mode == "hidden" else "Main=resumed"
            elif cmd.startswith("settle "): reply = "error: not settled" if mode == "busy" else "settled"
            elif cmd.startswith("wait until "):
                assert cmd == "wait until visible=true text=First page present timeout=5000"
                reply = "error: timed out after 5000 ms: private-marker" if mode == "missing" else "ok 1"
            elif cmd.startswith("shot "):
                if mode == "block": time.sleep(15)
                Path(cmd[5:]).write_bytes(Path("quad.png").read_bytes() if mode != "bad" else b"invalid")
                reply = "ok"
            elif cmd == "ui tree": reply = json.dumps(dict(rev=2, display=dict(width=64, height=64), windows=[]))
            elif cmd == "ui rev": reply = json.dumps(dict(rev=3 if device == "tablet" else 2))
            else: sys.exit(11)
            f.write(reply+"\n")
            f.flush()
'''


def check(folder):
    scripts = folder / "scripts"
    scripts.mkdir()
    for name in ("smoke.py", "snapshot.py", "layout.py", "layout.html"):
        shutil.copyfile(ROOT / "scripts" / name, scripts / name)
    shutil.copyfile(ROOT / "testapks/flutter-fixture/assets/quad.png", folder / "quad.png")
    launcher = folder / "apksim"
    launcher.write_text(FAKE)
    launcher.chmod(0o700)
    state = folder / "user data"
    env = dict(os.environ, APKSIM_HOME=str(state), CHECK_STATE=str(state), APKSIM_DEVICE_PROFILE="should-be-skipped")
    env.pop("APKSIM_SANDBOXED", None)
    env.pop("APKSIM_NOCACHE", None)
    def run(code, *args):
        r = subprocess.run(["python3", "-I", scripts / "smoke.py", *args], env=env, cwd=folder,
                           text=True, capture_output=True, timeout=15)
        assert r.returncode == code and "Traceback" not in r.stderr, r
        assert "private-marker" not in r.stdout + r.stderr

    def apk(mode):
        d = folder / mode
        d.mkdir()
        path = d / "same <b>& name.apk"
        path.write_text(mode)
        return path

    good, missing = apk("good"), apk("missing")
    out = folder / "new report"
    run(1, good, missing, "--expect", "text=First page", "--layout", "--out", out)
    summary = (out / "results.json").read_text()
    page = (out / "report.html").read_text()
    assert "private-marker" not in summary + page and "First page" not in summary + page
    assert "same &lt;b&gt;&amp; name.apk" in page and (not os.getuid() or not out.stat().st_mode & 0o077)
    report = json.loads(summary)
    assert report["total"] == 4 and report["failed"] == 2
    for i, r in enumerate(report["results"]):
        assert r["device"] == ("phone", "tablet")[i%2] and r["matched"] == (i < 2) and r["changed"] == bool(i%2)
        assert r["sha256"] == hashlib.sha256((good if i < 2 else missing).read_bytes()).hexdigest()
        assert (out / r["image"]).read_bytes() == (folder / "quad.png").read_bytes()
        assert "Layout inspector" in (out / r["layout"]).read_text()
        assert not Path((out / r["log"]).read_text().splitlines()[0]).exists()
    run(2, good, "--out", out)
    assert (out / "results.json").read_text() == summary
    for args in [("--expect", "x\nquit"), ("--expect", "limit=1"), ("--devices", "phone,phone"),
                 ("--devices", "--engine"), ("--timeout", "0"), ("-j", "-1")]:
        run(2, good, *args)
    run(0, apk("busy"), "--devices", "phone")
    r = json.loads(next(state.glob("smoke/*/results.json")).read_text())["results"][0]
    assert r["settled"] is False and r["matched"] is None and "layout" not in r
    # An app that can write to --out must not redirect what later runs and the reports write there.
    (folder / "victim").write_text("untouched")
    planted = folder / "planted"
    run(0, apk("plant"), "--layout", "--out", planted, "-j", "1")
    assert (folder / "victim").read_text() == "untouched"
    assert not any(p.is_symlink() for p in planted.rglob("*"))
    assert (planted / "screen-2.png").read_bytes() == (folder / "quad.png").read_bytes()
    assert json.loads((planted / "results.json").read_text())["total"] == 2
    modes = ["crash", "hang", "block", "late", "bad", "hidden"]
    errors = folder / "errors"
    run(1, *(apk(mode) for mode in modes), good, "--out", errors, "--devices", "tablet", "--timeout", "2", "-j", "3")
    report = json.loads((errors / "results.json").read_text())
    assert report["failed"] == len(modes)
    assert [r.get("failure") for r in report["results"]] == [
        "launch failed", "timed out", "timed out", "abnormal exit", "capture failed", "no foreground activity", None], report
    assert report["results"][0]["exitCode"] == 10
    assert report["results"][1]["exitCode"] == report["results"][2]["exitCode"] == -9


if __name__ == "__main__":
    subprocess.run([ROOT / "apksim", "smoke", "--help"], stdout=subprocess.DEVNULL, check=True)
    with tempfile.TemporaryDirectory(prefix="smoke checks ") as folder:
        check(Path(folder))
    print("smoke-check: ok")
