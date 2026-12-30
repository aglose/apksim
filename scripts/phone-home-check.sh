#!/bin/bash
# The phone's home screen behind the test app (--launcher, docs/internals/phone-home.md): icons, the list of apps and shortcuts,
# against the local runtime or a Linux image.   phone-home-check.sh APK OUTPUT [IMAGE]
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
  grep -q '^wait until .* -> ok ' <<<"$got" || { printf 'phone-home-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2; drive launcher nodes >&2; exit 1; }
}

# hold X Y: a finger that stays there.
hold() { expect "a long press at $1,$2" ok "swipe $1 $2 $1 $2 900" 'settle 10000 300'; }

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

expect 'a screenshot' ok "shot $shots/phone-home.png"
[[ "$shots" == /work ]] || mv "$shots/phone-home.png" "$out/"

# Restarted and turned.
expect 'a restart' ok restart 'settle 10000 300'
expect 'a turned screen' 'launcher -> home' home 'rotate landscape' 'settle 10000 300' launcher
shown ComposeApp
expect 'a tap there' 'launcher -> app' 'tap-text ComposeApp' 'settle 10000 300' launcher
if grep -q 'app crashed' "$out/control.log" "$out/runtime.log"; then echo "phone-home-check: the app crashed: $out" >&2; exit 1; fi
drive quit >/dev/null
echo "phone-home-check: ok ($out/phone-home.png)"
