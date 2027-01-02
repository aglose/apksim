"""Both entry paths, including a deliberately failing suite. Check statuses and the parsed report."""
import pathlib
import time
import xml.etree.ElementTree as ET

from apptest import SLOW, App

ARGS = ["--headless"]
EXITS = 0
OTHERS = "EndingTests,EndingClassTests,ObservedTests"  # each has a run of its own


def check(app):
    app.expect("observed 6 starts, 6 finishes, 2 skips" in app.log, app.tail(50))

    def run(status, *filters, env=None):
        report = pathlib.Path(app.tmp.name) / "report & results.xml"
        report.unlink(missing_ok=True)
        test = App(app.ipa, args=["--headless", "--xctest", "--junit", report, *filters], exits=True, env=env)
        try:
            test.wait_exit(status, 60)
            app.expect(not test.gaps() and report.exists(), test.tail(60))
            root = ET.parse(report).getroot()
            cases = {(c.get("classname").split(".")[-1], c.get("name")): c for c in root.findall("testcase")}
            app.expect(root.tag == "testsuite" and int(root.get("tests")) == len(cases), root.attrib)
            app.expect(all(float(c.get("time")) >= 0 for c in cases.values()), root.attrib)
            return root, cases, "\n".join(test.log)
        finally:
            test.close()

    root, cases, log = run(1, "--skip", OTHERS)
    app.expect([int(root.get(k)) for k in ("tests", "failures", "errors", "skipped")] == [17, 9, 2, 2], log)
    app.expect("cleanup after stop" in log and "should never execute" not in log, log)
    app.expect("Executed 17 tests" in log and "2 unexpected" in log, log)
    app.expect(cases["SwiftFailureTests", "testAsyncThrows"].find("error") is not None, log)
    app.expect(cases["ObjCTests", "testSkip"].find("skipped").get("message") == "skipped <&>", log)
    app.expect(cases["SwiftTests", "testSkip"].find("skipped") is not None, log)
    app.expect(cases["FailureTests", "testException"].find("error") is not None, log)
    app.expect("timed out" in cases["FailureTests", "testTimeout"].find("failure").text, log)
    worker = cases["FailureTests", "testWorkerBeforeWait"].findall("failure")
    app.expect(len(worker) == 1 and "worker failed" in worker[0].get("message"), log)
    failures = cases["FailureTests", "testContinue"].findall("failure")
    app.expect(len(failures) == 2 and "second 2" in failures[1].text, log)
    app.expect("café 🧪 <&> \"quoted\" 'word'\n�" in failures[0].get("message"), failures[0].attrib)
    app.expect("main.m:" in failures[0].text and "SwiftTests.swift:" in cases["SwiftFailureTests", "testFailure"].find("failure").text, log)
    app.expect(any("outside tolerance" in f.get("message") for f in cases["SwiftFailureTests", "testFailure"].findall("failure")), log)
    app.expect(len(cases["SwiftFailureTests", "testUnwrap"].findall("failure")) == 1, log)

    said = {name: [f.get("message") for f in cases[name]] for name in cases if name[0] in ("StoppingTests", "BrokenSetUpTests")}
    app.expect(said == {("StoppingTests", "testTask"): ["in a task"], ("StoppingTests", "testTeardown"): ["in an async block", "in a block"],
                        ("BrokenSetUpTests", "test"): ["in setUp", "in tearDown", "to its end"]}, said)

    _, cases, log = run(1, "--skip", f"{OTHERS},BrokenSetUpTests,FailureTests,ObjCTests,StoppingTests,SwiftFailureTests,SwiftTests")
    app.expect(not cases and "no tests selected" in log, log)
    _, cases, log = run(0, "--only", "SwiftTests", "--skip", "SwiftTests/testSkip")
    app.expect(set(cases) == {("SwiftTests", "testAssertions"), ("SwiftTests", "testAsync")}, log)
    _, cases, log = run(0, "--only", "ObjCTests/testWait")
    app.expect(set(cases) == {("ObjCTests", "testWait")}, log)

    _, cases, log = run(1, "--only", "ObservedTests")
    said = {name: [f.get("message") for f in case] for (_, name), case in cases.items()}
    app.expect(said == {"testFinish": ["at the end"], "testRaise": ["NSGenericException in an observer: raised"], "testStart": ["at the start"], "testThen": []} and "the body ran" in log, log)

    root, cases, log = run(1, env={"CHECK_XCTEST_EARLY_EXIT": "1"})
    app.expect(root.get("errors") == "1" and list(cases) == [("All tests", "the run")], log)

    # A run that ends in the middle of a test is no success, ends, and leaves what it knew.
    for status, cls, name, why in ((1, "EndingTests", "testExit", "The run ended in this test: "), (134, "EndingTests", "testCrashWhileReading", "the tests crash"),
                                   (1, "EndingTests", "testExitWhileReading", "The run ended in this test: "), (1, "EndingClassTests", "test", "The run ended in this test: ")):
        start = time.time()
        _, cases, log = run(status, "--only", f"{cls}/{name},ObjCTests/testWait")
        app.expect(set(cases) - {(cls, "class fixtures")} == {(cls, name)} and why in cases[cls, name].find("error").get("message"), log)
        app.expect(time.time() - start < 20 * SLOW, f"{name} took {time.time() - start:.0f} s to end")
    app.expect(cases[cls, "class fixtures"].find("failure").get("message") == "in the class", log)  # of the last one

    # Killed: no report, rather than an old one or an empty one. A link and a device are taken as they are.
    folder = pathlib.Path(app.tmp.name) / "reports"
    folder.mkdir()
    for name in "linked.xml", "old.xml":
        (folder / name).write_text("old")
    (folder / "link.xml").symlink_to("linked.xml")
    for name, status, test in ("link.xml", 0, "ObjCTests/testWait"), ("/dev/null", 0, "ObjCTests/testWait"), ("old.xml", -9, "EndingTests/testKill"):
        test = App(app.ipa, args=["--headless", "--xctest", "--junit", folder / name, "--only", test], exits=True)
        try:
            test.wait_exit(status, 60)
        finally:
            test.close()
    app.expect(not (folder / "old.xml").exists() and (folder / "link.xml").is_symlink() and "testWait" in (folder / "linked.xml").read_text() and
               pathlib.Path("/dev/null").is_char_device(), str(list(folder.iterdir())))
