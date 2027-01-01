#!/usr/bin/env python3
"""Checks that the report of a run that ends while its tests go on is whole (runtime/results.c), with a C compiler, on Linux.

    tests/results.py [TIMES]
"""
import os
import pathlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

HERE = pathlib.Path(__file__).resolve().parent


def check_totals(root):
    errors = sum(c.find("error") is not None for c in root)
    failures = sum(c.find("failure") is not None and c.find("error") is None for c in root)
    skipped = sum(c.find("skipped") is not None for c in root)
    assert all(len(c) == 1 for c in root if c.find("skipped") is not None)
    assert [int(root.get(k)) for k in ("tests", "errors", "failures", "skipped")] == [len(root), errors, failures, skipped], root.attrib


with tempfile.TemporaryDirectory() as folder:
    report = pathlib.Path(folder) / "report.xml"
    tool = HERE / "results_race"  # built with the host for the test image, which has no compiler
    if not tool.exists():
        tool = pathlib.Path(folder) / "race"
        subprocess.run([os.environ.get("CC") or "cc", "-g", "-O1", "-D_GNU_SOURCE", "-pthread", "-I", HERE.parent / "runtime", "-o", tool,
                        HERE / "results_race.c", HERE.parent / "runtime/results.c"], check=True)
    old = '<testsuite name="old" tests="1" errors="0"><testcase name="pass"/></testsuite>'
    # In the test image also check that both entry paths replace a previous success even when loading the bundle fails.
    if sys.platform == "linux":
        from apptest import RUNNER
        if RUNNER.exists():
            for options in (["--xctest"], ["--xcuitest", folder]):
                report.write_text(old)
                run = subprocess.run([RUNNER, "--headless", "--state", folder, "--junit", report, *options, folder],
                                     capture_output=True, timeout=60)
                assert run.returncode == 2, run.stderr
                root = ET.parse(report).getroot()
                check_totals(root)
                assert root.get("name") == "All tests" and len(root) == 1 and root[0].get("name") == "the run" and root[0].find("error") is not None, root.attrib

    report.write_text(old)
    subprocess.run([tool, report, "early"], check=True, timeout=60)
    root = ET.parse(report).getroot()
    check_totals(root)
    assert len(root) == 1 and "before discovery" in root[0].find("error").get("message"), root.attrib
    subprocess.run([tool, report, "late"], check=True, timeout=60)
    root = ET.parse(report).getroot()
    check_totals(root)
    assert [(c.get("name"), [i.tag for i in c]) for c in root] == [
        ("skip", ["skipped"]), ("fail", ["failure"]), ("mixed", ["failure", "error"]),
        ("active", ["error"]), ("fixture", ["failure"])], ET.tostring(root)
    assert root[1].get("time") == "1.234568", root[1].attrib
    seen = 0
    for i in range(int(sys.argv[1]) if len(sys.argv) > 1 else 300):
        subprocess.run([tool, report, str(i * 37 % 4000)], check=True, timeout=60)
        root = ET.parse(report).getroot()
        names = [c.get("name") for c in root]
        cases = [n for n in names if n not in ("class fixtures", "the run")]
        ended = [c for c in root if c.find("error") is not None]
        assert len(set(names)) == len(names) == int(root.get("tests")), f"a test is there twice: {len(names)}, {root.attrib}"
        assert cases == [str(n) for n in range(len(cases))], f"a test is not there: {cases[-3:]} of {len(cases)}"
        assert len(ended) == int(root.get("errors")) == 1 and (not cases or root.find("testcase[@name='class fixtures']/failure") is not None), root.attrib
        check_totals(root)
        seen += len(cases)
print(f"results check: ok, {seen} tests in the reports")
