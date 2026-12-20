#!/bin/bash
# Checks that an app's own copy of a library the runtime also uses is the one its code gets (testapks/library-fixture:
# the app brings a com.google.common.base.Joiner that differs from the runtime's Guava, as R8 left a Media3 player's, and
# a Bouncy Castle provider that differs from the runtime's).
# Static: the fixture's classes resolved against the runtime's class path, as the launcher puts it, ahead of the APK
# (scripts/link-check.java): none may be hidden by a runtime jar and none may fail to link; and the runtime's relocated
# Bouncy Castle still loads all it registers by name (scripts/bouncy-castle-check.java). With --launch (the Mac, or
# APKSIM="docker run ... IMAGE" for the Linux image): the fixture launched to its first frame, where a hidden Joiner or
# provider throws NoSuchMethodError (exit 10); there the platform's "BC" reads and writes a BKS keystore, then the app's
# provider takes its place. Needs scripts/build.sh. docs/internals/translator-and-caches.md "The runtime's libraries".
# --launch-only skips the static half (ci-smoke's legs have the image, not a built checkout).
#   scripts/library-fixture-check.sh [--launch | --launch-only]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$ROOT/testapks/library-fixture/library-fixture.apk"
LIB="$ROOT/work/runtime/lib"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
if [[ "${1:-}" != --launch-only ]]; then
source "$ROOT/scripts/jdk.sh"
[[ -f "$LIB/.stamp" ]] || { echo "library-fixture-check: $LIB is missing: run scripts/build.sh" >&2; exit 1; }
TOOL="$ROOT/work/apksim.jar:$(ls "$LIB"/asm*.jar | tr '\n' ':')"
PLATFORM="$ROOT/work/apksim.jar:$(ls "$LIB"/android-all-instrumented-*.jar | sort -V | tail -1):$(ls "$LIB"/*.jar | grep -v -e /android-all -e /nativeruntime-dist | tr '\n' ':')"
"$JDK/bin/java" -Xmx2g -cp "$TOOL" "$ROOT/scripts/link-check.java" "$APK" "$OUT/link.json" "$PLATFORM" >/dev/null
python3 - "$OUT/link.json" <<'EOF'
import json, sys
r = json.load(open(sys.argv[1]))
bad = []
if r["shadowedBy"]:
    bad.append("APK classes hidden by the runtime's jars: %s" % r["shadowedBy"])
if r["linkErrors"] or r["translateFailures"]:
    bad.append("link errors: %s" % [f["insn"] for f in r["linkErrors"]][:5])
for b in bad:
    print("FAIL " + b)
if bad:
    sys.exit(1)
print("ok   the fixture's %d classes are its own, and link (%d invokes)" % (r["classes"], r["invokes"]))
EOF
"$JDK/bin/java" -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -cp "$ROOT/work/apksim.jar:$(ls "$LIB"/bcprov-*.jar)" \
  "$ROOT/scripts/bouncy-castle-check.java" "$APK"
fi
if [[ "${1:-}" == --launch || "${1:-}" == --launch-only ]]; then
  code=0
  if [[ -n "${APKSIM:-}" ]]; then $APKSIM --exit-after-first-frame library-fixture.apk > "$OUT/launch.log" 2>&1 || code=$?
  else "$ROOT/apksim" --headless --exit-after-first-frame "$APK" > "$OUT/launch.log" 2>&1 || code=$?; fi
  if [[ "$code" != 0 ]]; then
    echo "FAIL the fixture did not reach its first frame (exit $code):"; grep -m 3 -E "Error|Exception" "$OUT/launch.log" || tail -5 "$OUT/launch.log"
    exit 1
  fi
  echo "ok   the fixture launched to its first frame with its own Joiner and Bouncy Castle"
fi
