#!/usr/bin/env python3
"""androidx.javascriptengine's sandbox on a Mac (dev.apksim.webview.JsSandbox, native/jsengine.c; docs/internals/webview.md
"androidx.javascriptengine"), headless:
    scripts/jsengine-check.py [--only engine,cost,linked,tests] [--out DIR]
engine   the engine's process alone: answers, and its end in the middle of scripts that only a process's end stops, when
         the other side of its pipe is gone (closed, unbound, or the app killed), and past the memory limit
cost     a launch of the test app's home screen loads no class of the simulator's sandbox service
linked   asynchronous script and result pipes beside another app (--peer)
tests    JavaScriptSandboxTest in the test app, with the library itself: in the ordinary sandbox, offline, and as beamed
Needs work/ built and the test app and its androidTest and peer APKs. Exits 1 if any check fails, 0 with `skipped` off a Mac."""
import argparse
import os
from pathlib import Path
import platform
import re
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "work/runtime/apksim-jsengine"
APKS = ROOT / "testapks/composeapp/app/build/outputs/apk"
APP, TEST = APKS / "debug/app-debug.apk", APKS / "androidTest/debug/app-debug-androidTest.apk"
CASES = len(re.findall(r"@Test fun", (ROOT / "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/JavaScriptSandboxTest.kt").read_text()))
PEER = ROOT / "testapks/composeapp/peer/build/outputs/apk/debug/peer-debug.apk"
PARTS = ["engine", "cost", "linked", "tests"]
WASM_LOOP = ("const b = new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,3,2,1,0,7,5,1,1,102,0,0,10,9,1,7,0,3,64,12,0,11,11]);"
             "new WebAssembly.Instance(new WebAssembly.Module(b)).exports.f()")
failures = 0


def check(what, ok, shown=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        failures += 1
        if shown != "":
            print("     " + str(shown).replace("\n", "\n     "), flush=True)


def start():
    return subprocess.Popen([ENGINE, "1024"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={"TZ": "Asia/Tokyo"})


def send(p, script):
    text = script.encode("utf-16-le", "surrogatepass")
    p.stdin.write(struct.pack("<I", len(text) // 2) + text)
    p.stdin.flush()


def answer(p):
    head = p.stdout.read(5)
    if len(head) < 5:
        return "ended", p.wait(10)
    return chr(head[0]), p.stdout.read(2 * struct.unpack("<I", head[1:])[0]).decode("utf-16-le", "surrogatepass")


def engine(out):
    imports = subprocess.run(["nm", "-u", ENGINE], capture_output=True, text=True)
    check("the engine is built", imports.returncode == 0, imports.stderr)
    if imports.returncode:
        return
    rights = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", ENGINE], capture_output=True, text=True).stdout
    check("it may compile (allow-jit)", "com.apple.security.cs.allow-jit" in rights, rights)
    p = start()
    for script, want in (("String(6 * 7)", ("O", "42")), ("6 * 7", ("O", "")), ("", ("O", "")), ("'\ud83c'", ("O", "\ud83c")),
                         ("String(new Date(0).getHours())", ("O", "9")), ("throw 'a'", ("E", "Uncaught a")), ("'on'", ("O", "on"))):
        send(p, script)
        got = answer(p)
        check(f"{script!a} gives {want!a}", got == want, ascii(got))
    p.stdin.close()
    check("it ends with its input", p.wait(10) == 0, p.returncode)
    for script in ("while (true) {}", "(function f() { Promise.resolve().then(f) })()", WASM_LOOP,
                   "/(a+)+$/.test('a'.repeat(70) + 'b')", "throw {toString() { while (true); }}"):
        p = start()
        send(p, script)
        time.sleep(0.3)
        running = p.poll() is None
        p.stdin.close()
        try:
            status = p.wait(5)
        except subprocess.TimeoutExpired:
            p.kill()
            status = "it runs on"
        check(f"stops in {script[:45]}", running and status == 0, (running, status))
    p = start()
    send(p, "const a = []; while (true) a.push(new Uint8Array(1e6).fill(1))")
    check("ends past its memory limit", answer(p) == ("ended", 9), p.returncode)


def left():
    """This checkout's engines that still run, given a moment to end."""
    end = time.monotonic() + 5
    while True:
        r = subprocess.run(["pgrep", "-f", f"^{re.escape(str(ENGINE))} "], capture_output=True, text=True)
        if not r.stdout or time.monotonic() > end:
            return r.stdout.split()
        time.sleep(0.1)


def cost(out):
    log = out / "classes.log"
    log.unlink(missing_ok=True)
    r = subprocess.run([ROOT / "apksim", "--headless", "--no-autofill", "--exit-after-first-frame", "--jvm", f"-Xlog:class+load:file={log}", APP],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
    text = log.read_text(errors="replace") if log.is_file() else ""
    # A previous linked launch can leave load-ahead hints for the APK's own IJsSandboxService and its proxies.
    check("a launch that binds no sandbox loads no sandbox service", r.returncode == 0 and "dev.apksim.Host " in text
          and "dev.apksim.webview.JsSandbox" not in text,
          f"exit {r.returncode}\n{r.stdout[-600:]}")


def linked(out):
    if not PEER.is_file():
        sys.exit(f"jsengine-check: no {PEER} (cd testapks/composeapp && ./gradlew :peer:assembleDebug)")
    r = subprocess.run([ROOT / "apksim", "--headless", "--no-autofill", "--peer", PEER, "--activity", ".LinkedSandboxActivity",
                        "--timeout", "60", APP], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
    (out / "linked.log").write_text(r.stdout)
    check("linked: a delayed script and large answer", r.returncode == 0 and "linked sandbox passed" in r.stdout.splitlines(),
          f"exit {r.returncode}\n{r.stdout[-2000:]}")


def tests(out):
    for name, options, env in (("ordinary", [], {}), ("offline", ["--no-network", "--timezone", "GMT+05:00"], {}), ("beamed", [], {"APKSIM_BEAM_SANDBOX": "1"})):
        r = subprocess.run([ROOT / "apksim", "--headless", "--no-autofill", *options, "--instrument", TEST, "-e", "class",
                            "dev.apksim.composeapp.JavaScriptSandboxTest", "-e", "jsengine", "true", "-e", "beam", str(name == "beamed").lower(), APP],
                           env={**os.environ, **env}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=600)
        (out / f"{name}.log").write_text(r.stdout)
        codes = re.findall(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)$", r.stdout, re.M)
        # The test app's own listener writes a file where the beam sandbox lets nothing be written: that alone fails the run.
        failed = re.findall(r"^\[apksim\] listener (?:\S+) failed.*|^\[apksim\] \d+ runner or listener failure.*", r.stdout, re.M)
        listener = (name == "beamed" and r.returncode == 1 and len(failed) == 2 and "RecordingListener failed" in failed[0]
                    and failed[0].endswith("(Operation not permitted)") and failed[1].startswith("[apksim] 1 runner"))
        # A class-level failure can follow all the passing tests and share the listener's exit code.
        passed = codes == ["1", "0"] * CASES and f"OK ({CASES} tests)" in r.stdout.splitlines()
        check(f"{name}: {codes.count('0')} of {CASES} tests passed", passed and (r.returncode == 0 or listener),
              f"exit {r.returncode}, skipped {codes.count('-4')}\n"
              + ("\n".join(re.findall(r"^(?:Error in|\d+\)) .*\n.*", r.stdout, re.M)) or r.stdout[-1500:]))
        check(f"{name}: no engine outlives the app", not left(), left())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default=",".join(PARTS))
    ap.add_argument("--out", type=Path)
    args = ap.parse_args()
    if platform.system() != "Darwin":
        print("jsengine-check: skipped (the sandbox needs a Mac)")
        return
    parts = args.only.split(",")
    if set(parts) - set(PARTS):
        sys.exit(f"jsengine-check: the parts are {', '.join(PARTS)}")
    for apk in (APP, TEST):
        if parts != ["engine"] and not apk.is_file():
            sys.exit(f"jsengine-check: no {apk} (cd testapks/composeapp && ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest)")
    out = args.out or Path(tempfile.mkdtemp(prefix="jsengine-check-"))
    out.mkdir(parents=True, exist_ok=True)
    for part in PARTS:
        if part in parts:
            print(f"== {part}", flush=True)
            globals()[part](out)
    print(f"jsengine-check: {failures} failed, logs in {out}" if failures else "jsengine-check: ok")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
