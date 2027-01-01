#!/usr/bin/env python3
"""Launch failures and switching between explicitly supplied apps. Run python3 tests/xcui_launch.py in the test image."""
import fcntl
import os
import pathlib
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

from apptest import HERE, OUT, RUNNER, SLOW

# setUp launches the app and the test immediately terminates it. No query of the running app can catch a failed launch for us.
for mode, reason in (("hang", "the main thread did not answer"), ("null", "ended with status 134")):
    with tempfile.TemporaryDirectory() as state:
        report = pathlib.Path(state) / "report.xml"
        run = subprocess.run([RUNNER, "--headless", "--state", state, "--junit", report, "--xcuitest", HERE / "fixtures/UITestAppUITests.zip",
                              "--only", "PassingTests/testEndedApp", OUT / "host-check/HostCheck.app"],
                             env={**os.environ, "HOSTCHECK_CRASH": mode, "APKSIM_COMMAND_SECONDS": str(5 * SLOW)},
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=60 * SLOW)
        assert run.returncode == 1 and report.exists(), f"{mode}: exit {run.returncode}\n{run.stdout}"
        cases = ET.parse(report).findall("testcase")
        assert len(cases) == 1 and cases[0].get("name") == "testEndedApp", run.stdout
        errors = [e.get("message") for e in cases[0] if e.tag in ("failure", "error")]
        assert len(errors) == 1 and "Failed to launch" in errors[0] and reason in errors[0], f"{mode}: {errors}\n{run.stdout}"
        print(f"ok   {mode}: {errors[0]}")


# Install our fixture twice. Identical controls are intentional: a stale primary query would find a match in the companion.
app = HERE / "fixtures/UITestApp.ipa"
tests = HERE / "fixtures/UITestAppUITests.zip"
case = "CompanionTests/testByBundleIdentifier"
primary_id = "dev.apksim.fixtures.UITestApp"
companion_id = "dev.apksim.fixtures.Companion"


def check_switch(folder, mode, other, expected, launches):
    state = folder / mode
    state.mkdir()
    report = state / "report.xml"
    # Both success and an interrupted test leave the companion open. The next test must launch the primary.
    selection = [case]
    if mode in ("switch", "stale"):
        selection.append("PassingTests/testEndedApp")
    options = [] if mode == "unknown" else ["--xcui-app", other]
    run = subprocess.run([RUNNER, "--headless", "--state", state, "--data", state / "primary", "--fresh", "--junit", report,
                          "--xcuitest", tests, *options, "--only", ",".join(selection), app], env={**os.environ, "FIXTURE_COMPANION": mode},
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=120 * SLOW)
    assert run.returncode == int(bool(expected)) and report.exists(), f"{mode}: exit {run.returncode}\n{run.stdout}"
    cases = ET.parse(report).findall("testcase")
    assert [c.get("name") for c in cases] == [s.split("/")[1] for s in selection], run.stdout
    for i, result in enumerate(cases):
        assert result.find("skipped") is None, run.stdout
        errors = [e.get("message") for e in result if e.tag in ("failure", "error")]
        reason = expected if i == 0 else None
        assert len(errors) == int(bool(reason)) and (not errors or reason in errors[0]), f"{mode}: {errors}\n{run.stdout}"
    children = re.findall(r"app under test: data slot (.+) pid (\d+)", run.stdout)
    paths = {"A": state / "primary", "B": state / "ios-linux/data" / companion_id}
    assert [path for path, _ in children] == [str(paths[key]) for key in launches], run.stdout
    for path, pid in children:
        assert not pathlib.Path(f"/proc/{pid}").exists(), f"child {pid} left behind"
        with open(path + ".lock") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    print(f"ok   {mode}: {launches or 'no child'}")


with tempfile.TemporaryDirectory() as root:
    folder = pathlib.Path(root).resolve()
    with zipfile.ZipFile(app) as archive:
        archive.extractall(folder)
    other = folder / "Payload/UITestApp.app"
    plist = other / "Info.plist"
    info = plistlib.loads(plist.read_bytes())
    assert info["CFBundleIdentifier"] == primary_id
    info["CFBundleIdentifier"] = companion_id
    plist.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))

    check_switch(folder, "switch", other, None, "ABABA")
    check_switch(folder, "unknown", other, f"no app registered for '{companion_id}'", "")
    check_switch(folder, "overlap", other, f"terminate '{primary_id}' before using '{companion_id}'", "A")
    check_switch(folder, "stale", other, f"Application '{primary_id}' is not running", "ABA")

    for flags, reason in ((["--xcui-app", other], "--xcui-app requires --xcuitest"),
                          (["--xcuitest", tests, "--xcui-app", other, "--xcui-app", app], f"duplicate bundle identifier {primary_id}")):
        run = subprocess.run([RUNNER, "--headless", "--state", folder, *flags, app], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, errors="replace", timeout=30 * SLOW)
        assert run.returncode == 2 and reason in run.stdout and "app under test: data slot" not in run.stdout, run.stdout
        print(f"ok   {reason}")
