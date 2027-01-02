#!/bin/bash
# The phone's home screen behind the test app (--launcher, docs/internals/phone-home.md): icons, the list of apps, shortcuts
# and widgets, against the local runtime or a Linux image.   phone-home-check.sh APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${PHONE_HOME_PORT:-7562}" adb_port="${PHONE_HOME_ADB_PORT:-5656}" adb="${ADB:-adb}"
cp "$1" "$out/app.apk"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-phone-home-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -p "127.0.0.1:$adb_port:$adb_port" -v "$out:/work" "$3" \
    --headless --fresh --launcher --control "$port" --adb "$adb_port" --control-bind 0.0.0.0 app.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  shots="$(mktemp -d)"  # the Mac's sandbox keeps the app from writing in the home folder
  "${APKSIM:-$root/apksim}" --headless --fresh --launcher --control "$port" --adb "$adb_port" "$out/app.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi; rm -rf "$shots"' EXIT
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answered=
for _ in $(seq 1 480); do
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
  sleep 0.25
done
[[ -n "$answered" ]] || { echo "phone-home-check: the app never answered on the control channel" >&2; exit 1; }

# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'phone-home-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown TEXT: waits for it on the screen, and for the screen to be still.
shown() {
  local got
  got="$(drive "wait until text=$1 present 15000" 'settle 10000 300' | tee -a "$out/control.log")"
  grep -q '^wait until .* -> ok ' <<<"$got" || { printf 'phone-home-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2; drive launcher widget nodes >&2; exit 1; }
}

# hold X Y: a finger that stays there.
hold() { expect "a long press at $1,$2" ok "swipe $1 $2 $1 $2 900" 'settle 10000 300'; }

# once COMMAND COMMAND: both in one turn of the app, as they wait for the screenshots before them.
once() {
  python3 - "$port" "$shots/busy.png" "$@" >"$out/two.txt" <<'EOF'
import socket, sys, time
port, shot, *both = sys.argv[1:]
lines = [f"shot {shot}"] * 4 + both
clients = [socket.create_connection(("127.0.0.1", int(port))) for _ in lines]
for c in clients: c.settimeout(30)
for c, line in zip(clients, lines):
  c.sendall((line + "\n").encode())
  time.sleep(0.01)
for c in clients: print(c.makefile().readline().strip())
EOF
}

rm -f "$out/control.log"
expect 'the app in front' 'launcher -> app' 'settle 10000 300' launcher
# Home stops the app and leaves its process and its task.
expect 'the home screen' 'launcher -> home' home 'settle 10000 300' launcher
expect 'the app behind it' 'MainActivity=stopped' stack
shown ComposeApp
expect 'what is on it' '{"screen":"home","apps":[{"component":"dev.apksim.composeapp/.MainActivity","label":"ComposeApp","bounds":[' 'launcher info'
expect 'Back leads nowhere from there' 'launcher -> home' back 'settle 10000 300' launcher
expect 'a tap on the icon' 'launcher -> app' 'tap-text ComposeApp' 'settle 10000 300' launcher
expect 'the same task' '=resumed' stack
expect 'a swipe up to the list of apps' 'launcher -> apps' home 'settle 10000 300' 'swipe 411 1200 411 600' 'settle 10000 300' launcher
expect 'Back from there' 'launcher -> home' back 'settle 10000 300' launcher
expect 'the list by the command' '1: dev.apksim.composeapp/.MainActivity "ComposeApp"' 'launcher list'
expect 'an app the list lacks' 'error: ' 'launcher open Nothing'
expect 'opening the first' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher

# Shortcuts: the manifest's on a long press, with the whole stack its intents say, and one the app pins.
expect 'home again' 'launcher -> home' home 'settle 10000 300' launcher
hold 411 1640
shown 'New trip'
expect 'a tap on a shortcut' tapped 'tap-text New trip'
shown 'Opened by new'
expect 'the activity below it' ok back
shown 'Opened by trips'
expect 'and the one below that' 'activity -> dev.apksim.composeapp.MainActivity' back 'settle 10000 300' activity
expect 'a shortcut that is off' 'error: no shortcut off' 'launcher shortcut off'
expect 'a shortcut of no activity' 'error: the shortcut gone names no activity' 'launcher shortcut gone'
expect 'one whose second intent nothing answers' 'error: the shortcut nowhere has an intent nothing opens' 'launcher shortcut nowhere'
expect 'and its first did not start' 'launcher -> home' 'settle 10000 300' launcher
expect 'the screen of shortcuts' opening 'open apksim://shortcuts'
shown Publish
expect 'the ones the app publishes' '{"screen":"home"' 'tap-text Publish' 'settle 10000 300' home 'settle 10000 300' 'launcher info'
order="$(drive 'launcher info' | grep -o '"id":"[a-z]*","label":"[^"]*",[^{]*"pinned":[a-z]*' | sed 's/"id":"\([a-z]*\)".*"pinned":/\1 /' | paste -sd, -)"
[[ "$order" == "new false,gone false,nowhere false,bergen false,lisbon false,porto false" ]] || { echo "phone-home-check: the shortcuts are $order" >&2; exit 1; }
hold 411 1640
shown Bergen
expect 'where the menu is' '"id":"bergen","label":"Bergen","activity":"dev.apksim.composeapp/.MainActivity","enabled":true,"pinned":false,"bounds":[' 'launcher info'
expect 'the screen of shortcuts again' opening 'open apksim://shortcuts'
shown Pin
# It pins one three seconds later, when the home screen is there already.
expect 'one the app pins behind the home screen' 'launcher -> home' 'tap-text Pin' 'wait 500' home launcher
shown Lisbon
expect 'a tap on it' tapped 'tap-text Lisbon'
shown 'Opened by lisbon'

# Two the app disables: the pinned one is faded and does not start, the other is gone.
expect 'two the app disables' tapped 'tap-text Disable'
expect 'the home screen after that' '"id":"lisbon","label":"Lisbon","enabled":false,"pinned":true' 'settle 10000 300' home 'settle 10000 300' 'launcher info'
expect 'a tap on it' 'launcher -> home' 'settle 10000 300' 'tap-text Lisbon' 'settle 10000 300' launcher
expect 'nor by the command' 'error: the shortcut lisbon is disabled' 'launcher shortcut lisbon'
expect 'the other' 'error: no shortcut bergen' 'launcher shortcut bergen'

# One the app removes while the menu shows it.
expect 'the screen of shortcuts once more' opening 'open apksim://shortcuts'
shown Remove
expect 'one the app removes later' 'launcher -> home' 'tap-text Remove' 'wait 500' home 'settle 10000 300' launcher
hold 330 1640  # the app's icon has moved for the pinned one
shown Porto
expect 'the menu as it was' 'tapped' 'wait 8000' 'tap-text Porto'
expect 'nothing opens' 'launcher -> home' 'settle 10000 300' launcher
expect 'nor by the command' 'error: no shortcut porto' 'launcher shortcut porto'

# Broadcasts for a watch's system UI are the app's on a phone, with or without a home screen (wear-home.md).
if command -v "$adb" >/dev/null && "$adb" connect "127.0.0.1:$adb_port" | grep -q 'connected to'; then
  got="$("$adb" -s "127.0.0.1:$adb_port" shell 'am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation version' | tr -d '\r' | tail -1)"
  "$adb" disconnect "127.0.0.1:$adb_port" >/dev/null 2>&1 || true
  [[ "$got" == 'Broadcast completed: result=0' ]] || { echo "phone-home-check: a watch's broadcast: $got" >&2; exit 1; }
else
  echo 'phone-home-check: the broadcast was not sent (no adb)'
fi

# Widgets: they are there without an activity of their own.
expect 'placing a list' 'ok 1' 'widget add .ListWidget'
shown Kyoto
expect 'it is on the home screen' 'launcher -> home' launcher
expect 'a tap on a row' tapped 'tap-text Oslo'
shown 'Row Oslo'
expect 'the home screen again' 'launcher -> home' home 'settle 10000 300' launcher
# A restart in the same turn: the settings never open, and nothing waits for them.
python3 - "$port" >"$out/two.txt" <<'EOF'
import socket, sys
clients = [socket.create_connection(("127.0.0.1", int(sys.argv[1]))) for _ in range(2)]
for c in clients: c.settimeout(30)
clients[0].sendall(b"widget add CounterWidget\n")
clients[1].sendall(b"restart\n")
for c in clients: print(c.makefile().readline().strip())
EOF
expect 'the home screen after both' ok 'settle 10000 300' home 'widget show'
if drive widget | grep -q configuring; then echo "phone-home-check: a widget waits for settings that a restart dropped: $(cat "$out/two.txt")" >&2; exit 1; fi
expect 'one that is configured first' 'ok 3' 'widget add CounterWidget'
shown 'Count trips'
expect 'leaving its settings' 'launcher -> home' back 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: a widget whose settings were left is still there' >&2; exit 1; fi
expect 'Home over its settings' 'ok 4' 'widget add CounterWidget'
shown 'Count trips'
expect 'leaves them, too' 'launcher -> home' home 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: Home left a widget without its settings' >&2; exit 1; fi
if drive stack | grep -q CounterWidgetSettings; then echo 'phone-home-check: Home left the settings open' >&2; exit 1; fi
expect 'Home over a screen its settings opened' 'ok 5' 'widget add CounterWidget'
shown 'Sign in first'
expect 'that screen' tapped 'tap-text Sign in first'
shown 'Opened by null'
expect 'leaves both' 'launcher -> home' home 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget || drive stack | grep -q CounterWidgetSettings; then echo 'phone-home-check: Home left a widget whose settings had opened a screen' >&2; exit 1; fi
# A screen of the app's own task over them is no part of them.
expect 'the settings again' 'ok 6' 'widget add CounterWidget'
shown 'Count trips'
expect 'another screen of the app' opening 'open apksim://pin-widget'
shown 'Pinning supported: true'
expect 'Home leaves the settings' 'launcher -> home' home 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget || drive stack | grep -q CounterWidgetSettings; then echo 'phone-home-check: Home left the settings under another screen' >&2; exit 1; fi
expect 'and not that screen' 'activity -> dev.apksim.composeapp.PinWidgetActivity' 'launcher open 1' 'settle 10000 300' activity
expect 'which Back leaves' 'launcher -> home' back 'settle 10000 300' home 'settle 10000 300' launcher
# Removed in the same turn, a widget never has its settings open.
once 'widget add CounterWidget' 'widget remove 7'
[[ "$(tail -2 "$out/two.txt" | paste -sd, -)" == 'ok 7,ok' ]] || { echo "phone-home-check: a widget added and removed at once: $(cat "$out/two.txt")" >&2; exit 1; }
expect 'its settings stay closed' 'launcher -> home' 'settle 10000 300' launcher
# Nor when the user goes elsewhere in that turn.
for to in home 'launcher home' 'launcher open 1' resume; do
  once 'widget add CounterWidget' "$to"
  where=home
  [[ "$to" == *home ]] || where=app
  expect "a widget added, and then $to" "launcher -> $where" 'settle 10000 300' launcher
  if drive widget | grep -q CounterWidget || drive stack | grep -q CounterWidgetSettings; then echo "phone-home-check: $to left the settings it came before" >&2; exit 1; fi
  drive home 'settle 10000 300' >/dev/null
done
expect 'and settings about to open a screen' 'ok 12' 'widget add CounterWidget'
shown 'Sign in on Home'
expect 'which they do as the user leaves' tapped 'tap-text Sign in on Home'
expect 'and it stays closed' 'launcher -> home' 'settle 10000 300' home 'settle 10000 300' launcher
if drive stack | grep -q ShortcutsActivity=resumed; then echo "phone-home-check: a screen of settings that Home left has opened: $(drive stack)" >&2; exit 1; fi
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: Home left a widget whose settings were opening a screen' >&2; exit 1; fi
expect 'and settings that open a document' 'ok 13' 'widget add CounterWidget'
shown 'Open a document'
expect 'which has a task of its own' tapped 'tap-text Open a document'
shown Publish
expect 'Home leaves the settings under it' 'launcher -> home' home 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget || drive stack | grep -q CounterWidgetSettings; then echo 'phone-home-check: Home left the settings under a document' >&2; exit 1; fi
expect 'and not the document' 'ShortcutsActivity' stack
expect 'and settings that open one that is never a document' 'ok 14' 'widget add CounterWidget'
shown 'Read the help'
expect 'which stays in their task' tapped 'tap-text Read the help'
shown 'Help 1'
expect 'Home leaves both' 'launcher -> home' home 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget || drive stack | grep -Eq 'CounterWidgetSettings|WidgetHelpActivity'; then echo "phone-home-check: Home left settings or their help: $(drive stack)" >&2; exit 1; fi
shortcuts="$(drive stack | grep -o ShortcutsActivity | wc -l | tr -d ' ')"
# Settings that are saved under a screen they opened: that one is in front, and then leads home as they would.
expect 'settings that hand over' 'ok 15' 'widget add CounterWidget'
shown 'Save and sign in'
expect 'saved, with a screen after them' tapped 'tap-text Save and sign in'
shown Publish
expect 'the widget is placed' '15 dev.apksim.composeapp/.CounterWidget 2x1 at' widget
expect 'that screen is in front' 'launcher -> app' launcher
expect 'Back leads home' 'launcher -> home' back 'settle 10000 300' launcher
expect 'and once more' 'ok 16' 'widget remove 15' 'widget add CounterWidget'
shown 'Save and sign in'
expect 'the screen after them' tapped 'tap-text Save and sign in'
shown Publish
expect 'Home leaves that screen' 'launcher -> home' home 'settle 10000 300' launcher
expect 'which the app does not show again' 'activity -> dev.apksim.composeapp.' 'widget remove 16' 'launcher open 1' 'settle 10000 300' activity
if [[ "$(drive stack | grep -o ShortcutsActivity | wc -l | tr -d ' ')" != "$shortcuts" ]]; then echo "phone-home-check: Home left a screen after settings: $(drive stack)" >&2; exit 1; fi
expect 'home after that' 'launcher -> home' home 'settle 10000 300' launcher
# Settings that go because something else is opened do not bring the home screen over it.
expect 'its settings once more' 'ok 17' 'widget add CounterWidget'
shown 'Count trips'
expect 'a shortcut instead' 'ok' home 'settle 10000 300' 'launcher shortcut new'
shown 'Opened by new'
expect 'it stays in front' 'launcher -> app' launcher
expect 'and its settings again' 'ok 18' 'widget add CounterWidget'
shown 'Count trips'
expect 'the app instead' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: opening the app left a widget without its settings' >&2; exit 1; fi
expect 'and once more' 'ok 19' 'widget add CounterWidget'
shown 'Count trips'
expect 'removing it meanwhile' 'launcher -> home' 'widget remove 19' 'settle 10000 300' launcher
expect 'then opening the app' 'activity -> dev.apksim.composeapp.' 'launcher open 1' 'settle 10000 300' activity
if drive stack | grep -q CounterWidgetSettings; then echo 'phone-home-check: a removed widget left its settings open' >&2; exit 1; fi
expect 'and again' 'ok 20' 'widget add CounterWidget'
shown 'Count trips'
expect 'a restart over its settings' 'launcher -> app' restart 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: a widget waits for settings that a restart ended' >&2; exit 1; fi
expect 'placing it again' 'ok 21' 'widget add CounterWidget 2x1 0,3'
shown 'Count trips'
expect 'its settings' tapped 'tap-text Count trips'
shown 'Trips 0'
expect 'its button' tapped 'tap-text +'
shown 'Trips 1'
expect 'a screenshot' ok "shot $shots/phone-home.png"
[[ "$shots" == /work ]] || mv "$shots/phone-home.png" "$out/"
python3 "$root/scripts/widget-pixels.py" "$out/phone-home.png"
hold 100 580
shown Remove
expect 'removing it' tapped 'tap-text Remove' 'settle 10000 300'
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: the removed widget is still there' >&2; exit 1; fi
hold 411 1100
shown 'Trip counter'
expect 'Back closes the card' 'launcher -> home' back 'settle 10000 300' launcher
if drive nodes | grep -q 'Trip counter'; then echo 'phone-home-check: Back left the card' >&2; exit 1; fi

# The app asks for a widget: the home screen asks the user, and the app is in front again.
expect 'the screen that pins' opening 'open apksim://pin-widget'
shown 'Pinning supported: true'
expect 'asking' tapped 'tap-text Pin the list'
shown 'Add to home screen?'
# It is asked again on a screen that is drawn anew, and Home is a no.
expect 'turning the screen' ok 'rotate landscape' 'settle 10000 300' 'rotate portrait'
shown 'Add to home screen?'
expect 'Home' 'launcher -> home' 'key HOME' 'settle 10000 300' launcher
if drive widget | grep -q 'asks to pin'; then echo 'phone-home-check: Home left the request open' >&2; exit 1; fi
expect 'back to the app' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher
# One the app has left behind is asked at the next visit, and the user stays there.
expect 'a question' tapped 'tap-text Pin the list'
shown 'Add to home screen?'
expect 'the app in front of it' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher
expect 'Home later' ok home
shown 'Add to home screen?'
expect 'no' 'launcher -> home' 'tap-text Cancel' 'settle 10000 300' launcher
expect 'and to the app' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher
expect 'asking again' tapped 'tap-text Pin the list'
shown 'Add to home screen?'
expect 'saying yes' 'launcher -> app' 'tap-text Add' 'settle 10000 300' launcher
shown 'Pinned: .ListWidget'
# On a locked phone the question waits: it does not unlock it.
expect 'a screen that asks as it is paused' 'pin-widget?when=pause -> o' 'open apksim://pin-widget?when=pause' 'settle 10000 300'
expect 'the lock screen stays' 'launcher -> lock' lock 'settle 10000 300' launcher
expect 'with the question to come' 'asks to pin' widget
expect 'the app behind it' 'launcher -> app' unlock 'settle 10000 300' launcher
expect 'Home then' ok home
shown 'Add to home screen?'
expect 'no, and the user is still there' 'launcher -> home' 'widget pin reject' 'settle 10000 300' launcher
expect 'leaving that screen, which asks again' ok 'launcher open 1' 'settle 10000 300' back
shown 'Add to home screen?'
expect 'no again' 'launcher -> app' 'widget pin reject' 'settle 10000 300' launcher
expect 'a screen for the locked phone' 'pin-widget?when=lock -> o' 'open apksim://pin-widget?when=lock' 'settle 10000 300'
expect 'which asks there and stays' 'launcher -> app' lock 'settle 10000 300' launcher
expect 'its question to come' 'asks to pin' widget
expect 'the launcher, still locked' 'launcher -> app' 'launcher apps' 'settle 10000 300' launcher
expect 'the widgets, which unlock the phone' ok 'widget show'
shown 'Add to home screen?'
expect 'no to that one' 'launcher -> app' 'widget pin reject' 'settle 10000 300' launcher
expect 'back from it' 'PinWidgetActivity=resumed; dev.apksim.composeapp.MainActivity' back 'settle 10000 300' stack
# Nor does a widget that the app deletes while its settings are open behind the lock screen: they stay, and lead home.
expect 'settings that delete it' ok home 'settle 10000 300' 'widget add CounterWidget'
shown 'Delete the widget'
expect 'the lock screen over them' 'launcher -> lock' 'tap-text Delete the widget' 'settle 1000 100' lock 'wait 4000' 'settle 10000 300' launcher
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: a widget is there that the app deleted' >&2; exit 1; fi
expect 'the lock screen, still' 'launcher -> lock' 'settle 10000 300' launcher
expect 'the settings behind it' 'CounterWidgetSettings=resumed' unlock 'settle 10000 300' stack
expect 'home from there' 'launcher -> home' back 'settle 10000 300' launcher
# Settings that end together with the app's screen below them, over another of its screens: they lead home all the same. That
# one asks to pin when it is in front for the second time, which it is not in between.
expect 'a screen that asks as it comes back' 'pin-widget?when=resume -> o' 'open apksim://pin-widget?when=resume' 'settle 10000 300'
expect 'one over it' 'pin-widget -> o' 'open apksim://pin-widget' 'settle 10000 300'
expect 'settings over the screen that pins' ok home 'settle 10000 300' 'widget add CounterWidget'
shown "Save and close the app's"
expect 'both end' 'launcher -> home' "tap-text Save and close the app's" 'settle 10000 300' launcher
if [[ "$(drive stack | grep -Eo 'PinWidgetActivity|CounterWidgetSettings' | paste -sd ' ' -)" != 'PinWidgetActivity PinWidgetActivity' ]]; then
  echo "phone-home-check: one of both is left, or more is gone: $(drive stack)" >&2; exit 1
fi
if drive widget | grep -q 'asks to pin'; then echo 'phone-home-check: the screen below was in front in between' >&2; exit 1; fi
last="$(drive widget | grep -Eo '[0-9]+ [^ ]*CounterWidget' | tail -1 | cut -d' ' -f1)"
expect 'settings again' ok "widget remove $last" 'widget add CounterWidget'
shown 'Save under the help'
expect 'which end together with their help' tapped 'tap-text Save under the help'
shown 'Help 1'
expect 'home again' 'launcher -> home' 'wait 3000' 'settle 10000 300' launcher
if drive widget | grep -q 'asks to pin'; then echo 'phone-home-check: the screen below settings and their help was in front in between' >&2; exit 1; fi
last="$(drive widget | grep -Eo '[0-9]+ [^ ]*CounterWidget' | tail -1 | cut -d' ' -f1)"
expect 'now it is' ok "widget remove $last" 'launcher open 1'
shown 'Add to home screen?'
expect 'the screen that pins again' 'pin-widget -> o' 'widget pin reject' 'settle 10000 300' 'settle 10000 300' 'open apksim://pin-widget'
shown 'Pin the counter'
# One with settings is placed without them.
expect 'asking for one with settings' tapped 'tap-text Pin the counter'
shown 'Add to home screen?'
expect 'the app after that' 'launcher -> app' 'tap-text Add' 'settle 10000 300' launcher
shown 'Pinned: .CounterWidget'
if drive widget | grep -q configuring; then echo 'phone-home-check: a pinned widget waits for its settings' >&2; exit 1; fi
# Its settings, from the home screen, lead back there.
id="$(drive widget | grep -Eo '[0-9]+ [^ ]*CounterWidget' | cut -d' ' -f1)"
expect 'its settings from the home screen' ok home 'settle 10000 300' "widget configure $id"
shown 'Count trips'
expect 'and back there' 'launcher -> home' 'tap-text Count trips' 'settle 10000 300' launcher

# Restarted and turned, with the widgets still there.
expect 'a restart' ok restart 'settle 10000 300'
expect 'a turned screen' 'launcher -> home' home 'rotate landscape' 'settle 10000 300' launcher
shown Kyoto
# More of them than there is room for: the last has none until the screen is as it was.
expect 'the screen as it was' ok 'rotate portrait' 'settle 10000 300'
lists=()
while got="$(drive 'widget add .ListWidget 2x2')" && [[ "$got" == *'-> ok '* ]]; do lists+=("${got##* }"); done
[[ "$got" == *'error: no room'* ]] || { echo "phone-home-check: the last list: $got" >&2; exit 1; }
expect 'the last without room' ' no room' 'rotate landscape' 'settle 10000 300' widget
expect 'as JSON' '"state":"noRoom"' 'widget info'
expect 'all of them again' ok 'rotate portrait' 'settle 10000 300'
if drive widget | grep -q 'no room'; then echo "phone-home-check: turned back, a widget has no room: $(drive widget)" >&2; exit 1; fi
for list in "${lists[@]}"; do expect 'removing them' ok "widget remove $list"; done
expect 'a turned screen again' ok 'rotate landscape' 'settle 10000 300'
expect 'a tap there' 'launcher -> app' 'tap-text ComposeApp' 'settle 10000 300' launcher
# With no activity of the app's, opening it over a widget's settings starts it (as after --no-activity).
expect 'a screen of the app' ok 'rotate portrait' 'settle 10000 300' 'open apksim://pin-widget'
shown 'Start without history'
expect 'its launcher activity, which goes under the next' tapped 'tap-text Start without history'
shown 'Where to next?'
expect 'the next' 'pin-widget -> o' 'open apksim://pin-widget'
shown 'Start without history'
expect 'the app ends' 'launcher -> home' back 'settle 10000 300' launcher
if drive stack | grep -q composeapp; then echo "phone-home-check: something is left of the app: $(drive stack)" >&2; exit 1; fi
expect 'a widget with settings' ok "widget remove $id" 'widget add CounterWidget'
shown 'Count trips'
expect 'the app instead of them' 'launcher -> app' 'launcher open 1' 'settle 10000 300' launcher
expect 'it has started' 'MainActivity=resumed' stack
if drive widget | grep -q CounterWidget; then echo 'phone-home-check: opening the app left a widget without its settings' >&2; exit 1; fi
if grep -q 'app crashed' "$out/control.log" "$out/runtime.log"; then echo "phone-home-check: the app crashed: $out" >&2; exit 1; fi
drive quit >/dev/null
echo "phone-home-check: ok ($out/phone-home.png)"
