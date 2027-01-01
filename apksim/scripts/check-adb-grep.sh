#!/bin/bash
# The default engine's adb shell grep and logcat -e on the built runtime, without an instance: a pattern that never ends is ended.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
CP="$ROOT/work/apksim.jar:$ROOT/work/runtime/lib/*"
"$JDK/bin/javac" -cp "$CP" -d "$OUT" "$ROOT/scripts/AdbGrepCheck.java"
"$JDK/bin/java" -Djava.io.tmpdir="$OUT" -Duser.home="$OUT" -cp "$OUT:$CP" dev.apksim.AdbGrepCheck
