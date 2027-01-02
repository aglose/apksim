#!/bin/bash
# An app's other processes (docs/internals/app-processes.md, issue 877): the fixture in testapks/process-fixture checks,
# from its default process, what a device guarantees across an app's processes, and logs each. Run here with --processes
# declared and a saved launch option that only the launch itself may take, where all must pass. A permission granted and
# revoked later, changes to the device (theme, locale, network, settings...) and one that --broadcast sends must reach the other process, and no process may be left once the app has quit.
# Usage: app-processes-check.sh [FIXTURE_APK]     (APKSIM=LAUNCHER, a built checkout's by default; ART_ENGINE=1
# runs the same in-app activity tests and leaves the driver and screenshot checks to art-processes-check.py)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
LAUNCHER="${APKSIM:-$ROOT/apksim}"
APK="${1:-$ROOT/testapks/process-fixture/process-fixture.apk}"
LOG="$(mktemp)"
CONFIG="$(mktemp -d)"
trap 'kill "$PID" 2>/dev/null; rm -rf "$LOG" "$CONFIG"' EXIT
echo "--fresh" > "$CONFIG/defaults.conf"  # emptied again as another process starts, the data would go under the app
APKSIM_CONFIG_DIR="$CONFIG" APKSIM_LOGCAT=1 "$LAUNCHER" --headless --network-inspect --processes declared --permissions grant --clock 2024-02-03T04:05:06Z --control auto --data-slots processcheck \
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
python3 "$HERE/drive.py" "$PORT" "network exchanges" "network rule list" > /dev/null  # questions: no conditions for the others
reaches "settings put" "tabshell full $(printf 'settings put global process_check 5' | base64)" " setting=5 " "$DEVICE"
python3 "$HERE/drive.py" "$PORT" "sensor steps 5" "sensor steps +7" "sensor tilt +10 20" > /dev/null
python3 "$HERE/drive.py" "$PORT" "biometrics auto" "biometrics unenroll" "biometrics enroll" > /dev/null
python3 "$HERE/drive.py" "$PORT" \
  "bluetooth connect 00:11:22:33:44:55 profiles=none uuids=1101 name=Kitchen Scale" "bluetooth connect 00:11:22:33:44:66 battery=70 name=Buds" \
  "bluetooth disconnect 00:11:22:33:44:55" "bluetooth battery 00:11:22:33:44:66 60" > /dev/null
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
SCALE="bluetooth pair 00:11:22:33:44:55 profiles=none class=1f00 uuids=00001101-0000-1000-8000-00805f9b34fb name=Kitchen Scale"
devices() { grep -q "remote\] .*control .*$SCALE" "$LOG" && grep -q "remote\] .*control .*bluetooth connect 00:11:22:33:44:66 .*battery=60 name=Buds" "$LOG"; }
for _ in $(seq 1 40); do devices && break; sleep 0.25; done  # told after the biometrics, a line for each
if devices; then
  echo "PASS and the Bluetooth devices as they are now"
else FAILED=1; echo "FAIL bluetooth: $(grep "bluetooth" "$LOG" | tail -8)"; fi
if grep -q "remote\] .*control .*network \(exchanges\|rule\)" "$LOG"; then FAILED=1; echo "FAIL a question about the network is told to the other process as its conditions"
else echo "PASS a question about the network stays with the process asked"; fi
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
if [ -z "${ART_ENGINE:-}" ]; then  # to OTHERS=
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
python3 "$HERE/drive.py" "$PORT" "$(am WebActivity)" "wait 1500" "$(am "AnswerActivity --es stay 1")" "wait 1000" > /dev/null
intent() {  # NAME, COMMAND, what a line of WebActivity must say after it, what it logs until then of its start and the new intent
  FROM="$(wc -l < "$LOG")"
  web "$1" "$2" "WebActivity $3"
  LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "WEB WebActivity (restarts|new intent|resumed)" | cut -d ' ' -f 3- | tr '\n' ' ')"
  if [[ "$LAST" == "$4 "* ]]; then echo "PASS in order"; else FAILED=1; echo "FAIL in order: $LAST, not $4"; fi
}
intent "a stopped one comes back for an intent" "$(am "WebActivity -f 0x24000000 --es text back\ to")" "resumed" "restarts new intent resumed"
python3 "$HERE/drive.py" "$PORT" "wait 1500" "$(am WebActivity)" "wait 1500" "type later" "wait 300" > /dev/null
intent "one that starts itself behind the home screen has the intent while it is stopped" "home" "new intent" "new intent"
python3 "$HERE/drive.py" "$PORT" "wait 1500" "resume" "settle" > /dev/null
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
ordered() {  # PATTERN: the lines of the activities since FROM that match, by the time in them, as another process's can be late in the log
  tail -n "+$((FROM + 1))" "$LOG" | grep -oE "($1) at [0-9]+" | sed -E 's/^(.*) at ([0-9]+)$/\2 \1/' | sort -s -n -k 1,1 | cut -d ' ' -f 2- | tr '\n' ' '
}
first() {  # NAME, two lines of the activities: which one came first since FROM
  for _ in $(seq 1 40); do
    LAST="$(ordered "$2|$3")"
    [[ "$LAST" == *"$2 "* && "$LAST" == *"$3 "* ]] && break
    sleep 0.25
  done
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
python3 "$HERE/drive.py" "$PORT" "$(am "HereDialog --es keys through")" "wait 1000" > /dev/null
web "one that takes no keys leaves them to it" "type under" "WebActivity text under"
python3 "$HERE/drive.py" "$PORT" "$(am "HereDialog -f 0x20000000")" "wait 700" > /dev/null  # it ends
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
LAST="$(ordered "WebActivity (paused|resumed)|HereDialog resumed")"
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
answers "uiautomator dumps no tree of a process that shows no window" "tabshell full $(printf 'uiautomator dump /sdcard/none.xml' | base64)" "ok 1"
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
if [[ -z "$LAST" ]]; then echo "PASS an activity that stays behind another neither starts for a result nor hears of it"
else FAILED=1; echo "FAIL a result behind another activity: $LAST"; fi
python3 "$HERE/drive.py" "$PORT" "back" "wait 1000" > /dev/null
LAST="$(tail -n "+$((FROM + 1))" "$LOG" | grep -oE "WebActivity (restarts|has the result.*|resumed)" | tr '\n' ' ')"
if [[ "$LAST" == "WebActivity restarts WebActivity has the result while stopped WebActivity resumed"* ]]; then echo "PASS it hears of it once it starts again"
else FAILED=1; echo "FAIL the result behind another activity, once in front: $LAST"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" "$(am HereDialog)" "wait 500" > /dev/null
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
python3 "$HERE/drive.py" "$PORT" "type much" "wait 1500" > /dev/null
web "a copy too large for the others leaves the process connected" "type so" "WebActivity text copymuchso"
answers "and the clipboard there as it was" "clipboard" "from :web $(web_pid)"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
printf hello > "$CONFIG/picked.txt"
web "one that asks for a file starts" "$(am "WebActivity --es do pick")" "WebActivity resumed"
sleep 1
web "an activity there reads the file that is picked for it" "pick $CONFIG/picked.txt" "WebActivity picked picked.txt 5 text/plain hello"
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "apksim's file chooser over one takes the focus from it" "$(am "WebActivity --es do save")" "WebActivity focus false"
answers "and nodes are the chooser's then" "nodes" "web.txt"
FROM="$(wc -l < "$LOG")"
web "Back closes that and gives it the focus" "back" "WebActivity focus true"
sleep 1
if tail -n "+$((FROM + 1))" "$LOG" | grep -q "WebActivity saves to nothing"; then echo "PASS and its answer"; else FAILED=1; echo "FAIL no answer from the chooser"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
web "an intent changed while the process starts arrives as it was" "$(am "HereDialog --es changes 1")" "WebActivity list [one]"
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" > /dev/null
python3 "$HERE/drive.py" "$PORT" "$(am WebDialog)" "wait 1000" > /dev/null

# The commands that read the screen: the process that has it answers.
python3 "$HERE/drive.py" "$PORT" "$(am WebActivity)" > /dev/null
answers "settle waits for its first picture" "settle" "settled in"
answers "nodes are those of the other process" "nodes" 'clickable text="More" role="Button"'
answers "ui find looks there" "ui find text=More" '"count":1'
answers "ui tree is its" "ui tree" '"activity":"dev.apksim.processes.WebActivity"'
for N in $(seq 1 300); do echo mine > "$CONFIG/.views.$N"; done
answers "viewtree writes its views" "viewtree $CONFIG/views" "ok, "
KEPT="$(cat "$CONFIG"/.views.* 2> /dev/null | grep -c mine)"
if [ "$KEPT" = 300 ] && [ "$(ls -A "$CONFIG" | grep -c "^\.views")" = 300 ]; then echo "PASS and leaves the files beside it alone"; else FAILED=1; echo "FAIL $KEPT of 300 files beside viewtree's are left"; fi
rm -f "$CONFIG"/.views.*
if grep -q "Button" "$CONFIG/views"; then echo "PASS where it was asked to"; else FAILED=1; echo "FAIL no buttons in viewtree's file"; fi
answers "uiautomator dumps it" "tabshell full $(printf 'uiautomator dump /sdcard/web.xml' | base64)" "ok 0"
answers "tap-text taps there" "tap-text More" "tapped "
answers "settle waits for what comes of it" "settle" "settled in"
answers "which is there then" "nodes" 'text="More of '
answers "tap-text says what is not there" "tap-text Nowhere" "not found: Nowhere"
answers "the MCP server's tree is of it" "ui-tree mcp" "WebActivity"
answers "and its wait looks there" "wait until --mcp text=Elsewhere timeout=5000" "ok "
python3 "$HERE/drive.py" "$PORT" "tap 400 1700" "type old" "settle" > /dev/null
web "clear-text clears its field" "clear-text" "WebActivity text "
web "replace64 puts another text there" "replace64 $(printf 'new hé' | base64)" "WebActivity text new hé"
REV="$(python3 "$HERE/drive.py" "$PORT" "ui rev" | grep -oE '"rev":[0-9]+' | cut -d: -f2)"
if [ "${#REV}" -gt 9 ]; then echo "PASS its ui revisions are far from the default process's"; else FAILED=1; echo "FAIL ui rev: $REV"; fi
answers "it leads to an activity of the default process" "tap-text Elsewhere" "tapped "
answers "wait sees that come" "wait until text=In dev.apksim.processes timeout=8000" "ok "
answers "ui tree is that one's, whole" "ui tree since=$REV" "AnswerActivity"
python3 "$HERE/drive.py" "$PORT" "back" > /dev/null
answers "wait-tree sees the way back" "wait-tree 5000" "WebActivity"
python3 "$HERE/drive.py" "$PORT" "$(am "WebActivity --es do slow")" "settle" "tap 88 1510" > /dev/null
answers "tap-text goes behind a tap that the other process has yet to do" "tap-text Tapped" "tapped "
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
# Taps around the time that the other process says it is quiet: `settle` answers before one, or after what comes of it (700 ms on).
if LAST="$(python3 - "$PORT" 2>&1 <<'EOF'
import re, socket, sys, threading, time
def connect():
    s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), 30)
    f = s.makefile("rw")
    def ask(command):
        f.write(command + "\n"); f.flush()
        return f.readline().strip(), time.monotonic()
    return ask
settle, other = connect(), connect()
def taps():
    m = re.search(r'text="More of \d+(?: tapped (\d+))?', other("nodes")[0])
    return int(m[1] or 1) if m else 0
within = 0
for late in range(195, 255, 5):
    before, at = taps(), []
    t = threading.Thread(target=lambda: at.extend(settle("settle")))
    t.start()
    time.sleep(late / 1000)
    tapped = other("tap 88 1510")[1]
    t.join()
    if tapped < at[1]:
        within += 1
        if taps() == before: sys.exit(f"a tap after {late} ms: {at[0]}, before what came of it")
    settle("settle")
if not within: sys.exit("no tap came before the answer")
EOF
)"; then echo "PASS settle waits for what comes of a tap while it runs"; else FAILED=1; echo "FAIL settle with a late tap: $LAST"; fi

# The back gesture.
python3 "$HERE/drive.py" "$PORT" "$(am BackActivity)" "settle" > /dev/null
answers "a back gesture gets to one that follows it" "backgesture start 7 900 left" "target=app animated=1"
web "which hears how far it is" "backgesture progress 200 900 0.5" "BackActivity is at 0.5"
web "that it is cancelled" "backgesture cancel" "BackActivity is cancelled"
web "of the next" "backgesture start 9 900 left" "BackActivity starts at 9"
web "and that it is done" "backgesture commit" "BackActivity is done"
answers "one that does not follow it any more has another below it, as the default process knows" "backgesture start 5 900 left" "target=activity animated=0"
web "and gets a plain Back" "backgesture commit" "BackActivity ends it"

# The display.
web "a turn of the display reaches it" "rotate right" "WebActivity is 1782x822 turned 1"
python3 "$HERE/drive.py" "$PORT" "settle" > /dev/null
pixel "and is on the screen" 1700 300 3366cc
web "a turn back does" "rotate left" "WebActivity is 822x1782 turned 0"
web "another size does" "size 500x700" "WebActivity is 1000x1400 turned 0"
web "a folding device does" "device pixel-10-pro-fold" "WebActivity is 2076x2152 turned 0"
web "and its cover display" "fold closed" "WebActivity is 1079x2364 turned 0"
web "one that ends its process starts" "$(am "WebActivity --es do kill")" "WebActivity created in"
for _ in $(seq 1 80); do  # both of its activities go; one that is in front would be brought there, not started
  python3 "$HERE/drive.py" "$PORT" "activity" | grep -q MainActivity && break
  sleep 0.25
done
web "a process that starts then has that display" "$(am WebActivity)" "WebActivity is 1079x2364 turned 0"
web "the phone again" "device phone" "WebActivity is 822x1782 turned 0"

# The system bars, and a permission.
bars() { python3 "$HERE/drive.py" "$PORT" "$1" "settle" > /dev/null; answers "$2" "sysbars" "$3"; }
bars "tap-text Bars" "the bar it hides goes, and the icons are as dark as it asks" "nav=0 darkStatus=1"
bars "swipe 400 1770 400 1500 300" "a swipe brings it back" "nav=48 darkStatus=1"
bars "tap-text Bars" "and it can hide it again" "nav=0 darkStatus=1"
bars "back" "the icons are then as the one below has them" "darkStatus=0"
python3 "$HERE/drive.py" "$PORT" "$(am WebActivity)" "settle" "permission revoke CAMERA" "tap 88 1510" "wait until text=More absent timeout=8000" > /dev/null
answers "wait goes to it behind a tap" "nodes" 'text="More of '
WAITED="$(date +%s%N)"
python3 "$HERE/drive.py" "$PORT" "swipe 400 900 400 700 5000" > /dev/null &
SWIPE=$!
sleep 0.5
answers "but not for longer than it may" "wait until text=Nowhere timeout=1000" "timed out after 1"
WAITED=$((($(date +%s%N) - WAITED) / 1000000))
if [ "$WAITED" -lt 4000 ]; then echo "PASS while a long swipe goes on"; else FAILED=1; echo "FAIL it took $WAITED ms"; fi
wait "$SWIPE"
python3 "$HERE/drive.py" "$PORT" "settle" > /dev/null
web "a permission it asks for is answered" "tap-text Camera" "WebActivity asked 7 android.permission.CAMERA 0 0"
answers "and is the app's" "permission status" "CAMERA"
# `permission policy` is the whole app's, whichever process asks.
reaches "one that is revoked" "permission revoke CAMERA" ":remote false"
answers "the policy of a run without a window can be changed" "permission policy screen" "screen"
python3 "$HERE/drive.py" "$PORT" "tap-text Camera" "settle" > /dev/null
answers "another process's activity asks in the app's screen then" "nodes" "Allow"
web "a policy that grants answers that too" "permission policy grant" "WebActivity asked 7 android.permission.CAMERA 0 0"
reaches "what it granted" "ping" ":remote true"
answers "one that denies" "permission policy deny" "deny"
web "its process ends" "$(am "WebActivity --es do kill")" "WebActivity created in"
for _ in $(seq 1 80); do
  python3 "$HERE/drive.py" "$PORT" "activity" | grep -q MainActivity && break
  sleep 0.25
done
web "and starts again" "$(am WebActivity)" "WebActivity resumed"
python3 "$HERE/drive.py" "$PORT" "settle" > /dev/null
reaches "one that is revoked again" "permission revoke CAMERA" ":remote false"
web "a process that starts later has the policy" "tap-text Camera" "WebActivity asked 7 android.permission.CAMERA -1 -1"
answers "and the default one still tells it" "permission policy" "deny"
python3 "$HERE/drive.py" "$PORT" "permission policy grant" "permission grant CAMERA" > /dev/null
python3 "$HERE/drive.py" "$PORT" "type stuck" "wait 300" > /dev/null  # its main thread sleeps
answers "a wait ends though its process is stuck" "wait until text=Nowhere timeout=500" "does not answer"
python3 "$HERE/drive.py" "$PORT" "settle 15000" "type stuck" "wait 300" > /dev/null
answers "and so does settle" "settle 500" "does not answer"
python3 "$HERE/drive.py" "$PORT" "settle 15000" "type stuck" "wait 300" > /dev/null
python3 "$HERE/drive.py" "$PORT" "viewtree $CONFIG/late" > /dev/null &
VIEWS=$!
sleep 0.3
python3 "$HERE/drive.py" "$PORT" "$(am HereDialog)" > /dev/null
wait $VIEWS
cp "$CONFIG/late" "$CONFIG/views"
sleep 5
if [ -s "$CONFIG/views" ] && cmp -s "$CONFIG/late" "$CONFIG/views" && ! ls -A "$CONFIG" | grep -q "^\.late"; then echo "PASS a stuck process writes no file over one of the screen since"
else FAILED=1; echo "FAIL the late viewtree: $(ls -A "$CONFIG" | tr '\n' ' ')"; fi
python3 "$HERE/drive.py" "$PORT" "back" "settle" > /dev/null
python3 "$HERE/drive.py" "$PORT" "back" "settle" "back" "settle" "$(am WebActivity)" "wait 1500" "type front" "wait 300" > /dev/null
web "an activity there brings the app back from the home screen" "home" "WebActivity resumed"
python3 "$HERE/drive.py" "$PORT" "tap-text Elsewhere" "wait 500" "$(am HereDialog)" "wait 500" "$(am WebActivity)" "wait 1500" "type affinity" "wait 1500" > /dev/null
answers "finishAffinity there ends one of the default process below, and not one of another affinity" "stack" "stack -> dev.apksim.processes.AnswerActivity=resumed; dev.apksim.processes.WebActivity="
# am starts with NEW_TASK: that one's affinity gives it a task of its own, which the call leaves and passes by.
python3 "$HERE/drive.py" "$PORT" "$(am HereDialog)" "wait 500" "$(am "AnswerActivity --ez stay true")" "wait 500" "$(am WebActivity)" "wait 1500" "type affinity" "wait 1500" > /dev/null
answers "and it passes by another task" "stack" "stack -> dev.apksim.processes.AnswerActivity=resumed; dev.apksim.processes.AnswerActivity=stopped; dev.apksim.processes.WebActivity="
python3 "$HERE/drive.py" "$PORT" "back" "wait 1000" "back" "wait 1500" > /dev/null
answers "the one below both is in front again" "stack" "stack -> dev.apksim.processes.WebActivity=resumed"
python3 "$HERE/drive.py" "$PORT" "tap-text Elsewhere" "wait 500" "$(am HereDialog)" "wait 500" "$(am WebActivity)" "wait 1500" "type upwards" "wait 1500" > /dev/null
answers "navigateUpTo there ends those down to the parent in the default process" "stack" "stack -> dev.apksim.processes.AnswerActivity=resumed; dev.apksim.processes.WebActivity="
python3 "$HERE/drive.py" "$PORT" "$(am WebActivity)" "wait 1500" "type nowhere" "wait 1500" > /dev/null
answers "and without the parent only the caller" "stack" "stack -> dev.apksim.processes.AnswerActivity=resumed; dev.apksim.processes.WebActivity="
web "one of the default process goes up to one there" "$(am WebActivity)" "WebActivity resumed"
web "which gets the intent" "type climb" "WebActivity new intent from above"
UPS="$(grep -oE "WEB up (true|false)" "$LOG" | tr '\n' ' ')"
if [ "$UPS" = "WEB up true WEB up false WEB up true " ]; then echo "PASS and each knows whether there was a parent"; else FAILED=1; echo "FAIL navigateUpTo answered: $UPS"; fi
python3 "$HERE/drive.py" "$PORT" "wait 800" "back" "wait 800" > /dev/null  # (that one has ended: it answers each intent so)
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
if [ -z "${ART_ENGINE:-}" ]; then
# An app that starts with an activity of another process: its first frame has that one's picture, and the same start again finds it.
APKSIM_CONFIG_DIR="$CONFIG" APKSIM_LOGCAT=1 "$LAUNCHER" --headless --snapshot --processes declared --control auto --data-slots processcheck --permissions screen \
  --no-autofill --anr-timeout 9 --nav-bar off --max-fps 60 --ui-inspect attributes \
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
answers "nor the switches of --ui-inspect" "ui" '"attributes":"on"'
python3 "$HERE/drive.py" "$PORT" "permission revoke CAMERA" "type ask" "wait 700" > /dev/null
web "a permission dialog over one that takes no touches takes them" "tap-text Allow" "WebActivity asked 7 android.permission.CAMERA 0 0"
web "text that starts it again is typed" "type again" "WebActivity text again"
python3 "$HERE/drive.py" "$PORT" "wait 1000" > /dev/null
MADE="$(grep -c "WEB WebActivity created" "$LOG")"
if [ "$MADE" = 1 ]; then echo "PASS the same start again finds its task"; else FAILED=1; echo "FAIL $MADE were made"; fi
python3 "$HERE/drive.py" "$PORT" "type large" "wait 700" > /dev/null
LARGE="$(python3 "$HERE/drive.py" "$PORT" nodes 2>&1 | wc -c)"
if [ "$LARGE" -gt 6000000 ]; then echo "PASS an answer of 6 million characters comes over"; else FAILED=1; echo "FAIL a large answer has $LARGE characters"; fi
python3 "$HERE/drive.py" "$PORT" "type long" "wait 700" > /dev/null
answers "an answer too long for the connection is said to be" "nodes" "too long: "
answers "and leaves it" "recreate" "ok"
python3 - "$PORT" > "$CONFIG/long.txt" <<'EOF'
import base64, socket, sys
with socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=30) as s:
    s.sendall(b"replace64 " + base64.b64encode(b"x" * 7_000_000) + b"\n")
    print(s.makefile().readline()[:200])
EOF
if grep -q "too long" "$CONFIG/long.txt"; then echo "PASS and a command too long for it is refused"
else FAILED=1; echo "FAIL a command too long for the connection: $(cat "$CONFIG/long.txt")"; fi
python3 "$HERE/drive.py" "$PORT" "rec on input" "type secret" "wait 700" "rec save $CONFIG/typed.zip" > /dev/null
for _ in $(seq 1 40); do  # (by Python: the image has no unzip)
  TYPED="$(python3 -c 'import sys, zipfile; print(zipfile.ZipFile(sys.argv[1]).read("input.jsonl").decode())' "$CONFIG/typed.zip" 2> /dev/null)" && break
  sleep 0.25
done
TYPED="$(grep '"ev":"char"' <<< "$TYPED")"
if [ "$(grep -c redacted <<< "$TYPED")" = 6 ] && ! grep -qv redacted <<< "$TYPED"; then echo "PASS a recording has none of what is typed there, which may be a password"
else FAILED=1; echo "FAIL the recording has: $TYPED"; fi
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
ends "and one as it is destroyed, once it has finished" LateCrashActivity 10 "exit 10: process dev.apksim.processes:web ended with 10 (it crashed"
ends "a start is not lost when the one that asked for it kills the default process" RestartActivity 137 "restart: the app started .MainActivity"
# One that shows nothing until its question has been answered.
APKSIM_CONFIG_DIR="$CONFIG" APKSIM_LOGCAT=1 "$LAUNCHER" --headless --processes declared --control auto --data-slots processcheckask --permissions screen \
  --activity dev.apksim.processes.AskActivity "$APK" > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 240); do
  PORT="$(sed -nE 's/^\[apksim\] control port ([0-9]+).*/\1/p' "$LOG" | head -1)"
  [ -n "$PORT" ] && python3 "$HERE/drive.py" "$PORT" "nodes" 2> /dev/null | grep -q "Allow" && break
  sleep 0.25
done
sleep 1
FRAMES="$(python3 "$HERE/drive.py" "$PORT" "frames")"
if [[ "$FRAMES" == *"frames="[1-9]* && "$FRAMES" != *"no frames"* ]]; then echo "PASS a permission's dialog shows before the first picture"
else FAILED=1; echo "FAIL a permission's dialog before the first picture: $FRAMES"; fi
web "and can be answered" "tap-text Allow" "AskActivity answered"
pixel "which brings the picture" 400 900 3366cc
kill "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
fi
if [[ "$FAILED" == 0 ]]; then echo "app-processes-check: ALL PASSED"; else echo "app-processes-check: FAILED"; exit 1; fi
