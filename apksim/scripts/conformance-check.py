#!/usr/bin/env python3
"""Checks scripts/conformance.py without a device: its reading of `am instrument -r` output (a crash included) and
its table, JSON and optional CI gate from made-up JUnit XML. CI runs it from scripts/ci-smoke.sh."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("conformance", os.path.join(HERE, "conformance.py"))
conformance = importlib.util.module_from_spec(spec)
spec.loader.exec_module(conformance)


def status(cls, test, code, stack=None):
    lines = [f"INSTRUMENTATION_STATUS: class={cls}", f"INSTRUMENTATION_STATUS: test={test}"]
    if stack:
        lines.append(f"INSTRUMENTATION_STATUS: stack={stack}")
    return "\n".join(lines + [f"INSTRUMENTATION_STATUS_CODE: {code}"])


raw = "\n".join([
    status("a.B", "ok", 1),
    status("a.B", "ok", 0),
    status("a.B", "bad", 1),
    status("a.B", "bad", -2, "java.lang.AssertionError: no\n\tat a.B.bad(B.kt:3)"),
    status("a.B", "skip", -4),
    status("a.B", "cut", 1),
    "INSTRUMENTATION_RESULT: shortMsg=Process crashed.",
    "INSTRUMENTATION_CODE: 0",
])
results, finished = conformance.parse_raw(raw)
assert results[("a.B", "ok")] == ("passed", ""), results
assert results[("a.B", "bad")][0] == "failed" and "at a.B.bad" in results[("a.B", "bad")][1], results
assert results[("a.B", "skip")][0] == "skipped", results
assert results[("a.B", "cut")] == ("failed", conformance.CRASHED), "the test a crash cut short keeps a failure"
assert not finished, "a crashed run must not count as finished"
assert conformance.parse_raw("INSTRUMENTATION_CODE: -1\n")[1], "a complete run counts as finished"
partial = "INSTRUMENTATION_STATUS: numtests=2\n" + status("a.B", "one", 0) + "\nINSTRUMENTATION_CODE: -1\n"
assert not conformance.parse_raw(partial)[1], "the final code cannot hide missing results"
# Two tests of one name (Parameterized): the worse result stays, whatever the order, and the name is reported.
for start in ("", status("a.B", "one", 1) + "\n"):
    for codes in ((-2, 0), (0, -2)):
        twice = "INSTRUMENTATION_STATUS: numtests=2\n" + "\n".join(start + status("a.B", "one", c) for c in codes)
        repeated = set()
        results, finished = conformance.parse_raw(twice + "\nINSTRUMENTATION_CODE: -1\n", repeated)
        assert finished and results["a.B", "one"][0] == "failed" and repeated == {("a.B", "one")}, results
        with tempfile.TemporaryDirectory() as d:
            saved, again = os.path.join(d, "emulator.xml"), set()
            conformance.write_xml(saved, results, repeated)
            assert conformance.read_xml(saved, None, again)["a.B", "one"][0] == "failed" and again == repeated
# A class whose @BeforeClass fails or assumes reports itself once for all its tests: that is no crash.
for code, kind in ((-2, "failed"), (-4, "skipped")):
    whole = "INSTRUMENTATION_STATUS: numtests=3\n" + status("a.B", "null", code) + "\nINSTRUMENTATION_CODE: -1\n"
    results, finished = conformance.parse_raw(whole)
    assert finished and [v[0] for v in results.values()] == [kind], results
# A passing method named null cannot excuse other missing results.
short = "INSTRUMENTATION_STATUS: numtests=3\n" + status("a.B", "null", 0) + "\nINSTRUMENTATION_CODE: -1\n"
assert not conformance.parse_raw(short)[1]
# @BeforeClass and @AfterClass both report the class, with or without a start: the worse result stays.
for start in ("", status("a.B", "null", 1) + "\n"):
    twice = start + status("a.B", "null", -2, "first") + "\n" + start + status("a.B", "null", -4)
    results, finished = conformance.parse_raw(twice + "\nINSTRUMENTATION_CODE: -1\n")
    assert finished and results == {("a.B", "null"): ("failed", "first")}, results
# A test's own output that mentions a crash is not the run's crash field.
quoted = status("a.B", "says", -2, "java.lang.AssertionError: Process crashed. (a message)") + "\nINSTRUMENTATION_CODE: -1\n"
assert conformance.parse_raw(quoted)[1], "a finished run whose test output says Process crashed is still finished"
assert conformance.retry_selector([("class", "p.First#crashes,p.Later#safe")], "p.Later") == "p.Later#safe"
assert conformance.retry_selector([("class", "p.First,p.Later")], "p.Later") == "p.Later"
assert conformance.retry_selector([("package", "p")], "p.Later") == "p.Later"
between = {("a.B", "ok"): ("passed", "")}
conformance.note_run_crash(between, False, None)
assert between[(conformance.RUN, "incomplete")][0] == "failed", "a crash with no test in flight keeps a run-level failure"
inflight = {("a.B", "cut"): ("failed", conformance.CRASHED)}
conformance.note_run_crash(inflight, False, None)
assert (conformance.RUN, "incomplete") not in inflight, "a crash a test carries needs no run-level entry"
# Run-level entries of either side (instrument.py's per-process and listing ones, this script's) fold into one row.
folded = conformance.fold_runs({("(run)", "incomplete (process 2)"): ("failed", "x"), ("(listing)", "incomplete"): ("failed", "y"),
                                ("a.B", "ok"): ("passed", "")})
assert set(folded) == {("a.B", "ok"), (conformance.RUN, "run")} and folded[(conformance.RUN, "run")][0] == "failed", folded
assert conformance.cause("java.lang.AssertionError: expected:<3> but was:<1>\n\tat x") == \
    "java.lang.AssertionError: expected:<N> but was:<N>"
assert conformance.cause("java.lang.RuntimeException: wrap\nCaused by: java.io.IOException: 'x' gone") == \
    "java.io.IOException: … gone"

with tempfile.TemporaryDirectory() as d:
    here = {("a.B", "both"): ("passed", ""), ("a.B", "here"): ("failed", "java.lang.IllegalStateException: x"),
            ("a.B", "neither"): ("failed", "java.lang.Error: e"), ("a.B", "emu"): ("passed", ""),
            ("a.B", "skipped"): ("skipped", ""), ("a.B", "onlyhere"): ("passed", "")}
    emu = {("a.B", "both"): ("passed", ""), ("a.B", "here"): ("passed", ""), ("a.B", "neither"): ("failed", "e"),
           ("a.B", "emu"): ("failed", "java.lang.Error: e"), ("a.B", "skipped"): ("passed", "")}
    local, device = Path(d, "here.xml"), Path(d, "emu.xml")
    comparison = ["--here-xml", local, "--emulator-xml", device]
    table = Path(d, "table.json")

    def run(code, *args):
        result = subprocess.run([sys.executable, spec.origin, "--out", d, *args], capture_output=True, text=True)
        assert result.returncode == code, result
        return result

    def gate(code):
        table.unlink()
        run(code, "--gate", *comparison)
        result = json.loads(table.read_text())
        assert result["paired"] and result["verdict"] == ["passed", "failed", "inconclusive"][code], result
        return result

    conformance.write_xml(local, here)
    conformance.write_xml(device, emu)
    out = run(0, "x-androidTest.apk", *comparison).stdout
    assert "| 1 | 1 | 1 | 1 | 1 | 1 |" in out, out
    assert "- 1: `java.lang.IllegalStateException: x`" in out, out
    assert os.path.exists(os.path.join(d, "table.md"))
    report = gate(2)
    assert report["schema"] == 1 and report["counts"] == dict(passed_both=1, failed_apksim=1,
        failed_both=1, failed_emulator=1, skipped=1, missing=1), report
    assert report["reasons"] == ["missing tests", "skipped tests"]
    assert report["cases"][-1]["emulator"] is None
    assert "java.lang" not in table.read_text() and d not in table.read_text()
    run(0, "x.apk", "--here-xml", local)
    unpaired = json.loads(table.read_text())
    assert not unpaired["paired"] and unpaired["verdict"] == "inconclusive"
    assert unpaired["counts"] == dict(passed=3, failed=2, skipped=1)
    assert "--gate needs" in run(2, "x.apk", "--gate", "--here-xml", local).stderr
    assert "test APK" in run(2, "--here-xml", local).stderr
    for opts in (["-e", "log", "TrUe"], ["--", "--headless", "-e", "log", "true"],
                 ["--", "--jvm", "-Dapksim.instrument.log=TRUE"]):
        assert "test listing" in run(2, "x.apk", "--gate", "--emulator-xml", device, *opts).stderr
    cut, finished = conformance.parse_raw(status("a.B", "one", 1) +
        "\nINSTRUMENTATION_RESULT: shortMsg=Process crashed.\nINSTRUMENTATION_CODE: 0\n")
    conformance.note_run_crash(cut, finished, None)
    conformance.write_xml(device, cut)
    conformance.write_xml(local, {("a.B", "one"): ("passed", "")})
    crashed = gate(2)
    assert crashed["reasons"] == ["incomplete instrumentation run"] and crashed["counts"]["failed_emulator"] == 1

    for left, right, category in (("passed", "passed", "passed_both"), ("passed", "failed", "failed_emulator"),
                                  ("failed", "passed", "failed_apksim"), ("failed", "failed", "failed_both")):
        conformance.write_xml(local, {("a.B", "one"): (left, "")})
        conformance.write_xml(device, {("a.B", "one"): (right, "")})
        case = gate(0 if category == "passed_both" else 1)["cases"][0]
        assert case == dict(classname="a.B", name="one", apksim=left, emulator=right, result=category, retried=False)

    conformance.write_xml(local, {})
    conformance.write_xml(device, {})
    assert gate(2)["reasons"] == ["no tests"]
    one = '<testcase classname="a.B" name="one"/>'
    device.write_text(f'<testsuite>{one}</testsuite>')
    assert gate(2)["reasons"] == ["missing tests"]
    local.write_text(f'<testsuites tests="1"><testsuite>{one}</testsuite></testsuites>')
    gate(0)
    local.write_text('<testsuite><testcase classname="a.B" name="one"><skipped/></testcase></testsuite>')
    assert gate(2)["reasons"] == ["skipped tests"]
    for attr in ('status="notrun"', 'status="ignored"', 'status="run" result="suppressed"'):
        local.write_text(f'<testsuite skipped="1"><testcase classname="a.B" name="one" {attr}/></testsuite>')
        assert gate(2)["reasons"] == ["skipped tests"]
    local.write_text('<testsuite><testcase classname="a.B" name="one"><flakyFailure/></testcase></testsuite>')
    assert gate(2)["reasons"] == ["retried tests"]
    local.write_text('<testsuite failures="1"><testcase classname="a.B" name="one" status="failed"/></testsuite>')
    assert gate(1)["counts"]["failed_apksim"] == 1
    local.write_text('<testsuite><testcase classname="a.B" name="one"><properties>'
                     '<property name="apksim.retried" value="1"/></properties></testcase></testsuite>')
    retried = gate(2)
    assert retried["reasons"] == ["retried tests"] and retried["cases"][0]["retried"]
    local.write_text(f'<testsuite>{one}<testcase classname="(listing)" name="incomplete">'
                     '<error>private details</error></testcase></testsuite>')
    assert "incomplete instrumentation run" in gate(2)["reasons"]
    assert "private details" not in table.read_text()
    assert "separate" in run(2, "--here-xml", local, "--emulator-xml", local).stderr
    assert "overlaps output" in run(2, "--here-xml", table, "--emulator-xml", local).stderr

    # What instrument.py writes: a class-level result per isolated process, and a status that names no test.
    skip, fail = ('<testcase classname="a.C" name="null"><%s/></testcase>' % k for k in ("skipped", "failure"))
    for klass, code in ((skip * 2, 2), (skip + fail, 1), (fail + skip, 1)):
        for path in (local, device):
            path.write_text(f'<testsuite>{one}{klass}<testcase classname="" name=""/></testsuite>')
        assert len(gate(code)["cases"]) == 2

    # A repeated name cannot be paired with certainty: the table keeps the worse result, and the gate does not pass.
    for path in (local, device):
        path.write_text(f'<testsuite>{one}</testsuite>')
    failed = '<testcase classname="a.B" name="one"><failure/></testcase>'
    for twice, outcome in ((one + one, "passed_both"), (failed + one, "failed_apksim"), (one + failed, "failed_apksim")):
        local.write_text(f"<testsuite>{twice}</testsuite>")
        result = gate(2)
        assert result["reasons"] == ["repeated test names"] and [c["result"] for c in result["cases"]] == [outcome], result
        run(0, *comparison)

    table.unlink()
    for element in ("<failure/>", "<error/>", "<skipped/>", "<flakyFailure/>", "<rerunError/>",
                    '<properties><property name="apksim.retried"/></properties>'):
        local.write_text(f'<testsuite>{one}<testcase classname="" name="">{element}</testcase></testsuite>')
        assert "classname" in run(2, "--gate", *comparison).stderr
        assert not table.exists()
    for xml, message in [
            (f'<testsuite tests="2">{one}</testsuite>', "tests=2"),
            (f'<testsuites><testsuite errors="1">{one}</testsuite></testsuites>', "errors=1"),
            (f'<testsuite>{one}<error/></testsuite>', "outside a testcase"),
            ('<testsuite><testcase name="x"/></testsuite>', "classname"),
            ('<testsuite><testcase classname="a.B" name="one" status="unknown"/></testsuite>', "unrecognized"),
            ('<other/>', "expected a JUnit"), ('<testsuite>', "no element found")]:
        local.write_text(xml)
        assert message in run(2, "--gate", *comparison).stderr, xml
        assert not table.exists()
print("conformance-check: ok")
