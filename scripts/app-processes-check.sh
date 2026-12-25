#!/bin/bash
# An app's other processes (docs/internals/app-processes.md, issue 877): the fixture in testapks/process-fixture checks,
# from its default process, what a device guarantees across an app's processes, and logs each. Run here with --processes
# declared and a saved launch option that only the launch itself may take, where all must pass. A permission granted and
# revoked later and one that --broadcast sends must reach the other process, and no process may be left once the app has quit.
# Usage: app-processes-check.sh [FIXTURE_APK]     (APKSIM=LAUNCHER, a built checkout's by default)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
LAUNCHER="${APKSIM:-$ROOT/apksim}"
APK="${1:-$ROOT/testapks/process-fixture/process-fixture.apk}"
LOG="$(mktemp)"
CONFIG="$(mktemp -d)"
trap 'kill "$PID" 2>/dev/null; rm -rf "$LOG" "$CONFIG"' EXIT
echo "--fresh" > "$CONFIG/defaults.conf"  # emptied again as another process starts, the data would go under the app
APKSIM_CONFIG_DIR="$CONFIG" APKSIM_LOGCAT=1 "$LAUNCHER" --headless --processes declared --permissions grant --clock 2024-02-03T04:05:06Z --control auto --data-slots processcheck \
  --broadcast "dev.apksim.processes.SHELL;es:text=sent" "$APK" > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 480); do
  grep -q "Processes: DONE" "$LOG" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.25
done
grep -oE "Processes: (PASS|FAIL|DONE).*" "$LOG" | sed 's/^Processes: //'
FAILED=0
grep -qE "Processes: DONE ([0-9]+)/\1$" "$LOG" || { FAILED=1; echo "--- log"; tail -40 "$LOG"; }
PORT="$(sed -nE 's/^\[apksim\] control port ([0-9]+).*/\1/p' "$LOG" | head -1)"
reaches() {  # NAME, COMMAND, what the fixture's line must have
  python3 "$HERE/drive.py" "$PORT" "$2" > /dev/null
  for _ in $(seq 1 80); do
    LAST="$(grep "CAMERA in :remote" "$LOG" | tail -1)"
    [[ "$LAST" == *"$3"* ]] && break
    sleep 0.25
  done
  if [[ "$LAST" == *"$3"* ]]; then echo "PASS $1 reaches the other process"
  else FAILED=1; echo "FAIL $1: $LAST"; fi
}
reaches "a revoked permission" "permission revoke CAMERA" ":remote false"
reaches "a granted permission" "permission grant CAMERA" ":remote true"
if grep -q "SHELL in dev.apksim.processes:remote sent" "$LOG"; then echo "PASS --broadcast reaches the other process"
else FAILED=1; echo "FAIL --broadcast did not reach the other process"; fi
OTHERS="$(sed -nE 's/^\[apksim\] process .* started, pid ([0-9]+),.*/\1/p' "$LOG")"
kill "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
for _ in $(seq 1 40); do
  LEFT=""
  for P in $OTHERS; do kill -0 "$P" 2>/dev/null && LEFT="$LEFT $P"; done
  [[ -z "$LEFT" ]] && break
  sleep 0.25
done
if [[ -n "$LEFT" ]]; then FAILED=1; echo "FAIL processes left after the app ended:$LEFT"; else echo "PASS no process is left after the app ended"; fi
if [[ "$FAILED" == 0 ]]; then echo "app-processes-check: ALL PASSED"; else echo "app-processes-check: FAILED"; exit 1; fi
