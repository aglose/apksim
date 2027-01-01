#!/usr/bin/env python3
"""Checks tests/swift_suite.py and tests/foundation_suite.py themselves: that a failure is one, and that a known one that changes shows.

  tests/suites.py       build first, as for the suites; a minute or two
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import foundation_suite  # noqa: E402
import swift_suite  # noqa: E402

FOLDER, bad = HERE / "fixtures" / "suite", 0


def expect(got, want, what):
    global bad
    bad += got != want
    print(f"{'ok  ' if got == want else 'FAIL'} {what}" + ("" if got == want else f": {got}, not {want}"), flush=True)


for expr, value, want in ((r"[\1, 2, 3\]", "1", True), (r"[\1, 2, 3\]", "z", False),
                          (r"\[a\]", "[a]", True), (r"[\d]", "7", False), (r"[\d]", "d", True)):
    try:
        swift_suite.file_check("CHECK: {{" + expr + "}}", value, ["CHECK"])
        found = True
    except swift_suite.Mismatch:
        found = False
    expect(found, want, f"FileCheck {expr} on {value}")

suite = swift_suite.Suite()
for name, want, says in (("Crashes", "PASS", ""), ("FailsBeforeCrash", "FAIL", "Fixture.fails"), ("NoCrash", "FAIL", "Fixture.lives on did not crash"),
                         ("KnownNotToCrash", "PASS", ""), ("FailsInSecondSuite", "FAIL", "More.passes"), ("Surprise", "FAIL", "Fixture.passes too"), ("Unbuilt", "unbuilt", "noSuchThing")):
    result, why, _ = suite.run(FOLDER / f"{name}.swift", FOLDER)
    expect((result, says in why), (want, True), f"{name}.swift: {result} {why}")

for result, want, name, good in (("PASS", None, "PASS", True), ("FAIL", None, "FAIL", False), ("unbuilt", None, "unbuilt", False), ("-", None, "-", True),
                                 ("FAIL", "FAIL", "known", True), ("unbuilt", "FAIL", "unbuilt", False), ("PASS", "FAIL", "PASS", False),
                                 ("unbuilt", "unbuilt", "unbuilt", True), ("PASS", "unbuilt", "PASS", False), ("FAIL", "unbuilt", "FAIL", False), ("-", "FAIL", "-", False)):
    got = swift_suite.judge(result, "", want)
    expect((got[0], got[2]), (name, good), f"{result} where {want or 'nothing'} is known")

results = {}
for ok in (True, False, True):
    foundation_suite.note(results, "twice", ok, "" if ok else "why")
expect(results, {"twice": (False, "why")}, "of several Foundation tests with one name each has to pass")
known, unbuilt = {"File/fails", "Whole"}, {"File/left"}
for results, left, stem, want in (({"a": (True, ""), "fails": (False, "")}, [("left", "why")], "File", 0), ({"a": (False, "")}, [], "File", 1), ({"fails": (True, "")}, [], "File", 1),
                                  ({}, [("new", "why")], "File", 1), ({"left": (True, "")}, [], "File", 1), (None, [], "Whole", 0), ({"a": (True, "")}, [], "Whole", 1), (None, [], "File", 1)):
    expect(len(foundation_suite.judge(stem, results, left, "", known, unbuilt)), want, f"{stem}: {results}, left out {left}")
sys.exit(bool(bad))
