#!/usr/bin/env python3
"""Compare uninterrupted, captured and restored continuations of two pinned tasks. See docs/agent-priorities.md."""
import argparse
import hashlib
import io
import json
import os
import platform
import re
import statistics
import tempfile
import time
import zipfile
from pathlib import Path

import corpus
import mcp

ROOT = Path(__file__).resolve().parents[1]
CALC = "opencalculator"
TASKS = {CALC: ("6", "8"), "markor": ("forward", "back")}
STORAGE = "Storage permission required to read and write files"


class Offline(mcp.Server):
    def start(self, cmd, *args, **kwargs):
        # Neither launch nor replay may open a window or contact a server.
        if "--headless" not in cmd:
            raise ValueError("expected a headless launch")
        if "--no-network" not in cmd:
            cmd.insert(1, "--no-network")
        return super().start(cmd, *args, **kwargs)


def call(server, name, **args):
    mcp.DEADLINE[0] = time.time() + mcp.LIMITS["launch" if name in ("launch", "restore") else "call"]
    if name in mcp.ACTIONS:
        return server.action(name, args)
    return getattr(server, "t_" + name)(args)


def elapsed(start):
    return round((time.monotonic() - start) * 1000, 1)


def visible(nodes, expected, editor):
    # A button label or a preview result must never satisfy an editor assertion.
    return any(n["text"] == expected and (not editor or n["field"]) for n in nodes)


def observe(server, i, expected, wrong, editor, folder, name):
    nodes = server.nodes(i)
    png = server.capture_png(i)
    (folder / (name + ".png")).write_bytes(png)
    return dict(expected=expected, matched=visible(nodes, expected, editor),
                wrong=wrong, wrong_matched=visible(nodes, wrong, editor),
                field=[n["text"] for n in nodes if n["field"]] if editor else [],
                png_sha256=hashlib.sha256(png).hexdigest())


def prefix(server, apk, editor):
    reply = call(server, "launch", apk=apk, options=["--device", "phone", "--locale", "en-US",
                                                    "--timezone", "UTC", "--clock", "2026-01-01T09:41:00Z"])
    i = server.get({"instance": reply.split()[1]})
    for label in (["7", "7×"] if editor else ["View", "Share -> Markor", "To-Do"]):
        call(server, "tap", instance=i.id, **({"text": label[-1]} if editor else {"selector": "desc=NEXT"}))
        if not visible(server.nodes(i), label, editor):
            raise ValueError("prefix did not reach " + label)
    return i


def continuation(server, i, editor, branch, folder, tag):
    if branch not in TASKS[CALC if editor else "markor"]:
        raise ValueError("unknown continuation")
    steps = []
    if editor:
        product = str(7 * int(branch))
        plan = [("tap", {"text": branch}, "7×" + branch, branch + "7×"),
                ("tap", {"text": "="}, product, str(int(product) + 1)),
                ("tap", {"text": "+"}, product + "+", product + "-")]
    elif branch == "forward":
        plan = [("tap", {"selector": "desc=NEXT"}, "QuickNote", "To-Do"),
                ("tap", {"text": "DONE"}, STORAGE, "QuickNote")]
    else:
        plan = [("swipe", dict(x1=80, x2=750, y1=790, y2=790, ms=330), "Share -> Markor", "To-Do")]
    for index, (action, args, expected, wrong) in enumerate(plan):
        start = time.monotonic()
        call(server, action, instance=i.id, **args)
        ms = elapsed(start)
        step = observe(server, i, expected, wrong, editor, folder, f"{tag}-{index}")
        steps.append(dict(step, action_ms=ms))
    return steps


def passed(row):
    count = {"6": 3, "8": 3, "forward": 2, "back": 1}.get(row["branch"])
    return len(row["steps"]) == count and all(
        s["matched"] and not s["wrong_matched"] for s in [row["prefix"], *row["steps"]])


def screens(row):
    return [s["png_sha256"] for s in [row["prefix"], *row["steps"]]]


def summary(trials):
    """A failed baseline cannot establish loss. Keep pixel evidence separate from assertions."""
    outcomes = {}
    for trial in trials:
        rows = trial["rows"]
        refs = {r["branch"]: r for r in rows if r["mode"] == "fresh"}
        for r in rows:
            ref = refs[r["branch"]]
            if not passed(ref):
                raise ValueError("uninterrupted control failed for " + r["branch"])
            key = r["mode"]
            outcomes.setdefault(key, []).append((r, ref))
    result = {}
    for mode, pairs in outcomes.items():
        result[mode] = dict(attempts=len(pairs), passed=sum(passed(r) for r, _ in pairs),
                            same_png_series=sum(screens(r) == screens(ref) for r, ref in pairs),
                            median_ready_ms=statistics.median(r["ready_ms"] for r, _ in pairs),
                            median_footprint_mib=statistics.median(r["footprint_mib"] for r, _ in pairs)
                            if all(r["footprint_mib"] >= 0 for r, _ in pairs) else None)
    return result


def trial(server, apk, app, folder, n):
    editor = app == CALC
    branches = TASKS[app][::1 if n % 2 else -1]
    expected, wrong = ("7×", "×7") if editor else ("To-Do", "QuickNote")
    start = time.monotonic()
    src = prefix(server, apk, editor)
    source_ms = elapsed(start)
    before = observe(server, src, expected, wrong, editor, folder, "before")
    if not before["matched"] or before["wrong_matched"]:
        raise ValueError("unexpected state before capture")
    start = time.monotonic()
    cid = call(server, "checkpoint", instance=src.id).split()[1]
    capture_ms = elapsed(start)
    bundle = server.checkpoints[cid][3]
    with zipfile.ZipFile(io.BytesIO(bundle)) as z:
        notes = json.loads(z.read("manifest.json"))["checkpoint"].get("notes", [])
    after = observe(server, src, expected, wrong, editor, folder, "after")
    source = continuation(server, src, editor, branches[0], folder, "source")
    call(server, "quit", instance=src.id)
    rows = []
    for branch in branches:
        modes = ["fresh", "restore", "move-end"] if editor else ["fresh", "restore"]
        for mode in modes[::1 if n % 2 else -1]:
            tag = mode + "-" + branch
            start = time.monotonic()
            if mode == "fresh":
                i = prefix(server, apk, editor)
            else:
                reply = call(server, "restore", checkpoint=cid)
                i = server.get({"instance": reply.split()[1]})
                if mode == "move-end":
                    call(server, "key", key="MOVE_END", instance=i.id)
            ms = elapsed(start)
            pre = observe(server, i, expected, wrong, editor, folder, tag)
            steps = continuation(server, i, editor, branch, folder, tag)
            time.sleep(3.2)  # Host trims after three idle seconds.
            stats = dict(re.findall(r"(heapUsedMb|footprintMb)=(-?\d+)", i.cmd("stats")))
            call(server, "quit", instance=i.id)
            row = dict(branch=branch, mode=mode, ready_ms=ms, prefix=pre, steps=steps,
                       heap_mib=int(stats["heapUsedMb"]), footprint_mib=int(stats["footprintMb"]))
            rows.append(row)
            print(app, n, tag, "pass" if passed(row) else "diverged", ms, flush=True)
    call(server, "drop_checkpoint", checkpoint=cid)
    return dict(before=before, after=after, captured_branch=branches[0], captured_steps=source,
                source_ms=source_ms, capture_ms=capture_ms, bundle_bytes=len(bundle), note_count=len(notes), rows=rows)


def finish(report):
    matched = True
    for task in report["tasks"].values():
        trials = task["trials"]
        task["summary"] = summary(trials)
        task["captured_passed"] = sum(passed(dict(branch=t["captured_branch"], prefix=t["after"],
                                                 steps=t["captured_steps"])) for t in trials)
        if task["captured_passed"] != len(trials) or any(row["passed"] != row["attempts"] for row in task["summary"].values()):
            matched = False
    report.update(complete=True, matched=matched)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out", type=Path, required=True, help="new folder for screenshots and results")
    p.add_argument("--only", choices=TASKS)
    p.add_argument("--runs", type=int, default=3)
    args = p.parse_args()
    if args.runs < 1:
        p.error("--runs must be positive")
    if not hasattr(mcp.Server, "t_restore"):
        p.error("requires the default engine's MCP checkpoint and restore tools")
    args.out.mkdir(parents=True, mode=0o700)
    apps = json.loads((ROOT / "scripts/corpus.json").read_bytes())["apps"]
    report = dict(host=platform.system(), arch=platform.machine(), complete=False, tasks={})
    with tempfile.TemporaryDirectory() as tmp:
        os.environ.update(APKSIM_HOME=tmp, APKSIM_NO_PIN="1", APKSIM_NO_TRAIN="1", APKSIM_STANDBY="0")
        mcp.STATE = tmp
        for app in ([args.only] if args.only else TASKS):
            pin = next(a for a in apps if a["name"] == app)
            apk, error = corpus.fetch(pin, str(ROOT / "work/corpus"))
            if error:
                raise SystemExit(error)
            task = report["tasks"][app] = dict(apk_sha256=pin["sha256"], trials=[])
            for n in range(1, args.runs + 1):
                folder = args.out / f"{app}-{n}"
                folder.mkdir()
                server = Offline(argparse.Namespace(apps=[os.path.dirname(apk)], out=tmp, window=False, max=1, apksim=None))
                try:
                    task["trials"].append(trial(server, apk, app, folder, n))
                finally:
                    server.shutdown()
                    (args.out / "results.json").write_text(json.dumps(report, indent=2))
    finish(report)
    (args.out / "results.json").write_text(json.dumps(report, indent=2))
    if not report["matched"]:
        raise SystemExit("continuation diverged (see results.json)")


if __name__ == "__main__":
    main()
