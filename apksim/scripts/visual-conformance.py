#!/usr/bin/env python3
"""Compare the test app at fixed Compose frame times. See docs/conformance.md."""
import argparse
import difflib
import functools
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import uuid

import conformance

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/composeapp/app/build/outputs/apk"
WIDTH, HEIGHT, BAR = 822, 1782, 48
PHASES = {"afterClose": "after five dismissals, activity open", "afterTeardown": "after activity teardown"}
MOTIONS = ("sheet", "dialog", "fling", "tab")
SCHEDULE = [("home-light", 0)] + [
    (f"{motion}-{i}", 16 * (i + 1)) for motion in MOTIONS for i in range(12)
] + [("trips-light", 0), ("home-dark", 0), ("trips-dark", 0)]


def limits(source):
    data = json.loads(source)
    return data["channel"], data["percent"], data["mean"]


BUDGET = limits(Path(__file__).with_name("visual-budget.json").read_text())


def budget(rows):
    previous = (8, 1.0, 1.0)
    for row in rows:
        if len(row) != 3 or not all(type(v) in (int, float) and 0 <= v <= old for v, old in zip(row, previous)):
            raise ValueError(f"visual budget must only tighten: {previous} -> {row}")
        previous = row
    return previous


@functools.lru_cache(maxsize=32768)
def error(a, b):
    # Native-endian packed RGBX. X is identical, so either byte order gives the same max and sum.
    r = abs((a & 255) - (b & 255))
    g = abs((a >> 8 & 255) - (b >> 8 & 255))
    b1 = abs((a >> 16 & 255) - (b >> 16 & 255))
    x = abs((a >> 24) - (b >> 24))
    return max(r, g, b1, x), r + g + b1 + x


def compare(a, b, width, height, text, limits):
    """Matching a neighbouring colour is reciprocal. A stroke missing altogether must still count."""
    n = width * height
    if not n or len(a) != n or len(b) != n:
        raise ValueError("wrong image dimensions")
    threshold, percent, mean = limits
    strict = bytearray(n)
    for left, top, right, bottom in text:
        left, right = max(0, left), min(width, right)
        if left < right:
            for y in range(max(0, top), min(height, bottom)):
                strict[y*width+left:y*width+right] = b'\1' * (right-left)

    def nearby(i, p, other):
        y, x = divmod(i, width)
        for row in range(max(0, y-1), min(height, y+2)):
            for j in range(row*width + max(0, x-1), row*width + min(width, x+2)):
                if not strict[j] and error(p, other[j])[0] <= threshold:
                    return True
        return False

    diff = bytearray(n)
    total = bad = 0
    for i, (p, q) in enumerate(zip(a, b)):
        if p == q:
            continue
        delta, absolute = error(p, q)
        total += absolute  # At the original coordinates, even on a tolerated edge.
        if delta > threshold and (strict[i] or not (nearby(i, p, b) and nearby(i, q, a))):
            bad += 1
            diff[i] = 255
    pct, mae = 100 * bad / n, total / (3 * n)
    return pct, mae, pct <= percent and mae <= mean, diff


def validate(data):
    if data["density"] != 320 or [(f["name"], f["ms"]) for f in data["frames"]] != SCHEDULE:
        raise ValueError("wrong density, missing checkpoint or mismatched frame time")
    for f in data["frames"]:
        if not f["nodes"]:
            raise ValueError(f"empty accessibility tree at {f['name']}")
        if not f["ms"] and not any(n["text"] for n in f["nodes"]):
            raise ValueError(f"no text bounds at {f['name']}")
    live = {}
    for phase in PHASES:
        for kind in ("view", "bitmap", "listener"):
            count = data["lifetime"][phase][kind]
            if count["created"] != 5 or not 0 <= count["live"] <= 5:
                raise ValueError(f"expected five {kind} probes at {phase}")
            live[phase, kind] = count["live"]
    return live


def tree(nodes):
    # Android wraps the content in extra decor layouts. Keep every node and relative path from the
    # first app container down, including unlabeled nodes and the root's absolute bounds.
    i = 0
    while i + 1 < len(nodes) and nodes[i]["class"] in ("android.widget.FrameLayout", "android.widget.LinearLayout"):
        if (nodes[i]["text"] or nodes[i]["description"] or nodes[i]["bounds"] != nodes[i+1]["bounds"]
                or nodes[i+1]["path"] != nodes[i]["path"] + "/0"
                or any(n["path"] == nodes[i]["path"] + "/1" for n in nodes)):
            break
        i += 1
    prefix = len(nodes[i]["path"])
    return [json.dumps([n["path"][prefix:], n["class"], n["text"], n["description"], n["bounds"]],
                       ensure_ascii=False) + "\n" for n in nodes[i:]]


def report(out):
    from PIL import Image
    limits = budget([BUDGET])
    sides = ("emulator", "here")
    data = [json.loads((out / side / "frames.json").read_text()) for side in sides]
    live = [validate(d) for d in data]
    failed = any(any(counts.values()) for counts in live)
    lines = ["# Visual conformance", "", (out / "revision.txt").read_text().strip(), "",
             f"RGB threshold {limits[0]}, maximum {limits[1]}% over, maximum MAE {limits[2]}.",
             "", "| Still reachable | Host | Views | Bitmaps | Listeners |", "|---|---|---:|---:|---:|"]
    for phase, label in PHASES.items():
        for side, counts in zip(sides, live):
            cells = " | ".join(str(counts[phase, k]) for k in ("view", "bitmap", "listener"))
            lines.append(f"| {label} | {side} | {cells} |")
    lines += ["", "| Frame | ms | Emulator | apksim | Over (%) | MAE | Tree | Result |",
              "|---|---:|---|---|---:|---:|---|---|"]
    seen = {(s, m): set() for s in sides for m in MOTIONS}
    for index, (name, ms) in enumerate(SCHEDULE):
        images, text, trees = [], [], []
        motion = name.split("-")[0]
        for side, capture in zip(sides, data):
            with Image.open(out / side / (name + ".png")) as image:
                if image.size != (WIDTH, HEIGHT):
                    raise ValueError(f"{side}/{name}: expected {WIDTH}x{HEIGHT}, got {image.size}")
                rgb = image.crop((0, BAR, WIDTH, HEIGHT-BAR)).convert("RGBX").tobytes()
                images.append(memoryview(rgb).cast("I"))
                if ms:
                    seen[side, motion].add(hashlib.sha256(rgb).digest())
            nodes = capture["frames"][index]["nodes"]
            trees.append(tree(nodes))
            # A modal's active tree omits the underlying Home text, still visible through the scrim.
            if motion in ("dialog", "sheet"):
                nodes = nodes + capture["frames"][0]["nodes"]
            for node in nodes:
                if node["text"]:
                    l, t, r, b = node["bounds"]
                    text.append((l, t-BAR, r, b-BAR))
        pct, mae, ok, diff = compare(*images, WIDTH, HEIGHT - 2*BAR, text, limits)
        Image.frombytes("L", (WIDTH, HEIGHT - 2*BAR), bytes(diff)).save(out / (name + ".diff.png"))
        semantic = "same"
        if trees[0] != trees[1]:
            semantic = f"[diff]({name}.txt)"
            (out / (name + ".txt")).write_text("".join(difflib.unified_diff(*trees, *sides)))
            ok = False
        failed |= not ok
        lines.append(f"| {name} | {ms} | [PNG](emulator/{name}.png) | [PNG](here/{name}.png) | "
                     f"[{pct:.4f}]({name}.diff.png) | {mae:.4f} | {semantic} | {'pass' if ok else 'FAIL'} |")
    for (side, motion), hashes in seen.items():
        if len(hashes) < 2:
            lines.append(f"\nFAIL — {side} {motion} did not move.")
            failed = True
    lines.insert(2, "**FAIL**\n" if failed else "**PASS**\n")
    (out / "report.md").write_text("\n".join(lines) + "\n")
    print("FAIL" if failed else "PASS", out / "report.md")
    return int(failed)


def preflight(shell):
    """Check effective settings without changing the AVD."""
    def expect(name, actual, wanted):
        if actual != wanted:
            raise ValueError(f"emulator {name}: expected {wanted}, got {actual}")

    expect("API level", shell("getprop", "ro.build.version.sdk"), "36")
    for setting, wanted in (("size", f"{WIDTH}x{HEIGHT}"), ("density", "320")):
        # wm prints the physical value first, then the override when set.
        values = re.findall(rf"(?:Physical|Override) {setting}: ([0-9x]+)", shell("wm", setting))
        expect("wm " + setting, values[-1] if values else "unknown", wanted)
    for namespace, key, wanted in (("global", "window_animation_scale", 0),
                                   ("global", "transition_animation_scale", 0),
                                   ("global", "animator_duration_scale", 1),
                                   ("system", "font_scale", 1)):
        value = shell("settings", "get", namespace, key)
        expect(key, 1 if value == "null" else float(value), wanted)
    expect("navigation_mode (gesture)", shell("settings", "get", "secure", "navigation_mode"), "2")
    config = shell("am", "get-config").partition("\n")[0]
    if "en-rUS-" not in config:
        raise ValueError(f"expected US English, got {config}")
    displays = shell("dumpsys", "window", "displays")
    if "mDisplayCutout=DisplayCutout{insets=Rect(0, 0 - 0, 0)" not in displays:
        raise ValueError("expected an API 36 emulator without a display cutout")


def fingerprints(paths):
    return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}


def capture(serial, services, out):
    preflight(lambda *cmd: conformance.adb(serial, "shell", *cmd).strip())
    run = uuid.uuid4().hex
    budget([BUDGET])
    out.mkdir(parents=True)

    def git(*cmd):
        return subprocess.check_output(["git", *cmd], cwd=ROOT, text=True).strip()

    revision = git("rev-parse", "HEAD") + (" (dirty)" if git("status", "--porcelain") else "")
    a = argparse.Namespace(app=str(APK / "debug/app-debug.apk"), test=str(APK / "androidTest/debug/app-debug-androidTest.apk"),
                           emulator=serial, util=[services], grant_permissions=False, j=1, isolate=False,
                           e=[("class", "dev.apksim.composeapp.VisualConformanceTest"), ("visualRun", run)],
                           apksim_opts=["--test-outputs", str(out)])

    inputs = [Path(a.app), Path(a.test), Path(services), ROOT / "work/apksim.jar"]
    hashes = fingerprints(inputs)
    (out / "revision.txt").write_text(revision + "\n\n" + "".join(
        f"- {name} SHA-256 `{digest}`\n" for name, digest in hashes.items()))

    def run_test(side, runner):
        print("Capturing", side, flush=True)
        results = conformance.read_xml(runner(a, str(out)))
        if len(results) != 1 or next(iter(results.values()))[0] != "passed":
            raise ValueError(f"{side} capture failed, see {out}/{side}.xml")

    remote = f"/sdcard/googletest/test_outputfiles/{run}"
    try:
        run_test("emulator", conformance.run_emulator)
        conformance.adb(serial, "pull", remote, str(out / "emulator"))
    finally:
        conformance.adb(serial, "shell", "rm", "-rf", remote, check=False)
    run_test("here", conformance.run_here)
    if fingerprints(inputs) != hashes:
        raise ValueError("APK or runtime changed during capture")
    (out / "googletest/test_outputfiles" / run).rename(out / "here")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--emulator", required=True, help="adb serial of a clean API 36 emulator")
    p.add_argument("--services", required=True, help="AndroidX Test Services APK")
    p.add_argument("--out", required=True, type=Path, help="new output directory")
    a = p.parse_args()
    out = a.out.resolve()
    if not a.emulator.startswith("emulator-"):
        p.error("expected an emulator serial")
    try:
        from PIL import Image  # Check the dependency before installing the APKs.
        capture(a.emulator, a.services, out)
        return report(out)
    except (ValueError, OSError, KeyError, ImportError, SystemExit, subprocess.CalledProcessError) as e:
        print(e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
