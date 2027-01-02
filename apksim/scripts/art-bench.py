#!/usr/bin/env python3
"""Measure the standalone DEX engine: interpreter throughput, then time and guest instructions to first frame.

  python3 scripts/art-bench.py [--ms 500] [--only ints,calls] [--runs 5] [--jar OTHER.jar] [APK...]

--jar A --jar B compares two builds: APK launches alternate between them, which is the only fair way on a busy Mac.
"""
import argparse
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]


def launch(jar, apk, options, extra):
    cmd = [art_jdk.tool("java"), "@art/jvm.options", *options, "-Dapksim.art.exitStats=true", "-jar", str(jar),
           "--headless", "--no-network", "--exit-after-first-frame", "--timeout", "120", *extra, str(apk)]
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=150)
    frame = re.search(r"first-frame\s+(\d+) ms", r.stderr)
    stats = dict(re.findall(r"(\w+)=(-?\d+)", "\n".join(l for l in r.stderr.splitlines() if "exit-stats" in l)))
    if r.returncode or not frame:
        raise SystemExit(f"{apk}: exit {r.returncode}\n{r.stderr[-2000:]}")
    return int(frame[1]), int(stats["cpuMs"]), int(stats["instructions"])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ms", type=int, default=500, help="warm-up and measuring time of each loop")
    parser.add_argument("--only", help="comma-separated loop names; 'none' skips the loops")
    parser.add_argument("--runs", type=int, default=5, help="launches of each APK")
    parser.add_argument("--jar", action="append", type=Path)
    parser.add_argument("--jvm", action="append", default=[], help="extra JVM option, after art/jvm.options")
    parser.add_argument("--app-option", action="append", default=[])
    parser.add_argument("apks", nargs="*", type=Path)
    args = parser.parse_args()
    jars = [j.resolve() for j in args.jar or [ROOT / "work/art.jar"]]
    if args.only != "none":
        for jar in jars:
            with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="art-bench-") as tmp:
                subprocess.run([art_jdk.tool("javac"), "--release", "17", "-cp", str(jar), "-d", tmp,
                                str(ROOT / "art/test/dev/apksim/art/VmBench.java")], check=True)
                print(jar, flush=True)
                subprocess.run([art_jdk.tool("java"), "@art/jvm.options", *args.jvm, "-Djava.awt.headless=true", "-cp",
                                os.pathsep.join([str(jar), tmp]), "dev.apksim.art.VmBench", str(args.ms),
                                *([args.only] if args.only else [])], cwd=ROOT, check=True)
    for apk in args.apks:
        apk = apk.resolve()
        for jar in jars:
            launch(jar, apk, args.jvm, args.app_option)  # page cache
        samples = {jar: [] for jar in jars}
        for i in range(args.runs):
            for jar in jars[:: 1 if i % 2 == 0 else -1]:
                samples[jar].append(launch(jar, apk, args.jvm, args.app_option))
        for jar in jars:
            frame, cpu, count = map(statistics.median, zip(*samples[jar]))
            print(f"{apk.name:24} {jar.name:16} first frame {frame:6.0f} ms  cpu {cpu:6.0f} ms  {count / 1e6:7.2f} M instructions",
                  flush=True)


if __name__ == "__main__":
    main()
