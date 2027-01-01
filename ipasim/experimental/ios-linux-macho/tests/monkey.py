#!/usr/bin/env python3
"""Random input: taps on what can be tapped, swipes, text, turns, dark mode, home and back, restarts. An app must neither end nor hang.

  tests/monkey.py [-s SECONDS] [-j JOBS] [--seed N] [APP...]     APP: a name from apps/ or an .ipa; default: all that are built, without
                                                         the libraries' own tests, which want their server and to be left alone

The seed also chooses the device, the language and what the user permits. A failure prints those, the last commands and the end
of the log. The same seed gives the same choices, but not the same timing.
"""
import argparse
import concurrent.futures
import pathlib
import random
import re
import runpy
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from apptest import OUT, SLOW, App, Failure, end_apps_with_us  # noqa: E402

TEXTS = ["Milk", "12,50", "1", "", "ä日本語😀", "a much longer text that has to wrap somewhere in the field, twice if it is narrow", "0x7f", "%@ %s"]
# Chosen from, an entry of each; most often the first.
OPTIONS = [[[], ["--device", "iPhone SE"], ["--device", "iPad"]],
           [[], ["--locale", "de_DE"], ["--locale", "ar_EG"], ["--locale", "ja_JP"]],
           [[], ["--permissions", "deny"]], [[], ["--appearance", "dark"]], [[], ["--timezone", "Asia/Kathmandu"]]]
HERE = pathlib.Path(__file__).resolve().parent.parent
CHECKS = {f.parent.name: f for d in ("apps", "thirdparty/apps", "swift/fixtures") for f in (HERE / d).glob("*/check.py")}


def box(nodes):
    """The boxes of what can be tapped on the screen."""
    out = []
    for m in re.finditer(r"\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\] ((?:\w[\w-]* )*)", nodes):
        l, t, r, b = map(int, m.groups()[:4])
        if "clickable" in m[5] and "offscreen" not in m[5] and r > l and b > t:
            out.append((l, t, r, b))
    return out


def own_crash(name, log):
    """The method of the app's OWN_CRASHES that the crash in the log came from: the first frame that is not the runner's or the kit's."""
    ours = re.compile(r"\s*#\d+ (ApksimKit[-\w]*\.dylib|apksim-ios-linux|libc\.so)")
    at = next((i for i, l in enumerate(log) if "fatal: native crash" in l), None)
    if name not in CHECKS or at is None:
        return None
    frame = next((l for l in log[at:] if re.match(r"\s*#\d+ ", l) and not ours.match(l)), "")
    return next((m for m in runpy.run_path(str(CHECKS[name])).get("OWN_CRASHES", ()) if f"`{m} + " in frame), None)


def step(app, rnd, size):
    w, h = size
    kind = rnd.random()
    if kind < 0.55:
        boxes = box(app.raw("nodes"))
        l, t, r, b = rnd.choice(boxes) if boxes else (0, 0, w, h)
        return f"tap {rnd.randint(l, r - 1)} {rnd.randint(t, b - 1)}"
    if kind < 0.75:
        x, y = rnd.randint(1, w - 2), rnd.randint(1, h - 2)
        dx, dy = rnd.choice([(0, -600), (0, 600), (-500, 0), (500, 0), (200, -300)])
        return f"swipe {x} {y} {min(max(x + dx, 1), w - 2)} {min(max(y + dy, 1), h - 2)} {rnd.choice([50, 150, 400])}"
    if kind < 0.85:
        return f"type {rnd.choice(TEXTS)}".rstrip()
    return rnd.choice(["back", "tap %d %d" % (rnd.randint(0, w - 1), rnd.randint(0, h - 1)), "rotate left", "rotate portrait", "appearance dark",
                       "appearance light", "home", "resume", "key return", "key delete", "lock", "restart", "redraw",
                       "touch down %d %d" % (rnd.randint(0, w - 1), rnd.randint(0, h - 1)), "touch cancel"])


def run(ipa, seconds, seed):
    rnd, done = random.Random(f"{seed} {ipa.stem}"), []
    args = [a for o in OPTIONS for a in (o[0] if rnd.random() < 0.5 else rnd.choice(o))]
    app = None
    try:
        app = App(ipa, args=["--no-network", *args])  # it types into address fields too
        end = time.time() + seconds
        while time.time() < end:
            m = re.match(r"(\d+)x(\d+)", app.raw("display"))
            c = step(app, rnd, (int(m[1]), int(m[2])))
            done.append(c)
            began = time.time()
            answer = app.raw(c)
            if "did not answer" in answer or "has ended" in answer:
                raise Failure(f"{c}: {answer}")
            if time.time() - began > 30 * SLOW:  # an app that tests itself is busy for a while
                raise Failure(f"{c} took {time.time() - began:.0f} s")
            if c in ("home", "lock"):
                app.raw("resume")
        app.raw("nodes")
        status = app.proc.poll()
        if status is not None:
            raise Failure(f"the app ended with status {status}")
        return f"ok   {ipa.stem}: {len(done)} commands"
    except (Failure, OSError) as e:
        own = own_crash(ipa.stem, app.log) if app else None
        if own:
            return f"ok   {ipa.stem}: {len(done)} commands, then its own crash in {own}"
        log = [l for l in (app.log if app else ()) if not re.match(r"\s+x\d+=", l)]
        return f"FAIL {ipa.stem} (seed {seed}{''.join(' ' + a for a in args)}): {e}\n  last commands: {'; '.join(done[-12:])}\n  " + "\n  ".join(log[-28:])
    finally:
        if app:
            app.close()


def main():
    end_apps_with_us()
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-s", type=float, default=30, metavar="SECONDS")
    p.add_argument("-j", type=int, default=2, metavar="JOBS")
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("apps", nargs="*")
    a = p.parse_args()
    ends = {name for name, f in CHECKS.items() if "EXITS" in f.read_text()}
    ends.add("LayoutProbe")  # copies values with false references to see which words count, and ends at some: tests/layouts.py starts it again
    ipas = [pathlib.Path(n) if n.endswith(".ipa") else OUT / "apps" / f"{n}.ipa" for n in a.apps] or sorted(
        i for i in (OUT / "apps").glob("*.ipa") if i.stem not in ends and not i.stem.startswith("Test"))
    with concurrent.futures.ThreadPoolExecutor(a.j) as pool:
        results = []
        for r in pool.map(lambda i: run(i, a.s, a.seed), ipas):
            print(r, flush=True)
            results.append(r)
    bad = sum(r.startswith("FAIL") for r in results)
    print(f"monkey: {len(results)} apps, {bad} failed")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
