#!/bin/bash
# An app's other processes (docs/internals/app-processes.md, issue 877): the fixture in testapks/process-fixture checks,
# from its default process, what a device guarantees across an app's processes, and logs each. Run here with --processes
# declared and a saved launch option that only the launch itself may take, where all must pass. A permission granted and
# revoked later, changes to the device (theme, locale, network, settings...) and one that --broadcast sends must reach the other process, and no process may be left once the app has quit.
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
for _ in $(seq 1 720); do
  grep -q "Processes: DONE" "$LOG" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.25
done
grep -oE "Processes: (PASS|FAIL|DONE).*" "$LOG" | sed 's/^Processes: //'
FAILED=0
grep -qE "Processes: DONE ([0-9]+)/\1$" "$LOG" || { FAILED=1; echo "--- log"; tail -40 "$LOG"; }
PORT="$(sed -nE 's/^\[apksim\] control port ([0-9]+).*/\1/p' "$LOG" | head -1)"
reaches() {  # NAME, COMMAND, what the fixture's line must have, which line (CAMERA in :remote)
  python3 "$HERE/drive.py" "$PORT" "$2" > /dev/null
  local LAST=""
  for _ in $(seq 1 80); do
    LAST="$(grep "${4:-CAMERA in :remote}" "$LOG" | tail -1)"
    [[ "$LAST" == *"$3"* ]] && break
    sleep 0.25
  done
  if [[ "$LAST" == *"$3"* ]]; then echo "PASS $1 reaches the other process"
  else FAILED=1; echo "FAIL $1: $LAST"; fi
}
for _ in $(seq 1 20); do python3 "$HERE/drive.py" "$PORT" "jobs" | grep -q " running" && break; sleep 0.25; done
JOBS="$(python3 "$HERE/drive.py" "$PORT" "tabshell full $(printf 'dumpsys jobscheduler' | base64)" | sed -nE 's/.*-> ok 0 (.*)/\1/p' | base64 -d)"
if [[ "$(grep -c "Service: .*RemoteJob" <<< "$JOBS") $(grep -c "Tracking: RUNNING" <<< "$JOBS")" == "2 1" && "$JOBS" == *"Namespace: apart"* ]]; then echo "PASS dumpsys tells a running job from one with its number in another namespace"
else FAILED=1; echo "FAIL dumpsys jobscheduler: $JOBS"; fi
reaches "a revoked permission" "permission revoke CAMERA" ":remote false"
reaches "a granted permission" "permission grant CAMERA" ":remote true"
DEVICE="DEVICE in :remote"
reaches "the dark theme" "appearance dark" "remote dark " "$DEVICE"
reaches "the locale" "locale fr-FR" " fr-FR " "$DEVICE"
reaches "the font scale" "fontscale 1.3" " font=1.3 " "$DEVICE"
reaches "the time zone" "timezone Asia/Tokyo" " zone=Asia/Tokyo " "$DEVICE"
reaches "the animation scale" "animscale 0" " anim=0.0 " "$DEVICE"
reaches "the clock" "clock 2031-01-02T03:04:05Z" " year=2031" "$DEVICE"
reaches "going offline" "network offline" " network=off " "$DEVICE"
reaches "settings put" "tabshell full $(printf 'settings put global process_check 5' | base64)" " setting=5 " "$DEVICE"
python3 "$HERE/drive.py" "$PORT" "sensor steps 5" "sensor steps +7" "sensor tilt +10 20" > /dev/null
BIOMETRICS="$(python3 "$HERE/drive.py" "$PORT" "biometrics auto" "biometrics unenroll" "biometrics enroll" 2>&1)"
sleep 1
if grep -q "remote\] .*control .*sensor steps 12$" "$LOG"; then echo "PASS a step count that was added to reaches the other process"
else FAILED=1; echo "FAIL steps: $(grep "sensor steps" "$LOG" | tail -3)"; fi
if grep -q "remote\] .*control .*sensor tilt +10 20$" "$LOG"; then echo "PASS a tilt with a sign reaches it as it is"
else FAILED=1; echo "FAIL tilt: $(grep "sensor tilt" "$LOG" | tail -3)"; fi
REMOTE="$(sed -nE 's/^\[apksim\] process [^ ]*:remote started, pid ([0-9]+),.*/\1/p' "$LOG" | tail -1)"
kill -9 "$REMOTE"  # the watcher's binding starts it again
WANT="zone=Asia/Tokyo anim=0.0 setting=5 network=off year=2031"
for _ in $(seq 1 240); do
  LAST="$(grep "DEVICE at start" "$LOG" | tail -1)"
  [[ "$LAST" == *"$WANT"* ]] && break
  sleep 0.25
done
if [[ "$LAST" == *"$WANT"* ]]; then echo "PASS a process that starts then has them in Application.onCreate"
else FAILED=1; echo "FAIL a process that starts then has: $LAST"; fi
reaches "the theme, locale and font scale" "ping" "remote dark fr-FR font=1.3 $WANT" "$DEVICE"
for _ in $(seq 1 40); do  # the new process is told of them one by one, as this looks
  [ "$(grep -c "remote\] .*control .*biometrics enroll$" "$LOG")" -lt 2 ] || break
  sleep 0.25
done
if [[ "$BIOMETRICS" == *"error: not supported by the art engine: biometrics"* ]]; then
  # The ART engine's device has no fingerprint reader. It must say so, and tell the other processes nothing.
  if grep -q "remote\] .*control .*biometrics" "$LOG"; then FAILED=1; echo "FAIL a refused biometrics command reached the other process"
  else echo "PASS this engine has no biometrics command, and says so"; fi
elif [ "$(grep -c "remote\] .*control .*biometrics enroll$" "$LOG")" = 2 ] && [ "$(grep -c "remote\] .*control .*biometrics auto$" "$LOG")" = 1 ]; then
  echo "PASS and not an automatic match that an unenroll ended"
else FAILED=1; echo "FAIL biometrics: $(grep "biometrics" "$LOG" | tail -8)"; fi
reaches "a later change" "network online" " network=on " "$DEVICE"
answers() {  # NAME, COMMAND, what the answer must have
  LAST="$(python3 "$HERE/drive.py" "$PORT" "$2" 2>&1)"
  if [[ "$LAST" == *"$3"* ]]; then echo "PASS $1"; else FAILED=1; echo "FAIL $1: $LAST"; fi
}
answers "the other process's jobs are listed" "jobs" "[:remote] 77: .RemoteJob"
answers "one of its jobs runs when asked" "jobs run 77" "[:remote] ran job 77"
peer() { sed -nE "s/.*Processes: PEER $1 ([A-Za-z0-9+/=]+)$/system broadcast \\1/p" "$LOG" | tail -1; }  # another app's, as `apksim os` hands it over
answers "another app's broadcast to an exported receiver of the other process" "$(peer exported)" "ok 1"
reaches "it" "ping" "remote PeerReceiver exported" "PEER in"
sleep 0.5
N="$(grep -c "PEER in .*remote PeerReceiver exported" "$LOG")"
if [ "$N" = 1 ]; then echo "PASS once, not as the ones of its class that are registered there"; else FAILED=1; echo "FAIL it got it $N times"; fi
answers "one to the package is not for its receiver that is not exported" "$(peer package)" "ok 0"
answers "nor one without the permission for one that asks for it" "$(peer guarded)" "ok 0"
# The end of airplane mode gives the conditions from before it back, and does nothing where it is not on: a process that
# starts after either must find conditions, not `airplane-off`, which are none.
AIRPLANE_OFF="tabshell full $(printf 'cmd connectivity airplane-mode disable' | base64)"
python3 "$HERE/drive.py" "$PORT" "network 3g" "network offline" "$AIRPLANE_OFF" "$AIRPLANE_OFF" > /dev/null
reaches "the end of airplane mode" "ping" " network=on " "$DEVICE"
STARTS="$(grep -c "DEVICE at start" "$LOG")"
kill -9 "$(sed -nE 's/^\[apksim\] process [^ ]*:remote started, pid ([0-9]+),.*/\1/p' "$LOG" | tail -1)"
for _ in $(seq 1 240); do
  [[ "$(grep -c "DEVICE at start" "$LOG")" -gt "$STARTS" ]] && break
  sleep 0.25
done
LAST="$(grep "DEVICE at start" "$LOG" | tail -1)"
if [[ "$(grep -c "DEVICE at start" "$LOG")" -gt "$STARTS" && "$LAST" == *" network=on "* ]]; then echo "PASS a process starts after airplane mode was turned off"
else FAILED=1; echo "FAIL no process starts after airplane mode was turned off: $LAST"; grep "unknown network profile" "$LOG" | tail -1; fi
if [[ "$(grep -c "remote\] .*control .*network 3g$" "$LOG")" -ge 2 ]]; then echo "PASS the conditions from before airplane mode reach the other process"
else FAILED=1; echo "FAIL conditions after airplane mode: $(grep "remote\] .*control .*network" "$LOG" | tail -5)"; fi
IMPORTANCE="IMPORTANCE in :remote"
reaches "going home" "home" "dev.apksim.processes=400, dev.apksim.processes:remote=300" "$IMPORTANCE"
LINE="$(wc -l < "$LOG")"
REMOTE_PID="$(sed -nE 's/^\[apksim\] process dev\.apksim\.processes:remote started, pid ([0-9]+),.*/\1/p' "$LOG" | tail -1)"
kill -9 "$REMOTE_PID" 2>/dev/null || true
REATTACHED=""
for _ in $(seq 1 240); do
  REATTACHED="$(tail -n +"$((LINE + 1))" "$LOG" | sed -n '/REATTACHED :remote/,$p' | grep "$IMPORTANCE" | tail -1)"
  [[ "$REATTACHED" == *"dev.apksim.processes=400, dev.apksim.processes:remote=300"* ]] && break
  sleep 0.25
done
if [[ "$REATTACHED" == *"dev.apksim.processes=400, dev.apksim.processes:remote=300"* ]]; then
  echo "PASS a child attaching behind home sees cached importance"
else
  FAILED=1; echo "FAIL child attaching behind home: $REATTACHED"
fi
reaches "resuming from home" "resume" "dev.apksim.processes=100, dev.apksim.processes:remote=300" "$IMPORTANCE"
reaches "locking the screen" "lock" "dev.apksim.processes=325, dev.apksim.processes:remote=300" "$IMPORTANCE"
reaches "unlocking the screen" "unlock" "dev.apksim.processes=100, dev.apksim.processes:remote=300" "$IMPORTANCE"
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
