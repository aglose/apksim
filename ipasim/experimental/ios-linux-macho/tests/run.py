#!/usr/bin/env python3
"""Runs the apps' tests in the Linux iOS runner: on arm64 Linux, or through ./run-dev.sh --exec python3 tests/run.py.

  tests/run.py [-j N] [-v] [--junit FILE] [NAME...]     default: every app with a check.py, the prebuilt fixtures, and those of thirdparty/ that are built

The apps of swift/fixtures/ are run as build.py makes them (those without a macro of Xcode's), and as Xcode does when their .ipa files are in
build/swift-fixtures/ (the artifact of .github/workflows/ios-swift-fixtures.yml): Counter-ios15 is Counter built for iOS 15 and later.

Each app runs with empty data and its own port. A test fails when check(app) raises, when the app hits a gap its check.py
does not list, or when the runner does not end with status 0. A check.py for an app whose main returns by itself says
EXITS = 0, the status, instead of (or besides) check(app), and SECONDS when it takes more than 60. One that is about today, tomorrow or in
three days says TODAY = True, and one that leaves something out says in SKIPPED what and why: that is printed. TODAY: it does not start in the last minutes of a day in its time zone, but waits for the next. Build first:
build.py host frameworks apps.
"""
import argparse
import concurrent.futures
import datetime
import os
import pathlib
import re
import sys
import threading
import time
import traceback
import xml.etree.ElementTree as ET
import zoneinfo

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from apptest import App, Failure, HERE, OUT, end_apps_with_us  # noqa: E402


LOADING = threading.Lock()
LONGEST = 600  # seconds: more than any test that is about today takes, also under emulation


def wait_for_midnight(zone, now=None):
    """The seconds to wait until a day begins in the zone, when it is so near that a test would see two days; otherwise 0."""
    now = now or datetime.datetime.now(datetime.timezone.utc)
    tomorrow = now.astimezone(zone).date() + datetime.timedelta(days=1)
    left = datetime.datetime.combine(tomorrow, datetime.time(), zone).timestamp() - now.timestamp()
    return left + 1 if left < LONGEST else 0


def load(path):
    """Runs a check.py; the modules that it brings from beside it are its own, as another's may have the same name."""
    module = {"__file__": str(path), "__name__": "check"}
    with LOADING:
        paths, had = list(sys.path), set(sys.modules)
        exec(compile(path.read_text(), str(path), "exec"), module)
        added = [p for p in sys.path if p not in paths]
        for name in set(sys.modules) - had:
            if any((getattr(sys.modules[name], "__file__", None) or "").startswith(p + os.sep) for p in added):
                del sys.modules[name]
        sys.path[:] = paths
    return module


def run(name, path, ipa):
    start, app = time.time(), None
    lines = []
    try:
        m = load(path)
        args = m.get("ARGS", ())
        if m.get("SKIPPED"):
            print(f"SKIP a part of {name}: {m['SKIPPED']}", flush=True)
        if m.get("TODAY") and (left := wait_for_midnight(zoneinfo.ZoneInfo(args[args.index("--timezone") + 1]))):
            time.sleep(left)
            m = load(path)  # its dates were those of the day before
            args, start = m.get("ARGS", ()), time.time()
        app = App(ipa, name, args, env=m.get("ENV"), exits="EXITS" in m)
        if "EXITS" in m:
            app.wait_exit(m["EXITS"], m.get("SECONDS", 60))
        if "check" in m:
            m["check"](app)
        if app.proc.poll() is None:
            app.quit()
        elif not app.ended:
            raise Failure(f"the app ended by itself, with status {app.proc.poll()}:\n{app.tail()}")
        extra = app.gaps() - set(m.get("GAPS", ()))
        if extra:
            raise Failure("used what the runner does not implement: " + ", ".join(sorted(extra)))
        ok = True
    except Failure as e:
        ok, _ = False, lines.append(str(e))
        lines += [f"  at {f.filename.rsplit('/', 2)[-2]}/check.py:{f.lineno}" for f in traceback.extract_tb(e.__traceback__) if f.filename == str(path)][-1:]
    except Exception:
        ok = False
        lines.append(traceback.format_exc())
        if app:
            lines.append(app.tail(20))
    finally:
        launched = getattr(app, "launch_seconds", 0) if app else 0
        if app:
            app.close()
    return name, ok, time.time() - start, launched, "\n".join(lines), app.log if app else []


def find(names=()):
    """Every test there is, as name: (check.py, app). Those that are asked for by name are in it also when they were not built."""
    tests = {c.parent.name: (c, OUT / "apps" / (c.parent.name + ".ipa")) for c in sorted((HERE / "apps").glob("*/check.py"))}
    third = {c.parent.name: (c, OUT / "apps" / (c.parent.name + ".ipa")) for c in sorted((HERE / "thirdparty" / "apps").glob("*/check.py"))}
    tests.update({n: t for n, t in third.items() if t[1].exists() or n in names})
    tests.update({c.stem: (c, HERE / "fixtures" / (c.stem + ".ipa")) for c in sorted((HERE / "tests" / "fixtures").glob("*.py"))})
    fixtures = {c.parent.name: (c, OUT / "apps" / (c.parent.name + ".ipa")) for c in sorted((HERE / "swift" / "fixtures").glob("*/check.py"))}
    tests.update({n: t for n, t in fixtures.items() if t[1].exists()})
    for ipa in sorted((OUT / "swift-fixtures").glob("*.ipa")):
        c = HERE / "swift" / "fixtures" / ipa.stem.split("-")[0] / "check.py"
        if c.exists():
            tests[ipa.stem] = c, ipa
    for n, (c, ipa) in list(tests.items()):  # build.py leaves these out where Swift's libraries are not built
        if n not in names and not ipa.exists() and any(c.parent.rglob("*.swift")) and c.parent.parent.name == "apps":
            print(f"SKIP {n}: not built, for want of Swift's libraries (swift/build.py)", flush=True)
            del tests[n]
    return tests


def main():
    end_apps_with_us()
    p = argparse.ArgumentParser()
    p.add_argument("-j", type=int, default=int(os.environ.get("JOBS", max(1, (os.cpu_count() or 2) // 2))))
    p.add_argument("-v", action="store_true", help="print each app's log")
    p.add_argument("--junit", type=pathlib.Path, help="write JUnit XML with failure details for CI")
    p.add_argument("names", nargs="*")
    a = p.parse_args()
    tests = find(a.names)
    unknown = [n for n in a.names if n not in tests]
    if unknown:
        sys.exit(f"no such test: {', '.join(unknown)}; there are {', '.join(tests)}")
    failed, lock = [], threading.Lock()
    suite = ET.Element("testsuite", name="iOS")
    start = time.monotonic()

    def one(name):
        r = run(name, *tests[name])
        with lock:
            print(f"{'PASS' if r[1] else 'FAIL'} {name}  ({r[2]:.1f} s, launch {r[3]:.1f} s)", flush=True)
            if not r[1]:
                failed.append(name)
                print("  " + r[4].replace("\n", "\n  "), flush=True)
                said = [x for x in r[5] if "FAIL " in x and x not in r[4]]  # which of the app's own checks
                if said:
                    print("  " + "\n  ".join(said[:20]), flush=True)
            if a.junit:
                case = ET.SubElement(suite, "testcase", classname="ios", name=name, time=f"{r[2]:.3f}")
                if not r[1]:
                    # Logs can include terminal escapes and other characters XML 1.0 forbids.
                    details = r[4] + "\n" + "\n".join(said[:20])
                    clean = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]", "�", details)
                    ET.SubElement(case, "failure", message=clean.partition("\n")[0]).text = clean
            if a.v:
                print("  | " + "\n  | ".join(r[5]), flush=True)
    with concurrent.futures.ThreadPoolExecutor(a.j) as pool:
        list(pool.map(one, a.names or tests))
    if a.junit:
        suite.attrib.update(tests=str(len(suite)), failures=str(len(failed)), errors="0", time=f"{time.monotonic() - start:.3f}")
        a.junit.parent.mkdir(parents=True, exist_ok=True)
        ET.ElementTree(suite).write(a.junit, encoding="utf-8", xml_declaration=True)
    print(f"{len(a.names or tests) - len(failed)} passed, {len(failed)} failed" + (": " + ", ".join(sorted(failed)) if failed else ""))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
