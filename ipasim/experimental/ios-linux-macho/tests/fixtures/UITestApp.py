"""fixtures/UITestAppUITests.zip, UI tests that Xcode built (ios_app/UITests), against fixtures/UITestApp.ipa. Every test has to end here as it did
on Apple's simulator, where `ios_app/UITests/build.py --record` wrote UITestApp.json: those that fail there fail here."""
import concurrent.futures
import fcntl
import json
import os
import pathlib
import socket
import struct
import subprocess
import tempfile
import threading
import time
import xml.etree.ElementTree as ET

from apptest import RUNNER, SLOW, App

HERE = pathlib.Path(__file__).resolve().parent
APPLE = json.loads((HERE / "UITestApp.json").read_text())
# What the failures have to say, one for each part, so that a test does not fail here for a reason of its own.
SAYS = {
    "AccessibilityAuditTests/testNoHandler": "Accessibility audit: Missing accessibility description",
    "AccessibilityAuditTests/testReportCanvas": "Accessibility audit: Missing accessibility description",
    "FailingTests/testHittableInPredicate": "hittable",
    "FailingTests/testIndexTooLarge": "No matches found for Element at index 2",
    "FailingTests/testLabelOfNothing": "No matches found for Elements matching predicate '\"nothing\" IN identifiers'",
    "FailingTests/testMissingFromAlert": "\"Perhaps\"",
    "FailingTests/testQueryOfAnEndedApp": "is not running",
    "FailingTests/testTapOnNothing": "Failed to tap \"No Such Button\" Button: No matches found",
    "FailingTests/testTwoMatches": "Multiple matching elements found",
    "FailingTests/testTypingWithoutFocus": "Neither element nor any descendant has keyboard focus",
    "FailingTests/testWaitForStateTimesOut": "XCTAssertTrue",
    "FailingTests/testWaitTimesOut": "XCTAssertTrue",
    "FailingTests/testWrongLabel": "Ready",
    "FailingTests/testAllInAnEndedApp": "Failed to resolve query: Application",
    "FailingTests/testBoundInAnEndedApp": "Failed to resolve query: Application",
    "FailingTests/testCountInAnEndedApp": "Failed to get matching snapshots: Application",
    "FailingTests/testCountInsideInAnEndedApp": "Failed to get matching snapshots: Application",
    "ObservedTests/testStart": "Failed to get ",
    "StoppingTests/testAsync": "Failed to get label of \"nothing\"",
    "StoppingTests/testDetachedTask": "Elsewhere",
    "StoppingTests/testMainActorTask": "In a task",
    "StoppingTests/testMainQueue": "In a block",
    "StoppingTests/testQueryInTask": "Failed to get label of \"nothing\"",
    "StoppingTests/testQueryThoughItContinues": "A failure|Another|Failed to get label of \"nothing\"",
    "StoppingTests/testRunLoop": "In a run loop",
    "StoppingTests/testTeardownBlocks": "The second block|The first block",
    "StoppingTests/testTimer": "In a timer",
    "BrokenSetUpTests/test": "In setUp|In tearDown",
    "ObjCTests/testFails": "is false) failed - It is there",
}
# Unsupported checks and a crash that no assertion saw must fail on Linux.
STRICTER = {
    "AccessibilityAuditTests/testAll": "XCUIApplication.performAccessibilityAudit for all",
    "AccessibilityAuditTests/testMixedUnsupported": "XCUIApplication.performAccessibilityAudit for contrast",
    "UnsupportedTests/testAppCrashes": "ended by itself with status",
}
CRASHES = "CrashingTests/testCrash"  # it ends the run, so it gets one of its own; and Xcode's too, so it is not in the JSON
HANGS = "CrashingTests/testHang"
OBSERVED = "CrashingTests/testObservedEnd"
RESETS = "PassingTests/testResetBeforeLaunch"
PARTS = 4  # at the same time, each with its share of the tests
SECONDS = 300
GAPS = ['+[UIImage systemImageNamed:]: no drawing for "swift"']  # of the app's tab


def failures(case):
    return [e.get("message") for e in case if e.tag in ("failure", "error")]


def alone(app, tests, name, seconds, *options, at="data slot", during=None, ended=None):
    """A run as a user starts it, without a control port: (status, seconds, log, {test: failures} of its report)."""
    with tempfile.TemporaryDirectory() as folder:
        start, report = time.time(), pathlib.Path(folder) / "report.xml"
        p = subprocess.Popen([RUNNER, "--headless", "--state", folder, "--junit", report, "--xcuitest", tests, *options, app.ipa],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        try:
            log = []
            for line in p.stdout:
                log.append(line)
                if during and f"app under test: {at}" in line:
                    during(p.pid, line.split(f" {at} ")[1].split(" pid ")[0].strip(), report)
                    during = None
            status = p.wait(seconds * SLOW)
            if ended:
                ended()
        finally:
            p.kill()
        app.expect(not during and report.exists(), f"{name}: " + "".join(log))
        cases = {f"{c.get('classname').split('.')[-1]}/{c.get('name')}": failures(c) for c in ET.parse(report).getroot().findall("testcase")}
        return status, time.time() - start, "".join(log), cases


def listening(pid):
    """The ports that the runner's processes from this one on listen at."""
    parents = {}
    for status in pathlib.Path("/proc").glob("[0-9]*/stat"):
        try:
            parents[int(status.parent.name)] = int(status.read_text().rsplit(")", 1)[1].split()[1])
        except OSError:
            pass  # it has ended
    ours = {pid}
    while more := {p for p, parent in parents.items() if parent in ours} - ours:
        ours |= more
    sockets = {os.readlink(f) for p in ours for f in pathlib.Path(f"/proc/{p}/fd").iterdir() if f.is_symlink()}
    tables = [line.split() for t in ("tcp", "tcp6", "udp") for line in pathlib.Path(f"/proc/net/{t}").read_text().splitlines()[1:]]
    return len(ours), [t[1] for t in tables if t[3] in ("0A", "07") and f"socket:[{t[9]}]" in sockets]


def check_runs(app, tests):
    """Each of these is a run of its own, all at the same time."""
    over, ports, waiting = [], [], []

    def meanwhile(pid, data, report):
        ports.append(listening(pid))

        def wait():  # as another run of the same app would, but patiently: it gets the folder as soon as nobody holds it
            with open(data + ".lock") as f:
                fcntl.flock(f, fcntl.LOCK_EX)
                over.append(report.read_text().endswith("</testsuite>\n"))  # the last thing that a run does
        waiting.append(threading.Thread(target=wait, daemon=True))
        waiting[0].start()

    said = []

    def knock(pid, port, report):  # at the port that --control auto asks for, with and without its token
        for first in "ping", "auth not-the-token-of-this-test", f"auth {token.read_text()}":
            with socket.create_connection(("127.0.0.1", int(port)), timeout=60 * SLOW) as s:
                s.sendall(first.encode() + b"\nclock\n")
                with s.makefile() as replies:
                    said.append(replies.readline().strip())
                    if said[-1] == "ok":
                        said.append(replies.readline().strip())

    token = pathlib.Path(app.tmp.name) / "token"
    token.write_text("a-secret-of-this-test")
    with concurrent.futures.ThreadPoolExecutor() as pool:
        relaunch = pool.submit(alone, app, tests, "relaunch", 60, "--only", "PassingTests/testRelaunchWithArguments", during=meanwhile, ended=lambda: [t.join(5) for t in waiting])
        crash = pool.submit(alone, app, tests, "crash", 60, "--only", f"BrokenSetUpTests,{CRASHES}")
        late = pool.submit(alone, app, tests, "timeout", 60, "--timeout", str(12 * SLOW), "--only", f"BrokenSetUpTests,{HANGS}",
                           "--clock", "freeze 2026-01-01T09:40:00Z", "--clock", "advance 1m",
                           "--control", "auto", "--control-token-file", token, at="control port", during=knock)
        granted = pool.submit(alone, app, tests, "granted", 60, "--permissions", "grant camera", "--only", RESETS)
        observed = pool.submit(alone, app, tests, "observed", 60, "--only", f"{OBSERVED},PassingTests/testActivities")
        nothing = pool.submit(alone, app, tests, "nothing", 60, "--skip", ",".join({name.split("/")[0] for name in [*APPLE, CRASHES, "LinuxOnlyTests"]}))

    status, _, log, cases = relaunch.result()
    app.expect(status == 0 and cases == {"PassingTests/testRelaunchWithArguments": []}, f"another run of the app got its data between two launches: {cases}\n{log}")
    app.expect(ports and ports[0][0] == 2 and not ports[0][1], f"whoever is on this machine can reach the app under test: {ports}")
    app.expect(over == [True], f"the folder was somebody else's before the run was over: {over}")

    status, seconds, log, cases = crash.result()
    app.expect(status == 134 and seconds < 40 * SLOW and list(cases) == ["BrokenSetUpTests/test", CRASHES] and "The tests crash" in cases[CRASHES][0], f"after a crash: {status}, {seconds} s, {cases}\n{log}")
    status, seconds, log, cases = late.result()
    app.expect(status == 124 and seconds < 30 * SLOW and list(cases) == ["BrokenSetUpTests/test", HANGS] and "The run ended in this test: --timeout" in cases[HANGS][0], f"--timeout: {status}, {seconds} s, {cases}\n{log}")
    app.expect(len(said) == 4 and all(s.startswith("error:") for s in said[:2]) and said[2] == "ok", f"the port of an app under test asks for its token: {said}")
    app.expect(said[3] == "2026-01-01T09:41:00Z (frozen)", f"app clock while the test timeout runs: {said}")
    status, _, log, cases = granted.result()
    app.expect(status == 0 and cases == {RESETS: []}, f"--permissions undid a reset: {cases}\n{log}")
    status, _, log, cases = observed.result()
    app.expect(status == 1 and list(cases) == [OBSERVED, "PassingTests/testActivities"] and [len(c) for c in cases.values()] == [1, 0] and "nothing" in cases[OBSERVED][0], f"an observer that fails: {status}, {cases}\n{log}")
    app.expect(" testObservedEnd]' failed" in log and " testObservedEnd]' passed" not in log, log)
    status, _, log, cases = nothing.result()
    app.expect(status == 1 and not cases and "no tests selected" in log, f"all tests skipped: {status}, {cases}\n{log}")


def check(app):
    app.expect(set(SAYS) == {k for k, v in APPLE.items() if v == "Failed"} and all(APPLE[k] == "Passed" for k in STRICTER), sorted(APPLE.items()))
    tests = app.ipa.parent / "UITestAppUITests.zip"

    def run(name, status, *options, target=app.ipa, bundle=tests):
        folder = pathlib.Path(app.tmp.name) / name
        folder.mkdir()
        test = App(target, args=["--headless", "--xcuitest", bundle, "--junit", folder / "report.xml", "--attachments", folder / "attached", *options], exits=True)
        try:
            test.wait_exit(status, SECONDS)
            return folder, "\n".join(test.log)
        finally:
            test.close()

    with concurrent.futures.ThreadPoolExecutor() as pool:
        parts = list(pool.map(lambda i: run(f"part{i}", 1, "--only", ",".join(sorted(APPLE)[i::PARTS])), range(PARTS)))
    ended, said = {}, {}
    for folder, log in parts:
        for case in ET.parse(folder / "report.xml").getroot().findall("testcase"):
            name = f"{case.get('classname').split('.')[-1]}/{case.get('name')}"
            wrong = failures(case)
            app.expect(name not in ended, name)
            ended[name] = "Failed" if wrong else "Skipped" if case.find("skipped") is not None else "Passed"
            said[name] = wrong
    logs = "\n".join(log for _, log in parts)
    expected = {**APPLE, **{name: "Failed" for name in STRICTER}}
    app.expect(ended == expected, "\n".join(f"{n}: {ended.get(n)} here, {expected.get(n)} there {said.get(n, [])}" for n in sorted({*ended, *expected}) if ended.get(n) != expected.get(n)) + logs[-6000:])
    for name, words in {**SAYS, **STRICTER}.items():
        parts_of = words.split("|")
        app.expect(len(said[name]) == len(parts_of) and all(a in b for a, b in zip(parts_of, said[name])), f"{name} says: {said[name]}")

    def attached(name):
        found = [f for folder, _ in parts if (f := folder / "attached" / name).exists()]
        app.expect(len(found) == 1, f"attached {len(found)} times: {name}")
        return found[0].read_bytes()

    home = attached("UITestAppUITests.PassingTests.testScreenshot/1 home.png")
    app.expect(struct.unpack(">II", home[16:24]) == struct.unpack(">II", app.screenshot()[16:24]), "the attached screenshot has another size than the screen")
    attached("UITestAppUITests.FailingTests.testWrongLabel/failure.png")

    # The status is 0 only when tests ran and all passed.
    run("passes", 0, "--only", "PassingTests/testTabs")
    app.expect("holds no test bundle" in run("no-tests", 2, bundle=app.ipa)[1], "an app instead of tests was taken")
    app.expect("no tests selected" in run("no-match", 1, "--only", "NoSuchTests")[1], "no test, and no word about it")
    folder, log = run("skipped", 1, "--only", "SkippedTests/testSkipped")
    skipped = ET.parse(folder / "report.xml").getroot()
    app.expect("all selected tests were skipped" in log and skipped.get("tests") == skipped.get("skipped") == "1"
               and skipped.find("testcase/skipped") is not None, log)
    # Explicitly check both unsupported calls and successful assertions on this virtual device.
    def virtual(name, expected, *options):
        selection = ",".join(f"LinuxOnlyTests/{method}" for method in expected)
        folder, log = run(name, int(any(expected.values())), "--only", selection, *options)
        cases = ET.parse(folder / "report.xml").getroot().findall("testcase")
        app.expect(len(cases) == len(expected) and {c.get("name") for c in cases} == set(expected), log)
        for case in cases:
            reason = expected[case.get("name")]
            errors = failures(case)
            ok = not errors if reason is None else len(errors) == 1 and reason in errors[0]
            app.expect(case.find("skipped") is None and ok, f"{case.get('name')}: {errors}\n{log}")

    virtual("device", {
        "testVirtualButtons": None,
        "testAuditClipping": None,
        "testRelaunchInPredicate": None,
        "testPressAction": "XCUIDevice.press of button 4 is not implemented",
        "testPressCamera": "XCUIDevice.press of button 5 is not implemented",
        "testDisabledReturn": "the Return key is disabled",
        "testLostFocus": "nothing has the keyboard focus at character 1",
        "testLogicalKeyScreenshot": "Screenshots of the software keyboard is not implemented",
    })
    virtual("restore", {"testRestoreLocation": None}, "--permissions", "grant location", "--location", "3,4")
    virtual("motion", {"testLocationDetails": None}, "--permissions", "grant location")
    virtual("clear", {"testClearLocation": None}, "--permissions", "grant location")
    check_runs(app, tests)
