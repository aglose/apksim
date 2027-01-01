#!/usr/bin/env python3
"""Replay reduced issue reports against the selected engine. Exit nonzero on any mismatch."""
import argparse
import os
from pathlib import Path
import platform
import re
import runpy
import socket
import subprocess
import sys
import tempfile
import time
import zipfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "testapks/issues-fixture/issues-fixture.apk"
CASES = {
    "Guard": ("1455", ["guard passed"]),
    "Pool": ("1194", ["pool passed"]),
    "Ids": ("1519", ["tag 1\"", "tag 158\"", "tag 1460\""]),
    "Cursor": ("1565/1566", ["cursor end seek short append"]),
    "Keyboard": ("1269", []),
}


def native_apk(directory, arm64=False):
    # Real DT_NEEDED resolution, without an NDK or prebuilt host libraries in the checkout.
    headers = art_jdk.home() / "include"
    abi = {"x86_64": "x86_64", "aarch64": "arm64-v8a"}[platform.machine()]
    child, parent = "libissuechild.so", "libissueparent.so"
    cc = [os.environ.get("CC", "cc"), "-shared", "-nostdlib", "-fPIC"]
    source = []
    if arm64:
        abi = "arm64-v8a"
        # Use the same source as the host ABI test. Zig supplies target headers only.
        zig = Path(os.environ["ZIG"]).resolve()
        includes = zig.parent / "lib/libc/include"
        cc = [zig, "cc", "-target", "aarch64-linux-gnu", "-shared", "-nostdlib", "-fPIC",
              "-Os", "-fno-stack-protector"]
        for name in ("aarch64-linux-gnu", "generic-glibc", "aarch64-linux-any", "any-linux-any"):
            cc += ["-isystem", includes / name]
        (directory / "parent.c").write_text("int issueparent;\n")
        source = ["parent.c"]
    subprocess.run([*cc, "-Wl,-soname," + child, "-I", headers, "-I", headers / "linux", FIXTURE.with_name("ids.c"), "-o", child],
                   cwd=directory, check=True)
    subprocess.run([*cc, "-Wl,--no-as-needed", "-L.", "-lissuechild", *source, "-o", parent], cwd=directory, check=True)
    apk = directory / "native.apk"
    apk.write_bytes(FIXTURE.read_bytes())
    with zipfile.ZipFile(apk, "a") as archive:
        for lib in (child, parent):
            archive.write(directory / lib, f"lib/{abi}/{lib}")
    return apk


def stress(send, cycles, expected):
    def stats():
        reply = send("stats")
        print(reply, flush=True)
        return dict((key, int(value)) for key, value in re.findall(r"(\w+)=(-?\d+)", reply))

    time.sleep(6)
    before = stats()
    for n in range(1, cycles + 1):
        if not send("checked recreate").startswith("ok "):
            raise RuntimeError(f"recreate failed at {n}")
        nodes = send("nodes")
        if any(value not in nodes for value in expected):
            raise RuntimeError(f"recreation {n} returned {nodes[-450:]}")
    stats()
    time.sleep(32)  # Include the idle trim cooldown, as in art-check.py.
    after = stats()
    if after["frames"] - before["frames"] < cycles:
        raise RuntimeError("missing recreation frames")
    if not (0 < before["footprintMb"] and 0 < after["footprintMb"] <= before["footprintMb"] + 32):
        raise RuntimeError("missing footprint or idle growth above 32 MiB")


def run(engine, case, expected, log, apk, cycles=0, arm64=False):
    flags = ["--no-network"]
    if case == "NativeIds":
        flags = ["--allow-native"] if engine == "art" else []
        if arm64:
            flags.append("--translate-arm64")
    activity = ["--activity", "." + case]
    if case == "Keyboard":
        apk = ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk"
        activity = []
    env = dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE="")
    env.pop("APKSIM_CONTROL_TOKEN_FILE", None)
    launcher = art_jdk.windows_launcher(True) if os.name == "nt" else [ROOT / "apksim"]
    args = [*launcher, "--engine", engine, "--headless", "--no-autofill", *flags,
            "--control", "auto", "--timeout", str(60 + cycles * 2), *activity, apk]
    with log.open("wb") as output:
        app = subprocess.Popen(args, cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT)
    try:
        deadline = time.monotonic() + 45
        while True:
            lines = log.read_text(errors="replace")
            port = re.search(r"control port (\d+)", lines)
            if port and "first-frame" in lines:
                break
            if app.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("no first frame " + lines[-350:])
            time.sleep(0.05)
        if case == "Keyboard":
            # Run the check here so its drive.py children are always waited for, even on timeout.
            runpy.run_path(str(ROOT / "scripts/check-soft-keyboard.py"))["check_keyboard"](int(port[1]), env)
        with socket.create_connection(("127.0.0.1", int(port[1])), 10) as sock, sock.makefile("rw", encoding="utf8") as stream:
            def send(command):
                stream.write(command + "\n")
                stream.flush()
                return stream.readline().strip()

            mismatch = None
            for _ in range(10 if case == "Ids" else 1):
                nodes = send("nodes")
                if any(value not in nodes for value in expected):
                    mismatch = nodes[-450:]
                    break
            if arm64 and case == "NativeIds" and not re.search(r"arm64Calls=[1-9]", send("stats")):
                raise RuntimeError("no translated JNI calls")
            if cycles and mismatch is None:
                stress(send, cycles, expected)
            send("quit")
        if app.wait(15) != 0:
            raise RuntimeError("unclean exit")
        if mismatch is not None:
            raise RuntimeError("unexpected nodes " + mismatch)
        if case == "Ids" and "Invalid ID 0x" in log.read_text(errors="replace"):
            raise RuntimeError("resource ID lookup warnings")
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", choices=("apksim", "art"), default="art")
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--native", action="store_true", help="also build and run the Linux ELF dependency test")
    parser.add_argument("--arm64", action="store_true", help="cross-compile the ELF test with ZIG and use ARM64 translation")
    parser.add_argument("--case", choices=[*CASES, "NativeIds"], help="run just one activity")
    parser.add_argument("--cycles", type=int, default=0, help="repeat ART activity recreation for the selected case")
    args = parser.parse_args()
    if os.name == "nt" and args.engine != "art":
        parser.error("Windows supports the local art engine only for these checks")
    if args.arm64:
        if args.engine != "art" or args.case not in (None, "NativeIds") or not os.environ.get("ZIG"):
            parser.error("--arm64 needs ART, the NativeIds case and ZIG pointing to Zig 0.13")
        args.native = True
    if args.cycles < 0 or args.cycles and (args.engine != "art" or args.case in (None, "Keyboard")):
        parser.error("--cycles needs ART and --case Guard, Pool, Ids, Cursor or NativeIds")
    if args.case == "NativeIds" and not args.native:
        parser.error("NativeIds requires --native")
    if args.rounds < 1:
        parser.error("expected positive --rounds")
    out = ROOT / "work/art-issues" / args.engine
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as directory:
        cases = dict(CASES)
        native = None
        if args.native and args.case in (None, "NativeIds"):
            if sys.platform != "linux":
                parser.error("--native requires Linux")
            native = native_apk(Path(directory), args.arm64)
            cases["NativeIds"] = ("1190/1455/1366", ["JNI agrees main=pid", "sdk=37 java=37"])
        if args.case:
            cases = {args.case: cases[args.case]}
        return replay(args, out, cases, native)


def replay(args, out, cases, native):
    failed = 0
    for i in range(1, args.rounds + 1):
        for case, (issue, expected) in cases.items():
            name = f"{args.engine} round {i} #{issue} {case}"
            log = out / f"{i}-{case}.log"
            try:
                run(args.engine, case, expected, log, native if case == "NativeIds" else FIXTURE, args.cycles, args.arm64)
                print("PASS", name, flush=True)
            except (AssertionError, RuntimeError, OSError, subprocess.SubprocessError) as err:
                print("FAIL", name, err, log, flush=True)
                failed += 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
