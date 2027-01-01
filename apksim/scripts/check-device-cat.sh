#!/bin/bash
# Checks which files a limited shell's cat may read on a device session, and how its output is cut (dev.apksim.serve.DeviceCatCheck, issue 708).
# Needs no device. Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
FAKE="$(mktemp -d)"
trap 'rm -rf "$FAKE"' EXIT
printf '#!/bin/sh\n# adb -s SERIAL shell LINE\nexec sh -c "$4"\n' > "$FAKE/adb"
chmod +x "$FAKE/adb"
PATH="$FAKE:$PATH" "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.serve.DeviceCatCheck
