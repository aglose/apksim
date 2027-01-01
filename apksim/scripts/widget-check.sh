#!/bin/bash
# The test app's home screen widgets, placed and used through the `widget` command (docs/internals/app-widgets.md),
# against the local runtime or a Linux image.   widget-check.sh APK OUTPUT [IMAGE]   (WIDGET_ENGINE=art: that engine, without IMAGE,
# and then with --launcher, whose home screen lists the app's widgets. The default engine's has them on it: phone-home-check.sh.)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WIDGET_PORT:-7561}"
cp "$1" "$out/app.apk"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-widget-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    --headless --fresh --control "$port" --control-bind 0.0.0.0 app.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  engine=()
  [[ -z "${WIDGET_ENGINE:-}" ]] || engine=(--engine "$WIDGET_ENGINE")
  start() {
    "${APKSIM:-$root/apksim}" ${engine[@]+"${engine[@]}"} --no-sandbox --headless --fresh --control "$port" "$@" "$out/app.apk" >>"$out/runtime.log" 2>&1 &
    pid=$!
  }
  : >"$out/runtime.log"
  start
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
  shots=$out
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answers() {
  local answered=
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
    sleep 0.25
  done
  [[ -n "$answered" ]] || { echo "widget-check: the app never answered on the control channel" >&2; exit 1; }
}
answers

# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'widget-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown TEXT: waits for it on the screen, and for the screen to be still. (The ART engine has no `wait until`.)
shown() {
  local got
  for _ in $(seq 1 60); do
    got="$(drive 'settle 10000 300' nodes)"
    if grep -Fq "text=\"$1\"" <<<"$got"; then return; fi
    sleep 0.25
  done
  printf 'widget-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2
  drive widget >&2
  exit 1
}

rm -f "$out/control.log"
expect 'the widgets in the manifest' '.CounterWidget 2x1 "Trip counter"' 'widget list'
expect 'before any widget' 'no widgets' widget
expect 'a widget the app lacks' 'error: no widget Nothing' 'widget add Nothing'

# A list: its rows are from the app's RemoteViewsService, and a tap on one says which.
expect 'placing a list' 'ok 1' 'widget add .ListWidget'
shown Kyoto
expect 'the list as JSON' '"state":"placed","cellX":0,"cellY":0,"spanX":3,"spanY":2,"widthDp":232,"heightDp":152' 'widget info'
expect 'a tap on a row' tapped 'tap-text Oslo'
shown 'Row Oslo'
expect 'back to the widgets' ok back
shown Kyoto

# One with a configure activity: left, the widget is not placed; answered, it is, and it counts.
expect 'placing one that is configured first' 'ok 2' 'widget add CounterWidget'
expect 'another while its settings are open' 'error: the settings of widget 2 are open' 'widget add .ListWidget'
shown 'Widget settings'
expect 'leaving its settings' ok back
shown Kyoto
expect 'the widget is dropped' '.ListWidget 3x2 at 0,0' widget
if drive widget | grep -q CounterWidget; then echo 'widget-check: a widget whose settings were left is still there' >&2; exit 1; fi
expect 'placing it again' 'ok 3' 'widget add CounterWidget 2x1 0,3'
shown 'Count trips'
expect 'its settings' tapped 'tap-text Count trips'
shown 'Trips 0'
expect 'its button' tapped 'tap-text +'
shown 'Trips 1'
expect 'a size it does not take' 'error: .CounterWidget cannot be 2x2: it goes from 1x1 to anyx1' 'widget resize 3 2x2'
expect 'a new size' ok 'widget resize 3 4x1'
shown '312 dp wide'
expect 'a taken place' 'error: no room for 4x1 at 0,1' 'widget move 3 0,1'
expect 'a screenshot' ok "shot $shots/widgets.png"
python3 "$root/scripts/widget-pixels.py" "$out/widgets.png"

# The widget opens the app, and the app asks for a widget.
expect 'a tap that opens the app' tapped 'tap-text Trips 1'
shown 'Where to next?'
stack="$(drive stack)"
[[ "$stack" == 'stack -> dev.apksim.composeapp.MainActivity=resumed' ]] || { echo "widget-check: the app's task is not as it was: $stack" >&2; exit 1; }
expect 'the screen that pins' 'pin-widget -> o' 'open apksim://pin-widget'
shown 'Pinning supported: true'
expect 'asking' tapped 'tap-text Pin the list'
shown 'Add to home screen?'
expect 'the request' 'asks to pin' widget
expect 'saying yes' 'ok 4' 'widget pin accept'
expect 'the pinned one' '4 dev.apksim.composeapp/.ListWidget 3x2 at' 'settle' widget
expect 'back to the app' ok back
shown 'Pinned: .ListWidget'
expect 'removing' ok 'widget remove 4'
# One with settings is pinned without them, as requestPinAppWidget's documentation says, and its id stays.
expect 'asking for one with settings' tapped 'tap-text Pin the counter'
shown 'Add to home screen?'
expect 'saying yes to it' 'ok 5' 'widget pin accept'
expect 'it is there without settings' 'HomeActivity=resumed' 'settle 10000 300' stack
expect 'back to the app from it' ok back
shown 'Pinned: .CounterWidget'
expect 'it is still there' '5 dev.apksim.composeapp/.CounterWidget 2x1 at' widget
if drive widget | grep -q configuring; then echo 'widget-check: a pinned widget waits for its settings' >&2; exit 1; fi
expect 'removing it, too' ok 'widget remove 5'

# Settings that never answer: other commands wait for them, and one whose home screen goes with them is dropped.
expect 'the home screen, below another' 'ok' 'widget show' 'settle 10000 300' 'open apksim://pin-widget'
shown 'Pinning supported: true'
expect 'a second counter' 'ok 6' 'widget add CounterWidget 2x1 0,5'
shown 'Widget settings'
expect "another's settings meanwhile" 'error: the settings of widget 6 are open' 'widget configure 3'
expect 'the app clears its task' tapped 'tap-text Start the app anew'
shown 'Where to next?'
if drive widget | grep -q configuring; then echo 'widget-check: a widget waits for settings that are gone' >&2; exit 1; fi
expect 'the others are there still' '3 dev.apksim.composeapp/.CounterWidget 4x1 at 0,3' 'widget show' 'settle' widget
shown 'Trips 1'
expect 'a command behind the lock screen' '"shown":true' lock 'widget info'
expect 'which another unlocks' ok 'widget show' 'settle 10000 300'
shown 'Trips 1'

# Two at the same moment, from two clients: both are placed, on one home screen, which Back leaves.
two() {
  python3 - "$port" "$1" >"$out/two.txt" <<'EOF'
import socket, sys
clients = [socket.create_connection(("127.0.0.1", int(sys.argv[1]))) for _ in range(2)]
for c in clients: c.settimeout(30)
for c in clients: c.sendall((sys.argv[2] + "\n").encode())
for c in clients: print(c.makefile().readline().strip())
EOF
}
expect 'the app without a home screen' ok back 'settle 10000 300'
two 'widget add .ListWidget'
[[ "$(grep -c '^ok ' "$out/two.txt")" == 2 ]] || { echo "widget-check: two lists at once: $(cat "$out/two.txt")" >&2; exit 1; }
shown Kyoto
expect 'leaving their home screen' ok back 'settle 10000 300'
if drive stack | grep -q HomeActivity; then echo "widget-check: two adds at once made two home screens: $(drive stack)" >&2; exit 1; fi
for id in $(sed -n 's/^ok //p' "$out/two.txt"); do expect 'removing them' ok "widget remove $id"; done
expect 'the home screen again' ok 'widget show' 'settle 10000 300'

# The app changes what a widget placed already is: its new limits hold.
expect 'a size the list takes' ok 'widget resize 1 3x3'
expect 'the screen that changes it' 'pin-widget -> o' 'open apksim://pin-widget'
shown 'List as wide as the counter'
expect 'the change' tapped 'tap-text List as wide as the counter'
expect 'a size it no longer takes' 'error: .ListWidget cannot be 3x2: it goes from 1x1 to anyx1' 'widget resize 1 3x2'

# Two with settings: one has them open, and the other is told to wait.
expect 'back to the app' ok back 'settle 10000 300'
two 'widget add CounterWidget'
[[ "$(grep -c '^ok ' "$out/two.txt")" == 1 && "$(grep -c '^error: the settings of widget' "$out/two.txt")" == 1 ]] || { echo "widget-check: two at once: $(cat "$out/two.txt")" >&2; exit 1; }
shown 'Widget settings'
expect 'leaving them' ok back 'settle 10000 300'
if drive widget | grep -q configuring; then echo 'widget-check: one of two widgets waits for settings that never open' >&2; exit 1; fi

# Removing a widget closes its settings, and `restart` ends them.
id="$(drive 'widget add CounterWidget' | sed -n 's/.*ok //p')"
shown 'Widget settings'
expect 'removing it meanwhile' 'HomeActivity=resumed' "widget remove $id" 'settle 10000 300' stack
if drive stack | grep -q CounterWidgetSettings; then echo 'widget-check: a removed widget left its settings open' >&2; exit 1; fi
# In the same turn as it is added, they never open.
python3 - "$port" "$shots/busy.png" "$((id + 1))" >"$out/two.txt" <<'EOF'
import socket, sys, time
port, shot, widget = sys.argv[1:]
lines = [f"shot {shot}"] * 4 + ["widget add CounterWidget", f"widget remove {widget}"]
clients = [socket.create_connection(("127.0.0.1", int(port))) for _ in lines]
for c in clients: c.settimeout(30)
for c, line in zip(clients, lines):  # the two wait for the screenshots, and then have one turn
  c.sendall((line + "\n").encode())
  time.sleep(0.01)
for c in clients: print(c.makefile().readline().strip())
EOF
[[ "$(tail -2 "$out/two.txt" | paste -sd, -)" == "ok $((id + 1)),ok" ]] || { echo "widget-check: a widget added and removed at once: $(cat "$out/two.txt")" >&2; exit 1; }
expect 'the home screen after both' 'HomeActivity=resumed' 'settle 10000 300' stack
if drive stack | grep -q CounterWidgetSettings; then echo 'widget-check: a widget removed at once has its settings open' >&2; exit 1; fi
expect 'the settings of one that is placed' ok 'widget configure 3'
shown 'Widget settings'
expect 'the home screen meanwhile' 'error: the settings of widget 3 are open' 'widget show'
expect 'leaving those' 'HomeActivity=resumed' back 'settle 10000 300' stack
# Their answer is heard by a home screen that is made anew, too.
expect 'the settings again' ok 'widget configure 3'
shown 'Widget settings'
expect 'the process dies' ok process-death 'settle 10000 300'
shown 'Widget settings'
expect 'leaving them after that' 'HomeActivity=resumed' back 'settle 10000 300' stack
expect 'they are not open any more' 'widget show -> ok' 'widget show' 'settle 10000 300'
expect 'and one more' 'ok ' 'widget add CounterWidget'
shown 'Widget settings'
expect 'the app over its settings' 'pin-widget -> o' 'open apksim://pin-widget'
shown 'Pin the list'
expect 'a request that waits for them' tapped 'tap-text Pin the list' 'settle 10000 300'
expect 'it waits' 'asks to pin' widget
expect 'a restart over its settings' ok restart
shown 'Where to next?'
if drive widget | grep -q 'asks to pin'; then echo 'widget-check: a request to pin outlived a restart' >&2; exit 1; fi
if drive widget | grep -q configuring; then echo 'widget-check: a widget waits for settings that a restart ended' >&2; exit 1; fi
expect 'the home screen after it' ok 'widget show' 'settle 10000 300'

# The app asks as its activity is in front again, while the home screen closes: that is a new question.
expect 'the app without its home screen' ok back 'settle 10000 300'
expect 'a screen that asks as it comes back' 'pin-widget?when=resume -> o' 'open apksim://pin-widget?when=resume'
shown 'Pin the list'
expect 'the home screen over it' 'HomeActivity=resumed' 'widget show' 'settle 10000 300' stack
expect 'leaving that' ok back
shown 'Add to home screen?'
expect 'the new request' 'asks to pin' widget
expect 'no' ok 'widget pin reject' 'settle 10000 300'

# A launcher activity with no history ends under the widgets: a tap that opens the app starts it.
expect 'the app in front once more' ok back 'settle 10000 300'
expect 'the screen that starts it so' 'pin-widget -> o' 'open apksim://pin-widget'
shown 'Start without history'
expect 'the app without history' tapped 'tap-text Start without history'
shown 'Where to next?'
expect 'the widgets over it' ok 'widget show' 'settle 10000 300'
[[ "$(drive stack)" == 'stack -> dev.apksim.WidgetScreen$HomeActivity=resumed' ]] || { echo "widget-check: more than the home screen is left: $(drive stack)" >&2; exit 1; }
expect 'a tap that starts the app' tapped 'tap-text Trips 1'
shown 'Where to next?'

# What ends the app's task leaves the home screen, which is none of it, and ends the app's screen below it, which is.
expect 'the home screen over the app' 'HomeActivity=resumed' 'widget show' 'settle 10000 300' stack
expect 'a screen that ends its task' 'exit?kind=affinity -> o' 'open apksim://exit?kind=affinity' 'settle 10000 300'
[[ "$(drive stack)" == 'stack -> dev.apksim.WidgetScreen$HomeActivity=resumed' ]] || { echo "widget-check: finishAffinity over the home screen left $(drive stack)" >&2; exit 1; }
# One that a widget's settings open is in the home screen's task, as those are: what ends it leaves that screen and the app.
expect 'a tap that starts the app again' tapped 'tap-text Trips 1'
shown 'Where to next?'
expect 'the settings over the home screen' 'CounterWidget -> ok' 'widget show' 'settle 10000 300' 'widget add CounterWidget'
shown 'Leave them all'
expect 'what ends the settings' tapped 'tap-text Leave them all' 'settle 10000 300'
[[ "$(drive stack)" == 'stack -> dev.apksim.WidgetScreen$HomeActivity=resumed; dev.apksim.composeapp.MainActivity=stopped' ]] \
  || { echo "widget-check: finishAffinity over a widget's settings left $(drive stack)" >&2; exit 1; }
expect 'the app on top' tapped 'tap-text Trips 1'
shown 'Where to next?'

# An app whose task another activity started: the widget's launcher intent is a start then, and not the way back to that task.
if [[ -z "${3:-}" ]]; then
  drive quit >/dev/null
  wait "$pid" || true
  start --activity .SecondActivity
  answers
  expect 'a widget over another activity' 'ok 1' 'settle 10000 300' 'widget add CounterWidget'
  shown 'Widget settings'
  expect 'saving its settings' tapped 'tap-text Count trips'
  shown 'Trips 0'
  expect 'a tap that opens the app' tapped 'tap-text Trips 0'
  shown 'Where to next?'

  # The app's task was started by an alias of the activity that the widget opens: on top it gets the intent, and under
  # another screen the task comes back as it is.
  drive quit >/dev/null
  wait "$pid" || true
  start --activity .SecondAlias
  answers
  expect 'a widget over an alias' 'ok 1' 'settle 10000 300' 'widget add CounterWidget'
  shown 'Widget settings'
  expect 'saving its settings, too' tapped 'tap-text Count trips'
  shown '152 dp wide'
  expect 'a tap for the screen on top' tapped 'tap-text 152 dp wide'
  shown 'From a widget 1'
  expect 'the widgets over it' ok 'widget show' 'widget resize 1 4x1' 'settle 10000 300'
  expect 'a tap for a task of its own' tapped 'tap-text 312 dp wide'
  shown 'Stack 1: 0 taps'
  [[ "$(drive stack | grep -o SecondActivity | wc -l | tr -d ' ')" == 2 ]] || { echo "widget-check: no task of its own: $(drive stack)" >&2; exit 1; }
  # That one goes, and the one it has started is left in its task, also once the process has ended and both tasks are made again.
  expect 'another in its place' tapped 'tap-text Hand off' 'settle 10000 300'
  expect 'the process gone' ok process-death 'settle 10000 300'
  expect 'what ends that task' 'exit?kind=affinity -> o' 'open apksim://exit?kind=affinity' 'settle 10000 300'
  [[ "$(drive stack)" == 'stack -> dev.apksim.WidgetScreen$HomeActivity=resumed; dev.apksim.composeapp.SecondActivity=stopped' ]] \
    || { echo "widget-check: finishAffinity after the process's end left $(drive stack)" >&2; exit 1; }
  # Not for an activity whose manifest has one document at most.
  expect 'the widgets once more' ok 'widget show' 'widget resize 1 3x1' 'settle 10000 300'
  expect 'a tap for the help' tapped 'tap-text 232 dp wide'
  shown 'Help 1'
  expect 'the widgets over the help' ok 'widget show' 'settle 10000 300'
  expect 'a tap for the help again' tapped 'tap-text 232 dp wide'
  shown 'Help 2'
  expect 'leaving the help' ok back 'settle 10000 300' 'widget show' 'widget resize 1 2x1' 'settle 10000 300'
  expect 'another screen of the app' 'shortcuts -> o' 'open apksim://shortcuts'
  shown Publish
  expect 'the widgets over that' ok 'widget show' 'settle 10000 300'
  expect 'a tap for the one below' tapped 'tap-text 152 dp wide'
  shown Publish
  stack="$(drive stack)"
  [[ "$stack" == *'ShortcutsActivity=resumed; '*'SecondActivity=stopped' && "$stack" != *HomeActivity* ]] || { echo "widget-check: the task of an alias: $stack" >&2; exit 1; }

  # A process without an activity: the home screen is the first there is, and is none of the app's.
  drive quit >/dev/null
  wait "$pid" || true
  start --no-activity
  answers
  expect 'a widget before the app has a screen' 'ok 1' 'widget add CounterWidget'
  shown 'Widget settings'
  expect 'saving its settings there' tapped 'tap-text Count trips'
  shown 'Trips 0'
  expect 'a tap that starts the app' tapped 'tap-text Trips 0'
  shown 'Where to next?'
  expect 'the home screen over it' 'HomeActivity=resumed' 'widget show' 'settle 10000 300' stack
  expect 'a tap that brings the app back' tapped 'tap-text Trips 0'
  shown 'Where to next?'
  [[ "$(drive stack | grep -o MainActivity | wc -l | tr -d ' ')" == 1 ]] || { echo "widget-check: the app was started twice: $(drive stack)" >&2; exit 1; }
  expect 'and the home screen again' 'HomeActivity=resumed' 'widget show' 'settle 10000 300' stack
  # Two at once: the second comes before the home screen has closed for the first.
  expect 'the app without it' ok back 'settle 10000 300'
  expect 'the screen that opens it twice' 'pin-widget -> o' 'open apksim://pin-widget'
  shown 'Open the app twice'
  expect 'two starts behind the home screen' 'HomeActivity=resumed' 'tap-text Open the app twice' back 'widget show' stack
  shown 'Where to next?'
  [[ "$(drive stack | grep -o MainActivity | wc -l | tr -d ' ')" == 1 ]] || { echo "widget-check: two starts at once: $(drive stack)" >&2; exit 1; }

  # The app's first screen hands over to another and ends: the widget that opened it brings back the one that is left.
  drive quit >/dev/null
  wait "$pid" || true
  start --no-activity
  answers
  expect 'a widget before the app has a screen, again' 'ok 1' 'widget add CounterWidget'
  shown 'Widget settings'
  expect 'saving its settings there, too' tapped 'tap-text Count trips'
  shown '152 dp wide'
  expect 'a tap for the first screen' tapped 'tap-text 152 dp wide'
  shown 'Stack 1: 0 taps'
  expect 'which hands over' tapped 'tap-text Hand off'
  shown 'Help 1'
  expect 'the home screen over that' 'HomeActivity=resumed' 'widget show' 'settle 10000 300' stack
  expect 'the same tap' tapped 'tap-text 152 dp wide'
  shown 'Help 1'
  [[ "$(drive stack)" != *SecondActivity* ]] || { echo "widget-check: the first screen was started again: $(drive stack)" >&2; exit 1; }

  # One whose first activity is a document each time: the same intent starts another.
  drive quit >/dev/null
  wait "$pid" || true
  start --activity .PinWidgetActivity
  answers
  shown 'Pinning supported: true'
  # The process's first request, made as a restart pauses the activity: it ends with that.
  expect 'a screen that asks as it is paused' 'pin-widget?when=pause -> o' 'open apksim://pin-widget?when=pause' 'settle 10000 300'
  expect 'a restart' ok restart 'settle 10000 300'
  expect 'no request is left' 'no widgets' widget
  if drive stack | grep -q HomeActivity; then echo "widget-check: a request outlived a restart: $(drive stack)" >&2; exit 1; fi
  shown 'Pinning supported: true'
  # Made behind the lock screen, it waits there: only the user unlocks the phone.
  expect 'that screen once more' 'pin-widget?when=pause -> o' 'open apksim://pin-widget?when=pause' 'settle 10000 300'
  expect 'its question behind the lock screen' '(app in background' lock 'wait 1000' 'settle 10000 300'
  expect 'which comes with the unlocking' 'HomeActivity=resumed' unlock 'settle 10000 300' stack
  shown 'Add to home screen?'
  expect 'no to it' ok 'widget pin reject' 'settle 10000 300' back 'settle 10000 300' restart 'settle 10000 300'
  shown 'Pinning supported: true'
  expect 'a widget over a document' 'ok 1' 'widget add .ListWidget'
  shown Oslo
  expect 'a tap that starts another' tapped 'tap-text Oslo'
  shown 'Row Oslo'

  # On a turned screen: a widget that is below its edge moves up, one too tall is less so, and both are back with the screen.
  expect 'one at the bottom' ok 'widget show' 'widget move 1 0,6' 'widget add .ListWidget 3x5 1,1' 'settle 10000 300'
  expect 'the screen turned' ok 'rotate landscape' 'settle 10000 300'
  shown Oslo
  placed="$(drive widget)"
  [[ "$placed" == *' 3x2 at 0,0 '* && "$placed" == *' 3x4 at 3,0 '* ]] || { echo "widget-check: on the turned screen: $placed" >&2; exit 1; }
  drive 'widget info' >"$out/turned.txt"
  python3 - "$out/turned.txt" <<'EOF'
import re, sys
bounds = re.findall(r'"bounds":\[(\d+),(\d+),(\d+),(\d+)\]', open(sys.argv[1]).read())
assert len(bounds) == 2, bounds
for l, t, r, b in (map(int, x) for x in bounds): assert 0 <= l < r <= 1782 and 0 <= t < b <= 822, bounds
EOF
  expect 'a tap on it there' tapped 'tap-text Oslo'
  shown 'Row Oslo'
  expect 'the screen as it was' ok 'rotate portrait' 'settle 10000 300' 'widget show' 'settle 10000 300'
  placed="$(drive widget)"
  [[ "$placed" == *' 3x2 at 0,6 '* && "$placed" == *' 3x5 at 1,1 '* ]] || { echo "widget-check: turned back: $placed" >&2; exit 1; }

  # A pinned widget without room: that is said, and the app may ask again.
  while got="$(drive 'widget add .ListWidget')" && [[ "$got" == *'-> ok '* ]]; do :; done
  [[ "$got" == *'error: no room'* ]] || { echo "widget-check: the last list: $got" >&2; exit 1; }
  expect 'the screen that pins, over a full one' 'pin-widget -> o' 'settle 10000 300' 'open apksim://pin-widget'
  shown 'Pin the list'
  expect 'asking without room' tapped 'tap-text Pin the list'
  shown 'Add to home screen?'
  expect 'yes to that' tapped 'tap-text Add' 'settle 10000 300'
  expect 'it says why not' 'no room for 3x2' nodes
  expect 'and back' ok back 'settle 10000 300' back 'settle 10000 300'
  expect 'asking once more' tapped 'tap-text Pin the list'
  shown 'Add to home screen?'
  expect 'no to that' ok 'widget pin reject' 'settle 10000 300' back 'settle 10000 300'
  # A request that comes while the last one's refusal is read: it is asked once that is closed.
  expect 'asking twice' tapped 'tap-text Pin two lists'
  shown 'Add to home screen?'
  expect 'yes to the first' tapped 'tap-text Add' 'settle 10000 300'
  expect 'why not, with the second waiting' 'asks to pin' 'wait 500' widget
  expect 'that on the screen' 'no room for 3x2' nodes
  expect 'closing it' ok back
  shown 'Add to home screen?'
  expect 'no to the second' ok 'widget pin reject' 'settle 10000 300' back 'settle 10000 300'
  # The app deletes its widgets one by one, as a provider may: nothing of them is left on the home screen.
  expect 'deleting them' tapped 'tap-text Delete the lists' 'wait 4000' 'settle 10000 300'
  expect 'none is left' 'no widgets' widget
  expect 'a new one in the first place' '.ListWidget 3x2 at 0,0' 'widget add .ListWidget' 'settle 10000 300' widget
  shown Kyoto
  expect 'back to delete that' ok back 'settle 10000 300'
  expect 'with the home screen in front' HomeActivity=resumed 'tap-text Delete the lists' 'widget show' 'settle 10000 300' stack
  if drive 'wait 4000' 'settle 10000 300' nodes | grep -q Kyoto; then echo 'widget-check: a deleted widget is still on the screen' >&2; exit 1; fi
  expect 'one more' '.ListWidget 3x2 at 0,0' 'widget add .ListWidget' 'settle 10000 300' widget
  shown Kyoto
  # All of its hosts are not the home screen's: that keeps its widget, and goes on hearing of those added later.
  expect 'the app again' ok back 'settle 10000 300'
  expect 'deleting its hosts' tapped 'tap-text Delete all hosts'
  expect 'the home screen before that' HomeActivity=resumed 'widget show' 'settle 10000 300' stack
  for _ in $(seq 1 40); do  # until the app has done it, and has updated the list for the second time
    if drive widget | grep -Eq 'updates=2|no widgets'; then break; fi
    sleep 0.25
  done
  expect 'the update after that' 'updates=2' widget
  kept="$(drive 'settle 10000 300' widget | tee -a "$out/control.log" | sed -n 's/^widget -> \([0-9]*\) .*ListWidget 3x2 at 0,0.*/\1/p')"
  [[ -n "$kept" ]] || { echo "widget-check: the app's deleteAllHosts took the home screen's widget: $(drive widget)" >&2; exit 1; }
  expect 'a new one on the same screen' '.ListWidget 3x2 at 0,0' "widget remove $kept" 'widget add .ListWidget' 'settle 10000 300' widget
  shown Kyoto
fi

if [[ "${WIDGET_ENGINE:-}" == art ]]; then
  drive quit >/dev/null
  wait "$pid" || true
  start --launcher
  answers
  expect 'the launcher' 'launcher -> home' 'settle 10000 300' launcher
  expect 'its widgets' tapped 'tap-text Widgets (2)'
  shown 'Trip counter'
  expect 'adding one, before the app has a screen' tapped 'tap-text Trip counter'
  shown 'Widget settings'
  expect 'its settings, left open' 'launcher -> widgets' home 'launcher widgets' launcher
  expect 'lead back to them' tapped 'tap-text Those added'
  shown 'Widget settings'
  expect 'saved' tapped 'tap-text Count trips'
  expect 'on the home screen' '1 dev.apksim.composeapp/.CounterWidget 2x1 at' 'settle 10000 300' widget
  expect 'in front of the launcher' 'launcher -> app' launcher
  expect 'the launcher again' 'launcher -> widgets' home 'launcher widgets' launcher
  expect 'those added' tapped 'tap-text Those added'
  shown 'Trips 0'
fi
if grep -q 'app crashed' "$out/control.log" "$out/runtime.log"; then echo "widget-check: the app crashed: $out" >&2; exit 1; fi
echo "widget-check: ok ($out/widgets.png)"
