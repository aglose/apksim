#!/usr/bin/env python3
"""Time static compatibility scans of pinned corpus APKs. Never launch an APK."""
import argparse
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

import corpus

ROOT = Path(__file__).resolve().parents[1]
SCANNER = ROOT / "scripts/compat.py"


def measure(script, apk, mode, cache):
    cmd = [sys.executable, "-I", str(script), "--json", "--check"]
    if mode != "baseline":
        cmd.append("--profile")
    if mode in ("fill", "hit"):
        cmd += ["--cache", str(cache)]
    start = time.perf_counter()
    result = subprocess.run([*cmd, str(apk)], capture_output=True, timeout=120)
    wall = round((time.perf_counter() - start) * 1000, 3)
    if result.returncode not in (0, 3):
        raise ValueError(f"{mode} scan exited {result.returncode}")
    report = json.loads(result.stdout)
    if result.returncode != (3 if report["verdict"] == "likely blocker" else 0):
        raise ValueError("verdict and exit code disagree")
    timing = {} if mode == "baseline" else json.loads(result.stderr)
    if mode != "baseline" and timing["cache"] != {"cold": "off", "hit": "hit", "fill": "miss"}[mode]:
        raise ValueError(f"unexpected cache status in {mode} scan")
    return report, dict(wall_ms=wall, **timing)


def benchmark(app, args, modes):
    folder = ROOT / "work/corpus"
    apk = folder / app["name"] / (app["sha256"] + ".apk")
    if args.fetch:
        _, error = corpus.fetch(app, str(folder))
        if error:
            raise ValueError("download or hash check failed")
    if not apk.is_file() or corpus.sha256(apk) != app["sha256"]:
        raise ValueError("missing or changed pinned APK")
    times = {mode: [] for mode in modes}
    expected = None
    for i in range(args.runs):
        # Alternate the uncached pair to spread host load. A fill and its hit always share a fresh directory.
        order = modes[:-2] if i % 2 == 0 else modes[:-2][::-1]
        with tempfile.TemporaryDirectory() as cache:
            for mode in order + modes[-2:]:
                report, timing = measure(args.baseline if mode == "baseline" else SCANNER, apk, mode, cache)
                if expected is None:
                    expected = report
                elif report != expected:
                    raise ValueError(f"compatibility report changed in {mode}")
                times[mode].append(timing)
    return dict(verdict=expected["verdict"], times=times)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--only", help="comma-separated corpus names (default all)")
    p.add_argument("--fetch", action="store_true", help="download any missing pinned APKs")
    p.add_argument("--runs", type=int, default=3)
    p.add_argument("--baseline", type=Path, help="previous checkout's scripts/compat.py")
    p.add_argument("--json", required=True, type=Path)
    args = p.parse_args()
    apps = {app["name"]: app for app in json.loads((ROOT / "scripts/corpus.json").read_bytes())["apps"]}
    names = sorted(set(args.only.split(",")) if args.only is not None else apps)
    if not set(names) <= apps.keys() or args.runs < 1:
        p.error("unknown corpus app or invalid --runs")
    modes = (["baseline"] if args.baseline else []) + ["cold", "fill", "hit"]
    results = []
    report = dict(platform=sys.platform, machine=os.uname().machine, python=sys.version.split()[0],
                  scanner=corpus.sha256(SCANNER), baseline=corpus.sha256(args.baseline) if args.baseline else None,
                  runs=args.runs, results=results)
    args.json.parent.mkdir(parents=True, exist_ok=True)
    for name in names:
        row = dict(name=name, sha256=apps[name]["sha256"])
        try:
            row.update(benchmark(apps[name], args, modes))
            print(name, row["verdict"], flush=True)
        except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as e:
            row["error"] = str(e)
            print(name, row["error"], file=sys.stderr)
        results.append(row)
        report["complete"] = len(results) == len(names)
        with tempfile.NamedTemporaryFile("w", dir=args.json.parent, delete=False) as tmp:
            json.dump(report, tmp, indent=2)
            tmp.write("\n")
        Path(tmp.name).replace(args.json)
    if any("error" in row for row in results):
        return 1
    for mode in modes:
        print(mode, "median across per-app medians, ms")
        for field in results[0]["times"][mode][0]:
            if field.endswith("_ms"):
                values = [statistics.median(t[field] for t in row["times"][mode]) for row in results]
                print(" ", field, round(statistics.median(values), 3))
    return 0


if __name__ == "__main__":
    sys.exit(main())
