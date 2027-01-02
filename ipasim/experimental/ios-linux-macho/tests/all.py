#!/usr/bin/env python3
"""Runs all tests that the `test` image holds: the host's (host.py, control.py, plugins.py, results.py, xcui_launch.py) and every app's (run.py). Or one share of them.

  tests/all.py [--junit FILE] [--shard I/N] [--report FILE]     I counts from 1; the report says which tests ran and how they ended
  tests/all.py --plan N                 the N shares, with the time that each should take
  tests/all.py --check REPORT.json...   fails unless the reports of all N shares together have every test once, passed; in a checkout, which
                                        it compares with what the image had
  tests/all.py --times REPORT.json...   writes times.txt anew from the reports of all shares
  tests/all.py --selftest               whether --check finds what it is for

A test needs no entry anywhere: each share finds all tests by itself, sorts them by times.txt, and takes its own. One that times.txt does not know
counts as an average one.
"""
import argparse
import collections
import json
import pathlib
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import run  # noqa: E402

TESTS = pathlib.Path(__file__).resolve().parent
HERE = TESTS.parent
TIMES = TESTS / "times.txt"
SUITES = {"host.py": ["run"], "control.py": [], "plugins.py": ["run"], "results.py": [], "xcui_launch.py": []}  # these run first, one after the other
AT_ONCE = 2  # apps at once on CI's machines (run.py's -j), while a suite has the machine to itself
ONLY_XCODE = {"CheckFlutter", "CheckSwiftDataModel", "Notebook"}  # apps that the image cannot have (swift/fixtures/README.md)


def times():
    return {n: float(t) for n, t in (x.split() for x in TIMES.read_text().splitlines() if x and x[0] != "#")}


def shares(names, n, known):
    """The names in n lists: the longest first, each to the list with the least to do. It depends on nothing else, so all shares agree."""
    usual = sum(known.values()) / len(known) if known else 1
    lists, load = [[] for _ in range(n)], [0.0] * n
    cost = {x: known.get(x, usual) * (AT_ONCE if x in SUITES else 1) for x in names}
    for x in sorted(names, key=lambda x: (-cost[x], x)):
        i = load.index(min(load))
        lists[i].append(x)
        load[i] += cost[x]
    place = {x: i for i, x in enumerate(names)}
    return [sorted(x, key=place.get) for x in lists], [x / AT_ONCE for x in load]


def in_source():
    """The names of the tests in this checkout, found without run.py: a list, so that a name that is there twice is seen."""
    folders = [p.parent.name for d in ("apps", "thirdparty/apps", "swift/fixtures") for p in (HERE / d).glob("*/check.py")]
    return [*SUITES, *folders, *(p.stem for p in (TESTS / "fixtures").glob("*.py"))]


def problems(reports, source):
    """What is wrong with the shares' reports, when `source` are the names of the tests that there should be."""
    found = []
    of = {r["shard"][1] for r in reports}
    here = sorted(r["shard"][0] for r in reports)
    if len(of) != 1 or here != list(range(1, max(of) + 1)):
        found.append(f"there are reports of the shares {here}, of {sorted(of)}")
    ran = collections.Counter(n for r in reports for n in r["ran"])
    every = set().union(*(r["all"] for r in reports))
    for what, names in (
            ("two tests have this name, and one of them does not run", {n for n, k in collections.Counter(source).items() if k > 1}),
            ("in the source, but not in the image (an app that only Xcode builds belongs in ONLY_XCODE)", set(source) - every - ONLY_XCODE),
            ("in the image, but not in the source", every - set(source)),
            ("the shares do not agree that there is this test", {n for n in every if any(n not in r["all"] for r in reports)}),
            ("did not run in any share", (every | set(source) - ONLY_XCODE) - set(ran)),
            ("ran in more than one share", {n for n, k in ran.items() if k > 1}),
            ("failed", {n for r in reports for n, (ok, _) in r["ran"].items() if not ok})):
        found += [f"{n}: {what}" for n in sorted(names)]
    return found


def check(files):
    if not files:
        sys.exit("no reports")
    reports = sorted((json.loads(f.read_text()) for f in files), key=lambda r: r["shard"])
    for r in reports:
        print(f"share {r['shard'][0]} of {r['shard'][1]}: {len(r['ran'])} tests in {r['seconds'] / 60:.1f} minutes")
    ran = {n for r in reports for n in r["ran"]}
    print(f"{len(ran)} tests ran: {len(ran - set(SUITES))} apps and {len(ran & set(SUITES))} suites of the host")
    found = problems(reports, in_source())
    print("\n".join("FAIL " + x for x in found) or "every test ran once and passed")
    sys.exit(bool(found))


def selftest():
    names = sorted(set(in_source()) - ONLY_XCODE)
    known = times()
    assert {"results.py", "xcui_launch.py", "UITestApp"} <= set(names)
    for n in (1, 2, 3, 7):
        lists, load = shares([*names, "New"], n, known)
        assert sorted(x for part in lists for x in part) == sorted([*names, "New"]), n
        assert max(load) - min(load) < max(known.values()), load
    assert shares(names, 3, known) == shares(names, 3, known)

    def reports(change=lambda r: None):
        made = [{"shard": [i + 1, 3], "all": list(names), "ran": {x: [True, 1.0] for x in part}, "seconds": 1.0} for i, part in enumerate(shares(names, 3, known)[0])]
        change(made)
        return made

    def move(r):
        r[1]["ran"]["host.py"] = r[0]["ran"]["host.py"] = r[2]["ran"]["host.py"] = [True, 1.0]

    source = [*names, *ONLY_XCODE]
    assert problems(reports(), source) == []
    for what, change, more, says in (
            ("a test that no share ran", lambda r: r[1]["ran"].popitem(), [], "did not run in any share"),
            ("a share without a report", lambda r: r.pop(), [], "there are reports of the shares [1, 2]"),
            ("a report that is there twice", lambda r: r.append(r[0]), [], "there are reports of the shares [1, 1, 2, 3]"),
            ("a new test that the image lacks", lambda r: None, ["New"], "New: in the source, but not in the image"),
            ("a new test that one share does not know", lambda r: r[0]["all"].append("New"), ["New"], "New: the shares do not agree"),
            ("a new test that all know and none ran", lambda r: [x["all"].append("New") for x in r], ["New"], "New: did not run in any share"),
            ("two tests with one name", lambda r: None, ["Notes"], "Notes: two tests have this name"),
            ("a test that ran twice", move, [], "host.py: ran in more than one share"),
            ("a test that failed", lambda r: r[0]["ran"].update({next(iter(r[0]["ran"])): [False, 1.0]}), [], ": failed")):
        found = problems(reports(change), source + more)
        assert any(says in x for x in found), (what, found)
        print("ok   finds " + what)


def run_tests(a):
    i, n = map(int, a.shard.split("/")) if a.shard else (1, 1)
    if not 1 <= i <= n:
        sys.exit(f"there is no share {a.shard}")
    began = time.monotonic()
    apps = list(run.find())
    names = [*SUITES, *apps]
    mine = shares(names, n, times())[0][i - 1]
    print(f"share {i} of {n}: {len(mine)} of {len(names)} tests", flush=True)
    ran, status = {}, 0

    def report():
        if a.report:
            a.report.write_text(json.dumps({"shard": [i, n], "all": names, "ran": ran, "seconds": time.monotonic() - began}))

    for name in (x for x in mine if x in SUITES):
        start = time.monotonic()
        status = subprocess.run([sys.executable, TESTS / name, *SUITES[name]]).returncode
        ran[name] = [status == 0, time.monotonic() - start]
        report()
        if status:
            sys.exit(f"{name} ended with status {status}")
    if wanted := [x for x in mine if x not in SUITES]:
        with tempfile.TemporaryDirectory() as tmp:
            junit = a.junit or pathlib.Path(tmp, "tests.xml")
            status = subprocess.run([sys.executable, TESTS / "run.py", "--junit", junit, *wanted]).returncode
            if junit.exists():  # what really ran, not what should have
                ran.update({c.get("name"): [c.find("failure") is None, float(c.get("time"))] for c in ET.parse(junit).iter("testcase")})
        report()
    sys.exit(status)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--junit", type=pathlib.Path)
    p.add_argument("--shard", metavar="I/N")
    p.add_argument("--report", type=pathlib.Path)
    p.add_argument("--plan", type=int, metavar="N")
    p.add_argument("--check", type=pathlib.Path, nargs="*", metavar="REPORT")
    p.add_argument("--times", type=pathlib.Path, nargs="+", metavar="REPORT")
    p.add_argument("--selftest", action="store_true")
    a = p.parse_args()
    if a.selftest:
        selftest()
    elif a.check is not None:
        check(a.check)
    elif a.times:
        took = {n: t for f in a.times for n, (_, t) in json.loads(f.read_text())["ran"].items()}
        head = TIMES.read_text().partition("\n")[0]
        TIMES.write_text(head + "\n" + "".join(f"{n} {t:.0f}\n" for n, t in sorted(took.items(), key=lambda x: x[0].lower())))
    elif a.plan:
        for i, (part, load) in enumerate(zip(*shares(sorted(set(in_source()) - ONLY_XCODE), a.plan, times())), 1):
            print(f"{i}/{a.plan}: {len(part)} tests, {load / 60:.1f} minutes: {' '.join(part)}")
    else:
        run_tests(a)


if __name__ == "__main__":
    main()
