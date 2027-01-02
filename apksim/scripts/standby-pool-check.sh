#!/bin/bash
# A pool of standbys (APKSIM_STANDBYS, docs/internals/launch.md "Warm launches"): several apps opened at once each launch
# warm, in a JVM of its own. A first launch (cold here) starts the pool's first standby after its first frame; each
# standby that is ready starts the next, until N wait. Then N launches started together must all be handed to a
# standby (each log has the `handoff` mark), although they race for slot 0 first: the ones that lose it must take
# another slot, not launch cold, and see the network a cold launch sees. All N run at once, then quit; the pool refills behind them.
#   scripts/standby-pool-check.sh STATE APK [APKSIM] [N]
# STATE: the state folder the launches use (APKSIM_HOME: its standbys are its own, so this never touches another
# folder's). On the Mac a new folder (launches there have no startup cache, so they are slower, not wrong); in CI the
# image's own, in a container run with --init (a JVM a standby became is not this script's child).
set -euo pipefail
STATE="$1" APK="$2" APKSIM="${3:-apksim}" N="${4:-3}"
mkdir -p "$STATE"
STATE="$(cd "$STATE" && pwd -P)"
export APKSIM_HOME="$STATE" APKSIM_STANDBYS="$N"
# On Linux standbys are opt-in.
[[ "$(uname)" == Linux ]] && export APKSIM_STANDBY=1
LAUNCHER="$(python3 -c 'import os, shutil, sys; print(os.path.realpath(shutil.which(sys.argv[1]) or sys.argv[1]))' "$APKSIM")"
ROOT="$(dirname "$LAUNCHER")"
CLIENT="$ROOT/work/runtime/apksim-client"
KEY="$ROOT"; [[ "$STATE" != "$ROOT/work" ]] && KEY="$ROOT:$STATE"
LOGS="$STATE/standby-pool.$$"
mkdir -p "$LOGS"
PORTS=()
fail() {
  for f in "$LOGS"/*.log; do echo "== $f" >&2; tail -15 "$f" >&2; done
  echo "standby-pool-check: $1" >&2
  exit 1
}
cleanup() {
  for p in ${PORTS[@]+"${PORTS[@]}"}; do python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true; done
  "$LAUNCHER" --stop-standbys >/dev/null 2>&1 || true
}
trap cleanup EXIT
"$LAUNCHER" --stop-standbys >/dev/null

# start NAME: the app, headless, on a control port of its own, in the background.
start() {
  "$LAUNCHER" --headless --control auto "$APK" > "$LOGS/$1.log" 2>&1 &
}
# port NAME: waits for the instance's first frame and prints its control port.
port() {
  local deadline=$((SECONDS + 240)) p=""
  until grep -q first-frame "$LOGS/$1.log" 2>/dev/null; do
    ((SECONDS < deadline)) || fail "$1: no first frame within 240 s"
    sleep 0.2
  done
  p="$(sed -n 's/.*\[apksim\] control port \([0-9]*\).*/\1/p' "$LOGS/$1.log" | head -1)"
  [[ -n "$p" ]] || fail "$1: no control port in its log"
  echo "$p"
}
# ready: how many of the pool's slots have a standby listening.
ready() {
  python3 - "$N" $("$CLIENT" sock "$KEY" "" "$N") <<'EOF'
import socket, sys
n = 0
for path in sys.argv[2:]:
    s = socket.socket(socket.AF_UNIX)
    try:
        # A probe a standby would take for a launch: connect only, then close before sending anything. The standby
        # reads no message from it (nativeAccept times out or sees the close) and goes on waiting.
        s.connect(path)
        n += 1
    except OSError:
        pass
    finally:
        s.close()
print(n)
EOF
}

start first
p="$(port first)"; PORTS+=("$p")
echo "first launch up (control port ${PORTS[0]}); waiting for $N standbys"
deadline=$((SECONDS + 300))
until [[ "$(ready)" == "$N" ]]; do
  ((SECONDS < deadline)) || fail "only $(ready) of $N standbys ready after 300 s"
  sleep 1
done
echo "$N standbys ready"

for i in $(seq 1 "$N"); do start "app$i"; done
for i in $(seq 1 "$N"); do
  p="$(port "app$i")"; PORTS+=("$p")
  grep -q "\] handoff " "$LOGS/app$i.log" || fail "app$i launched cold: a standby was ready for each launch"
done
# All of them at once, each its own process answering on its own port.
for p in "${PORTS[@]}"; do
  # (drive.py prints each command with its answer: "ping -> pong".)
  [[ "$(python3 "$ROOT/scripts/drive.py" "$p" ping)" == *"-> pong" ]] || fail "the instance on port $p does not answer"
done
# The warm-up installs the host's networks once for its own application: a launch must install its own at the app's first
# lookup (LazySystemServices.forgetLoaded), so a warm app sees the network the cold one does, from Application.onCreate on.
networks() {
  python3 "$ROOT/scripts/drive.py" "$1" 'open apksim://network' settle nodes 2>/dev/null \
    | grep -oE 'text="(connectivity|at app start): [^"]*"' | sort -u | tr '\n' ' ' || true
}
cold="$(networks "${PORTS[0]}")"
[[ "$cold" == *connectivity:*internet* ]] || fail "the cold instance's network screen shows no network: '$cold'"
for i in $(seq 1 "$N"); do
  warm="$(networks "${PORTS[$i]}")"
  [[ "$warm" == "$cold" ]] || fail "app$i, warm, sees '$warm', the cold instance '$cold'"
done
echo "networks, warm as cold: $cold"
for i in $(seq 1 "$N"); do
  echo "app$i: $(grep -E '\] (handoff|first-frame) ' "$LOGS/app$i.log" | tr -s ' ' | tr '\n' ' ')"
done
echo "standby-pool-check: $N launches started together were all warm, and $((N + 1)) instances ran at once"
rm -rf "$LOGS"
