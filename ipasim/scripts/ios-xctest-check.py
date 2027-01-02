#!/usr/bin/env python3
"""Exercise the launcher and Xcode arguments without booting a simulator."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/ios-xctest.py"
RUNTIME = "com.apple.CoreSimulator.SimRuntime."
DEVICES = {"devices": {
    RUNTIME + "iOS-18-0": [{"name": "Phone", "udid": "A"}, {"name": "Tablet", "udid": "B"}],
    RUNTIME + "iOS-17-0": [{"name": "Phone", "udid": "C"}, {"name": "Unavailable", "udid": "D", "isAvailable": False}],
    RUNTIME + "tvOS-18-0": [{"name": "TV", "udid": "E"}],
}}


def check():
    usage = subprocess.check_output([ROOT / "ipasim", "xctest", "--help"], text=True)
    assert "PLAN.xctestrun" in usage and "--list-devices" in usage
    main = runpy.run_path(str(SCRIPT))["main"]
    calls = []
    cases = [{"nodeType": "Test Case", "name": "testOne()", "nodeIdentifier": "Tests/testOne()",
              "durationInSeconds": 0.25, "result": "Passed"}]
    status = 0

    def output(cmd):
        if cmd == ["xcrun", "simctl", "list", "devices", "available", "--json"]:
            return json.dumps(DEVICES)
        assert cmd == ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)], cmd
        return json.dumps({"testNodes": [{"nodeType": "Test Suite", "name": "Tests", "children": cases}]})

    def invoke(cmd):
        calls.append(cmd)
        if "-resultBundlePath" in cmd:
            Path(cmd[cmd.index("-resultBundlePath") + 1]).mkdir()
        return subprocess.CompletedProcess(cmd, status)

    def run(*args, code=0):
        with patch.object(sys, "argv", [str(SCRIPT), *map(str, args)]), contextlib.redirect_stdout(io.StringIO()) as out, \
                contextlib.redirect_stderr(io.StringIO()) as err:
            try:
                actual = main()
            except SystemExit as exc:
                actual = exc.code
            assert actual == code, (args, actual, err.getvalue())
            return out.getvalue()

    with tempfile.TemporaryDirectory() as tmp, patch.object(sys, "platform", "darwin"), \
            patch.object(subprocess, "check_output", output), patch.object(subprocess, "run", invoke):
        root = Path(tmp)
        plan = root / "Test plan.xctestrun"
        plan.touch()
        assert run("--list-devices").splitlines() == ["A  Phone (iOS 18.0)", "B  Tablet (iOS 18.0)", "C  Phone (iOS 17.0)"]
        for invalid in ("Phone", "TV", "Unavailable", "Tablet,platform=iOS"):
            run(plan, "--device", invalid, code=2)
        run(root / "missing.xctestrun", "--device", "A", code=2)
        run(plan, "--device", "A", "--junit", root / "results.xml", code=2)
        assert not calls
        run(plan, "--device", "Tablet", "--only", "Unit", "--only", "UI", "--skip", "Unit/Slow")
        assert calls.pop() == ["xcrun", "xcodebuild", "test-without-building", "-xctestrun", str(plan),
                               "-destination", "platform=iOS Simulator,id=B", "-parallel-testing-enabled", "NO",
                               "-only-testing:Unit", "-only-testing:UI", "-skip-testing:Unit/Slow"]
        bundle, xml = root / "pass.xcresult", root / "pass.xml"
        run(plan, "--device", "a", "--result-bundle", bundle, "--junit", xml)
        assert ET.parse(xml).find("testcase").attrib == {"name": "testOne()", "classname": "Tests", "time": "0.25"}
        assert calls.pop()[-2:] == ["-resultBundlePath", str(bundle)]
        run(plan, "--device", "A", "--result-bundle", bundle, code=2)
        run(plan, "--device", "A", "--result-bundle", root / "new.xcresult", "--junit", xml, code=2)
        assert not calls
        cases += [{"nodeType": "Test Case", "name": "skip", "result": "Skipped"},
                  {"nodeType": "Test Case", "name": "bro\x00ken", "nodeIdentifier": "Grøup\x1b/bro\x00ken", "result": "Failed",
                   "children": [{"nodeType": "Failure Message", "name": "x < y & z\x1b\x00\n\t✅\ufffe"}]}]
        status = 65
        bundle, xml = root / "fail.xcresult", root / "fail.xml"
        run(plan, "--device", "C", "--result-bundle", bundle, "--junit", xml, code=65)
        assert b'encoding="utf-8"' in xml.read_bytes().splitlines()[0]
        suite = ET.parse(xml).getroot()
        assert suite.attrib == {"name": "fail", "tests": "3", "failures": "1", "skipped": "1"}
        broken = suite.findall("testcase")[-1]
        assert broken.get("classname") == "Grøup" and broken.get("name") == "broken"
        assert broken.find("failure").text == "x < y & z\n\t✅"
        status = 0
        cases.clear()
        bundle = root / "empty.xcresult"
        run(plan, "--device", "A", "--result-bundle", bundle, "--junit", root / "empty.xml", code=1)
    print("ios-xctest-check: ok")


def xcode_check():
    """On a hosted Mac, exercise a real .xctestrun from a dependency-free Swift package."""
    launcher = [ROOT / "ipasim", "xctest"]
    devices = subprocess.check_output([*launcher, "--list-devices"], text=True).splitlines()
    udid = next(line.split()[0] for line in devices if "iPhone" in line)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Smoke", platforms: [.iOS(.v15)],
    products: [.library(name: "Smoke", targets: ["Smoke"])],
    targets: [.target(name: "Smoke"), .testTarget(name: "SmokeTests", dependencies: ["Smoke"])])
""")
        for directory, source in [
            ("Sources/Smoke", "public let answer = 42"),
            ("Tests/SmokeTests", """import XCTest
import Smoke
final class Suite: XCTestCase {
    func testAnswer() { XCTAssertEqual(answer, 42) }
    func testOther() { XCTAssertEqual(answer, 42) }
}
""")]:
            (root / directory).mkdir(parents=True)
            (root / directory / "Test.swift").write_text(source)
        subprocess.run(["xcrun", "xcodebuild", "-quiet", "-scheme", "Smoke", "-derivedDataPath", "Build",
                        "-destination", f"platform=iOS Simulator,id={udid}", "build-for-testing"], cwd=root, check=True)
        plan, = (root / "Build/Build/Products").glob("*.xctestrun")
        subprocess.run([*launcher, plan, "--device", udid, "--only", "SmokeTests/Suite/testAnswer",
                        "--result-bundle", "Smoke.xcresult", "--junit", "smoke.xml"], cwd=root, check=True)
        report = ET.parse(root / "smoke.xml").getroot()
        assert report.get("tests") == "1" and report.get("skipped") == "0" and "testAnswer" in report.find("testcase").get("name")
    print("ios-xctest-check: Xcode smoke test passed")


if __name__ == "__main__":
    check()
    if sys.argv[1:] == ["--xcode"]:
        xcode_check()
