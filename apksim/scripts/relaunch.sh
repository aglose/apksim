#!/bin/bash
# Restarts the apksim instance on a control port with the current build, and waits until the app is up.
#   scripts/relaunch.sh PORT APK [LOG] [OPTIONS...]
# OPTIONS go to apksim before the APK, e.g. `relaunch.sh 7400 app.apk --headless` starts
# `apksim --control 7400 --headless app.apk`. Without OPTIONS the window opens at x=900 (`--window-x 900`).
# LOG defaults to work/run-PORT.log; an argument starting with `-` is always an option, never the log.
# Quits the old instance first (only the one on PORT) and fails if the port stays busy, rather than leaving a new
# instance that exited at once while the old one keeps running the previous build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
usage() { echo "usage: scripts/relaunch.sh PORT APK [LOG] [OPTIONS...]" >&2; exit 2; }
[ $# -ge 2 ] || usage
[[ "$1" =~ ^[0-9]+$ ]] || { echo "relaunch.sh: PORT must be a number, got '$1'" >&2; usage; }
[[ "$2" != -* ]] || { echo "relaunch.sh: APK must come before any option, got '$2'" >&2; usage; }
PORT="$1" APK="$2"
shift 2
LOG="$ROOT/work/run-$PORT.log"
if [ $# -gt 0 ] && [[ "$1" != -* ]]; then LOG="${1:-$LOG}"; shift; fi  # an empty LOG means the default, as before
if [ $# -gt 0 ]; then OPTS=("$@"); else OPTS=(--window-x 900); fi
# Only ask an instance to quit when something listens: drive.py retries a free port for ~20 s before giving up.
if nc -z 127.0.0.1 "$PORT" 2>/dev/null; then
  APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do nc -z 127.0.0.1 "$PORT" 2>/dev/null || break; sleep 0.25; done
  if nc -z 127.0.0.1 "$PORT" 2>/dev/null; then echo "port $PORT is still in use" >&2; exit 1; fi
fi
mkdir -p "$(dirname "$LOG")"
: > "$LOG"  # an old log's first-frame must not count as this launch's
nohup "$ROOT/apksim" --control "$PORT" "${OPTS[@]}" "$APK" > "$LOG" 2>&1 &
# The launcher stays this process for the instance's life, cold or warm (apksim-client hands the launch to a standby and
# takes its exit status), so its end is the instance's.
pid=$!
up() { if grep -q -e "first-frame" -- "$LOG" 2>/dev/null; then echo "up: $(grep -m1 -e first-frame -- "$LOG")"; exit 0; fi; }
for _ in $(seq 1 240); do
  up
  grep -qE -e "Address already in use|fatal error" -- "$LOG" 2>/dev/null && { echo "failed to start, see $LOG" >&2; exit 1; }
  if ! kill -0 "$pid" 2>/dev/null; then
    up  # it may have drawn its frame and quit since the check above
    status=0
    wait "$pid" || status=$?
    echo "apksim exited (status $status) before its first frame: $(grep -v '^[[:space:]]*$' -- "$LOG" | tail -1), see $LOG" >&2
    exit 1
  fi
  sleep 0.25
done
echo "no first frame within 60 s, see $LOG" >&2
exit 1
