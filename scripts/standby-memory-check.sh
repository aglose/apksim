#!/bin/bash
# No standby is started into memory already short (docs/internals/launch.md "Warm launches", "Who refills"), at either
# of the two places that look before one boots, and both let one boot again once memory is back:
# 1. apksim serve (its standby on, the Linux default) starts none, not even a JVM that would then decline: no standby
#    log says it booted;
# 2. a standby asked for directly (as an instance's refill or a pool would) declines before its warm-up and leaves no
#    claim on the slot;
# 3. with the level back to normal, a standby boots and answers on its socket.
# The level comes from a file (-Dapksim.test.pressureFile through JAVA_TOOL_OPTIONS, so serve's JVM and every
# standby's read it; Footprint.memoryShort), not from filling the container: that would put serve itself at the
# mercy of the OOM killer.
#   scripts/standby-memory-check.sh STATE APK [APKSIM] [PORT]
# STATE: the state folder (APKSIM_HOME); in CI the image's own, in a container run with --init and a /tmp of its own
# (a standby is not this script's child, and every standby claim there is counted).
set -euo pipefail
STATE="$1" APK="$2" APKSIM="${3:-apksim}" PORT="${4:-8093}"
mkdir -p "$STATE/tmp"
STATE="$(cd "$STATE" && pwd -P)"
export APKSIM_HOME="$STATE"
LAUNCHER="$(python3 -c 'import os, shutil, sys; print(os.path.realpath(shutil.which(sys.argv[1]) or sys.argv[1]))' "$APKSIM")"
TMP="${TMPDIR:-/tmp}"
LEVEL="$STATE/tmp/standby-memory-check.$$" LOG="$STATE/tmp/standby-memory-check.$$.log"
echo 2 > "$LEVEL"
export JAVA_TOOL_OPTIONS="-Dapksim.test.pressureFile=$LEVEL"
SERVE_PID=""
cleanup() {
  [[ -n "$SERVE_PID" ]] && kill "$SERVE_PID" 2>/dev/null && wait "$SERVE_PID" 2>/dev/null
  "$LAUNCHER" --stop-standbys >/dev/null 2>&1 || true
  rm -f "$LEVEL"
}
trap cleanup EXIT
fail() {
  echo "--- serve's log:" >&2; tail -20 "$LOG" >&2 || true
  for f in "$TMP"/apksim-standby-*.log; do [[ -f "$f" ]] && { echo "--- $f:" >&2; tail -5 "$f" >&2; }; done
  echo "standby-memory-check: $1" >&2
  exit 1
}
# Live claims on any standby slot (booting or ready); with `ready`, only those whose socket is up.
claims() {
  python3 - "$TMP" "${1:-}" <<'PY'
import glob, os, sys
n = 0
for f in glob.glob(os.path.join(sys.argv[1], "apksim-standby-*.pid")):
    try:
        os.kill(int(open(f).read().strip()), 0)
        if sys.argv[2] and not os.path.exists(f[:-4]):
            continue
        n += 1
    except (OSError, ValueError):
        pass
print(n)
PY
}
booted() { cat "$TMP"/apksim-standby-*.log 2>/dev/null | grep -c "standby-boot" || true; }
"$LAUNCHER" --stop-standbys >/dev/null 2>&1 || true
rm -f "$TMP"/apksim-standby-*.log

# 1. serve, its standby on by default; it looks before each spawn (at its start, here).
"$LAUNCHER" serve --port "$PORT" --apps "$APK" > "$LOG" 2>&1 &
SERVE_PID=$!
python3 - "$PORT" <<'PY' || fail "serve did not answer in 60 s"
import sys, time, urllib.request
end = time.time() + 60
while time.time() < end:
    try:
        urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/api/health", timeout=2)
        sys.exit(0)
    except Exception:
        time.sleep(0.5)
sys.exit(1)
PY
sleep 10
[[ "$(booted)" == 0 && "$(claims)" == 0 ]] || fail "serve started a standby while memory was short"
echo "ok   serve starts no standby while memory is short (10 s after it answered)"
kill "$SERVE_PID"; wait "$SERVE_PID" 2>/dev/null || true; SERVE_PID=""

# 2. A standby asked for directly declines before its warm-up and leaves no claim.
APKSIM_STANDBY=1 "$LAUNCHER" --spawn-standby "" 1
for _ in $(seq 1 600); do grep -qs "short of memory, not booting" "$TMP"/apksim-standby-*.log && break; sleep 0.1; done
grep -qs "short of memory, not booting" "$TMP"/apksim-standby-*.log || fail "the standby did not decline in 60 s"
sleep 1
[[ "$(claims)" == 0 ]] || fail "the standby that declined left a live claim"
echo "ok   a standby declines to boot while memory is short, and leaves no claim"

# 3. Memory back: one boots and answers.
echo 1 > "$LEVEL"
APKSIM_STANDBY=1 "$LAUNCHER" --spawn-standby "" 1
for _ in $(seq 1 240); do [[ "$(claims ready)" == 1 ]] && break; sleep 0.5; done
[[ "$(claims ready)" == 1 ]] || fail "no standby ready 120 s after memory was back"
echo "ok   with memory back a standby boots and waits on its socket"
echo "standby-memory-check: ok"
