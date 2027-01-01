#!/bin/bash
# Native code that overflows its stack is reported (issue 876): NativeLoaderTest.nativeStackOverflowIsReported recurses
# in libloaderfixture.so until the stack runs out, on a Java thread and on a thread the library starts itself. Each run
# must end with the crash summary's `[apksim] exit 134: native crash: stack overflow (SIG...)` naming the library, not
# with SIGILL (132) and nothing said. Mac only: the JNI trampolines give each thread that runs ELF code an alternate
# signal stack (native/jnibridge.c).
#   scripts/native-overflow-check.sh [APP.apk TEST.apk]   (default: the test app's debug build and its androidTest APK)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTS="$ROOT/testapks/composeapp/app/build/outputs/apk"
APP="${1:-$OUTS/debug/app-debug.apk}" TEST="${2:-$OUTS/androidTest/debug/app-debug-androidTest.apk}"
LOG="$(mktemp -d)"
trap 'rm -rf "$LOG"' EXIT
fail=0
for where in java native; do
  # In a shell of its own, which reports the abort (the JVM ends a fatal error with one) into the log, not here.
  bash -c '"$@"; echo "status $?"' _ "$ROOT/apksim" --instrument "$TEST" \
    -e class dev.apksim.composeapp.NativeLoaderTest#nativeStackOverflowIsReported -e nativeStackOverflow "$where" "$APP" \
    >"$LOG/$where.log" 2>&1
  status="$(sed -n 's/^status //p' "$LOG/$where.log" | tail -1)"
  line="$(grep -m1 '^\[apksim\] exit ' "$LOG/$where.log")"
  if [[ $status == 134 && "$line" == "[apksim] exit 134: native crash: stack overflow (SIG"*") in lib/arm64-v8a/libloaderfixture.so"* ]]; then
    echo "ok: $where thread: $line"
  else
    echo "FAILED: $where thread: status $status, ${line:-no exit line}"
    tail -20 "$LOG/$where.log"
    fail=1
  fi
done
exit $fail
