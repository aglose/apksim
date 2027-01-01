#!/usr/bin/env python3
"""Compare the same Android calls on the default and ART engines. Never infer results from a known list."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

import device_probe as dp


def collect(engine, probe, app, tests, profile=None):
    cmd = [dp.ROOT / "apksim", "--no-defaults", "--engine", engine, "--headless", "--no-network", "--timeout", "240"]

    if profile:
        cmd.extend(["--network-profile", profile])

    def run(args, contexts):
        result = subprocess.run([*cmd, *args], capture_output=True, timeout=260, text=True, errors="replace",
                                env=dict(os.environ, APKSIM_STANDBY="0"))
        values = dp.parse(result.stdout)
        marker = "INSTRUMENTATION_CODE: -1" if contexts == ["test"] else "probe.done="
        if (result.returncode or marker not in result.stdout or
                {context for _, context in values} != set(contexts)):
            raise RuntimeError(f"{engine} {contexts} incomplete (exit {result.returncode})\n"
                               + result.stdout[-650:] + result.stderr[-650:])
        return values

    got = run(["--fresh", "--permissions", "grant", probe], ["app", "activity"])
    if app:
        got.update(run(["--instrument", tests, "-e", "class", dp.TEST_CLASS, "-e", "deviceProbe", "true", app], ["test"]))
    return got


def compare(default, art, contexts):
    # Compare even the children of a missing service. Losing a parent must never hide a missing result.
    reference = {k for k in dp.read_table(dp.TABLE) if k[1] in contexts}
    rows = []
    for key in sorted(set(default) | set(art) | reference):
        left, right = default.get(key), art.get(key)
        state = ("missing" if left is None or right is None else "timeout" if "TIMEOUT" in (left, right)
                 else "same" if left == right else "different")
        rows.append(dict(query=key[0], context=key[1], apksim=left, art=right, result=state))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, default=dp.TESTAPP / "probe/build/outputs/apk/debug/probe-debug.apk")
    parser.add_argument("--instrument", nargs=2, type=Path, metavar=("APP.apk", "TEST.apk"),
                        help="also compare the test runner's target context")
    parser.add_argument("--network-profile", choices=["offline"],
                        help="also simulate offline radios on both engines, keeping --no-network in force")
    parser.add_argument("--json", type=Path, help="write all results for triage")
    options = parser.parse_args()
    app, tests = options.instrument or (None, None)
    for path in [options.probe, app, tests]:
        if path is not None and not path.is_file():
            parser.error(f"missing {path}")
    answers = [collect(engine, options.probe, app, tests, options.network_profile) for engine in ("apksim", "art")]
    rows = compare(*answers, dp.CONTEXTS if app else ["app", "activity"])
    if options.json:
        options.json.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    for state in ["same", "different", "missing", "timeout"]:
        print(state, sum(row["result"] == state for row in rows))
    for left, right, label in [(False, True, "absent on ART"), (True, False, "absent on default"), (True, True, "absent on both")]:
        print(label, sum((row["apksim"] is None, row["art"] is None) == (left, right) for row in rows))
    return int(any(row["result"] != "same" for row in rows))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
        sys.exit(str(exc))
