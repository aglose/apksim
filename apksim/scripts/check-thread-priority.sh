#!/bin/bash
# The priority of a headless instance's main, drawing and VM threads (ThreadQos, native/threadqos.c;
# docs/internals/launch.md "Launches on a busy machine"): at least four threads at 46 or above (a foreground Mac
# app's UI priority), and none with -Dapksim.noBoost=true. The native calls fail silently, so without this a change
# to the sandbox profile or to macOS's rules would only show as launches that are slow on a busy Mac. macOS only,
# run by hand.
#   scripts/check-thread-priority.sh [--engine art] APK [PORT]
# With --engine art: its main thread and the JVM's, cold and handed over by a standby, and none in a waiting standby.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE=apksim
[[ "$1" != --engine ]] || { ENGINE="$2"; shift 2; }
APK="$1" PORT="${2:-7496}"
[[ "$(uname)" == Darwin ]] || { echo "check-thread-priority: macOS only, skipped"; exit 0; }
LOG="$(mktemp)"
COUNT='NR==1 {i = index($0, "PRI")} NR>1 {if (substr($0, i - 1, 3) + 0 >= 46) n++} END {print n + 0}'
trap 'python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; rm -f "$LOG"' EXIT
# Threads of the instance at priority 46 or above, once its first frame is out.
raised() {
  : > "$LOG" # before the launch's own shell does it, or the loop below may read the last one's
  "$ROOT/apksim" --engine "$ENGINE" --no-network --headless --control "$PORT" "$@" "$APK" > "$LOG" 2>&1 &
  local i pid
  for ((i = 0; i < 600; i++)); do grep -q "first-frame" "$LOG" && break; sleep 0.2; done
  grep -q "first-frame" "$LOG" || { tail -20 "$LOG" >&2; echo "check-thread-priority: no first frame" >&2; exit 1; }
  pid="$(python3 "$ROOT/scripts/drive.py" "$PORT" stats | grep -o 'pid=[0-9]*' | cut -d= -f2)"
  ps -M -p "$pid" | awk "$COUNT"
  python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  wait 2>/dev/null || true
}
export APKSIM_STANDBY=0
if [[ "$ENGINE" == art ]]; then
  N="$(raised)"
  (( N == 2 )) || { echo "check-thread-priority: $N ART threads at a foreground app's priority, expected the main and VM threads" >&2; exit 1; }
  OFF="$(JAVA_TOOL_OPTIONS=-Dapksim.noBoost=true raised)"
  (( OFF == 0 )) || { echo "check-thread-priority: $OFF ART threads raised with -Dapksim.noBoost=true" >&2; exit 1; }
  # Waiting, a standby is background work. The launch it takes is not.
  trap '"$ROOT/apksim" --stop-standbys >/dev/null 2>&1 || true; python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; rm -f "$LOG"' EXIT
  "$ROOT/apksim" --stop-standbys >/dev/null 2>&1 || true
  unset APKSIM_STANDBY
  raised >/dev/null
  STANDBY=""
  for ((i = 0; i < 50; i++)); do
    STANDBY="$(pgrep -f -- "$ROOT/work/art.jar.*--standby" | head -1)" || true
    [[ -z "$STANDBY" ]] || break
    sleep 0.2
  done
  [[ -n "$STANDBY" ]] || { echo "check-thread-priority: the launch left no standby" >&2; exit 1; }
  sleep 4
  WAITING="$(ps -M -p "$STANDBY" | awk "$COUNT")"
  (( WAITING == 0 )) || { echo "check-thread-priority: $WAITING threads of a waiting ART standby raised" >&2; exit 1; }
  WARM="$(raised)"
  # The launch must have been the standby's.
  [[ -z "$(ps -p "$STANDBY" -o pid=)" ]] || { echo "check-thread-priority: the standby did not take the launch" >&2; exit 1; }
  (( WARM == 2 )) || { echo "check-thread-priority: $WARM threads raised in a warm ART launch, expected 2" >&2; exit 1; }
  echo "check-thread-priority: ok ($N ART threads raised, cold and warm, none waiting and none with noBoost)"
  exit 0
fi
N="$(raised)"
(( N >= 4 )) || { echo "check-thread-priority: $N threads at a foreground app's priority, expected the main, raster, render and VM threads" >&2; exit 1; }
OFF="$(raised --jvm -Dapksim.noBoost=true)"
(( OFF == 0 )) || { echo "check-thread-priority: $OFF threads raised with -Dapksim.noBoost=true" >&2; exit 1; }
echo "check-thread-priority: ok ($N threads raised, none with noBoost)"
