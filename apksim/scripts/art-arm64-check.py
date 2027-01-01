#!/usr/bin/env python3
"""Run the trusted ARM64-only APK on ART and verify the DEX, JNI and displayed results.
On an Apple silicon Mac it runs the libraries both ways, on the processor and interpreted.

--cycles N repeats the activity and checks idle memory after cooldown. On Linux x86-64
--compare N also runs the same DEX with both C libraries rebuilt for the default engine.
"""
import argparse
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import statistics
import subprocess
import sys
import tempfile
import time
import zipfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/arm64-fixture/arm64-fixture.apk"
LIBS = ("liboffset.so", "libsensor.so")
CALLS = 33  # Two workers run eight batches of two native methods each. The UI calls label.
ENV = dict(os.environ, APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1", APKSIM_STANDBY="0", APKSIM_DEVICE_PROFILE="")


def check(condition, detail):
    if not condition:
        raise AssertionError(detail)


def check_apk(launcher):
    with zipfile.ZipFile(APK) as apk:
        names = sorted(n for n in apk.namelist() if n.startswith(("lib/", "assets/apksim/jni/")))
        check(names == ["lib/arm64-v8a/" + lib for lib in LIBS], names)
        for name in names:
            header = apk.read(name)[:20]
            check(header.startswith(b"\x7fELF\x02\x01") and header[18:20] == b"\xb7\0", name)
    # The libraries stay out when asked to.
    result = subprocess.run([*launcher, "--engine", "art", "--headless", "--no-native", "--exit-after-first-frame", APK],
                            cwd=ROOT, env=ENV, capture_output=True, timeout=45)
    check(result.returncode == 10 and b"--no-native" in result.stderr, (result.returncode, result.stderr))


def reference(tmp):
    # Keep the DEX, resources and manifest identical. The default Linux loader needs x86-64.
    headers = art_jdk.home() / "include"
    cc = [os.environ.get("CC", "cc"), "-Os", "-shared", "-ffreestanding", "-fPIC", "-nostdlib",
          "-Wl,-z,max-page-size=16384", "-Wl,-z,defs", "-s", "-I", headers, "-I", headers / "linux"]
    for name in LIBS:
        extra = ["-L.", "-loffset"] if name == "libsensor.so" else []
        source = APK.with_name(name[3:-3] + ".c")
        subprocess.run([*cc, "-Wl,-soname," + name, source, *extra, "-o", name], cwd=tmp, check=True)
    target = tmp / "reference.apk"
    with zipfile.ZipFile(APK) as app, zipfile.ZipFile(target, "w") as out:
        for name in app.namelist():
            if not name.startswith("lib/"):
                out.writestr(name, app.read(name))
        for name in LIBS:
            out.write(tmp / name, "lib/x86_64/" + name)
    return target


def test_instance(port, arm, cycles, native=False):
    with socket.create_connection(("127.0.0.1", port), 30) as sock, sock.makefile("rw", encoding="utf-8") as f:
        def send(command, want=""):
            f.write(command + "\n")
            f.flush()
            answer = f.readline().strip()
            check(want in answer, (command, want, answer))
            return answer

        def stats():
            line = send("stats", "engine=art" if arm else "footprintMb=")
            fields = {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)", line)}
            check(fields["footprintMb"] > 0 and fields["heapUsedMb"] >= 0, line)
            if arm:
                check(fields["arm64Calls"] >= CALLS, line)
                # Either every instruction went through the interpreter or none did.
                check(fields.get("arm64Native", 0) == native and (fields["arm64Instructions"] == 0) == native, line)
                check(native or fields["arm64Bytes"] > 0, line)
            print(line, flush=True)
            return fields

        label = 'text="Sensor total 816' + (' arm64-v8a"' if arm else " ")
        send("nodes", label)
        time.sleep(6)  # Same idle hold as startup-gate.py.
        start = stats()
        if cycles:
            for _ in range(cycles):
                send("checked recreate", "ok ")
                send("nodes", label)
            end = stats()
            check(end["frames"] - start["frames"] >= cycles, "missing recreation frames")
            check(end["arm64Calls"] - start["arm64Calls"] >= cycles * CALLS, "missing native calls")
            check(native or end["arm64Instructions"] > start["arm64Instructions"], "no additional ARM64 execution")
            check(end["arm64Bytes"] == start["arm64Bytes"], "guest memory leaked after worker shutdown")
            time.sleep(32)  # Include the idle trim cooldown.
            check(stats()["footprintMb"] <= start["footprintMb"] + 32, "idle growth exceeds 32 MiB")
        send("quit")
        return start["footprintMb"]


def run(tmp, launcher, apk, cycles=0, warmup=False, native=False):
    arm = apk == APK
    args = ["--engine", "art", "--allow-native", "--translate-arm64", "--no-network"] if arm else ["--engine", "apksim"]
    if native:
        args = ["--engine", "art", "--allow-native", "--move-shared-data"]
    args += ["--headless", "--no-autofill", "--timeout", str(90 + 2 * cycles)]
    if warmup:
        subprocess.run([*launcher, *args, "--exit-after-first-frame", apk], check=True, timeout=60, cwd=ROOT, env=ENV)
        return
    log = tmp / "launch.log"
    with log.open("wb") as out:
        proc = subprocess.Popen([*launcher, *args, "--control", "auto", apk], cwd=ROOT, env=ENV,
                                stdout=out, stderr=subprocess.STDOUT)
    try:
        deadline = time.monotonic() + 60
        while True:
            lines = log.read_text(errors="replace")
            port = re.search(r"control port (\d+)", lines)
            frame = re.search(r"first-frame\s+(\d+) ms", lines)
            if port and frame:
                break
            check(proc.poll() is None and time.monotonic() < deadline, lines[-2000:])
            time.sleep(0.05)
        said = "running ARM64 Android libraries natively" if native else "interpreting ARM64 Android libraries"
        check(not arm or said in lines, lines[-2000:])
        print("ART arm64 on the processor" if native else "ART arm64" if arm else "default x86_64", frame[0], flush=True)
        rss = test_instance(int(port[1]), arm, cycles, native)
        check(proc.wait(20) == 0, log.read_text(errors="replace")[-2000:])
        return rss
    finally:
        art_jdk.stop_launcher(proc)


def check_native_choices(launcher, tmp):
    """Check sandbox policy, ABI selection for a mixed APK, and fallback without the Mac loader."""
    result = subprocess.run([*launcher, "--engine", "art", "--headless", "--allow-native", "--no-network", "--no-sandbox", "--exit-after-first-frame", APK],
                            cwd=ROOT, env=ENV, capture_output=True, timeout=45)
    check(result.returncode == 2 and b"first-frame" not in result.stderr, (result.returncode, result.stderr))
    # A matching host asset in a mixed APK must not divert the default launch to host JNI.
    mixed = tmp / "mixed.apk"
    shutil.copy(APK, mixed)
    with zipfile.ZipFile(mixed, "a") as apk:
        apk.writestr("assets/apksim/jni/macos-arm64/libother.dylib", b"unused")
    for flags, expected in (([], b"running ARM64 Android libraries natively"), (["--no-sandbox"], b"interpreting ARM64")):
        result = subprocess.run([*launcher, "--engine", "art", "--headless", "--no-network", *flags, "--exit-after-first-frame", mixed],
                                cwd=ROOT, env=ENV, capture_output=True, timeout=60)
        check(result.returncode == 0 and expected in result.stderr and b"first-frame" in result.stderr, result.stderr[-2000:])
    shutil.copy(ROOT / "work/art.jar", tmp / "art.jar")  # without runtime/libartelf.dylib beside it
    result = subprocess.run([art_jdk.tool("java"), "@art/jvm.options", "-Djava.awt.headless=true", "-jar", tmp / "art.jar", "--headless",
                             "--allow-native", "--exit-after-first-frame", APK], cwd=ROOT, env=ENV, capture_output=True, timeout=60)
    check(result.returncode == 0 and b"first-frame" in result.stderr
          and b"interpreting ARM64 Android libraries: this installation has no runtime/libartelf.dylib" in result.stderr, result.stderr[-2000:])
    print("Host JNI refused offline outside the sandbox, mixed APK used ARM64, missing loader used the interpreter")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--windows", metavar="SHELL", help="exercise apksim.ps1 with powershell or pwsh")
    parser.add_argument("--cycles", type=int, default=0)
    parser.add_argument("--compare", type=int, default=0, metavar="PAIRS")
    args = parser.parse_args()
    if args.cycles < 0 or args.compare < 0:
        parser.error("counts must be nonnegative")
    if args.compare and (args.windows or sys.platform != "linux" or platform.machine() != "x86_64"):
        parser.error("--compare needs the default Linux x86-64 runtime")
    shell = args.windows or ("powershell" if os.name == "nt" else None)
    launcher = [shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", ROOT.parent / "apksim.ps1"] if shell else [ROOT / "apksim"]
    check_apk(launcher)
    with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="arm64 checks ") as directory:
        tmp = Path(directory)
        if args.compare:
            base = reference(tmp)
            samples = {base: [], APK: []}
            for apk in samples:
                run(tmp, launcher, apk, warmup=True)
            for i in range(args.compare):
                for apk in ((APK, base) if i % 2 else (base, APK)):
                    samples[apk].append(run(tmp, launcher, apk))
            default, art = (statistics.median(samples[key]) for key in (base, APK))
            print(f"Median idle RSS {default:g} MiB default, {art:g} MiB ART ({100 * (1 - art/default):.1f}% saved)")
            check(art <= default / 2, "ARM64 translation saved less than 50% idle RSS")
        if args.cycles or not args.compare:
            run(tmp, launcher, APK, args.cycles)
            if sys.platform == "darwin" and platform.machine() == "arm64" and (ROOT / "work/runtime/libartelf.dylib").exists():
                run(tmp, launcher, APK, args.cycles, native=True)
                check_native_choices(launcher, tmp)
    print("ARM64 APK checks passed")


if __name__ == "__main__":
    main()
