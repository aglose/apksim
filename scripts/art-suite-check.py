#!/usr/bin/env python3
"""The sample app's whole androidTest suite on the ART engine, against the list of what fails there.

scripts/art-suite-known.txt has a line for each test that passes on the default engine and fails on ART. This check fails
when a test that is not in it fails (tried once more, alone: a busy machine can make one late), when one in it passes, so
that the list only gets shorter, and when a process of the run dies: one process runs hundreds of tests, each with an app
of its own, and must not keep the finished ones.

  scripts/art-suite-check.py [--shards N|auto] [--apks FOLDER] [--update] [--keep FOLDER]

--update writes the list from the run. A line that starts with "~" is for a test that does not always end the same way:
it may pass or fail. --update keeps those lines.
"""
import argparse
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ElementTree
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KNOWN = ROOT / "scripts/art-suite-known.txt"
PACKAGE = "dev.apksim.composeapp."
HEADER = """# Tests of testapks/composeapp that pass on the default engine and fail with --engine art (scripts/art-suite-check.py).
# Fix one and take its line out. "~": may pass or fail. Written by scripts/art-suite-check.py --update.
"""


def read_known(text):
    lines = [line.strip() for line in text.splitlines() if line.strip() and not line.startswith("# ")]
    return {line for line in lines if not line.startswith("~")}, {line[1:].strip() for line in lines if line.startswith("~")}


def results(xml):
    """(tests, failed): names without the package, as in the list."""
    tests, failed = set(), {}
    for case in ElementTree.parse(xml).iter("testcase"):
        name = case.get("classname", "").removeprefix(PACKAGE) + "#" + case.get("name", "")
        tests.add(name)
        bad = next((case.find(kind) for kind in ("failure", "error") if case.find(kind) is not None), None)
        if bad is not None:
            failed[name] = ((bad.get("message") or bad.text or "").strip().splitlines() or [""])[0][:200]
    return tests, failed


def run(apks, folder, label, *options):
    xml, log = folder / f"{label}.xml", folder / f"{label}.log"
    command = [sys.executable, ROOT / "scripts/instrument.py", apks / "debug/app-debug.apk",
               apks / "androidTest/debug/app-debug-androidTest.apk", "--engine", "art", "--xml", xml, *options,
               "--", "--headless", "--allow-native"]
    with log.open("w") as out:
        subprocess.run([str(word) for word in command], cwd=ROOT, stdout=out, stderr=subprocess.STDOUT)
    if not xml.exists():
        sys.exit(f"FAIL: the run made no report\n{log.read_text(errors='replace')[-3000:]}")
    return *results(xml), log.read_text(errors="replace")


def judge(tests, failed, log, known, either):
    """What is wrong with a run, given the lists."""
    problems = []
    died = re.findall(r"^apksim exited .*", log, re.M)
    problems += [f"a process of the run died: {line[:200]}" for line in died]
    problems += [f"{name} fails: {failed[name]}" for name in sorted(failed.keys() - known - either)]
    problems += [f"{name} passes now: take it out of {KNOWN.name}" for name in sorted((known & tests) - failed.keys())]
    problems += [f"{name} is in {KNOWN.name} and not in the suite" for name in sorted((known | either) - tests)]
    return problems


def self_check():
    known, either = read_known("# words\nA#a\n~ B#b\n")
    assert (known, either) == ({"A#a"}, {"B#b"})
    tests = {"A#a", "B#b", "C#c"}
    assert judge(tests, {"A#a": "x"}, "", known, either) == []
    assert judge(tests, {"A#a": "x", "B#b": "y"}, "", known, either) == []
    assert judge(tests, {"A#a": "x", "C#c": "y"}, "", known, either) == ["C#c fails: y"]
    assert "passes now" in judge(tests, {}, "", known, either)[0]
    assert "not in the suite" in judge({"A#a", "C#c"}, {"A#a": "x"}, "", known, either)[0]
    assert "died" in judge(tests, {"A#a": "x"}, "apksim exited (1) while C#c was running", known, either)[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--shards", default="auto")
    parser.add_argument("--apks", type=Path, default=ROOT / "testapks/composeapp/app/build/outputs/apk")
    parser.add_argument("--update", action="store_true")
    parser.add_argument("--keep", type=Path, help="keep the reports and logs here")
    args = parser.parse_args()
    self_check()
    known, either = read_known(KNOWN.read_text() if KNOWN.exists() else "")
    with tempfile.TemporaryDirectory(prefix="art-suite-") as temporary:
        folder = args.keep or Path(temporary)
        folder.mkdir(parents=True, exist_ok=True)
        tests, failed, log = run(args.apks.resolve(), folder, "suite", "--shards", args.shards)
        if args.update:
            KNOWN.write_text(HEADER + "".join(f"{line}\n" for line in sorted([*(failed.keys() - either), *(f"~{name}" for name in either)],
                                                                          key=lambda line: line.lstrip("~"))))
            print(f"{KNOWN}: {len(failed)} of {len(tests)} tests")
            return 0
        again = sorted(name for name in failed.keys() - known - either if not name.startswith("(run)"))
        if 0 < len(again) <= 30:
            print(f"trying {len(again)} once more: {', '.join(again)}")
            names = ",".join(PACKAGE + name.replace("\\", "\\\\").replace(",", "\\,") for name in again)
            _, still, second = run(args.apks.resolve(), folder, "again", "-e", "class", names)
            log += second
            for name in again:
                if name not in still:
                    del failed[name]
    problems = judge(tests, failed, log, known, either)
    print("\n".join(problems))
    passed = len(tests) - len(failed)
    print(f"{'FAIL' if problems else 'PASS'}: {len(tests)} tests on ART, {passed} passed or skipped, {len(failed)} known to fail")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
