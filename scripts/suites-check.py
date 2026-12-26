#!/usr/bin/env python3
"""Checks instrument.py --suites FILE (scripts/suites.py, docs/parallel.md "Several suites in one run") against
instrument-check.py's stand-in for apksim: no apksim, APK or JVM needed.

Usage: suites-check.py

Two suites of the stand-in's made-up suite (p.C000..p.C002, m0..m2), one whose tests pass and one with a test that fails
(its `remember-fails` scenario fails p.C002#m1), and checks: the exit status (1, a suite failed), the summary's line for each
suite, the merged XML (one <testsuite> a suite, named after it, and the totals of both), each suite's own XML in the merged
one's folder, the line that says how to run the failed suite again, and that --only runs that suite alone. Then files that
are wrong: a line with an unknown option, the same name twice, two suites writing one --xml, an unclosed quote, a file with
no suite, and --only naming a suite that is not there; each must be a usage error (exit 2) that names its line, before any
process starts. Exits 1 on any problem.
"""
import os, re, subprocess, sys, tempfile
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = f"{sys.executable} {os.path.join(HERE, 'instrument-check.py')} --fake"
problems = []


def check(what, got, want):
    ok = got == want
    print(f"{'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f": {got!r}, expected {want!r}"))
    if not ok:
        problems.append(what)


def run(d, lines, *args, local=False, scenario="remember-fails"):
    """instrument.py --suites on a file of [lines]: (exit status, stdout, stderr, the stand-in's calls)."""
    path = os.path.join(d, "suites.txt")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    state = tempfile.mkdtemp(dir=d)
    env = dict(os.environ, CHECK_SCENARIO=scenario, CHECK_DIR=state, APKSIM_TIMINGS="off")
    env.pop("APKSIM_JOBS", None)
    r = subprocess.run([sys.executable, os.path.join(HERE, "instrument.py"), "--suites", path, *([] if local else ["--apksim", FAKE]), *args],
                       env=env, cwd=d, capture_output=True, text=True, timeout=240)
    calls = open(os.path.join(state, "calls")).read().splitlines() if os.path.exists(os.path.join(state, "calls")) else []
    return r.returncode, r.stdout, r.stderr, calls


def main():
    with tempfile.TemporaryDirectory() as d:
        app, test = os.path.join(d, "app.apk"), os.path.join(d, "test.apk")
        for p in (app, test):
            open(p, "w").close()
        good = [f"# two suites of one test APK", f"passes: {app} {test} -e class p.C000,p.C001 --workers 2",
                f"fails: {app} {test} \\", "  -e class p.C002   # a line that goes on"]
        xml = os.path.join(d, "out", "all.xml")
        status, out, err, calls = run(d, good, "--xml", xml)
        check("a suite failed: exit 1", status, 1)
        check("no traceback", "Traceback" in err, False)
        check("the passing suite's line", bool(re.search(r"^ok\s+passes\s+6 tests in [\d.]+ s: 6 passed$", out, re.M)), True)
        check("the failing suite's line, and its test", bool(re.search(r"^FAILED fails\s+3 tests in [\d.]+ s: 1 failed, 2 passed\n\s+p\.C002#m1$", out, re.M)), True)
        check("the total", bool(re.search(r"^2 suites, 9 tests in [\d.]+ s: 1 failed, 8 passed; 1 suite failed$", out, re.M)), True)
        check("how to run it again", "add --only fails" in err, True)
        check("each line of output says its suite", bool(re.search(r"^\[passes\] ", err, re.M)) and bool(re.search(r"^\[fails\]\s+", err, re.M)), True)
        try:
            root = ET.parse(xml).getroot()
            suites = {s.get("name"): (int(s.get("tests")), int(s.get("failures"))) for s in root.iter("testsuite")}
            check("merged XML: a testsuite a suite", suites, {"passes": (6, 0), "fails": (3, 1)})
            check("merged XML: the totals", (root.get("tests"), root.get("failures")), ("9", "1"))
        except (OSError, ET.ParseError) as e:
            check(f"merged XML: {e}", False, True)
        check("each suite's own XML beside it", sorted(os.listdir(os.path.join(d, "out", "all"))), ["fails.xml", "passes.xml"])
        status, out, err, calls = run(d, good, "--only", "fails")
        check("--only: the failed suite alone", (status, "passes" in out, "FAILED fails" in out), (1, False, True))

        plain = os.path.join(d, "report")
        status, out, err, _ = run(d, [good[1] + " # note " + chr(92), *good[2:]], "--xml", plain)
        check("a comment cannot hide a suite", "FAILED fails" in out, True)
        check("extensionless report", (status, os.path.isfile(plain), "Traceback" in err), (1, True, False))
        status, out, err, calls = run(d, good, "--xml", d)
        check("directory as report", (status, "Traceback" in err, calls), (2, False, []))
        status, out, err, calls = run(d, good, "--xml", f"{d}/all.xml", "--only", "passes", "-j", "1", "--bundles", "bundles")
        check("one slot and a bundle index", ("at most 1 process" in err, os.path.isfile(f"{d}/bundles/index.html")), (True, True))
        status2, _, _, calls2 = run(d, [good[1] + " --xml duplicate.xml"], "--xml", "duplicate.xml")
        check("merged path conflicts with a suite", (status2, calls2), (2, []))
        check("passing subset", (status, os.path.isfile(f"{d}/all.xml")), (0, True))
        status, _, err, _ = run(d, [good[1] + " -- --no-such"], local=True)
        check("unknown launcher option", (status, "suites.txt:1:" in err, "after --" in err), (2, True, True))
        with open(os.path.join(d, "bad.xml"), "w") as f:
            f.write("<x")
        wrong = {
            "invalid timings": ([good[1] + " --timings bad.xml"], r"suites\.txt:1: .*--timings"),
            "an unknown option": ([f"a: {app} {test} --no-such-option"], r"suites\.txt:1: "),
            "the same name twice": ([f"a: {app} {test}", f"a: {app} {test} -e class p.C000"], r"suites\.txt:2: a suite named a again"),
            "one --xml for two": ([f"a: {app} {test} --xml {d}/x.xml", f"b: {app} {test} --xml {d}/x.xml"], r"suites\.txt:2: --xml .* is written by line 1"),
            "an unclosed quote": ([f"a: {app} {test} -e class 'p.C000"], r"suites\.txt:1: "),
            "no suite": (["# nothing"], r"no suite in it"),
            "an APK that is not there": ([f"a: {app} {d}/none.apk"], r"suites\.txt:1: the test APK: .*none\.apk is not there"),
        }
        for what, (lines, said) in wrong.items():
            status, out, err, calls = run(d, lines)
            check(f"{what}: a usage error that says where", (status, bool(re.search(said, err)), calls), (2, True, []))
        # A name of -e class beside --suites goes to every suite: it fails the run only if none of them matches it.
        other = os.path.join(d, "other-test.apk")
        open(other, "w").close()
        two = [f"p: {app} {test}", f"q: {app} {other}"]
        status, out, err, _ = run(d, two, "-e", "class", "p.C000,q.C000", "--xml", f"{d}/names.xml")
        check("-e class: each name in one suite passes", (status, "FAILED" in out, ET.parse(f"{d}/names.xml").getroot().get("failures")),
              (0, False, "0"))
        status, out, err, _ = run(d, two, "-e", "class", "p.C000,q.C000,p.Nope", "--xml", f"{d}/names.xml")
        root = ET.parse(f"{d}/names.xml").getroot()
        check("-e class: a name in no suite fails the run and is named",
              (status, re.findall(r"^FAILED .*", out, re.M), root.get("failures"), [c.get("name") for c in root.iter("testcase") if list(c.findall("failure"))]),
              (1, ["FAILED -e class p.Nope matches no test in any suite"], "1", ["p.Nope"]))
        # A suite's only name, matched by no suite: the suite fails, and the merged totals count the name once.
        for what, lines, args, tests in (
                ("one suite", [two[0] + " -e class p.Nope", two[1] + " -e class q.C000"], [], "4"),
                ("every suite", two, ["-e", "class", "p.Nope"], "1")):
            status, out, err, _ = run(d, lines, *args, "--xml", f"{d}/only.xml")
            root = ET.parse(f"{d}/only.xml").getroot()
            check(f"-e class: the only name of {what}, in no suite, once",
                  (status, root.get("tests"), root.get("failures"), sum(int(s.get("failures")) for s in root),
                   len(root.findall(".//failure")), bool(re.search(r"^FAILED p ", out, re.M))),
                  (1, tests, "1", 1, 1, True))
        # A name instrument.py made itself (--isolate's, one a test) is no other suite's: unmatched, it fails its own.
        status, out, err, _ = run(d, [two[0] + " -e class p.C000 --isolate -j 2"], "--xml", f"{d}/renamed.xml",
                                  scenario="renamed")
        root = ET.parse(f"{d}/renamed.xml").getroot()
        check("a generated name that matches no test fails", (status, root.get("tests"), root.get("failures")), (1, "3", "1"))
        status, out, err, calls = run(d, good, "--only", "other")
        check("--only a suite that is not there", (status, "--only other" in err, calls), (2, True, []))
        import instrument, suites
        from unittest.mock import patch
        with patch.object(suites.suitetimes, "suite") as record:
            record.return_value.read.return_value = {("p.C000", "m0"): {"shared": [1.5, None, None]}}
            suite = suites.Suite(instrument, 1, [app, test], [], [], (None, None))
            suite.size(suites.capacity.machine(sysctl={"hw.ncpu": 4, "hw.memsize": 16 << 30}), 5)
            check("partial times order but never shrink a suite", (suite.seconds, suite.a.workers), (1.5, 5))
    if problems:
        print(f"{len(problems)} failed: " + ", ".join(problems))
        sys.exit(1)
    print("suites-check: ok")


if __name__ == "__main__":
    main()
