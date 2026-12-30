#!/usr/bin/env python3
"""Check result delivery and dialog focus in a running host, on the committed testapks/result-fixture/result-fixture.apk
(testapks/result-fixture/build.sh rebuilds it with an Android SDK).

APKSIM="docker run ... IMAGE" OUTDIR=DIR runs it in a container whose /work is DIR (CI's app part, scripts/ci-smoke.sh).
"""
from pathlib import Path
import difflib
import os
import re
import shlex
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "testapks/result-fixture/result-fixture.apk"


def calls(late=("cover focus true", "cover focus false", "cover focus true", "cover check true")):
    """What the fixture logs."""
    expected = ["resume 0", "focus 0 true"]
    # An opaque activity stops its caller. A dialog and an immediate finish only pause it.
    for page, state in enumerate(("started", "started", "paused", "paused"), start=1):
        expected.extend([f"result {page} {state} data=true", f"resume {page}", f"destroy {page}", f"focus {page} true"])
    expected.extend(["nested 106 true", "destroy 6", "result 5 started data=true",
                     "resume 5", "destroy 5", "focus 5 true",
                     "dialogFocus true", "result 7 started data=true",
                     "resume 7", "destroy 7", "focus 7 true",
                     # Late: its dialog is made on another looper 500 ms after its stop, and apksim hides it there; Cover, which
                     # had the focus, has it back at its check (3 s). An engine that never gives it to the dialog says so in [late].
                     *late,
                     "resume 8",
                     # Two started in one go: the last one is on top, and both answer the one that started them, once it is
                     # started again.
                     "in front 2", "in front 1", "resume 8", "two answered 2 started 1 started",
                     # The same with no history: the last one covers the other, which is gone then.
                     "in front 4", "resume 8", "done"])
    return expected


def check(command, cwd, env, expected):
    result = subprocess.run(command, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=45)
    if result.returncode:
        raise SystemExit(result.stdout[-4000:])
    actual = re.findall(r"^I/ResultCheck: (.+)$", result.stdout, re.MULTILINE)
    if actual != expected:
        raise SystemExit("\n".join(difflib.unified_diff(expected, actual, "expected", "actual", lineterm="")))


def main():
    env = dict(os.environ, APKSIM_NO_PIN="1", APKSIM_STANDBY="0", APKSIM_LOGCAT="1")
    if os.environ.get("APKSIM"):
        outdir = Path(os.environ["OUTDIR"])
        shutil.copy(FIXTURE, outdir / "result-fixture.apk")
        launcher, apk, cwd = shlex.split(os.environ["APKSIM"]), "result-fixture.apk", None
    else:
        shutil.copy(FIXTURE, ROOT / "work/result-fixture.apk")
        launcher, apk, cwd = ["./apksim", "--headless"], "work/result-fixture.apk", ROOT
    check(launcher + ["--no-autofill", "--no-network", apk], cwd, env, calls())
    # What waits for an activity comes before the intent it is started again with, and with two starts in one go of which
    # nothing takes the second, that one's cancel waits as the other's result does. startActivities opens the last on top.
    # One of no history is gone from under the last of its starts, also when the first ended itself.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Again", apk], cwd, env,
          ["again result 41 -1", "again new intent", "in front 5", "again result 43 started 0", "again result 42 started -1",
           "in front 7", "in front 6", "in front 8", "done"])
    print("Activity results: finish-time data and callback order passed in twelve cases including dialog focus, nested finish, two starts at once and a start of a running activity.")


if __name__ == "__main__":
    main()
