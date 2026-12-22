#!/usr/bin/env python3
"""Host.run pauses the choreographer before RuntimeEnvironment.setQualifiers (issue #1149).

setQualifiers idles the looper. While the choreographer is not paused, a vsync request fires at once and advances the
clock itself, so an app's self-reposting frame callback keeps the looper busy and idle() never returns. This check
reads Host.java's run() and fails when the pause comes after setQualifiers. It is a source-order check, so it runs
anywhere; the launch itself needs a built runtime (scripts/build.sh).

  python3 scripts/check-host-pause-order.py [PATH/TO/Host.java]
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
HOST = ROOT / "runtime/src/main/java/dev/apksim/Host.java"


def main() -> int:
    host = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HOST
    src = host.read_text(encoding="utf-8")
    m = re.search(r"public void run\(\) throws Exception \{(.*?)\n  \}\n", src, re.S)
    if not m:
        print("check-host-pause-order: Host.run not found", file=sys.stderr)
        return 1
    body = m.group(1)
    pause = body.find("ShadowChoreographer.setPaused(true)")
    qualifiers = body.find("RuntimeEnvironment.setQualifiers(")
    if pause < 0:
        print("check-host-pause-order: Host.run never pauses the choreographer", file=sys.stderr)
        return 1
    if qualifiers < 0:
        print("check-host-pause-order: Host.run no longer calls setQualifiers; update this check", file=sys.stderr)
        return 1
    if pause > qualifiers:
        print(
            "check-host-pause-order: ShadowChoreographer.setPaused(true) comes after RuntimeEnvironment.setQualifiers "
            "in Host.run; the looper idles in setQualifiers and an app's self-reposting frame callback hangs (#1149)",
            file=sys.stderr,
        )
        return 1
    print("check-host-pause-order: ok (choreographer paused before setQualifiers)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
