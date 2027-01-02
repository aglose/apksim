#!/bin/bash
# Standby spawns at once (apksim serve's refills can overlap: two tabs closing together, a burst's first frames) must
# leave exactly one standby, reachable: its JVM alive, its pid in the slot's .pid file and its socket answering.
# Each round stops the slot's standby, then starts 11 `apksim --spawn-standby` 1 ms apart, and waits for the slot to
# settle. In the arm64 image the first child claims the slot (its .pid) 4-9 ms after its spawner starts and a spawner
# reaches its own check in ~3 ms, so a later spawner's clean-up could land just after the claim and remove it: two
# JVMs booted, and the one displaced deleted the other's socket on its way out, leaving a live pid and no socket, so
# every later spawn did nothing and every launch went cold for an hour (docs/internals/launch.md "Warm launches").
#   scripts/standby-race-check.sh STATE [APKSIM] [ROUNDS]
# STATE: the state folder (APKSIM_HOME), so this never touches another folder's standbys. In CI the image's own, in a
# container run with --init (a standby is not this script's child). On a Mac, memory pressure above normal makes
# standbys quit, which this check would report: run it there only on a Mac with memory to spare.
set -euo pipefail
STATE="$1" APKSIM="${2:-apksim}" ROUNDS="${3:-8}"
mkdir -p "$STATE"
STATE="$(cd "$STATE" && pwd -P)"
export APKSIM_HOME="$STATE"
[[ "$(uname)" == Linux ]] && export APKSIM_STANDBY=1
LAUNCHER="$(python3 -c 'import os, shutil, sys; print(os.path.realpath(shutil.which(sys.argv[1]) or sys.argv[1]))' "$APKSIM")"
ROOT="$(dirname "$LAUNCHER")"
CLIENT="$ROOT/work/runtime/apksim-client"
KEY="$ROOT"; [[ "$STATE" != "$ROOT/work" ]] && KEY="$ROOT:$STATE"
SOCK="$("$CLIENT" sock "$KEY" "" 1)"
trap '"$LAUNCHER" --stop-standbys >/dev/null 2>&1 || true' EXIT

# The slot's standby JVMs (a booting or waiting standby's command line names its socket).
jvms() { pgrep -f -- "-Dapksim.standby=$SOCK( |$)" || true; }
answers() {
  python3 - "$SOCK" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX)
try:
    s.connect(sys.argv[1])  # connect only, as standby-pool-check.sh's probe: the standby goes on waiting
    print("yes")
except OSError:
    print("no")
finally:
    s.close()
PY
}
state() {
  local pid="" alive=no
  [[ -f "$SOCK.pid" ]] && pid="$(cat "$SOCK.pid" 2>/dev/null || true)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && alive=yes
  echo "jvms=[$(jvms | tr '\n' ' ')] pid=${pid:-none} alive=$alive socket=$(answers)"
}

for r in $(seq 1 "$ROUNDS"); do
  "$LAUNCHER" --stop-standbys >/dev/null
  deadline=$((SECONDS + 30))
  while [[ -n "$(jvms)" ]]; do
    ((SECONDS < deadline)) || { echo "standby-race-check: round $r: a standby did not stop: $(state)" >&2; exit 1; }
    sleep 0.2
  done
  # Spawners 1 ms apart, timed in one process (a `sleep` per spawner would add more jitter than the window), then how
  # many JVMs booted for the slot at once, at most, over the next 3 s.
  most="$(python3 - "$LAUNCHER" "$SOCK" <<'PY'
import subprocess, sys, time
launcher, sock = sys.argv[1], sys.argv[2]
t0, procs = time.monotonic(), []
for i in range(11):
    while time.monotonic() < t0 + i * 0.001:
        pass
    procs.append(subprocess.Popen([launcher, "--spawn-standby", "", "1"]))
for p in procs:
    p.wait()
most, end = 0, time.monotonic() + 3
while time.monotonic() < end:
    out = subprocess.run(["pgrep", "-f", "--", f"-Dapksim.standby={sock}( |$)"], capture_output=True, text=True).stdout
    most = max(most, len(out.split()))
    time.sleep(0.05)
print(most)
PY
)"
  # Settled: one JVM, its pid in the file, its socket answering. A displaced one quits within 2 s of its boot.
  deadline=$((SECONDS + 120)) ok=0
  while ((SECONDS < deadline)); do
    j="$(jvms)"
    if [[ "$(echo "$j" | grep -c .)" == 1 && -f "$SOCK.pid" && "$(cat "$SOCK.pid")" == "$j" && "$(answers)" == yes ]]; then
      sleep 4
      j2="$(jvms)"
      [[ "$j2" == "$j" && "$(cat "$SOCK.pid" 2>/dev/null)" == "$j" && "$(answers)" == yes ]] && { ok=1; break; }
    fi
    sleep 0.5
  done
  ((ok)) || { echo "standby-race-check: round $r ($most booted at once): not one reachable standby after 120 s: $(state)" >&2; exit 1; }
  echo "round $r: one standby, reachable ($most booted at once; $(state))"
done
echo "standby-race-check: $ROUNDS rounds of 11 spawns at once each left exactly one reachable standby"

# A .pid that goes while a spawner reads it (a standby taking a launch or quitting, another spawn's clean-up): the
# spawner must go on (exit 0), not end at its read with nothing started. A toggler creates and removes the slot's .pid
# (a live process's pid) as fast as it can while spawns run one after another; the standbys they start run
# /bin/true for a JVM (APKSIM_JAVA), so nothing boots. Before the read was a builtin about a quarter of spawns failed.
"$LAUNCHER" --stop-standbys >/dev/null
sleep 600 & LIVE=$!
( end=$((SECONDS + 60)); while ((SECONDS < end)); do echo "$LIVE" > "$SOCK.pid"; rm -f "$SOCK.pid"; done ) & TOGGLER=$!
failed=0
for _ in $(seq 1 300); do
  APKSIM_JAVA=/bin/true "$LAUNCHER" --spawn-standby "" 1 >/dev/null 2>&1 || failed=$((failed + 1))
done
kill "$TOGGLER" "$LIVE" 2>/dev/null || true
wait "$TOGGLER" "$LIVE" 2>/dev/null || true
rm -f "$SOCK" "$SOCK.pid"
((failed == 0)) || { echo "standby-race-check: $failed of 300 spawns failed while the slot's .pid came and went" >&2; exit 1; }
echo "standby-race-check: 300 spawns while the slot's .pid came and went all went on (exit 0)"
