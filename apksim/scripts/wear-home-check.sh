#!/bin/bash
# The watch's own screens behind the Wear fixture (--launcher, docs/internals/wear-home.md), against the local runtime or a
# Linux image: wear-home-check.sh APK OUTPUT [IMAGE]
# WEAR_ONGOING=1: what the app says goes on (OngoingTestActivity) instead, on the face and above the apps.
# WEAR_TILES=1: the app's tiles and widgets beside the face instead. Needs scripts/build-tile-host.sh first, or WEAR_TILE_HOST=FILE.
# WEAR_NOTIFICATIONS=1: the notifications under the face instead (NotifyActivity), read, answered and dismissed there.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7551}"
cp "$1" "$out/wear.apk"
start=.LifeActivity
[[ -z "${WEAR_NOTIFICATIONS:-}" ]] || start=.NotifyActivity
[[ -z "${WEAR_ONGOING:-}" ]] || start=.OngoingTestActivity
args=(--headless --device watch --launcher --permissions grant --activity "$start" --clock 2030-03-04T09:41:00Z --timezone UTC --control "$port")
if [[ -n "${WEAR_TILES:-}" ]]; then
  cp "${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}" "$out/tile-host.apk"
  if [[ -n "${3:-}" ]]; then host=/work/tile-host.apk; else host=$out/tile-host.apk; fi
  args+=(--jvm "-Dapksim.tileHost=$host")
else
  args+=(--jvm -Dapksim.tileHost=/no-tile-host.apk)
fi
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-wear-home-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    "${args[@]}" --control-bind 0.0.0.0 wear.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  "${APKSIM:-$root/apksim}" "${args[@]}" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
  shots=$out
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answered=
for _ in $(seq 1 480); do
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
  sleep 0.25
done
[[ -n "$answered" ]] || { echo "Wear app never answered on the control channel" >&2; exit 1; }

# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'wear-home-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown TEXT: waits for it on the screen, and for the screen to be still.
shown() {
  local got
  got="$(drive "wait until text=$1 present 15000" 'settle 10000 300' | tee -a "$out/control.log")"
  grep -q '^wait until .* -> ok ' <<<"$got" || { printf 'wear-home-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2; drive launcher nodes >&2; exit 1; }
}

# png FILE...: each is one.
png() {
  python3 - "$@" <<'P'
import sys
for path in sys.argv[1:]:
    if open(path, 'rb').read(8) != b'\x89PNG\r\n\x1a\n': sys.exit(f'{path} is no PNG')
P
}

rm -f "$out/control.log"
if [[ -n "${WEAR_TILES:-}" ]]; then
  left='swipe 380 227 100 227' right='swipe 100 227 380 227'
  tile() { expect "$1" '-> ok' "wait until textContains=$2 present 15000"; }
  shown 'LifeActivity csr'
  drive home 'settle 10000 300' "$left" >/dev/null
  tile 'a swipe left from the face' Sooner
  expect 'the first tile' '.BrokenTile shown' tile
  expect 'the screen' 'launcher -> tiles' launcher
  drive "$left" >/dev/null
  tile 'a swipe on' 'Seconds '
  drive "$left" >/dev/null
  tile 'and on, on its buttons' 'Count 0 on round'
  expect 'a screenshot' '-> ok' 'settle 10000 300' "shot $shots/tile.png"
  expect 'the app, which sees nothing of it' 'LifeActivity=stopped' stack
  expect 'a swipe over a button' 'ClockTile shown' 'swipe 227 210 400 210' 'wait 1500' tile
  drive "$left" >/dev/null
  tile 'back on the third' 'Count 0 on round'
  expect 'its events' 'Events aele' nodes
  # What a tap on it starts comes to the front, and Back from the app's last activity leads to the tile.
  expect 'Add' '-> tapped' 'tap-text Add'
  tile 'its state' 'Count 1 on round'
  expect 'Open' '-> tapped' 'settle 10000 300' 'tap-text Open'
  shown 'Round row 0'
  expect 'the app in front' 'launcher -> app' launcher
  expect 'no tile then' 'tile -> no tile' tile
  expect 'Back to the app that was there' 'LifeActivity=resumed' back 'settle 10000 300' stack
  expect 'Back out of the app' 'CounterTile shown' back 'wait 1500' tile
  expect 'home, after that' 'launcher -> face' resume 'settle 10000 300' home 'settle 10000 300' launcher
  # After home, or started anew, the app is not one that a tile has started: Back leads to the face.
  for again in home restart; do
    [[ $again == home ]] && then=(home resume 'settle 10000 300' back) || then=(restart)  # which leaves one activity
    expect "a tile before $again" '-> ok' 'tile show .CounterTile'
    tile "a tile before $again" 'Count '
    expect "the app from it before $again" '-> tapped' 'settle 10000 300' 'tap-text Open'
    shown 'Round row 0'
    expect "Back after $again" 'launcher -> face' "${then[@]}" 'settle 10000 300' back 'settle 10000 300' launcher
  done
  # Nor does `restart` with a tile on the screen make it that tile's.
  expect 'a tile again' '-> ok' 'tile show .CounterTile'
  tile 'a tile again' 'Count '
  expect 'Back after a restart there' 'launcher -> face' restart 'settle 10000 300' back 'settle 10000 300' launcher
  # The app's widgets follow its tiles, each in the container it prefers. A swipe that starts on one's button is no click of it.
  expect 'the last tile' '-> ok' 'tile show .EagerTile'
  tile 'the last tile' 'Eager '
  drive "$left" >/dev/null
  tile 'a swipe on to a widget' 'Type 1 187x112'
  spot="$(drive 'settle 10000 300' nodes | grep -o '\[[0-9,]*\] clickable text="Tap"' | tr -c '0-9\n' ' ')"
  read -r x1 y1 x2 y2 <<<"$spot"
  expect 'a swipe over its button' 'LateWidgetService ' "swipe $(((x1 + x2) / 2)) $(((y1 + y2) / 2)) 60 $(((y1 + y2) / 2))" 'wait 500' tile
  drive "$right" >/dev/null
  tile 'the widget again' 'Taps 0'
  # Shown in a container of the caller's, it is in that one again after the activity it opened.
  expect 'in the small container' '-> ok' 'tile show .CounterWidgetService small'
  tile 'in the small container' 'Type 2 187x72'
  expect 'its activity' '-> tapped' 'settle 10000 300' 'tap-text Rows'
  shown 'Round row 0'
  # The app's own activity is still there: the first Back leads to it, the second to the widget.
  expect 'Back to the app' 'launcher -> app' back 'settle 10000 300' launcher
  drive back 'settle 10000 300' >/dev/null
  tile 'the widget after Back' 'Type 2 187x72'
  for widget in CounterWidget LateWidget NestedCardWidget PairedButtonsWidget RefusedWidget; do
    expect "taking $widget away" 'launcher -> face' "tile show .${widget}Service" 'wait 500' 'tile remove' 'settle 10000 300' launcher
  done
  # The last tile has none after it, and the face is before the first one.
  expect 'tile show' '-> ok' 'tile show .EagerTile'
  tile 'the last one' 'Eager '
  expect 'nothing after it' 'EagerTile shown' "$left" 'wait 1000' tile
  # All of this tile is a button, and a swipe over it is none of its clicks.
  got="$(drive 'wait 1000' nodes | tee -a "$out/control.log")"
  [[ "$got" == *'text="Eager '* && "$got" != *clicked* ]] || { echo "wear-home-check: a swipe was a click too: $got" >&2; exit 1; }
  expect 'a tap there' '-> ok' 'tap 227 227'
  tile 'its click' clicked
  expect 'tile show' '-> ok' 'tile show .BrokenTile' 'wait 500'
  expect 'the face before it' 'launcher -> face' "$right" 'settle 10000 300' launcher
  # A tile the user takes away is gone from there, until it is asked for by name.
  expect 'taking the first away' 'launcher -> face' 'tile show .BrokenTile' 'wait 500' 'tile remove' 'settle 10000 300' launcher
  drive "$left" >/dev/null
  tile 'the first one now' 'Seconds '
  expect 'the crown' 'launcher -> face' 'key STEM_PRIMARY' 'settle 10000 300' launcher
  expect 'the last one shown' '-> ok' 'launcher tiles'
  tile 'the last one shown' 'Seconds '
  expect 'Back' 'launcher -> face' 'wait 500' back 'settle 10000 300' launcher
  drive quit >/dev/null
  python3 "$root/scripts/wear-tile-pixels.py" "$out/tile.png"
  echo "The app's tiles were beside the watch face, and led to the app and back"
  exit 0
fi
if [[ -n "${WEAR_ONGOING:-}" ]]; then
  shown Running
  drive 'wait 300' >/dev/null
  expect 'the listing' 'ongoing -> 1: Morning run — Lap A #1 01:' 'settle 10000 300' 'notifications ongoing'
  expect 'the stopped timer' '2: Kettle — 01:30' 'notifications ongoing'
  # The newest is on the face, and its stopwatch goes on there.
  drive home 'settle 10000 300' >/dev/null
  status() { drive nodes | tee -a "$out/control.log" | grep -oE 'Lap A #1 [0-9:]+' | head -1; }
  expect 'the face' 'clickable desc="Morning run"' nodes
  expect 'a screenshot' '-> ok' "shot $shots/ongoing.png"
  first="$(status)"
  drive 'wait 1500' >/dev/null
  later="$(status)"
  [[ -n "$first" && -n "$later" && "$first" != "$later" ]] || { echo "wear-home-check: the stopwatch stands still: '$first', '$later'" >&2; exit 1; }
  # A swipe up that starts on it leads to the notifications, as one beside it does.
  expect 'a swipe up from it' 'launcher -> notifications' 'swipe 227 350 227 100' 'settle 10000 300' launcher
  drive 'launcher face' 'settle 10000 300' >/dev/null
  # A tap sends its touch intent, which the running activity (singleTop) gets.
  expect 'a tap' '-> tapped' 'tap-text Morning run'
  shown 'Touched: Morning run'
  expect 'the app in front' 'OngoingTestActivity=resumed' stack
  # Both are above the apps. The app says something new while the list is there, and then that the run has ended.
  expect 'the list' 'text="Life test"' 'launcher apps' 'settle 10000 300' nodes
  expect 'the list' 'text="Kettle"' nodes
  expect 'a settled screen, though it counts' '-> settled' 'settle 3000 300'
  expect 'a screenshot' '-> ok' "shot $shots/ongoing-apps.png"
  run="$(drive notifications | grep -oE '[0-9]+: Morning run' | cut -d: -f1)"
  expect 'pausing' '-> ok' "notifications action $run 1"
  shown Paused
  expect 'the other one' '-> tapped' 'tap-text Kettle'
  shown 'Touched: Kettle'
  run="$(drive notifications | grep -oE '[0-9]+: Morning run' | cut -d: -f1)"
  drive "notifications action $run 2" home 'settle 10000 300' >/dev/null
  expect 'the one left' 'clickable desc="Kettle"' nodes
  got="$(drive 'notifications clear' 'wait 700' 'settle 10000 300' 'notifications ongoing' nodes | tee -a "$out/control.log")"
  [[ "$got" == *'ongoing -> none'* && "$got" != *Kettle* ]] || { echo "wear-home-check: it is shown after its end: $got" >&2; exit 1; }
  drive quit >/dev/null
  png "$out/ongoing.png" "$out/ongoing-apps.png"
  echo "What goes on showed on the watch face and above the apps, counted, and led back to the app"
  exit 0
fi
if [[ -n "${WEAR_NOTIFICATIONS:-}" ]]; then
  shown Notifications
  drive home >/dev/null
  expect 'the dot on the face' 'desc="5 notifications"' 'settle 10000 300' nodes
  expect 'a swipe up on the face' 'launcher -> notifications' 'swipe 227 350 227 100' 'settle 10000 300' launcher
  expect 'the list' 'Are you coming?' nodes
  expect 'a screenshot' '-> ok' "shot $shots/notifications.png"
  # The summary of a group that is there is not in the list. One posted again leaves the list where it was scrolled to.
  got="$(drive nodes | tee -a "$out/control.log")"
  [[ "$got" != *'2 new messages'* ]] || { echo "wear-home-check: a group's summary beside the group" >&2; exit 1; }
  expect 'the end of the list' 'clickable text="Clear all"' 'rotary 12' 'settle 10000 300' nodes
  expect 'a post meanwhile' 'action 1 2 -> ok' 'notifications action 1 2'
  expect 'the end of the list still' 'clickable text="Clear all"' 'wait 700' 'settle 10000 300' nodes
  expect 'the start of the list' 'pressed: Mark read' 'rotary -12' 'settle 10000 300' nodes
  # A reply that is typed, on the screen with the label of its RemoteInput; then one of its choices.
  expect 'the message' '-> tapped' 'tap-text Ana'
  shown 'Mark read'
  expect 'its reply' '-> tapped' 'tap-text Reply'
  shown 'Reply to Ana'
  # What the app posts meanwhile does not take the reply away.
  expect 'typing' 'text="See you soon"' 'type See you soon' 'notifications action 1 2' 'wait 700' 'settle 10000 300' nodes
  expect 'sending' '-> tapped' 'tap-text Send'
  shown 'typed: See you soon'
  expect 'the reply again' '-> tapped' 'tap-text Reply'
  shown 'On my way'
  expect 'a choice' '-> tapped' 'tap-text On my way'
  shown 'chosen: On my way'
  # The words of a choice, but typed.
  expect 'the reply once more' '-> tapped' 'tap-text Reply'
  shown 'Reply to Ana'
  expect 'typing a choice' '-> tapped' 'type On my way' 'tap-text Send'
  shown 'typed: On my way'
  # The Enter key sends it once, though it is pressed and released.
  expect 'the reply with a keyboard' '-> tapped' 'tap-text Reply'
  shown 'Reply to Ana'
  expect 'Enter' 'key ENTER -> ok' 'type Seven' 'settle 10000 300' 'key ENTER'
  shown 'typed: Seven'
  # The command leads to the list, from an open one and from a reply to it.
  expect 'the list by command' '3 of 4 checks passed' 'launcher notifications' 'settle 10000 300' nodes
  expect 'the message again' '-> tapped' 'tap-text Ana'
  expect 'a reply' '-> tapped' 'settle 10000 300' 'tap-text Reply'
  shown 'Reply to Ana'
  expect 'the list by command' '3 of 4 checks passed' 'launcher notifications' 'settle 10000 300' nodes
  expect 'the message once more' '-> tapped' 'tap-text Ana'
  shown 'Mark read'
  expect 'an action' '-> tapped' 'tap-text Mark read'
  shown 'pressed: Mark read'
  # Back leads to the list. The app takes back what is shown, and the screen follows.
  expect 'Back to the list' 'launcher -> notifications' back 'settle 10000 300' launcher
  shown 'Build finished'
  # An open one follows the app, also one whose builder the app keeps, which posts the same object again.
  expect 'the ongoing one' '-> tapped' 'tap-text Trip'
  shown 'Day 3 of 14'
  expect 'its action' '-> tapped' 'tap-text Next day'
  shown 'Day 4 of 14'
  expect 'the list once more' 'launcher -> notifications' back 'settle 10000 300' launcher
  # Back leads to where the list was scrolled to.
  expect 'one at the end of the list' '-> tapped' 'rotary 12' 'settle 10000 300' 'tap-text Build finished'
  shown 'Run again'
  expect 'the end of the list after Back' 'clickable text="Clear all"' back 'settle 10000 300' nodes
  # Its own action for a watch, and its contentIntent, which starts an activity and takes the notification away.
  expect 'another one, the oldest' '-> tapped' 'rotary 12' 'settle 10000 300' 'tap-text Build finished'
  shown 'Run again'
  expect 'all of its text' 'ran out of memory after two minutes' nodes
  expect 'opening it' '-> tapped' 'tap-text Open'
  shown 'Round row 0'
  expect 'the app in front' 'launcher -> app' launcher
  # A reply whose PendingIntent starts an activity brings the app to the front too.
  drive 'launcher notifications' 'settle 10000 300' >/dev/null
  expect 'one more' '-> tapped' 'rotary 12' 'settle 10000 300' 'tap-text Survey'
  shown Answer
  expect 'its reply' '-> tapped' 'tap-text Answer'
  expect 'sending it' '-> tapped' 'settle 10000 300' 'tap-text Good'
  shown 'Opened with: Good'
  expect 'the app in front again' 'launcher -> app' launcher
  # And leaves nothing of the watch's over what was below that activity.
  got="$(drive back 'settle 10000 300' launcher nodes | tee -a "$out/control.log")"
  [[ "$got" == *'launcher -> app'* && "$got" == *'Round row 0'* ]] || { echo "wear-home-check: after the reply's activity: $got" >&2; exit 1; }
  # Dismiss takes one away and leads to the list.
  drive 'launcher notifications' 'settle 10000 300' >/dev/null
  expect 'one to dismiss' '-> tapped' 'rotary 12' 'settle 10000 300' 'tap-text Survey'
  shown Dismiss
  expect 'dismissing it' '-> tapped' 'tap-text Dismiss'
  got="$(drive 'settle 10000 300' 'rotary 12' 'settle 10000 300' nodes 'rotary -12' 'settle 10000 300' nodes | tee -a "$out/control.log")"
  [[ "$got" == *'Clear all'* && "$got" != *Survey* ]] || { echo "wear-home-check: after Dismiss: $got" >&2; exit 1; }
  # An open one that is taken back leads to where the list was too, here its start, wherever that one was scrolled to.
  expect 'one that will go' '-> tapped' 'rotary -12' 'settle 10000 300' 'tap-text Ana'
  shown 'Mark read'
  expect 'the start of the list when it is gone' '] text="Notifications"' 'rotary 12' 'settle 10000 300' 'notifications dismiss 1' 'wait 700' 'settle 10000 300' nodes
  # Clear all leaves the one that is ongoing.
  expect 'clearing' '-> ok' 'launcher notifications' 'settle 10000 300' 'rotary 12' 'settle 10000 300'
  expect 'clearing' '-> tapped' 'tap-text Clear all'
  shown 'Day 4 of 14'
  expect 'the one left' 'notifications -> 1: Trip' notifications
  expect 'Back to the face' 'launcher -> face' back 'settle 10000 300' launcher
  expect 'the dot again' 'desc="1 notification"' nodes
  drive 'clock 2030-03-04T09:41:00Z' 'notifications clear' >/dev/null
  shown 9:41
  expect 'none' 'text="No notifications"' 'launcher notifications' 'settle 10000 300' nodes
  drive quit >/dev/null
  png "$out/notifications.png"
  echo "The app's notifications showed under the watch face, and were answered, opened and dismissed there"
  exit 0
fi
shown 'LifeActivity csr'
expect 'the app in front' 'launcher -> app' launcher
# Home: the app is stopped and the face has the simulated time. The activity is not told of any screen in front of it.
expect 'home' '-> ok' home
shown 9:41
expect 'the face' 'launcher -> face' launcher
expect 'the stopped app' 'LifeActivity=stopped' stack
expect 'a screenshot' '-> ok' "shot $shots/face.png"
# The crown's button: from the face to the list, and from the list to the face. The app never hears of it.
expect 'the crown on the face' '-> ok' 'key STEM_PRIMARY'
shown 'Life test'
expect 'the list' 'launcher -> apps' launcher
expect 'a screenshot' '-> ok' "shot $shots/apps.png"
expect 'the crown on the list' 'launcher -> face' 'key STEM_PRIMARY' 'settle 10000 300' launcher
expect 'the list by command' 'launcher -> apps' 'launcher apps' 'settle 10000 300' launcher
# The crown's turns scroll the list.
before="$(drive nodes | tee -a "$out/control.log")"
drive 'rotary 2' 'settle 10000 300' >/dev/null
[[ "$before" != "$(drive nodes | tee -a "$out/control.log")" ]] || { echo "wear-home-check: the crown did not scroll the list" >&2; exit 1; }
# The app comes back as it was, by its own name and by that of the activity its task did not start with.
expect 'the app' '-> tapped' 'tap-text Life test'
shown 'LifeActivity csrLpTEsr'
expect 'the crown in the app' 'launcher -> face' 'key STEM_PRIMARY' 'settle 10000 300' launcher
expect 'another activity of the task' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Crown test'
shown 'LifeActivity csrLpTEsrLpTEsr'
# Back on the first activity, which is no leave hint; on the list and the face, Back ends at the face.
expect 'Back out of the app' 'launcher -> face' back 'settle 10000 300' launcher
expect 'Back on the list' 'launcher -> face' 'launcher apps' 'settle 10000 300' back 'settle 10000 300' launcher
expect 'Back on the face' 'launcher -> face' back 'settle 10000 300' launcher
expect 'resume' 'launcher -> app' resume 'settle 10000 300' launcher
shown 'LifeActivity csrLpTEsrLpTEsrpTEsr'
# An activity with an affinity of its own is started. There is one stack, so it goes on top of the first one.
expect 'another task' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Other task'
shown 'OtherActivity csr'
# Each of the two comes back as it was, the one tapped, and not a second copy of it. The singleTask one gets the intent, between onStart and onResume.
expect 'the first task' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Life test'
shown 'LifeActivity csrLpTEsrLpTEsrpTEsrLpTEsr'
expect 'the other task again' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Other task'
shown 'OtherActivity csrLpTEsIr'
# By command, as a tap: by label from the app in front, by number from the face, and by class.
expect 'the entries' '/.LifeActivity "Life test"' 'launcher list'
expect 'opening one' '-> ok' 'launcher open life test'
shown 'LifeActivity csrLpTEsrLpTEsrpTEsrLpTEsrLpTEsr'
number="$(drive 'launcher list' | grep -oE '[0-9]+: [^ ]*OtherActivity' | cut -d: -f1)"
expect 'and the other' '-> ok' home 'settle 10000 300' "launcher open $number"
shown 'OtherActivity csrLpTEsIrLpTEsIr'
expect 'another package' 'no such app' 'launcher open other.app/.LifeActivity'
expect 'by its class' '-> ok' home 'launcher open .OtherActivity'
shown 'OtherActivity csrLpTEsIrLpTEsIrLpTEsIr'
expect 'one that is not there' 'no such app' 'launcher open 99'
expect 'finishing it' '-> tapped' 'tap-text Finish'
shown 'LifeActivity csrLpTEsrLpTEsrpTEsrLpTEsrLpTEsrLpTEsr'
# A dialog the stopped app shows stays behind the face, and is there when the app is back.
expect 'a late dialog' 'launcher -> face' 'tap-text Dialog later' 'wait 300' home 'wait 2500' 'settle 10000 300' launcher
got="$(drive nodes | tee -a "$out/control.log")"
[[ "$got" == *9:4* && "$got" != *'A late dialog'* ]] || { printf 'wear-home-check: a dialog over the face\n%s\n' "$got" >&2; exit 1; }
expect 'the app with it' '-> ok' resume
shown 'A late dialog'
drive back 'settle 10000 300' >/dev/null
# `home` leads from the list to the face too, and the lock screen covers either.
expect 'home on the list' 'launcher -> face' 'launcher apps' 'settle 10000 300' home 'settle 10000 300' launcher
expect 'the lock screen' 'launcher -> lock' lock launcher
expect 'unlocking' 'launcher -> app' unlock 'settle 10000 300' launcher
# The last activity finishes: the process stays, behind the face, and the list starts the app anew.
expect 'finishing the last' '-> tapped' 'clock 2030-03-04T09:41:00Z' 'tap-text Finish'
shown 9:41
expect 'no activity' 'activity -> none' activity
expect 'the lock screen over it' 'launcher -> face' lock 'wait 2500' unlock 'settle 10000 300' launcher
expect 'the app anew' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Life test'
shown 'LifeActivity csr'
expect 'a restart behind the face' 'launcher -> app' home 'settle 10000 300' restart 'settle 10000 300' launcher
# Where the tile host was not built, a swipe to the tiles says so.
expect 'the tiles without their host' 'Tile error: no tile host at /no-tile-host.apk' home 'settle 10000 300' 'swipe 380 227 100 227' 'wait 500' 'settle 10000 300' nodes
expect 'Back from there' 'launcher -> face' back 'settle 10000 300' launcher
# A phone has a home screen of its own: the app is in front again, and Home leads there.
expect 'another device' 'launcher -> app' home 'settle 10000 300' 'device phone' 'settle 10000 300' launcher
expect 'the app on it' '=resumed' stack
expect 'its home screen' 'launcher -> home' home 'settle 10000 300' launcher
drive quit >/dev/null
png "$out/face.png" "$out/apps.png"
echo "The watch face and the list of apps showed, and the app stopped behind them and came back"
