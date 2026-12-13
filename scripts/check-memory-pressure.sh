#!/bin/bash
# When an instance answers the machine's memory pressure with a full collection (Host.Memory), and when it must not
# (docs/internals/launch.md "Launches on a busy machine"). The level comes from a file here
# (-Dapksim.test.pressureFile), so the check does not depend on the machine's own:
# 1. launched on a machine already at the warning level, the app reaches its first frame and runs on with no
#    collection: pressure that was there before the launch is not a change, and a collection during the launch was
#    50-150 ms of every launch's time to its first frame;
# 2. the level going back to normal and up again while the app runs is answered with one, as before.
#   scripts/check-memory-pressure.sh APK [APKSIM] [PORT]
# APKSIM: the launcher (default: this checkout's; `apksim` in the Linux image). Launches cold, headless.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$1" APKSIM="${2:-$ROOT/apksim}" PORT="${3:-7495}"
# Under the state folder: on a Mac the instance's sandbox reads little outside it.
STATE="${APKSIM_HOME:-$(dirname "$(python3 -c 'import os, shutil, sys; print(os.path.realpath(shutil.which(sys.argv[1]) or sys.argv[1]))' "$APKSIM")")/work}"
mkdir -p "$STATE/tmp"
LEVEL="$STATE/tmp/pressure-check.$$" LOG="$STATE/tmp/pressure-check.$$.log"
ctl() {
  python3 - "$PORT" "$1" <<'PY'
import socket, sys
try:
    with socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5) as s:
        s.sendall((sys.argv[2] + "\n").encode())
        print(s.makefile().readline().strip())
except OSError:
    sys.exit(1)
PY
}
cleanup() {
  ctl quit >/dev/null 2>&1 || true
  rm -f "$LEVEL" "$LOG"
}
trap cleanup EXIT
fail() {
  tail -20 "$LOG" >&2
  echo "check-memory-pressure: $1" >&2
  exit 1
}
# Polls for a line in the log: wait_for PATTERN SECONDS.
wait_for() {
  local i
  for ((i = 0; i < $2 * 10; i++)); do
    grep -q "$1" "$LOG" && return 0
    sleep 0.1
  done
  return 1
}

echo 2 > "$LEVEL"
APKSIM_STANDBY=0 "$APKSIM" --no-network --headless --control "$PORT" --jvm "-Dapksim.test.pressureFile=$LEVEL" "$APK" > "$LOG" 2>&1 &
wait_for "first-frame" 120 || fail "no first frame"
# The level is read once a second: three readings at the warning level it started at.
sleep 3
grep -q "memory pressure: collected" "$LOG" && fail "a launch at the warning level collected for pressure that was already there"
echo 1 > "$LEVEL"
sleep 2
echo 2 > "$LEVEL"
wait_for "memory pressure: collected" 10 || fail "pressure rising while the app runs was not answered with a collection"
[[ "$(grep -c "memory pressure: collected" "$LOG")" == 1 ]] || fail "more than one collection for one rise"
echo "check-memory-pressure: ok"
