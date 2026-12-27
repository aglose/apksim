#!/bin/bash
# An app's other processes (docs/internals/app-processes.md, issue 877): the fixture in testapks/process-fixture checks,
# from its default process, what a device guarantees across an app's processes, and logs each. Run here with --processes
# declared and a saved launch option that only the launch itself may take, where all must pass. A permission granted and
# revoked later, changes to the device (theme, locale, network, settings...) and one that --broadcast sends must reach the other process, and no process may be left once the app has quit.
# Usage: app-processes-check.sh [FIXTURE_APK]     (APKSIM=LAUNCHER, a built checkout's by default; ACTIVITIES_HERE=1 for an
# engine that runs every activity in the default process, as art-processes-check.py has it: the checks of theirs are left out)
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
  --broadcast "dev.apksim.processes.SHELL;es:text=sent" ${ACTIVITIES_HERE:+--ez activities_here true} "$APK" > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 720); do
  grep -q "Processes: DONE" "$LOG" && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.25
done
grep -oE "Processes: (PASS|FAIL|DONE).*" "$LOG" | sed 's/^Processes: //'
FAILED=0
grep -qE "Processes: DONE ([0-9]+)/\1$" "$LOG" || { FAILED=1; echo "--- log"; tail -40 "$LOG"; }
kill -0 "$PID" 2>/dev/null || { echo "app-processes-check: FAILED, the app has ended"; exit 1; }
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
python3 "$HERE/drive.py" "$PORT" "biometrics auto" "biometrics unenroll" "biometrics enroll" > /dev/null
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
if [ "$(grep -c "remote\] .*control .*biometrics enroll$" "$LOG")" = 2 ] && [ "$(grep -c "remote\] .*control .*biometrics auto$" "$LOG")" = 1 ]; then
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
if [ -z "${ACTIVITIES_HERE:-}" ]; then  # to OTHERS=
# autofill off: the other processes look for their own activities' sign-ins.
python3 "$HERE/drive.py" "$PORT" "autofill off" "wait 1000" > /dev/null
if grep -q "remote\] .*control .*autofill off$" "$LOG"; then echo "PASS autofill off reaches the other process"; else FAILED=1; echo "FAIL autofill off stays here"; fi
# An activity that runs in :web, on the app's screen: its picture, and what the user does there.
am() { echo "tabshell full $(printf "am start -n dev.apksim.processes/.$1" | base64 | tr -d '\n')"; }
web() {  # NAME, COMMAND ("" for none), what a line of the fixture's activity must say after it
  local from; from="$(wc -l < "$LOG")"
  [ -z "$2" ] || python3 "$HERE/drive.py" "$PORT" "$2" > /dev/null
  for _ in $(seq 1 240); do
    tail -n "+$((from + 1))" "$LOG" | grep -qF "Processes: WEB $3" && { echo "PASS $1"; return; }
    sleep 0.25
  done
  FAILED=1; echo "FAIL $1:"; tail -n "+$((from + 1))" "$LOG" | grep "Processes: WEB" | tail -5
}
colour() {  # of FILE's pixel at X, Y
  PYTHONPATH="$HERE" python3 -c 'import sys; from png_pixels import read_png; print("%02x%02x%02x" % read_png(sys.argv[1])[2](int(sys.argv[2]), int(sys.argv[3]))[:3])' "$CONFIG/$1.png" "$2" "$3"
}
pixel() {  # NAME, X, Y, the colour there
  local at
  for _ in $(seq 1 40); do
    python3 "$HERE/drive.py" "$PORT" "shot $CONFIG/web.png" > /dev/null
    at="$(colour web "$2" "$3")"
    [[ "$at" == "$4" ]] && { echo "PASS $1"; return; }
    sleep 0.25
  done
  FAILED=1; echo "FAIL $1: $at, not $4"
}
shows() {  # NAME, the last importances :remote sees
  for _ in $(seq 1 60); do
    LAST="$(grep "$IMPORTANCE" "$LOG" | tail -1)"
    [[ "$LAST" == *"$2"* ]] && { echo "PASS $1"; return; }
    sleep 0.25
  done
  FAILED=1; echo "FAIL $1: $LAST"
}
python3 "$HERE/drive.py" "$PORT" "settle" "shot $CONFIG/main.png" > /dev/null
MAIN="$(colour main 20 1700)"
web "an activity of another process starts" "$(am WebActivity)" "WebActivity resumed"
pixel "and is on the screen" 400 900 3366cc
shows "each process hears that it is in front" "dev.apksim.processes=400, dev.apksim.processes:remote=300, dev.apksim.processes:web=100"
answers "it is the one in front" "stack" "dev.apksim.processes.WebActivity=resumed; dev.apksim.processes.MainActivity=stopped"
web "a tap reaches it" "tap 300 900" "WebActivity touch ACTION_UP 1 at 300,900"
web "two fingers do" "pinch 400 900 100 300" "WebActivity touch ACTION_POINTER_UP(0) 2 at 250,900"
web "the wheel does" "wheel 400 900 2" "WebActivity wheel 2.0"
web "typed text does" "type hé 1" "WebActivity text hé 1"
web "a key does" "key DEL" "WebActivity text hé "
web "Home stops it, and its process is then in the background" "home" "WebActivity is behind, importance 400"
shows "and each process hears that" "dev.apksim.processes=400, dev.apksim.processes:remote=300, dev.apksim.processes:web=400"
web "and the way back resumes it" "resume" "WebActivity resumed"
web "another theme makes it anew there, with what was typed" "appearance light" "WebActivity text hé "
web "Back ends it" "back" "WebActivity destroyed"
shows "each process hears that it has none any more" "dev.apksim.processes=100, dev.apksim.processes:remote=300, dev.apksim.processes:web=300"
pixel "and the one below is on the screen" 20 1700 "$MAIN"
web "a dialog of another process opens" "$(am WebDialog)" "WebDialog resumed"
pixel "and is on the screen" 411 800 3366cc
DIALOG="$(colour web 20 1700) $(colour web 20 10)"  # there, and behind the status bar
if [[ "$DIALOG" != *000000* && "$DIALOG" != "$MAIN"* ]]; then echo "PASS with the one below, dimmed, around it"
else FAILED=1; echo "FAIL around the dialog: $DIALOG, the one below is $MAIN"; fi
web "Back ends that" "back" "WebDialog destroyed"
python3 "$HERE/drive.py" "$PORT" "$(am WebActivity)" "wait 1500" "$(am WebDialog)" "wait 1500" "home" "wait 1000" "resume" "wait 1500" > /dev/null
web "a dialog over another activity of that process is on top after Home and back" "tap 411 800" "WebDialog touch ACTION_UP 1 at 411,800"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" > /dev/null
FROM="$(wc -l < "$LOG")"
web "one that takes long to pause starts" "$(am "WebActivity --es do slow")" "WebActivity resumed"
web "and one of the default process over it" "$(am AnswerActivity)" "AnswerActivity created"
first() {  # NAME, two lines of the activities: which one came first since FROM
  LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "$2|$3" | head -2 | tr '\n' ' ')"
  if [[ "$LAST" == "$2 $3 "* ]]; then echo "PASS $1"; else FAILED=1; echo "FAIL $1: $LAST"; fi
}
first "which is made once the first has paused" "WebActivity paused" "AnswerActivity created"
python3 "$HERE/drive.py" "$PORT" "wait 1500" "back" "settle" > /dev/null
python3 "$HERE/drive.py" "$PORT" "$(am HereDialog)" "wait 500" "$(am "WebActivity --es do slow")" "wait 1500" > /dev/null
FROM="$(wc -l < "$LOG")"
web "the one below resumes when it ends" "back" "HereDialog resumed"
first "once it has paused" "WebActivity paused" "HereDialog resumed"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "$(am WebActivity)" "wait 1500" > /dev/null
web "a dialog of the default process takes the focus from it" "$(am HereDialog)" "WebActivity focus false"
web "and gives it back" "back" "WebActivity focus true"
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "$(am "WebActivity --es do dialog\ behind")" "wait 1000" "$(am HereDialog)" "wait 1500" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "WebActivity dialog .*" | tr '\n' ' ')"
if [[ "$LAST" == *"dialog shown"* && "$LAST" != *"focus true"* ]]; then echo "PASS nor does a dialog it shows behind that take it"
else FAILED=1; echo "FAIL a dialog behind another process's: $LAST"; fi
web "until its activity is in front" "back" "WebActivity dialog focus true"
python3 "$HERE/drive.py" "$PORT" "back" "wait 300" "back" "wait 500" "$(am HereDialog)" "wait 500" "$(am WebActivity)" "wait 1500" > /dev/null
web "one that a start clears off the stack knows that as it pauses" "$(am "HereDialog -f 0x24000000")" "WebActivity is finishing as it pauses"
python3 "$HERE/drive.py" "$PORT" "wait 500" "back" "wait 500" > /dev/null
python3 "$HERE/drive.py" "$PORT" "$(am "AnswerActivity --es stay 1")" "wait 1000" > /dev/null
web "one over the default process's puts that in the background" "$(am WebActivity)" "AnswerActivity is behind, importance 400"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "a process whose activity in front has finished is in the background" "$(am "WebActivity --es do finish")" "WebActivity is gone, importance 400"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am "WebActivity --es do slow")" "wait 1500" > /dev/null
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "home" "resume" "$(am HereDialog)" "wait 1500" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "WebActivity (paused|resumed)|HereDialog resumed" | tr '\n' ' ')"
if [[ "$LAST" == "WebActivity paused WebActivity resumed WebActivity paused HereDialog resumed "* ]]; then echo "PASS a start waits for the last pause, not for the stop before it"
else FAILED=1; echo "FAIL the pause after a slow stop: $LAST"; fi
web "one that is slow to draw starts" "$(am "WebDialog --es do late")" "WebDialog resumed"
web "a touch before its first picture goes to what is on the screen" "tap 411 800" "HereDialog touch ACTION_UP"
python3 "$HERE/drive.py" "$PORT" "wait 3000" > /dev/null
web "and to it once it is there" "tap 411 800" "WebDialog touch ACTION_UP 1 at 411,800"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "touches go through a window that takes none" "$(am "WebDialog --es do through")" "WebDialog resumed"
web "to the default process's below" "tap 411 800" "HereDialog touch ACTION_UP"
web "and the wheel does" "wheel 411 800 2" "HereDialog wheel 2.0"
python3 "$HERE/drive.py" "$PORT" "type solid" "settle" > /dev/null
web "until it takes them" "tap 411 800" "WebDialog touch ACTION_UP 1 at 411,800"
python3 "$HERE/drive.py" "$PORT" "type beside" "settle" > /dev/null
web "one that is not touch modal leaves those beside it" "tap 100 200" "HereDialog touch ACTION_UP"
web "which it hears of" "tap 100 200" "WebDialog touch ACTION_OUTSIDE"
web "and has its own" "tap 411 800" "WebDialog touch ACTION_UP 1 at 411,800"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "back" "settle" "$(am "WebActivity --es do see\ through")" "wait 1500" > /dev/null
pixel "one that takes a see-through theme as it is made shows the one below" 20 900 "$(colour main 20 900)"
answers "which is paused, not stopped" "stack" "MainActivity=paused"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "$(am WebDialog)" "wait 1000" "shot $CONFIG/one.png" "$(am "WebActivity --es do see\ through")" "wait 1000" > /dev/null
pixel "and one of its own process once" 20 900 "$(colour one 20 900)"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am WebActivity)" "wait 1000" > /dev/null
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "type busy and more" "wait 200" "$(am WebDialog)" "wait 1500" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "has as it pauses: .*" | head -1)"
if [[ "$LAST" == "has as it pauses: busy and more." ]]; then echo "PASS an activity has the text sent before a launch as it pauses"
else FAILED=1; echo "FAIL the text sent before a launch: $LAST"; fi
python3 "$HERE/drive.py" "$PORT" "type beside" "settle" > /dev/null
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "tap 100 200" "wait 500" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "Web[A-Za-z]+ touch ACTION_(OUTSIDE|UP)" | tr '\n' ' ')"
if [[ "$LAST" == "WebDialog touch ACTION_OUTSIDE WebActivity touch ACTION_UP " ]]; then echo "PASS a window over one of its own process hears once of a touch beside it"
else FAILED=1; echo "FAIL a touch beside a window over one of its own process: $LAST"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am WebDialog)" "wait 1000" "type hidden" > /dev/null
pixel "a window that hides itself leaves the one below" 20 1700 "$MAIN"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "$(am HereDialog)" "wait 500" > /dev/null
python3 "$HERE/drive.py" "$PORT" "back" "settle" "$(am "HereDialog -f 0x40000000")" "wait 500" "$(am "WebActivity --es do see\ through")" "wait 1500" > /dev/null
answers "a no-history activity stays under one that takes a see-through theme" "stack" "HereDialog=paused"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am "HereDialog -f 0x40000000")" "wait 500" "$(am WebActivity)" "wait 1500" > /dev/null
answers "and finishes under one that covers it" "stack" "WebActivity=resumed; dev.apksim.processes.WebDialog=stopped; dev.apksim.processes.MainActivity"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "$(am "WebActivity --es do ask\ behind")" "wait 1500" > /dev/null
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "$(am "AnswerActivity --es stay 1")" "wait 1500" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "WebActivity (restarts|has the result.*)" | tr '\n' ' ')"
if [[ "$LAST" == "WebActivity has the result while stopped " ]]; then echo "PASS an activity that stays behind another gets a result without starting"
else FAILED=1; echo "FAIL a result behind another activity: $LAST"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am HereDialog)" "wait 500" > /dev/null
FROM="$(wc -l < "$LOG")"
web "a redirect of another process leads back to the one below" "$(am "WebActivity --es do redirect")" "HereDialog resumed"
first "which hears of it before it resumes" "HereDialog new intent" "HereDialog resumed"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am "WebActivity --es do only\ dialog")" > /dev/null
pixel "a dialog of one that hides its own window is on the screen" 400 900 3366cc
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "$(am WebActivity)" "wait 1000" "back" "wait 500" > /dev/null
python3 "$HERE/drive.py" "$PORT" "$(am "HereDialog --es two 1")" "wait 1500" > /dev/null
answers "one that covers the default process's under a see-through one of its own process stops that" "stack" "MainActivity=stopped"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" > /dev/null
pixel "and is on the screen without that" 400 900 3366cc
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "$(am "WebActivity --es do turn\ see\ through")" "wait 1000" "$(am "WebActivity --es do see\ through")" "wait 1500" > /dev/null
answers "one that turns see-through under another of its process shows the one below" "stack" "MainActivity=paused"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "back" "wait 500" "$(am "HereDialog --es two dialogs")" "wait 1500" > /dev/null
web "one with only a dialog, first shown under another of its process, takes the touches beside that" "tap 100 200" "WebActivity dialog touch ACTION_UP"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "back" "wait 500" "back" "wait 500" "$(am HereDialog)" "wait 500" "$(am "WebActivity --es do turn\ see\ through")" "wait 1000" "$(am WebDialog)" "wait 1500" "type beside" "wait 500" > /dev/null
web "one that takes no touches any more under another of its process lets them through" "tap 100 200" "HereDialog touch ACTION_UP"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "back" "wait 500" "$(am "WebActivity --es do see\ through,\ then\ hidden")" "wait 1000" "$(am "WebDialog --es do beside")" "wait 1500" > /dev/null
web "and so does one that has hidden itself there" "tap 100 200" "HereDialog touch ACTION_UP"
python3 "$HERE/drive.py" "$PORT" "$(am "HereDialog -f 0x24000000")" "wait 500" "back" "wait 500" "$(am "WebActivity --es do slow")" "wait 1500" > /dev/null
FROM="$(wc -l < "$LOG")"
python3 "$HERE/drive.py" "$PORT" "type over" "wait 150" "$(am HereDialog)" "wait 1500" > /dev/null
first "one that finishes as another starts is paused before that one is made" "WebActivity paused" "HereDialog resumed"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "back" "wait 500" "$(am HereDialog)" "wait 1000" "shot $CONFIG/one.png" "$(am WebDialog)" "wait 1500" > /dev/null
pixel "a dialog over one of another process dims once" 20 900 "$(colour one 20 900)"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" "back" "wait 500" "$(am WebDialog)" "wait 1000" "$(am HereDialog)" "wait 1500" > /dev/null
pixel "and the other way round" 20 900 "$(colour one 20 900)"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" > /dev/null
pixel "nor is it lost when the upper one ends" 20 900 "$(colour one 20 900)"
python3 "$HERE/drive.py" "$PORT" "back" "wait 500" > /dev/null
if [ -r "/proc/$PID/maps" ]; then
  LEFT="$(grep -c "/screen[^/]*\.raw" "/proc/$PID/maps")"
  if [ "$LEFT" = 0 ]; then echo "PASS no picture stays mapped once its activity has ended"; else FAILED=1; echo "FAIL $LEFT pictures are still mapped: $(python3 "$HERE/drive.py" "$PORT" "stack")"; fi
fi
web_pid() { sed -nE 's/^\[apksim\] process dev\.apksim\.processes:web started, pid ([0-9]+),.*/\1/p' "$LOG" | tail -1; }
WEB_PID="$(web_pid)"
if [ -r "/proc/$WEB_PID/maps" ]; then
  LEFT="$(grep -c "/screen[^/]*\.raw" "/proc/$WEB_PID/maps")"
  if [ "$LEFT" = 0 ]; then echo "PASS nor in the other process"; else FAILED=1; echo "FAIL $LEFT pictures are still mapped in the other process"; fi
fi
web "it shows the next one all the same" "$(am WebActivity)" "WebActivity resumed"
pixel "with its picture" 400 900 3366cc
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
kill -9 "$WEB_PID" 2> /dev/null
sleep 1
python3 "$HERE/drive.py" "$PORT" "clipboard set here" > /dev/null
web "a process that starts finds what was copied before" "$(am WebActivity)" "WebActivity starts with copied here"
sleep 1
web "and hears of what is copied then" "clipboard set later" "WebActivity hears of copied later"
python3 "$HERE/drive.py" "$PORT" "type copy" "wait 700" > /dev/null
answers "what is copied there is on the default process's clipboard" "clipboard" "from :web"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
kill -9 "$(web_pid)" 2> /dev/null
sleep 1
web "started again it has that" "$(am WebActivity)" "WebActivity starts with copied from :web"
sleep 1
python3 "$HERE/drive.py" "$PORT" "type copy" "wait 700" > /dev/null
answers "and the first it copies then is there too" "clipboard" "from :web $(web_pid)"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
printf hello > "$CONFIG/picked.txt"
web "one that asks for a file starts" "$(am "WebActivity --es do pick")" "WebActivity resumed"
sleep 1
web "an activity there reads the file that is picked for it" "pick $CONFIG/picked.txt" "WebActivity picked picked.txt 5 text/plain hello"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "apksim's file chooser over one takes the focus from it" "$(am "WebActivity --es do save")" "WebActivity focus false"
FROM="$(wc -l < "$LOG")"
web "Back closes that and gives it the focus" "back" "WebActivity focus true"
sleep 1
if tail -n "+$((FROM + 1))" "$LOG" | grep -q "WebActivity saves to nothing"; then echo "PASS and its answer"; else FAILED=1; echo "FAIL no answer from the chooser"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "an intent changed while the process starts arrives as it was" "$(am "HereDialog --es changes 1")" "WebActivity list [one]"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am WebActivity)" "wait 1500" "type front" "wait 300" > /dev/null
web "an activity there brings the app back from the home screen" "home" "WebActivity resumed"
python3 "$HERE/drive.py" "$PORT" "type remove" "wait 100" > /dev/null
for _ in $(seq 1 40); do kill -0 "$PID" 2> /dev/null || break; sleep 0.25; done
if kill -0 "$PID" 2> /dev/null; then FAILED=1; echo "FAIL the task was not removed: $(python3 "$HERE/drive.py" "$PORT" "stack")"
else echo "PASS and removes the task with those of the default process"; fi
fi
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
if [ -z "${ACTIVITIES_HERE:-}" ]; then
# An app that starts with an activity of another process: its first frame has that one's picture, and the same start again finds it.
APKSIM_CONFIG_DIR="$CONFIG" APKSIM_LOGCAT=1 "$LAUNCHER" --headless --snapshot --processes declared --control auto --data-slots processcheck \
  --no-autofill --anr-timeout 9 --nav-bar off --max-fps 60 \
  --activity dev.apksim.processes.WebActivity --shot "$CONFIG/first.png" "$APK" > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 240); do [ -s "$CONFIG/first.png" ] && break; sleep 0.25; done
sleep 2  # it is in front by now, also where the picture was taken too early
PORT="$(sed -nE 's/^\[apksim\] control port ([0-9]+).*/\1/p' "$LOG" | head -1)"
FIRST="$(colour first 400 900)"
if [[ "$FIRST" == 3366cc ]]; then echo "PASS the first frame of a launch has the picture of another process"
else FAILED=1; echo "FAIL the first frame: $FIRST"; fi
if grep -q "WEB WebActivity draws for a snapshot" "$LOG"; then echo "PASS --snapshot reaches the process that draws it"
else FAILED=1; echo "FAIL --snapshot does not reach the other process"; fi
if grep -q "WEB WebActivity has noAutofill true anrTimeout 9 navBar off maxFps 60" "$LOG"; then echo "PASS nor do its other options stay behind, --no-autofill above all"
else FAILED=1; echo "FAIL options: $(grep "WebActivity has noAutofill" "$LOG" | tail -1)"; fi
web "text that starts it again is typed" "type again" "WebActivity text again"
python3 "$HERE/drive.py" "$PORT" "wait 1000" > /dev/null
MADE="$(grep -c "WEB WebActivity created" "$LOG")"
if [ "$MADE" = 1 ]; then echo "PASS the same start again finds its task"; else FAILED=1; echo "FAIL $MADE were made"; fi
kill "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
ends() {  # NAME, the activity, the launch's status, what the log must say
  APKSIM_CONFIG_DIR="$CONFIG" "$LAUNCHER" --headless --processes declared --data-slots processcheck --activity "dev.apksim.processes.$2" \
    --timeout 60 --no-relaunch-on-exit "${@:5}" "$APK" > "$LOG" 2>&1 &
  PID=$!
  wait "$PID"
  local status=$?
  if [ "$status" = "$3" ] && grep -q "$4" "$LOG"; then echo "PASS $1"; else FAILED=1; echo "FAIL $1: status $status, $(grep "^\[apksim\] \(exit\|restart\)" "$LOG" | tail -2)"; fi
}
ends "a crash in the process of the only activity ends the run as one in the default process does" CrashActivity 10 "exit 10: process dev.apksim.processes:web ended with 10 (it crashed" --exit-after-first-frame
ends "a start is not lost when the one that asked for it kills the default process" RestartActivity 137 "restart: the app started .MainActivity"
fi
if [[ "$FAILED" == 0 ]]; then echo "app-processes-check: ALL PASSED"; else echo "app-processes-check: FAILED"; exit 1; fi
