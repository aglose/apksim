#!/bin/bash
# Checks the shared-surface feed (`surfacewatch`, docs/shared-surfaces.md) end to end on a Mac: builds the host's client
# (native/surfaceclient.m) into scripts/surfacewatch-check.m, starts the test app headless on a control port of its
# own, and runs the check against it (feed at 120 fps, one watcher at a time, held surfaces never drawn into, a new
# ring on a size change, the still screen for a late watcher). Mac only: CI's Linux image has no IOSurface.
# Needs scripts/build.sh and scripts/build-native.sh. Usage: scripts/surfacewatch-check.sh [APK] [PORT]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="${1:-$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk}"
PORT="${2:-7493}"
[[ "$(uname)" == Darwin ]] || { echo "surfacewatch-check: Mac only" >&2; exit 2; }
[[ -f "$ROOT/work/runtime/libsharedsurface.dylib" ]] || { echo "surfacewatch-check: run scripts/build-native.sh" >&2; exit 2; }
BIN="$ROOT/work/surfacewatch-check"
clang -O2 -fobjc-arc -Wall -framework Foundation -framework IOSurface -lbsm -o "$BIN" \
  "$ROOT/scripts/surfacewatch-check.m" "$ROOT/native/surfaceclient.m"
LOG="$(mktemp "${TMPDIR:-/tmp}/surfacewatch-check.XXXXXX")"
"$ROOT/apksim" --headless --control "$PORT" "$APK" > "$LOG" 2>&1 &
# The instance's log is kept when the check fails, and named.
trap 'rc=$?; python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; if [[ $rc == 0 ]]; then rm -f "$LOG"; else echo "instance log: $LOG" >&2; fi' EXIT
for _ in $(seq 1 240); do
  grep -q "first-frame" "$LOG" && break
  grep -qE "Address already in use|fatal error" "$LOG" && { cat "$LOG" >&2; exit 1; }
  sleep 0.25
done
grep -q "first-frame" "$LOG" || { echo "surfacewatch-check: no first frame in 60 s" >&2; tail -20 "$LOG" >&2; exit 1; }
"$BIN" "$PORT"
