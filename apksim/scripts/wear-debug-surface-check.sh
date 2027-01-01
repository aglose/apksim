#!/bin/bash
# The adb broadcasts that tell a watch to show a tile, a watch face or a complication (DEBUG_SURFACE and DEBUG_SYSUI,
# docs/internals/wear-home.md), sent by adb as Google's documentation and Android Studio have them:
# wear-debug-surface-check.sh WEARAPP.apk WATCHFACE.apk OUTPUT [IMAGE]
# Needs scripts/build-tile-host.sh first, or WEAR_TILE_HOST=FILE. adb comes from PATH, or $ADB.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$3" && cd "$3" && pwd)"
port="${WEAR_PORT:-7551}" adb_port="${WEAR_ADB_PORT:-5655}"
image="${4:-}" adb="${ADB:-adb}" name=apksim-wear-debug-$$ pid=
cp "$1" "$out/wear.apk"
cp "$2" "$out/face.apk"
cp "${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}" "$out/tile-host.apk"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
stop() {
  "$adb" disconnect "127.0.0.1:$adb_port" >/dev/null 2>&1 || true
  if [[ -n "$image" ]]; then
    docker logs "$name" >>"$out/runtime.log" 2>&1 || true
    docker rm -f "$name" >/dev/null 2>&1 || true
  elif [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
}
trap stop EXIT
# launch APK OPTION...
launch() {
  local apk=$1 host=$out/tile-host.apk answered=
  shift
  [[ -z "$image" ]] || host=/work/tile-host.apk
  local args=(--headless --device watch --clock 2030-03-04T09:41:00Z --timezone UTC --control "$port" --adb "$adb_port" --jvm "-Dapksim.tileHost=$host" "$@")
  if [[ -n "$image" ]]; then
    docker run -d --name "$name" --platform "linux/$(docker image inspect -f '{{.Architecture}}' "$image")" \
      -p "127.0.0.1:$port:$port" -p "127.0.0.1:$adb_port:$adb_port" -v "$out:/work" "$image" "${args[@]}" --control-bind 0.0.0.0 "$apk" >/dev/null
  else
    "${APKSIM:-$root/apksim}" "${args[@]}" "$out/$apk" >>"$out/runtime.log" 2>&1 &
    pid=$!
  fi
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
    sleep 0.25
  done
  [[ -n "$answered" ]] || { echo "wear-debug-surface-check: $apk never answered on the control channel" >&2; exit 1; }
  for _ in $(seq 1 40); do
    if "$adb" connect "127.0.0.1:$adb_port" | grep -q 'connected to' && [[ "$("$adb" -s "127.0.0.1:$adb_port" shell getprop sys.boot_completed)" == 1* ]]; then return; fi
    sleep 0.25
  done
  echo "wear-debug-surface-check: adb did not connect to $apk" >&2
  exit 1
}
wrong() { printf 'wear-debug-surface-check: %s\n' "$*" >&2; exit 1; }
# sent WHAT RESULT COMMAND: `am broadcast` prints RESULT as its last line.
sent() {
  local got
  got="$("$adb" -s "127.0.0.1:$adb_port" shell "am broadcast -a com.google.android.wearable.app.$3" | tr -d '\r' | tee -a "$out/adb.log" | tail -1)"
  [[ "$got" == "Broadcast completed: $2" ]] || wrong "$1: not \"$2\" but: $got"
}
# expect WHAT TEXT CMD...: the control commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || wrong "$what: no \"$text\" in: $got"
}
until_it() {
  local got=
  for _ in $(seq 1 30); do
    got="$(drive "$3" | tee -a "$out/control.log")"
    if grep -Fq -- "$2" <<<"$got"; then return; fi
    sleep 0.5
  done
  wrong "$1: no \"$2\" in: $got"
}
rm -f "$out/control.log" "$out/adb.log" "$out/runtime.log"

# Tiles and widgets. The app's tiles are Broken, Clock, Counter, Deep and Eager in some order, and its widgets follow them: `tile list` has it.
launch wear.apk --launcher --activity .LifeActivity
tile=dev.apksim.wearapp/dev.apksim.wearapp.CounterTile
place="$(drive 'tile list' | tr ';' '\n' | grep -n CounterTile | cut -d: -f1)"
index=$((place - 1))
count="$(drive 'tile list' | tr ';' '\n' | grep -c wearapp)"
sent 'the version' 'result=1, data="2"' 'DEBUG_SURFACE --es operation version'
sent 'adding a tile' "result=1, data=\"Index=[$index]\"" "DEBUG_SURFACE --es operation 'add-tile' --ecn component '$tile'"
expect 'the app, still in front' 'launcher -> app' launcher
sent 'showing it' 'result=1' "DEBUG_SYSUI --es operation show-tile --ei index $index"
expect 'the screen' 'launcher -> tiles' launcher
until_it 'the tile' 'CounterTile shown requests=1' tile
expect 'its content' '-> ok' 'wait until textContains=Count present 15000'
sent 'a place without one' "result=2, data=\"show-tile failed. no tile at $count: there are $count\"" "DEBUG_SYSUI --es operation show-tile --ei index $count"
sent 'no place' 'result=3, data="An index is required."' 'DEBUG_SYSUI --es operation show-tile'
sent 'a tile the app has not' "result=2, data=\"add-tile failed. $(drive 'tile show dev.apksim.wearapp/dev.apksim.wearapp.NoTile' | sed 's/.*error: //')\"" 'DEBUG_SURFACE --es operation add-tile --ecn component dev.apksim.wearapp/.NoTile'
sent 'no tile' 'result=3, data="A component name is required."' 'DEBUG_SURFACE --es operation add-tile'
sent 'removing the one shown' 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $tile"
expect 'the face' 'launcher -> face' 'settle 10000 300' launcher
sent 'removing it again' 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $tile"
sent 'one less' "result=2, data=\"show-tile failed. no tile at $((count - 1)): there are $((count - 1))\"" "DEBUG_SYSUI --es operation show-tile --ei index $((count - 1))"
sent 'adding it again, where it was' "result=1, data=\"Index=[$index]\"" "DEBUG_SURFACE --es operation add-tile --ecn component $tile"
# Removed while it is not on the screen: its service hears of it all the same, and `launcher tiles` does not lead to it.
# By the other names a tile can have, which lead to the same one.
for short in dev.apksim.wearapp/.CounterTile dev.apksim.wearapp/CounterTile; do
  sent "removing $short" 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $short"
  sent "adding $short" "result=1, data=\"Index=[$index]\"" "DEBUG_SURFACE --es operation add-tile --ecn component $short"
done
sent 'showing it again' 'result=1' "DEBUG_SYSUI --es operation show-tile --ei index $index"
expect 'its events' '-> ok' 'wait until textContains=aelrae present 15000' 'launcher face'
sent 'removing it unseen' 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $tile"
expect 'the first tile' 'BrokenTile' 'launcher tiles' 'wait 500' tile
sent 'showing the next in its place' 'result=1' "DEBUG_SYSUI --es operation show-tile --ei index $index"
sent 'adding it once more' "result=1, data=\"Index=[$index]\"" "DEBUG_SURFACE --es operation add-tile --ecn component $tile"
sent 'showing it once more' 'result=1' "DEBUG_SYSUI --es operation show-tile --ei index $index"
expect 'its events, the last removal too' '-> ok' 'wait until textContains=aelraelrae present 15000'
# A tile that has started the app, and is removed: Back out of the app does not lead to it.
expect 'the app from it' '-> tapped' 'settle 10000 300' 'tap-text Open'
expect 'the app in front' '-> ok' 'wait until textContains=Round present 15000'
sent 'removing it behind the app' 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $tile"
expect 'out of the app' 'launcher -> face' back 'settle 10000 300' back 'settle 10000 300' launcher
# A widget hears of it too, while another one is on the screen.
widget=dev.apksim.wearapp/dev.apksim.wearapp.CounterWidgetService
expect 'a widget' '-> ok' 'tile show .CounterWidgetService small' 'wait until textContains=events present 15000'
expect 'another widget' '-> ok' 'tile show .LateWidgetService' 'settle 10000 300'
sent 'removing the widget unseen' 'result=1, data="Tile(s) removed."' "DEBUG_SURFACE --es operation remove-tile --ecn component $widget"
expect 'the other one, still there' 'LateWidgetService' 'wait 500' tile
expect 'its events, the removal too' '-> ok' 'tile show .CounterWidgetService' 'wait until textContains=ara present 15000'
sent 'an operation there is not' 'result=3, data="Unrecognized operation frobnicate"' 'DEBUG_SURFACE --es operation frobnicate'
sent 'one of the other action' 'result=3, data="Unrecognized operation show-tile"' 'DEBUG_SURFACE --es operation show-tile --ei index 0'
sent 'no such action' 'result=0' 'DEBUG_SOMETHING --es operation version'
drive quit >/dev/null
stop

# Watch faces and complications.
launch face.apk --launcher
app=dev.apksim.watchface
sent 'a watch face' 'result=1' "DEBUG_SURFACE --es operation set-watchface --ecn component '$app/$app.PlainFace'"
expect 'which is loaded by then' 'PlainFace shown' watchface
expect 'the app list' 'launcher -> apps' 'launcher apps' launcher
sent 'the watch face, shown' 'result=1' 'DEBUG_SYSUI --es operation show-watchface'
expect 'the face' 'launcher -> face' launcher
sent 'a face the app has not' "result=2, data=\"set-watchface failed. no watch face $app/$app.NoFace; the app has $app/.BareFace, $app/.PlainFace\"" "DEBUG_SURFACE --es operation set-watchface --ecn component $app/.NoFace"
sent 'a face without code' 'result=2, data="set-watchface failed. a face in the Watch Face Format is shown by its APK here: apksim watchface show FACE.apk"' 'DEBUG_SURFACE --es operation set-watchface --es watchFaceId dev.apksim.formatface'
complication() { echo "DEBUG_SURFACE --es operation set-complication --ecn component '$app/$app.$1' --ecn watchface '$app/$app.$2' --ei slot $3 --ei type $4"; }
sent 'a complication' 'result=1' "$(complication ClockComplication PlainFace 101 4)"
until_it 'its data' '.ClockComplication LONG_TEXT shown' watchface
sent 'a type the slot has not' 'result=2, data="set-complication failed. dev.apksim.watchface/.ClockComplication has no SMALL_IMAGE; it declares LONG_TEXT"' "$(complication ClockComplication PlainFace 101 7)"
sent 'a slot it has not' 'result=2, data="set-complication failed. the watch face has no slot 7"' "$(complication ClockComplication PlainFace 7 4)"
sent 'a type there is not' 'result=3, data="A type is required, and one that is known."' "$(complication ClockComplication PlainFace 101 99)"
# From another screen, it brings the face to the front.
sent 'it again, from the apps' 'result=1' "$(drive 'launcher apps' >/dev/null; complication ClockComplication PlainFace 101 4)"
expect 'the face once more' 'launcher -> face' launcher
# With the face not loaded, it must not come back with it.
expect 'a restart' '.PlainFace not loaded' 'launcher apps' restart 'wait 1000' watchface
sent 'taking it away' 'result=1' "DEBUG_SURFACE --es operation unset-complication --ecn component $app/$app.ClockComplication"
expect 'the other one alone' 'CountComplication SHORT_TEXT' watchface
if drive watchface | grep -q ClockComplication; then wrong 'the complication is still there'; fi
unset() { echo "DEBUG_SURFACE --es operation unset-complication --ecn component $app/$1"; }
sent 'taking away one there is not' "result=2, data=\"unset-complication failed. $(drive 'complication show NoComplication' | sed "s|.*error: ||; s| NoComp| $app/NoComp|")\"" "$(unset NoComplication)"
# By its bare name, and out of a slot that the style has off too, which would have it once it is on.
expect 'a slot that is off' 'slot 103 off' watchface
sent 'taking away one by its bare name' 'result=1' "$(unset CountComplication)"
expect 'a style with that slot' '-> ok' 'watchface style slots=count' 'settle 10000 300'
until_it 'its slot' 'slot 103 [' watchface
if drive watchface | grep -q CountComplication; then wrong 'the complication is still there, or came back with its slot'; fi
expect 'one chosen for a slot that is on' '-> ok' 'watchface set 103 CountComplication'
expect 'which goes off' '-> ok' 'watchface style slots=unread' 'settle 10000 300'
until_it 'its slot, off' 'slot 103 off' watchface
sent 'taking that one away' 'result=1' "$(unset .CountComplication)"
expect 'the style again' '-> ok' 'watchface style slots=count' 'settle 10000 300'
until_it 'its slot' 'slot 103 [' watchface
if drive watchface | grep -q CountComplication; then wrong 'the complication came back with its slot'; fi
# A face whose control service has no answer is a wallpaper after 20 s, with no slots to take anything out of.
sent 'a face without slots' 'result=1' "DEBUG_SURFACE --es operation set-watchface --ecn component $app/$app.BareFace"
expect 'as a wallpaper' '.BareFace shown (its control service gave no face in 20 s)' watchface
sent 'taking a complication out of it' 'result=1' "$(unset ClockComplication)"
expect 'the face, still there' '.BareFace shown' watchface
sent 'no watch face' 'result=1' 'DEBUG_SURFACE --es operation unset-watchface'
expect 'the clock' 'no watch face' watchface
sent 'none to take away' 'result=2, data="unset-watchface failed. no watch face is set"' 'DEBUG_SURFACE --es operation unset-watchface'
# A complication names the face it is for, which is shown for it.
sent 'a complication and its face' 'result=1' "$(complication ClockComplication PlainFace 101 4)"
expect 'both' '.PlainFace shown' watchface
expect 'both' '.ClockComplication LONG_TEXT' watchface
# One that is taken away while it loads: neither of the two says that it is there.
"$adb" -s "127.0.0.1:$adb_port" shell settings put global plain_face_loads_ms 3000
for operation in "DEBUG_SURFACE --es operation set-watchface --ecn component $app/$app.PlainFace" "$(complication ClockComplication PlainFace 101 4)"; do
  name="${operation#*operation }" name="${name%% *}"
  drive 'watchface remove' >/dev/null
  (until_it 'the face on its way' '.PlainFace loading' watchface; drive 'watchface remove' >/dev/null) &
  meanwhile=$!
  sent "$name of a face that is taken away" "result=2, data=\"$name failed. $app/.PlainFace did not stay the watch face while it was loading: no watch face\"" "$operation"
  wait "$meanwhile"
done
sent 'one that takes its time' 'result=1' "$(complication ClockComplication PlainFace 101 4)"
expect 'it is there' '.PlainFace shown' watchface
rm "$out/tile-host.apk"
drive quit >/dev/null
stop

# Without the watch's own screens there is no system UI to answer, nor on a watch without the tile host.
launch face.apk --no-activity --launcher
sent 'the version without a tile host' "result=2, data=\"version failed. $(drive 'watchface show PlainFace' | sed -n 's/.*error: \(no tile host at [^:]*\):.*/\1/p'): tiles need a source checkout of apksim, where scripts/build-tile-host.sh builds it\"" 'DEBUG_SURFACE --es operation version'
drive quit >/dev/null
stop
launch wear.apk --activity .LifeActivity
sent 'the version without --launcher' 'result=0' 'DEBUG_SURFACE --es operation version'
drive quit >/dev/null
echo "wear-debug-surface-check: passed"
