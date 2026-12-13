#!/bin/bash
# The priority of a headless instance's main, drawing and VM threads (ThreadQos, native/threadqos.c;
# docs/internals/launch.md "Launches on a busy machine"): at least four threads at 46 or above (a foreground Mac
# app's UI priority), and none with -Dapksim.noBoost=true. The native calls fail silently, so without this a change
# to the sandbox profile or to macOS's rules would only show as launches that are slow on a busy Mac. macOS only,
# run by hand.
#   scripts/check-thread-priority.sh APK [PORT]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$1" PORT="${2:-7496}"
[[ "$(uname)" == Darwin ]] || { echo "check-thread-priority: macOS only, skipped"; exit 0; }
LOG="$(mktemp)"
trap 'python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; rm -f "$LOG"' EXIT
# Threads of the instance at priority 46 or above, once its first frame is out.
raised() {
  APKSIM_STANDBY=0 "$ROOT/apksim" --no-network --headless --control "$PORT" "$@" "$APK" > "$LOG" 2>&1 &
  local i pid
  for ((i = 0; i < 600; i++)); do grep -q "first-frame" "$LOG" && break; sleep 0.2; done
  grep -q "first-frame" "$LOG" || { tail -20 "$LOG" >&2; echo "check-thread-priority: no first frame" >&2; exit 1; }
  pid="$(python3 "$ROOT/scripts/drive.py" "$PORT" stats | grep -o 'pid=[0-9]*' | cut -d= -f2)"
  ps -M -p "$pid" | awk 'NR==1 {i = index($0, "PRI")} NR>1 {if (substr($0, i - 1, 3) + 0 >= 46) n++} END {print n + 0}'
  python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  wait 2>/dev/null || true
}
N="$(raised)"
(( N >= 4 )) || { echo "check-thread-priority: $N threads at a foreground app's priority, expected the main, raster, render and VM threads" >&2; exit 1; }
OFF="$(raised --jvm -Dapksim.noBoost=true)"
(( OFF == 0 )) || { echo "check-thread-priority: $OFF threads raised with -Dapksim.noBoost=true" >&2; exit 1; }
echo "check-thread-priority: ok ($N threads raised, none with noBoost)"
