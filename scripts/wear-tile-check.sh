#!/bin/bash
# The Wear fixture's tiles and its widget, drawn by the tile host (docs/internals/wear-tiles.md), against the local runtime or a Linux image.
# wear-tile-check.sh APK OUTPUT [IMAGE]   Needs scripts/build-tile-host.sh first, or WEAR_TILE_HOST=FILE.
# WEAR_TILE_RENDERER=FILE: a shorter check of the same tiles drawn by a watch's own renderer (not in CI, which has none).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7549}"
cp "$1" "$out/wear.apk"
echo "not an APK" >"$out/tile-host.apk"  # the good one comes later
good="${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}"
[[ -f "$good" ]] || { echo "wear-tile-check: no tile host at $good" >&2; exit 1; }
args=(--headless --device watch --no-activity --control "$port")
renderer="${WEAR_TILE_RENDERER:-}"
if [[ -n "$renderer" ]]; then
  [[ -z "${3:-}" ]] || { echo "wear-tile-check: WEAR_TILE_RENDERER is for the local runtime" >&2; exit 2; }
  args+=(--jvm "-Dapksim.tileRenderer=$renderer")
fi
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-wear-tile-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    "${args[@]}" --control-bind 0.0.0.0 --jvm -Dapksim.tileHost=/work/tile-host.apk wear.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  "${APKSIM:-$root/apksim}" "${args[@]}" --jvm "-Dapksim.tileHost=$out/tile-host.apk" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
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
  grep -Fq -- "$text" <<<"$got" || { printf 'wear-tile-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown TEXT: waits for it on the screen, and for the screen to be still.
shown() {
  local got
  got="$(drive "wait until textContains=$1 present 15000" 'settle 10000 300' | tee -a "$out/control.log")"
  grep -q '^wait until .* -> ok ' <<<"$got" || { printf 'wear-tile-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2; drive tile nodes >&2; exit 1; }
}

rm -f "$out/control.log"
if [[ -n "$renderer" ]]; then
  cp "$good" "$out/tile-host.apk"
  drew="shown by the watch's renderer renders="
  expect 'a tile' '-> ok' 'tile show CounterTile'
  shown 'Count 0 on round'
  expect 'its status' "${drew}1" tile
  expect 'the add event' 'Events a"' nodes
  expect 'a refresh' '-> ok' 'tile refresh' 'settle 10000 300'
  expect 'the same again' "${drew}2" tile
  expect 'a screenshot' '-> ok' "shot $shots/tile.png"
  expect 'Add' '-> tapped' 'tap-text Add'
  shown 'Count 1 on round'
  expect 'a text bound to the state' 'Live 1' nodes
  expect 'the click' 'Click Add' nodes
  expect 'drawn again' "${drew}3" tile
  expect 'Open' '-> tapped' 'tap-text Open'
  shown 'Round row 0'
  drive back >/dev/null
  shown Live
  expect 'a tile too deep' '-> ok' 'tile show DeepTile'
  shown 'Tile error: Instance failed to render and attach the tile'
  expect 'why' 'Layout depth exceeds maximum allowed depth' tile
  expect 'a tile after it' '-> ok' 'tile show BrokenTile'
  shown Sooner
  expect 'a request that fails' '-> ok' 'tile refresh'
  shown 'Tile error: no answer to the tile request'
  expect 'the first again' '-> ok' 'tile show CounterTile'
  shown 'Count 0 on round'
  expect 'taking it away' 'tile -> no tile' 'tile remove' 'wait 500' tile
  expect 'a new one' '-> ok' 'tile show CounterTile'
  shown 'Events ara'
  expect 'a widget' '-> ok' 'tile show CounterWidgetService'
  shown 'Type 1 187x112'
  expect 'the add event' 'Widget events a"' nodes
  expect 'a screenshot' '-> ok' "shot $shots/widget.png"
  expect 'Tap' '-> tapped' 'tap-text Tap'
  shown 'Taps 1'
  expect 'Rows' '-> tapped' 'tap-text Rows'
  shown 'Round row 0'
  drive back >/dev/null
  shown 'Taps 1'
  expect 'the small container' '-> ok' 'tile show CounterWidgetService small'
  shown 'Type 2 187x72'
  expect 'Rows, whose number is in the other click' '-> tapped' 'tap-text Rows'
  shown 'Round row 0'
  drive back >/dev/null
  shown 'Taps 1'
  expect "a tile's place" '-> ok' 'tile show CounterWidgetService tile'
  shown 'Type 0 165x114'
  expect 'its label above it' 'text="Counter widget"' nodes
  expect 'a screenshot' '-> ok' "shot $shots/widget-tile.png"
  expect 'a widget that is late' '-> ok' 'tile show LateWidgetService small'
  shown 'Tile error: no answer to the widget request'
  shown Late
  expect 'no failure any more' "$drew" tile
  expect 'a newer document' '-> ok' 'tile show NewerWidgetService large'
  shown 'Tile error: '
  expect 'the first widget again' '-> ok' 'tile show CounterWidgetService'
  shown 'Taps 1'
  expect 'taking it away' 'tile -> no tile' 'tile remove' 'wait 500' tile
  expect 'a new one' '-> ok' 'tile show CounterWidgetService'
  shown 'Widget events ara'
  drive quit >/dev/null
  python3 "$root/scripts/wear-tile-pixels.py" "$out/tile.png" "$out/widget.png" "$out/widget-tile.png"
  echo "The watch's renderer drew the fixture's tiles and widget; the refused ones said why"
  exit
fi
expect 'the tiles in the manifest' 'dev.apksim.wearapp/.CounterTile "Counter"' 'tile list'
expect 'before any tile' 'no tile' tile
expect 'a tile the app lacks' 'error: no tile NoSuchTile' 'tile show NoSuchTile'
# A tile host that does not work: the app's run goes on, and says why.
expect 'a broken tile host' '-> ok' 'tile show CounterTile'
shown 'Tile error: the tile host does not work'
expect 'its status' '.CounterTile error: the tile host does not work' tile
cp "$good" "$out/tile-host.new" && mv -f "$out/tile-host.new" "$out/tile-host.apk"
expect 'a tile by its simple name' 'ok dev.apksim.wearapp/.CounterTile' 'tile show CounterTile'
shown 'Count 0 on round'
# Drawn once, with the add and enter events before the first request.
expect 'the tile' 'shown requests=1 renders=1' tile
expect 'the events' 'Events ae' nodes
expect 'a text bound to the state' 'Live 0' nodes
expect 'a screenshot' '-> ok' "shot $shots/tile.png"
# A LoadAction: a new request that carries the state the button was given.
expect 'Add' '-> tapped' 'tap-text Add'
shown 'Count 1 on round'
expect 'a text bound to the state' 'Live 1' nodes
expect 'Add again' '-> tapped' 'tap-text Add'
shown 'Count 2 on round'
expect 'the click' 'Click Add' nodes
expect 'two more requests' 'shown requests=3 renders=3' tile
expect 'a refresh' '-> ok' 'tile refresh' 'settle 10000 300'
expect 'a refresh keeps the state' 'Count 2 on round' nodes
# The click belongs to the request it made: an app that acts on it would do so again on every refresh.
shown 'Click none'
# A LaunchAction: the app's activity above the tile, which is left and entered again on Back.
expect 'Open' '-> tapped' 'tap-text Open'
shown 'Round row 0'
expect 'the activity it opened' 'dev.apksim.wearapp.ModernActivity' activity
# That activity asks the watch to update the tile below it.
expect 'an update the app asked for' 'shown requests=5 renders=5' 'settle 10000 300' tile
drive back >/dev/null
shown 'Count 2 on round'
expect 'after Back' '-> ok' 'tile refresh' 'settle 10000 300'
expect 'left and entered' 'Events aele' nodes
# Back, answered once queued, is for the activity that is on top: the tile shown after it stays.
expect 'Open again' '-> tapped' 'tap-text Open'
shown 'Round row 0'
expect 'Back, then the tile' 'CounterTile shown' back 'tile show CounterTile' 'wait 500' 'settle 10000 300' tile
# A timeline's second entry is drawn when the first one ends, while a request is out that the service never answers: the
# wait for that one still ends, and says so on the screen and to the caller.
expect 'a failing tile' '-> ok' 'tile show BrokenTile'
shown Sooner
expect 'a request that fails' 'BrokenTile loading' 'tile refresh' tile
shown Later
expect 'still waiting' 'BrokenTile loading' tile
shown 'Tile error: no answer to the tile request'
expect 'its status' '.BrokenTile error: no answer to the tile request' tile
# A text the watch counts by itself, from one answer. No settle: it never is still.
expect 'a clock' '-> ok' 'tile show .ClockTile'
# Two readings from the third second on, the later one larger: a slow machine may never draw a given second.
first=0 second=0
for _ in $(seq 1 60); do
  second="$(drive nodes | tee -a "$out/control.log" | sed -n 's/.*text="Seconds \([0-9]*\)".*/\1/p' | head -1)"
  second="${second:-0}"
  if (( first >= 3 && second > first )); then break; fi
  if (( first < 3 )); then first=$second; fi
  sleep 0.25
done
(( first >= 3 && second > first )) || { echo "wear-tile-check: the clock's text did not count: $first, then $second" >&2; exit 1; }
expect 'one request' 'shown requests=1 renders=1' tile
# A layout that cannot be drawn is a failure, not a blank tile.
expect 'a tile too deep' '-> ok' 'tile show .DeepTile'
shown 'Tile error: '
expect 'its status' '.DeepTile error: ' tile
# A tile that asks for an update in each request is drawn, and again, a second apart. No settle: it never is.
expect 'an eager tile' '-> ok' 'tile show .EagerTile'
drawn=0
for _ in $(seq 1 60); do
  drawn="$(drive tile | tee -a "$out/control.log" | sed -n 's/.*EagerTile shown .* renders=\([0-9]*\).*/\1/p')"
  if (( ${drawn:-0} >= 3 )); then break; fi
  sleep 0.25
done
(( ${drawn:-0} >= 3 )) || { echo "wear-tile-check: a tile that asks for updates was drawn ${drawn:-0} times, not 3" >&2; exit 1; }
# The first tile was left, not removed: the user still has it.
expect 'back to the first' '-> ok' 'tile show .CounterTile'
shown 'Events aelelelele'
expect 'closing the tile' 'tile -> no tile' back 'wait 500' tile
expect 'and again' '-> ok' 'tile show .CounterTile'
shown 'Events aelelelelele'
expect 'taking it away' 'tile -> no tile' 'tile remove' 'wait 500' tile
expect 'a new one' '-> ok' 'tile show .CounterTile'
shown 'Events aelelelelelelrae'
# A Wear widget: the service of another library, whose document the host plays. The fixture's prefers the large container.
expect 'the widget in the manifest' 'dev.apksim.wearapp/.CounterWidgetService "Counter widget" widget' 'tile list'
expect 'a container for a tile' 'error: CounterTile is a tile' 'tile show CounterTile large'
expect 'a widget by its simple name' 'ok dev.apksim.wearapp/.CounterWidgetService' 'tile show CounterWidgetService'
shown 'Taps 0'
expect 'the large container' 'Type 1 187x112' nodes
expect 'the event' 'Widget events a"' nodes
expect 'a screenshot' '-> ok' "shot $shots/widget.png"
# A broadcast, whose receiver has the library update the widget: it sends the new content, with no request for it.
expect 'Tap' '-> tapped' 'tap-text Tap'
shown 'Taps 1'
expect 'an update the app sent' 'shown requests=1 renders=2' tile
expect 'Rows' '-> tapped' 'tap-text Rows'
shown 'Round row 0'
drive back >/dev/null
shown 'Taps 1'
expect 'a refresh' 'shown requests=2 renders=3' 'tile refresh' 'settle 10000 300' tile
expect 'the small container' '-> ok' 'tile show CounterWidgetService small'
shown 'Type 2 187x72'
# This document declares the numbers that both clicks send inside the first click. It also has an operation of a watch's that
# the player leaves out unless it is told of it.
expect 'Rows, whose number is in the other click' '-> tapped' 'tap-text Rows'
shown 'Round row 0'
drive back >/dev/null
shown 'Taps 1'
expect "a tile's place" '-> ok' 'tile show CounterWidgetService tile'
shown 'Type 0 165x114'
expect 'its label above it' 'text="Counter widget"' nodes
expect 'a screenshot' '-> ok' "shot $shots/widget-tile.png"
expect 'taking the widget away' 'tile -> no tile' 'tile remove' 'wait 500' tile
expect 'a new one' '-> ok' 'tile show CounterWidgetService'
shown 'Widget events ara'
# Metadata that names no container is the app's fault, not the tile host's. In one that is given, the widget is late: the
# wait for it ends, and the content it sends after that takes the failure's place.
expect 'no metadata' '-> ok' 'tile show LateWidgetService'
shown 'Tile error: its metadata names no container'
expect 'a container for it' '-> ok' 'tile show LateWidgetService small'
shown 'Tile error: no answer to the widget request'
expect 'its status' '.LateWidgetService error: no answer to the widget request' tile
shown Late
expect 'no failure any more' '.LateWidgetService shown requests=1 renders=1' tile
# One with an operation that a watch does not have is a failure here too.
expect 'a newer document' '-> ok' 'tile show NewerWidgetService large'
shown 'its document has Remote Compose operation 175'
drive quit >/dev/null
# The green bar is a drawable of the app's, named by the tile and drawn by the host; the buttons are round.
python3 "$root/scripts/wear-tile-pixels.py" "$out/tile.png" "$out/widget.png" "$out/widget-tile.png"
echo "The fixture's tiles and widget drew, counted, opened an activity and came back; the failing ones said so"
