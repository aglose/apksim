#!/usr/bin/env python3
"""Compare what a frame of a real app costs in the DEX engine, between builds.

  python3 scripts/art-frame-bench.py [--runs 3] [--jar OLD.jar --jar work/art.jar,-XX:SomeOption=1] [--jvm=OPTION] [--set tap=Trips] APK

Each run is one JVM that steps the engine's clock from frame to frame while flings go up and down
(art/bench/dev/apksim/art/FrameBench.java). It has no display to wait for, and draws no pixels. Builds alternate.

Read the main thread's instructions first, millions it retired in a frame (a Mac's own counters): they stay within a few percent also
on a busy Mac, where CPU milliseconds were four times as many. `first` is the first 240 frames, before the compilers are done.
`main ms` and `first ms` are the main thread's CPU milliseconds, the first line what the whole process took per hot frame.
"""
import argparse
import ctypes
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]


class Usage(ctypes.Structure):
    """struct rusage_info_v4 of <sys/resource.h>."""
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(n, ctypes.c_uint64) for n in (
        "user system pkg_wakeups interrupt_wakeups pageins wired resident footprint start exit child_user child_system "
        "child_pkg child_interrupt child_pageins child_elapsed read written qos_default qos_maintenance qos_background "
        "qos_utility qos_legacy qos_initiated qos_interactive billed serviced logical_writes max_footprint instructions cycles "
        "billed_energy serviced_energy interval_max_footprint runnable").split()]


def counters(pid):
    if sys.platform != "darwin":
        return 0, 0
    usage = Usage()
    if ctypes.CDLL(None).proc_pid_rusage(pid, 4, ctypes.byref(usage)):
        return 0, 0
    return usage.instructions, usage.cycles


def run(classes, build, args):
    jar, *options = build.split(",")
    errors = tempfile.TemporaryFile("w+", errors="replace")
    p = subprocess.Popen([art_jdk.tool("java"), "@art/jvm.options", *args.jvm, *options, "-Dbench.sync=true", "-Djava.awt.headless=true", "-cp",
                          os.pathsep.join([str(jar), classes]), "dev.apksim.art.FrameBench", str(args.apk), f"frames={args.frames}",
                          f"warm={args.warm}", *args.set], cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=errors, text=True)
    marks, counts, result = {}, {}, None
    for line in p.stdout:
        if line.strip() in ("COLD", "COLDEND", "BEGIN", "END"):
            marks[line.strip()] = counters(p.pid)
            p.stdin.write("\n")
            p.stdin.flush()
        elif line.startswith("COUNTS"):
            _, name, *values = line.split()
            counts.update((name + " main " + k, float(v)) for k, v in (x.split("=") for x in values))
        elif line.startswith("FRAMES"):
            result = line
    if p.wait() or not result or len(marks) != 4:
        errors.seek(0)
        raise SystemExit(f"{jar}: exit {p.returncode}\n{errors.read()[-2000:]}")
    first, hot = result.split(" hot ")
    values = {"first " + k: float(v) for k, v in re.findall(r"(\w+)=([\d.]+)", first)}
    values.update((k, float(v)) for k, v in re.findall(r"(\w+)=([\d.]+)", hot))
    values.update(counts)
    values["dex"] = values.pop("instructions") / 1e6
    values["instructions"] = (marks["END"][0] - marks["BEGIN"][0]) / args.frames / 1e6
    values["first instructions"] = (marks["COLDEND"][0] - marks["COLD"][0]) / 240 / 1e6
    values["cycles"] = (marks["END"][1] - marks["BEGIN"][1]) / args.frames / 1e6
    return values


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--frames", type=int, default=1000)
    parser.add_argument("--warm", type=int, default=1200, help="frames before the measured ones")
    parser.add_argument("--jar", action="append", help="a build, with JVM options for it after commas")
    parser.add_argument("--jvm", action="append", default=[], help="extra JVM option, after art/jvm.options")
    parser.add_argument("--set", action="append", default=[], help="an option of FrameBench: tap=TEXT, x=PIXELS, idle=1, draw=1")
    parser.add_argument("apk", type=Path)
    args = parser.parse_args()
    args.apk = args.apk.resolve()
    jars = [",".join([str(Path(j.split(",")[0]).resolve()), *j.split(",")[1:]]) for j in args.jar or [str(ROOT / "work/art.jar")]]
    with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="art-frames-") as tmp:
        sources = [str(ROOT / "art/bench/dev/apksim/art" / (n + ".java")) for n in ("FrameBench",)]
        subprocess.run([art_jdk.tool("javac"), "-nowarn", "--release", "22", "-cp", jars[-1].split(",")[0], "-d", tmp, *sources], check=True)
        samples = {jar: [] for jar in jars}
        for i in range(args.runs):
            for jar in jars[:: 1 if i % 2 == 0 else -1]:
                samples[jar].append(run(tmp, jar, args))
        for jar in jars:
            print(jar.replace(str(ROOT) + "/", ""))
            for prefix, keys in *((f"  main thread, millions of instructions, {n} ", [f"{n} main {k}" for k in ("p50", "p95", "p99", "mean")]) for n in ("hot", "first")), ("  ", ("instructions", "cycles", "dex", "process", "kb")), ("  main ms ", ("p50", "p95", "p99", "mean", "within")), \
                    ("  first ms ", ("first p50", "first p95", "first p99", "first mean", "first within", "first instructions")):
                print(prefix + "  ".join(f"{k.split()[-1]} {statistics.median(s[k] for s in samples[jar]):.2f}" for k in keys))
            print("  instructions of each run", *(f"{s['instructions']:.1f}" for s in samples[jar]), flush=True)


if __name__ == "__main__":
    main()
