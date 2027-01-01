#!/usr/bin/env python3
"""Time reviewed corpus journeys on local apksim engines. See docs/corpus.md."""
import argparse
import json
import os
import platform
import re
import signal
import statistics
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

import corpus
import corpus_journeys
import journey

ROOT = Path(__file__).resolve().parents[1]
SENTINEL = "apksim negative control: this label must be absent"


def blocked(control):
    result = dict(result="blocked", step_ms=[])
    if control:
        result["detected"] = False
    return result


def classify(code, xml, steps, control=False):
    """Require a complete suite for the actual task. Never publish the failure's screen text."""
    result = corpus_journeys.classify(code, xml, len(steps))
    if result["result"] == "blocked":
        return blocked(control)
    suite = ET.fromstring(xml)
    times = []
    for step, case in zip(steps, suite):
        duration = case.get("time", "")
        if (case.get("name") != f"{step['n']:02d} {journey.describe(step)}"
                or not re.fullmatch(r"[0-9]{1,6}(?:\.[0-9]{1,6})?", duration)):
            return blocked(control)
        times.append(round(float(duration) * 1000))
    result["step_ms"] = times
    if control:
        # A missing target, a disconnect or an earlier assertion failure is not the control failing as planned.
        result["detected"] = (result.get("step") == len(steps)
                              and suite[-1][0].get("message", "").startswith(f"expected {SENTINEL!r} on screen after "))
    return result


def run_journey(cmd, env):
    # The simulator's --timeout starts inside the JVM. Bound the whole driver including launch.
    proc = subprocess.Popen(cmd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            start_new_session=True)
    try:
        return proc.wait(timeout=120)
    except subprocess.TimeoutExpired:
        return 124
    finally:
        if proc.returncode is None:
            # Only this attempt's process group. A blocked journey.py may still own a simulator.
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait(timeout=5)


def attempt(apk, raw, engine, timeout, control):
    task = json.loads(raw)
    if control:
        # Keep the control within the public format's four-expectation limit.
        expected = task["steps"][-1]["expect"]
        expected[3:] = [SENTINEL]
        raw = json.dumps(task, ensure_ascii=False).encode()
    with tempfile.TemporaryDirectory(prefix="interaction-") as tmp:
        root = Path(tmp)
        path, xml = root / "task.json", root / "task.xml"
        path.write_bytes(raw)
        # journey.py owns startup, a fresh journey slot, --headless, --no-autofill and shutdown.
        cmd = [sys.executable, str(ROOT / "scripts/journey.py"), str(path), "--start", "launch",
               "--apk", str(apk), "--xml", str(xml), "--timeout", str(timeout), "--",
               "--engine", engine, "--no-network", "--device", "phone", "--locale", "en-US",
               "--no-relaunch-on-exit", "--timeout", "100"]
        env = dict(os.environ, APKSIM_HOME=str(root / "state"), APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1",
                   APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1", APKSIM_APK_AOT="0", APKSIM_DEVICE_PROFILE="", NO_SANDBOX="")
        start = time.monotonic()
        try:
            code = run_journey(cmd, env)
        except OSError:
            return blocked(control)
        elapsed = round((time.monotonic() - start) * 1000)
        try:
            with xml.open("rb") as f:
                result = classify(code, f.read(65537), task["steps"], control)
        except OSError:
            result = blocked(control)
        return dict(result, driver_exit=code, wall_ms=elapsed)


def measure(app, task, spec, engines, runs, timeout):
    rows = [dict(app=app["name"], task=task, sha256=app["sha256"], engine=engine, **spec,
                 attempts=[], control=blocked(True), median_ms=None) for engine in engines]
    raw = (corpus_journeys.SPECS / app["name"] / (task + ".json")).read_bytes()
    if corpus_journeys.validate(raw) != spec:
        raise ValueError("journey changed during the run")
    apk, error = corpus.fetch(app, str(ROOT / "work/corpus"))
    if error:
        print(f"{app['name']}: {error}", file=sys.stderr)
        for row in rows:
            row["attempts"] = [blocked(False) for _ in range(runs)]
        return rows

    for i in range(runs):
        for row in rows if i % 2 == 0 else reversed(rows):
            row["attempts"].append(attempt(apk, raw, row["engine"], timeout, False))
    for row in rows:
        row["control"] = attempt(apk, raw, row["engine"], timeout, True)
        if row["control"]["detected"] and all(a["result"] == "passed" for a in row["attempts"]):
            row["median_ms"] = statistics.median(sum(a["step_ms"]) for a in row["attempts"])
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", required=True, help="comma-separated trusted corpus apps, e.g. opencalculator,markor")
    parser.add_argument("--engine", choices=["apksim", "art", "both"], default="both")
    parser.add_argument("--runs", type=int, default=3, help="positive repetitions per engine (default 3)")
    parser.add_argument("--timeout", type=int, default=5, help="seconds to wait for each target or assertion (default 5)")
    parser.add_argument("--json", type=Path, required=True, help="output report")
    args = parser.parse_args()
    if args.runs < 1 or args.timeout < 1:
        parser.error("--runs and --timeout must be positive")
    apps = {a["name"]: a for a in json.loads((ROOT / "scripts/corpus.json").read_bytes())["apps"]}
    tasks = corpus_journeys.catalog(apps)
    selected = set(args.only.split(","))
    if not selected <= {app for app, task in tasks}:
        parser.error("unknown app or missing journey")
    engines = ["apksim", "art"] if args.engine == "both" else [args.engine]
    files = ["apksim", "scripts/journey.py", "scripts/interaction-bench.py", *(f"work/{e}.jar" for e in engines)]
    hashes = {name: corpus.sha256(ROOT / name) for name in files if (ROOT / name).is_file()}
    report = dict(format="apksim-interaction/1", host=f"{platform.system()}-{platform.machine()}",
                  runs=args.runs, timeout=args.timeout, files=hashes, results=[])
    expected = len(engines) * sum(app in selected for app, _ in tasks)
    args.json.parent.mkdir(parents=True, exist_ok=True)
    for (name, task), spec in tasks.items():
        if name not in selected:
            continue
        rows = measure(apps[name], task, spec, engines, args.runs, args.timeout)
        for row in rows:
            outcomes = ", ".join(f"failed step {a['step']}" if "step" in a else a["result"] for a in row["attempts"])
            median = f"{row['median_ms']} ms" if row["median_ms"] is not None else "unverified"
            control = "detected" if row["control"]["detected"] else "not detected"
            print(f"{name}/{task} {row['engine']}: {outcomes}, control {control}, median {median}", flush=True)
        report["results"].extend(rows)
        report["complete"] = len(report["results"]) == expected
        with tempfile.NamedTemporaryFile(mode="w", dir=args.json.parent, delete=False) as out:
            json.dump(report, out, indent=2)
            out.write("\n")
        Path(out.name).replace(args.json)
    return int(any(row["median_ms"] is None for row in report["results"]))


if __name__ == "__main__":
    raise SystemExit(main())
