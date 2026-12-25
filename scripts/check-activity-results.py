#!/usr/bin/env python3
"""Check result delivery in a running host. Requires an Android SDK to build the test APK."""
from pathlib import Path
import difflib
import os
import re
import subprocess

ROOT = Path(__file__).resolve().parent.parent


def main():
    subprocess.run(["testapks/result-fixture/build.sh"], check=True, cwd=ROOT)
    env = dict(os.environ, APKSIM_NO_PIN="1", APKSIM_STANDBY="0", APKSIM_LOGCAT="1")
    result = subprocess.run(
        ["./apksim", "--headless", "--no-autofill", "--no-network", "work/result-fixture.apk"],
        cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=45,
    )
    if result.returncode:
        raise SystemExit(result.stdout[-4000:])
    actual = re.findall(r"^I/ResultCheck: (.+)$", result.stdout, re.MULTILINE)
    expected = ["resume 0", "focus 0 true"]
    # An opaque activity stops its caller. A dialog and an immediate finish only pause it.
    for page, state in enumerate(("started", "started", "paused", "paused"), start=1):
        expected.extend([f"result {page} {state} data=true", f"resume {page}", f"destroy {page}", f"focus {page} true"])
    expected.extend(["nested 106 true", "destroy 6", "result 5 started data=true",
                     "resume 5", "destroy 5", "focus 5 true",
                     "dialogFocus true", "result 7 started data=true",
                     "resume 7", "destroy 7", "focus 7 true", "done"])
    if actual != expected:
        raise SystemExit("\n".join(difflib.unified_diff(expected, actual, "expected", "actual", lineterm="")))
    print("Activity results: finish-time data and callback order passed in six cases including dialog focus and nested finish.")


if __name__ == "__main__":
    main()
