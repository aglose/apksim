#!/bin/bash
# A plugin's renderer for tiles and Wear widgets (docs/internals/external-binders.md "A renderer for tiles and widgets"): what it draws,
# what it fails at and what it leaves to apksim.
# renderer-plugin-check.sh WEAR.apk OUTPUT [IMAGE]   Needs scripts/build-tile-host.sh first, or WEAR_TILE_HOST=FILE.
# With IMAGE the plugin is compiled here, against the image's runtime, and all else runs in it.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$root"
image="${3:-}"
# A GitHub runner's JAVA_HOME is older than the runtime's classes.
if [[ -n "$image" ]]; then export APKSIM_JDK="${APKSIM_JDK:-${JAVA_HOME_25_X64:-${JAVA_HOME_25_ARM64:-}}}"; fi
source "$root/scripts/jdk.sh"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7553}"
host="${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}"
[[ -f "$host" ]] || { echo "renderer-plugin-check: no tile host at $host" >&2; exit 1; }
rm -rf "$out/classes" "$out/control.log"
cp "$1" "$out/wear.apk"
built="$root"
if [[ -n "$image" ]]; then
  built="$out/image"
  rm -rf "$built"
  mkdir -p "$built/work/runtime"
  id="$(docker create "$image")"
  docker cp -q "$id:/opt/apksim/work/apksim.jar" "$built/work/"
  docker cp -q "$id:/opt/apksim/work/runtime/lib" "$built/work/runtime/"
  docker cp -q "$id:/opt/apksim/work/runtime/android-all-flat.jar" "$built/work/runtime/"
  docker rm "$id" >/dev/null
fi
sandbox=("$built"/work/runtime/lib/sandbox-*.jar)
mkdir -p "$out/classes/META-INF"
"$JDK/bin/javac" --release 22 -cp "$built/work/apksim.jar:$built/work/runtime/android-all-flat.jar:${sandbox[0]}" \
  -d "$out/classes" "$root/scripts/renderer-plugin/Renderers.java"
printf 'api=1\nid=renderers\nclass=check.Renderers\n' >"$out/classes/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/renderers.jar" -C "$out/classes" .
rm -f "$out/host.apk"  # apksim's own, which comes later
in="$out"
if [[ -n "$image" ]]; then in=/work; fi
args=(--headless --device watch --no-activity --permissions grant --control "$port" --plugin "$in/renderers.jar"
  --jvm "-Dapksim.tileHost=$in/host.apk")
if [[ -n "$image" ]]; then
  name=apksim-renderer-plugin-$$
  docker run -d --name "$name" -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" --control-bind 0.0.0.0 "${args[@]}" wear.apk >/dev/null
  trap 'docker rm -f "$name" >/dev/null || true' EXIT
  docker logs -f "$name" >"$out/runtime.log" 2>&1 &
else
  "$root/apksim" --no-defaults "${args[@]}" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answered=
for _ in $(seq 1 480); do
  [[ -n "$image" ]] || kill -0 "$pid" 2>/dev/null || break  # it has ended
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
  sleep 0.25
done
[[ -n "$answered" ]] || { tail -20 "$out/runtime.log" >&2; echo "renderer-plugin-check: the app never answered on the control channel" >&2; exit 1; }
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'renderer-plugin-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; tail -30 "$out/runtime.log" >&2; exit 1; }
}
shown() {
  expect "'$1' on the screen" '-> ok ' "wait until textContains=$1 present 15000"
  drive 'settle 10000 300' >>"$out/control.log"
}

expect 'a tile' '-> ok' 'tile show ClockTile'
shown 'Drawn by a plugin'
expect 'its calls' '.ClockTile shown id=1 container=-1 ea' 'settle 10000 300' tile
expect 'a refresh' 'ear' 'tile refresh' tile
expect 'the same tile again' '-> ok' 'tile show ClockTile'
expect 'which was added already' '.ClockTile shown id=1 container=-1 eb' 'settle 10000 300' tile
grep -Fq 'renderer: id=1 container=-1 earlc' "$out/runtime.log" || { echo 'renderer-plugin-check: the first one was not left and closed' >&2; exit 1; }
expect 'a tile taken away' 'no tile' 'tile remove' 'wait 500' tile
grep -Fq 'renderer: id=1 container=-1 eblx' "$out/runtime.log" || { echo 'renderer-plugin-check: the tile was not removed' >&2; exit 1; }
if grep -Fq 'second renderer' "$out/runtime.log"; then echo 'renderer-plugin-check: the second renderer was asked for a tile that the first one took' >&2; exit 1; fi
expect 'a widget' '-> ok' 'tile show CounterWidgetService small'
expect 'its container' '.CounterWidgetService shown id=2 container=2 ea' 'settle 10000 300' tile
# The app asks for an update (p), and what is sent to the service for new content comes (u), in either order.
expect 'its app has new content' '-> ok' 'tile refresh'
sent=
for _ in $(seq 1 40); do
  if drive tile | tee -a "$out/control.log" | grep -Eq 'container=2 ear(pu|up)'; then sent=1; break; fi
  sleep 0.25
done
[[ -n "$sent" ]] || { echo 'renderer-plugin-check: an update did not reach the renderer' >&2; exit 1; }
expect 'a renderer that throws' '-> ok' 'tile show BrokenTile'
shown 'Tile error: its renderer failed'
expect 'why' 'AssertionError: no such luck' tile
expect 'one that throws later' '-> ok' 'tile show DeepTile'
shown 'Drawn by a plugin'
expect 'its answer' 'IllegalStateException: not again' 'tile refresh' tile
shown 'Tile error: its renderer failed'
grep -Eq 'renderer: id=[0-9]+ container=-1 earlc$' <(grep -v 'id=1 ' "$out/runtime.log") || { echo 'renderer-plugin-check: the one that threw was not left and closed' >&2; exit 1; }
expect 'one that throws before it is on the screen' '-> ok' 'tile show LateWidgetService small'
shown 'Tile error: its renderer failed'
expect 'why' 'IllegalStateException: no container' tile
grep -Eq 'renderer: id=[0-9]+ container=2 c$' "$out/runtime.log" || { echo 'renderer-plugin-check: the one that threw early was not closed' >&2; exit 1; }
expect 'one that throws when it is closed' '-> ok' 'tile show EagerTile'
shown 'Drawn by a plugin'
expect 'one that throws when it is removed' '-> ok' 'tile show RefusedWidgetService small'
expect 'which is shown after the other' '.RefusedWidgetService shown' 'settle 10000 300' tile
expect 'and taken away' 'no tile' 'tile remove' 'wait 500' tile
grep -Fq '.EagerTile: its renderer failed at the end: java.lang.IllegalStateException: not closed' "$out/runtime.log" || { echo 'renderer-plugin-check: a failed close was not reported' >&2; exit 1; }
grep -Fq '.RefusedWidgetService: its renderer failed at the end: java.lang.IllegalStateException: not removed' "$out/runtime.log" || { echo 'renderer-plugin-check: a failed remove was not reported' >&2; exit 1; }
if grep -E 'renderer: .*(c.|x.)$' "$out/runtime.log" >&2; then echo 'renderer-plugin-check: a renderer was called after close or remove' >&2; exit 1; fi
expect 'one that is not on the screen' '-> ok' 'tile show ClockTile'
expect 'behind another' 'ok' 'settle 10000 300' 'tile show EagerTile' 'settle 10000 300'
expect 'taken away' '-> ok' 'tile remove ClockTile' 'wait 500'
[[ "$(grep 'renderer: id=[0-9]* container=-1 x$' "$out/runtime.log" | wc -l)" -eq 1 ]] || { echo 'renderer-plugin-check: a tile that is not on the screen was not removed' >&2; exit 1; }
expect 'a tile it leaves, with no tile host' '-> ok' 'tile show CounterTile'
shown 'Tile error: no tile host at'
grep -Fq 'second renderer: .CounterTile' "$out/runtime.log" || { echo 'renderer-plugin-check: the second renderer was not asked' >&2; exit 1; }
echo "not an APK" >"$out/host.apk"
expect 'with a broken one' '-> ok' 'tile show CounterTile'
shown 'Tile error: the tile host does not work'
cp "$host" "$out/host.apk"
expect 'and with one' '-> ok' 'tile show CounterTile'
shown 'Count 0 on round'
expect 'who drew it' '.CounterTile shown requests=1 renders=1' tile
[[ -z "$image" ]] || rm -rf "$built"
drive quit >/dev/null
echo "A plugin's renderer drew a tile and a widget; what it left was apksim's"
