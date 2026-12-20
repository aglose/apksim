#!/usr/bin/env python3
"""Checks --record-profile (docs/baseline-profile.md) on the test app.

Usage: baseline-profile-check.py APP.apk [OUT] [--image IMAGE]

  1. A run over the Home and Trips tabs, recorded: every rule of both files names a class or a method with code of the
     APK's own DEX files (scripts/baseline-profile.py, a DEX reader of its own); the start has MainActivity.onCreate
     (S and H), the Trips tab's code is there after it (P, no S), a screen never opened is not; the startup file is
     exactly the rules of the start; `profile save` and the exit write the same, and `profile startup` moves the end of
     the start, and only another one moves it again, not a reportFullyDrawn.
  2. The same steps without recording: the same screens (`nodes`), and no profile command.
  3. apksim://fullydrawn: the start ends at androidx's reportFullyDrawn, which comes after the first frame: what loads
     the content is S, what runs 1.5 s later is not. `--profile-hot 1` makes that one H. Written through a link to a folder.
  4. An app that restarts its own process goes on with the same file; one that calls System.exit still writes it.
  5. A folder that goes away during the run: the exit status is 1.
  6. Bad options exit 2 before a launch, a file that cannot be written and one file for both among them, and leave the
     file that was there.
  7. With the SDK's profgen (cmdline-tools) there: it compiles the profile into a baseline.prof and reads the same
     rules back.
--image runs apksim in the Linux image. OUT defaults to work/baseline-profile-check and is emptied first.
"""
import argparse
import glob
import importlib.util
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.abspath(os.path.dirname(os.path.abspath(sys.argv[0])) + "/..")
PORT = int(os.environ.get("PROFILECHECK_PORT", "7498"))
NAME = f"profilecheck-{os.getpid()}"
PKG = "Ldev/apksim/composeapp/"
spec = importlib.util.spec_from_file_location("baseline_profile", os.path.join(ROOT, "scripts/baseline-profile.py"))
bp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bp)
LOAD, AFTER = (PKG + "FullyDrawnActivity;->" + m + "()V" for m in ("loadContent", "afterStart"))
problems = []
a = None


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        problems.append(what)
    return ok


def w(name):
    return ("/work/" if a.image else a.out + "/") + name


def command(args):
    if not a.image:
        return [os.path.join(ROOT, "apksim"), "--headless"] + args
    return ["docker", "run", "--rm", "--init", "--name", NAME, "--platform", a.platform, "-v", f"{a.out}:/work",
            "-p", f"127.0.0.1:{PORT}:{PORT}", a.image, "--headless", "--control-bind", "0.0.0.0"] + args


class Run:
    """One instance, driven over its control port."""

    def __init__(self, log, args):
        self.log = os.path.join(a.out, log)
        self.p = subprocess.Popen(command(["--fresh", "--control", str(PORT)] + args + [w("app.apk")]),
                                  stdout=open(self.log, "w"), stderr=subprocess.STDOUT, env=dict(os.environ, APKSIM_STANDBY="0"))
        self.connect()

    def connect(self):
        deadline = time.time() + 180
        while time.time() < deadline:
            try:
                s = socket.create_connection(("127.0.0.1", PORT), timeout=2)
                s.settimeout(60)
                self.f = s.makefile("rw")
                if self("ping") == "pong":
                    return
            except OSError:
                pass
            if self.p.poll() is not None:
                raise SystemExit(f"apksim ended with {self.p.returncode}:\n" + self.text())
            time.sleep(0.2)
        raise SystemExit("the app never answered on its control port:\n" + self.text())

    def __call__(self, cmd):
        self.f.write(cmd + "\n")
        self.f.flush()
        return self.f.readline().strip()

    def text(self):
        return open(self.log, errors="replace").read()

    def until(self, shown):
        for _ in range(120):
            if shown in self("nodes"):
                return True
            time.sleep(0.25)
        return check(False, f"{shown!r} on screen")

    def end(self, cmd="quit"):
        try:
            self(cmd)
        except OSError:
            pass
        return self.p.wait(timeout=90)

    def kill(self):
        if self.p.poll() is None:
            self.p.kill()
            if a.image:
                subprocess.run(["docker", "rm", "-f", NAME], capture_output=True)


def steps(d):
    """The Home screen, then the Trips tab: what each shows."""
    d.until("Trips")
    d("settle 20000")
    seen = [d("nodes")]
    d("tap-text Trips")
    d.until("Italian vacation")
    d("settle 20000")
    seen.append(d("nodes"))
    return seen


def rules(name):
    out = []
    got = bp.read(os.path.join(a.out, name), out)
    check(not out, f"{name}: every line is a rule, once" + "".join("\n          " + p for p in out[:5]))
    return got


def main():
    global a
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("app")
    p.add_argument("out", nargs="?", default=os.path.join(ROOT, "work/baseline-profile-check"))
    p.add_argument("--image")
    a = p.parse_args()
    a.out = os.path.abspath(a.out)
    shutil.rmtree(a.out, ignore_errors=True)
    os.makedirs(a.out)
    shutil.copy(a.app, os.path.join(a.out, "app.apk"))
    if a.image:
        a.platform = "linux/" + subprocess.run(["docker", "image", "inspect", "-f", "{{.Architecture}}", a.image],
                                               check=True, capture_output=True, text=True).stdout.strip()
    classes, code = bp.apk_members(a.app)

    print("a run over two tabs")
    d = Run("record.log", ["--record-profile", w("b.txt"), "--record-startup-profile", w("s.txt")])
    try:
        recorded = steps(d)
        check(re.match(r"profile \d+ methods .* classes; the start ended at the first frame$", d("profile")) is not None,
              "`profile` says what is recorded")
        check(d("profile save").startswith("ok "), "`profile save` writes the files")
        saved, startup = rules("b.txt"), rules("s.txt")
        d("profile startup")
        check(d("profile save").startswith("ok "), "and again, the start ended by hand")
        moved = rules("b.txt")
        d("tap-text Settings")
        d("settle 20000")
        d("open apksim://fullydrawn")
        d.until("After the start")
        check(d("profile").endswith("; the start ended at `profile startup`"), "reportFullyDrawn after that does not move it")
        d("profile save")
        by_hand = rules("b.txt")
        d("profile startup")
        check(d.end() == 0, "quit ends it with 0")
    finally:
        d.kill()
    last = rules("b.txt")
    for name, got in (("b.txt", last), ("s.txt", rules("s.txt"))):
        foreign = [r for r in got if r not in (code if "->" in r else classes)]
        check(got and not foreign, f"{name}: all {len(got)} rules are in the APK's DEX files {foreign[:3] or ''}")
    create = PKG + "MainActivity;->onCreate(Landroid/os/Bundle;)V"
    check(saved.get(create) in ("HS", "HSP") and PKG + "MainActivity;" in saved, f"MainActivity.onCreate ran in the start ({saved.get(create)})")
    trips = [r for r, f in saved.items() if r.startswith(PKG + "Trip") and "->" in r and "S" not in f]
    check(trips and all("P" in saved[r] for r in trips), f"{len(trips)} methods of the Trips tab ran after it")
    check(not any(r.startswith(PKG + "ExitActivity") and "->onCreate" in r for r in last), "a screen never opened has no rule")
    check(by_hand.get(LOAD) == "P", f"what came after `profile startup` is not the start's ({by_hand.get(LOAD)})")
    ran = {r.split("->")[0] for r in last if "->" in r}
    new = [r for r in last if "->" not in r and r not in by_hand and r not in ran]
    check("S" in last.get(LOAD, "") and new, f"until another one, which takes in the {len(new)} classes loaded since that ran no method too")
    check(trips and all("S" in moved.get(r, "") for r in trips), "`profile startup` puts them in the start")
    check(len(startup) < len(saved) and startup == {r: f for r, f in saved.items() if "S" in f or "->" not in r},
          f"the startup file is the {len(startup)} rules of the start")
    check(all("H" in f for f in last.values() if "S" in f), "what the start ran is hot")

    print("the same without recording")
    d = Run("plain.log", [])
    try:
        plain = steps(d)
        check(d("profile").startswith("error: profile: off"), "`profile` says recording is off")
        d.end()
    finally:
        d.kill()
    check(plain == recorded, "both tabs show the same")

    print("reportFullyDrawn")
    # Beside the checkout, not in OUT: the Mac's sandbox lets an app write all of work/.
    folder = a.out if a.image else tempfile.mkdtemp(prefix=".profilecheck-", dir=os.path.dirname(ROOT))
    try:
        os.makedirs(os.path.join(folder, "real"))
        os.symlink("real", os.path.join(folder, "link"))
        for hot in (None, "1"):
            d = Run("drawn.log", ["--activity", ".FullyDrawnActivity", "--record-profile", w("link/d.txt") if a.image else folder + "/link/d.txt"] + (["--profile-hot", hot] if hot else []))
            try:
                d.until("After the start")
                check("the start ended fully drawn" in d("profile"), "the start ended at it")
                d.end()
            finally:
                d.kill()
            got = rules(folder + "/real/d.txt")
            check("S" in got.get(LOAD, ""), f"the content's load is the start's ({got.get(LOAD)})")
            want = "HP" if hot else "P"
            check(got.get(AFTER) == want, f"what came 1.5 s later is {want} ({got.get(AFTER)})")
    finally:
        shutil.rmtree(os.path.join(folder, "real"))
        os.remove(os.path.join(folder, "link"))
        if not a.image:
            os.rmdir(folder)

    print("an app that ends its own process")
    for kind, code_ in (("restart", None), ("exit", 3)):
        # (adb-like `open` from a plain start: the process that restarts has been on the Home screen and the Exit one)
        d = Run(kind + ".log", ["--record-profile", w("r.txt")])
        try:
            d.until("Trips")
            d(f"open apksim://exit?kind={kind}")
            if code_ is None:
                for _ in range(240):
                    if "launching it again" in d.text():
                        break
                    time.sleep(0.25)
                time.sleep(1)
                d.connect()
                d.until("Trips")
                d.end()
            else:
                check(d.p.wait(timeout=90) == code_, f"System.exit({code_}) ends it with that status")
        finally:
            d.kill()
        got = rules("r.txt")
        check(any(r.startswith(PKG + "ExitActivity;->onCreate") for r in got) and "S" in got.get(create, ""),
              f"{kind}: the file has both screens")

    print("a profile that cannot be written at the end")
    for end in ("quit", "open apksim://exit?kind=restart"):  # (that one calls Runtime.exit(0))
        os.makedirs(os.path.join(a.out, "gone"))
        d = Run("gone.log", ["--no-relaunch-on-exit", "--record-profile", w("gone/g.txt")])
        try:
            d.until("Trips")
            shutil.rmtree(os.path.join(a.out, "gone"))
            got = d.end(end)
            check(got == 1 and "profile not written" in d.text(), f"`{end}` ends it with 1 ({got})")
        finally:
            d.kill()

    print("options")
    with open(os.path.join(a.out, "kept.txt"), "w") as f:
        f.write("kept")
    bad = [(["--record-profile", w("x.txt"), "--record-startup-profile", w("./x.txt")], "the same file"),
           (["--record-profile", w("kept.txt"), "--device", "no-such-device"], "--device")]
    if not a.image:  # (root in the image writes anywhere)
        os.makedirs(os.path.join(a.out, "locked"), 0o555)
        bad.append((["--record-profile", w("locked/x.txt")], "cannot write"))
        bad.append((["--record-profile", w("x.txt"), "--record-startup-profile", w("locked/x.txt")], "cannot write"))
        open(os.path.join(a.out, "readonly.txt"), "w").close()
        os.chmod(os.path.join(a.out, "readonly.txt"), 0o444)
        bad.append((["--record-profile", w("readonly.txt")], "cannot write"))
        if os.path.exists(a.out.upper()):  # a disk that ignores case
            bad.append((["--record-profile", w("x.txt"), "--record-startup-profile", w("X.txt")], "the same file"))
        if sys.platform == "darwin":  # the sandbox keeps the app out of apksim's scripts/, which the launcher can write
            bad.append((["--record-profile", os.path.join(ROOT, "scripts/x.txt")], "cannot write"))
    for args, why in (*bad,
                      (["--record-startup-profile", w("x.txt")], "go with --record-profile"),
                      (["--record-profile", "/no-such-folder/x.txt"], "no folder"),
                      (["--record-profile", w("x.txt"), "--profile-hot", "0"], "from 1"),
                      (["--record-profile", w("x.txt"), "--instrument", w("app.apk")], "not --instrument")):
        try:
            r = subprocess.run(command(args + [w("app.apk")]), capture_output=True, text=True, timeout=30)
        except subprocess.TimeoutExpired:
            if a.image:
                subprocess.run(["docker", "rm", "-f", NAME], capture_output=True)
            check(False, " ".join(args[-2:]) + ": it launched")
            continue
        check(r.returncode == 2 and why in r.stderr, " ".join(args[-2:]) + f": exit {r.returncode}, {r.stderr.strip().splitlines()[-1:]}")
    check(open(os.path.join(a.out, "kept.txt")).read() == "kept", "a launch that failed leaves the file that was there")
    left = glob.glob(os.path.join(a.out, "**/*.apksim-tmp"), recursive=True) + glob.glob(os.path.join(a.out, "x.txt"))
    check(not left, f"and no file of its own {left or ''}")

    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or os.path.expanduser("~/Library/Android/sdk")
    profgen = sorted(glob.glob(os.path.join(sdk, "cmdline-tools/*/bin/profgen")))
    print("profgen")
    if not profgen:
        print("  --    no cmdline-tools/*/bin/profgen in the SDK: not checked")
    else:
        prof, back = os.path.join(a.out, "baseline.prof"), os.path.join(a.out, "back.txt")
        r = subprocess.run([profgen[-1], "bin", os.path.join(a.out, "b.txt"), "--apk", a.app, "--output", prof], capture_output=True, text=True)
        r2 = subprocess.run([profgen[-1], "dumpProfile", "--profile", prof, "--apk", a.app, "--output", back], capture_output=True, text=True)
        check(r.returncode == 0 and r2.returncode == 0, "compiles it and reads it back " + (r.stderr + r2.stderr)[-300:])
        if r2.returncode == 0:
            norm = lambda m: {k: "".join(sorted(f)) for k, f in m.items()}
            check(norm(bp.read(back)) == norm(last), f"the {len(last)} rules it reads back are the same")

    print(f"baseline profile check: {len(problems)} problem(s)" if problems else "baseline profile check: ok")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
