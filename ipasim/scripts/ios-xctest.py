"""Run trusted, prebuilt XCTest and XCUITest products on an iOS simulator."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET


def devices():
    data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"]))
    for runtime, group in data["devices"].items():
        if ".SimRuntime.iOS-" in runtime:
            for device in group:
                if device.get("isAvailable", True):
                    yield device["udid"], device["name"], runtime.split("iOS-")[-1].replace("-", ".")


def walk(nodes):
    for node in nodes:
        yield node
        yield from walk(node.get("children", []))


def junit(bundle, output):
    # xcresulttool groups runs by test case, including retries and configurations.
    data = json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)]))
    suite = ET.Element("testsuite", name=bundle.stem)
    failed = skipped = 0
    for case in walk(data["testNodes"]):
        if case["nodeType"] != "Test Case":
            continue
        path = case.get("nodeIdentifier", case["name"])
        group, _, name = path.rpartition("/")
        test = ET.SubElement(suite, "testcase", classname=group or bundle.stem, name=name,
                             time=str(case.get("durationInSeconds", 0)))
        result = case.get("result", "unknown")
        if result in ("Skipped", "Expected Failure"):
            ET.SubElement(test, "skipped", message=result)
            skipped += 1
        elif result != "Passed":
            messages = [n["name"] for n in walk(case.get("children", [])) if n["nodeType"] == "Failure Message"]
            ET.SubElement(test, "failure", message=result).text = "\n".join(messages)
            failed += 1
    if not len(suite):
        raise ValueError("no test cases in the Xcode result bundle")
    suite.attrib.update(tests=str(len(suite)), failures=str(failed), skipped=str(skipped))
    # ElementTree escapes markup but passes through characters forbidden by XML 1.0,
    # including control bytes from test names and captured failure messages.
    xml = ET.tostring(suite, encoding="unicode", xml_declaration=False)
    xml = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]", "", xml)
    with output.open("xb") as f:
        # Older ElementTree versions use the locale for a Unicode string's declaration.
        f.write(b'<?xml version="1.0" encoding="utf-8"?>\n')
        f.write(xml.encode("utf-8"))
    return int(failed > 0)


def run(args, parser):
    if args.list_devices:
        if args.plan or args.device or args.only or args.skip or args.result_bundle or args.junit:
            parser.error("--list-devices takes no other arguments")
    else:
        if not args.plan or args.plan.suffix != ".xctestrun" or not args.plan.is_file():
            parser.error("supply an existing .xctestrun file from build-for-testing")
        if not args.device:
            parser.error("choose an iOS Simulator with --device NAME or --device UDID")
        if args.junit and not args.result_bundle:
            parser.error("--junit requires --result-bundle")
        if args.result_bundle and args.result_bundle.suffix != ".xcresult":
            parser.error("--result-bundle must end in .xcresult")
        for output in (args.result_bundle, args.junit):
            if output and (output.exists() or output.is_symlink() or not output.parent.is_dir()):
                parser.error(f"choose a new path in an existing directory: {output}")
        if args.junit and args.junit.resolve() == args.result_bundle.resolve():
            parser.error("use separate paths for --result-bundle and --junit")
    if sys.platform != "darwin":
        parser.error("iOS Simulator tests require macOS and Xcode")
    available = list(devices())
    if args.list_devices:
        for udid, name, version in available:
            print(f"{udid}  {name} (iOS {version})")
        return 0
    # Always use the discovered identifier. A name must never inject destination options.
    matches = [uid for uid, name, _ in available if args.device == name or args.device.lower() == uid.lower()]
    if len(matches) != 1:
        parser.error("no unique iOS Simulator match, choose a UDID from ipasim xctest --list-devices")
    cmd = ["xcrun", "xcodebuild", "test-without-building", "-xctestrun", str(args.plan.absolute()),
           "-destination", f"platform=iOS Simulator,id={matches[0]}", "-parallel-testing-enabled", "NO"]
    cmd.extend("-only-testing:" + test for test in args.only)
    cmd.extend("-skip-testing:" + test for test in args.skip)
    if args.result_bundle:
        cmd.extend(["-resultBundlePath", str(args.result_bundle.absolute())])
    status = subprocess.run(cmd).returncode
    if args.junit and (not status or args.result_bundle.is_dir()):
        try:
            report = junit(args.result_bundle, args.junit)
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
            print(f"ipasim xctest: cannot export JUnit: {exc}", file=sys.stderr)
            return status or 1
        return status or report
    return status


def main():
    parser = argparse.ArgumentParser(prog="ipasim xctest", description=__doc__, allow_abbrev=False)
    parser.add_argument("plan", type=Path, nargs="?", metavar="PLAN.xctestrun")
    parser.add_argument("--list-devices", action="store_true")
    parser.add_argument("--device", help="simulator name or UDID")
    parser.add_argument("--only", action="append", default=[], metavar="TEST", help="include test identifier (repeatable)")
    parser.add_argument("--skip", action="append", default=[], metavar="TEST", help="exclude test identifier (repeatable)")
    parser.add_argument("--result-bundle", type=Path, metavar="PATH.xcresult")
    parser.add_argument("--junit", type=Path, metavar="FILE", help="export results as JUnit XML with Xcode 16 or later")
    try:
        return run(parser.parse_args(), parser)
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    sys.exit(main())
