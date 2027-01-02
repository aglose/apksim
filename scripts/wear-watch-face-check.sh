#!/bin/bash
# The Wear fixture's watch face, its style, taps, complications and ambient mode (docs/internals/wear-watch-faces.md), against the local runtime or a Linux image.
# And the face without code beside it, which the fixture's FormatFace draws as a watch's runtime does those in the Watch Face Format.
# wear-watch-face-check.sh APK FORMATFACE.apk OUTPUT [IMAGE]   Needs scripts/build-tile-host.sh first, or WEAR_TILE_HOST=FILE.
# WEAR_HOME=1: the face as the watch's own instead (--launcher, docs/internals/wear-home.md): picked, covered, held and taken away.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$3" && cd "$3" && pwd)"
port="${WEAR_PORT:-7551}"
cp "$1" "$out/wear.apk"
cp "$2" "$out/format.apk"
good="${WEAR_TILE_HOST:-$root/work/runtime/wear-tile-host.apk}"
[[ -f "$good" ]] || { echo "wear-watch-face-check: no tile host at $good" >&2; exit 1; }
args=(--headless --device watch --permissions grant --control "$port")
if [[ -n "${WEAR_HOME:-}" ]]; then
  args+=(--launcher)
  cp "$good" "$out/tile-host.apk"
else
  args+=(--no-activity)
  rm -f "$out/tile-host.apk"  # it comes later
fi
rm -f "$out/late"  # so does this one
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
# start LOG ARG...: apksim with ARG... in the image or here, once it answers. stop: ends it.
name=apksim-wear-watch-face-$$ pid= log=runtime.log
if [[ -n "${4:-}" ]]; then
  image=$4 shots=/work platform="linux/$(docker image inspect -f '{{.Architecture}}' "$4")"
  args+=(--control-bind 0.0.0.0 --jvm -Dapksim.tileHost=/work/tile-host.apk --jvm -Dwatchface.late=/work/late)
else
  image= shots=$out
  args+=(--jvm "-Dapksim.tileHost=$out/tile-host.apk" --jvm "-Dwatchface.late=$out/late")
fi
stop() {
  if [[ -n "$image" ]]; then
    docker logs "$name" >"$out/$log" 2>&1 || true
    docker rm -f "$name" >/dev/null || true
  elif kill -0 "$pid" 2>/dev/null; then
    kill "$pid" || true
    wait "$pid" 2>/dev/null || true
  fi
}
start() {
  log=$1
  shift
  if [[ -n "$image" ]]; then
    docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" "$@" >/dev/null
  else
    "${APKSIM:-$root/apksim}" "$@" >"$out/$log" 2>&1 &
    pid=$!
  fi
  trap stop EXIT
  # Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then return; fi
    sleep 0.25
  done
  echo "wear-watch-face-check: no answer on the control channel ($log)" >&2
  exit 1
}
# The log so far is in $out/runtime.log, for a container too.
logged() { if [[ -n "$image" ]]; then docker logs "$name" >"$out/runtime.log" 2>&1; fi; }
start runtime.log "${args[@]}" "$shots/wear.apk"

# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'wear-watch-face-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# until WHAT TEXT CMD: the same, asked again for up to 15 s. A face draws each second, so `settle` never ends on one.
until_it() {
  local what=$1 text=$2 got=
  for _ in $(seq 1 60); do
    got="$(drive "$3" | tee -a "$out/control.log")"
    if grep -Fq -- "$text" <<<"$got"; then return; fi
    sleep 0.25
  done
  printf 'wear-watch-face-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2
  exit 1
}
# looks WHAT ARG...: a screenshot with what wear-watch-face-pixels.py is told, taken again for up to 15 s.
looks() {
  local what=$1 got=
  shift
  for _ in $(seq 1 30); do
    drive "shot $shots/$what.png" >>"$out/control.log"
    if got="$(python3 "$root/scripts/wear-watch-face-pixels.py" "$out/$what.png" "$@" 2>&1)"; then echo "$got"; return; fi
    sleep 0.5
  done
  printf 'wear-watch-face-check: %s: %s\n' "$what" "$got" >&2
  exit 1
}
# says TEXT: the app prints it, within 15 s.
says() {
  for _ in $(seq 1 60); do
    logged
    if grep -Fq -- "$1" "$out/runtime.log"; then return; fi
    sleep 0.25
  done
  echo "wear-watch-face-check: the app never said \"$1\"" >&2
  exit 1
}
# slots IDS TIMES: CountComplication has begun at least TIMES, in IDS slots, and ended in each before it began there again.
slots() {
  logged
  python3 - "$out/runtime.log" "$@" <<'PY'
import re, sys
told = re.findall(r"CountComplication: (activated|deactivated) (\d+)", open(sys.argv[1], errors="replace").read())
on, ids = set(), []
for what, slot in told:
    if (what == "activated") == (slot in on): sys.exit(f"wear-watch-face-check: {what} {slot} out of turn in {told}")
    (on.add if what == "activated" else on.remove)(slot)
    if what == "activated": ids.append(slot)
if len(set(ids)) != int(sys.argv[2]) or len(ids) < int(sys.argv[3]): sys.exit(f"wear-watch-face-check: not {sys.argv[2]} ids of CountComplication in {told}")
PY
}

# Built again with another colour, and with the size and the time of the file before.
rebuild() {
  python3 - "$out/format.apk" <<'PY'
import os, struct, sys, zipfile, zlib
apk = sys.argv[1]
was = os.stat(apk)
old = zipfile.ZipFile(apk).read("resources.arsc")  # stored, not compressed
new = old.replace(struct.pack("<I", 0xFF00FFFF), struct.pack("<I", 0xFFFF8000))
data = open(apk, "rb").read()
crc = [struct.pack("<I", zlib.crc32(x)) for x in (old, new)]
if new == old or data.count(old) != 1 or crc[0] not in data: sys.exit("the bar's colour is not where it was in " + apk)
open(apk, "wb").write(data.replace(old, new).replace(*crc))
os.utime(apk, ns=(was.st_atime_ns, was.st_mtime_ns))
now = os.stat(apk)
assert (was.st_size, was.st_mtime_ns) == (now.st_size, now.st_mtime_ns)
PY
}

rm -f "$out/control.log"
if [[ -n "${WEAR_HOME:-}" ]]; then
  hold='drag 227 60 227 61 900'
  expect 'the clock' 'watchface -> no watch face' 'launcher face' 'wait 500' watchface
  expect 'a finger that stays' 'launcher -> faces' "$hold" 'wait 500' launcher
  expect 'picking the face' '-> tapped' 'tap-text Plain'
  until_it 'its complication' '.CountComplication SHORT_TEXT shown requests=1' watchface
  expect 'the screen' 'launcher -> face' launcher
  looks picked 400000 400000 left bottom
  # A finger that stays is not a tap for the face, and one that goes up is no end of the wait.
  expect 'held again' 'launcher -> faces' "$hold" 'wait 500' launcher
  expect 'Back' 'launcher -> face' back 'wait 500' launcher
  looks held 400000 400000 left bottom
  # Its bar is blue, as it has been told that it was hidden behind the list.
  expect 'a tap' 'launcher -> face' 'tap 227 60' 'wait 1000' launcher
  looks bar 400000 0000FF left bottom
  # A swipe that leads nowhere is no tap for the face either.
  expect 'a swipe to the right' '-> ok' 'swipe 80 60 380 60 200' 'wait 500'
  looks swiped 400000 0000FF left bottom
  # Nor is one of two events, down and up, with no move between them.
  expect 'a finger down' '-> ok' 'touch down 150 120'
  expect 'and up elsewhere' '-> ok' 'touch up 300 120' 'wait 500'
  looks jumped 400000 0000FF left bottom
  # Covered by the watch's other screens, it stays as it is.
  expect 'a swipe up' 'launcher -> notifications' 'swipe 227 250 227 80 200' 'wait 500' launcher
  expect 'and back' 'launcher -> face' back 'wait 500' launcher
  looks covered 400000 0000FF left bottom
  expect 'a tap on its complication' '-> ok' 'tap 150 340'
  until_it 'one more' 'text="1"' watchface
  expect 'the dot of what that posted, over the face' 'desc="1 notification"' 'wait 800' nodes
  looks dot 400000 0000FF left bottom
  expect 'ambient' '-> ok' 'ambient on'
  looks ambient 000000 888888 left bottom
  expect 'a touch' 'ambient -> ambient off' 'tap 227 60' 'wait 300' ambient
  expect 'a style' '-> ok' 'watchface style color=green'
  looks green 004000 0000FF left bottom
  # Another font size makes it again: the bar is the face's own and is gone, the style is the user's.
  expect 'a font size' '-> ok' 'fontscale 1.3'
  looks again 004000 004000 left bottom
  expect 'no activity of ours' 'stack -> ' stack
  if drive stack | grep -q FaceActivity; then echo "wear-watch-face-check: the face is in the app's stack" >&2; exit 1; fi
  # The app in front of it, and the app's process new behind it: it stays the watch's.
  expect 'the bar again' '-> ok' 'tap 227 60'
  looks bar-again 004000 00FF00 left bottom
  expect 'the app' 'launcher -> app' 'launcher apps' 'wait 500' 'tap-text Front' 'wait 1000' launcher
  expect 'the face behind it' '.PlainFace shown' watchface
  expect 'home' '-> ok' home
  looks behind 004000 0000FF left bottom
  expect 'the lock screen' '-> ok' 'lock' 'unlock' 'wait 500' home
  looks unlocked 004000 0000FF left bottom
  # Behind the lock screen it is shown in an activity too. That one's end takes nothing from the watch's own.
  expect 'the face in an activity' 'FaceActivity' lock 'watchface show PlainFace' unlock stack
  until_it 'its complication' '.CountComplication SHORT_TEXT shown requests=1' watchface
  expect 'taking that away' 'watchface -> dev.apksim.watchface/.PlainFace shown' 'watchface remove' 'wait 1000' home 'wait 500' watchface
  # To its source the two were two slots, and only the other's has ended.
  slots 2 3
  expect 'a source for the one that stays' '-> ok' 'watchface set 101 battery'
  until_it 'its level' 'battery LONG_TEXT shown' watchface
  expect 'none again' '-> ok' 'watchface set 101'
  expect 'the app over the lock screen' 'launcher -> app' 'launcher apps' 'wait 500' 'tap-text Front' 'wait 1000' lock 'wait 500' launcher
  expect 'the face over that' 'FaceActivity' 'watchface show PlainFace' 'wait 1000' stack
  expect 'taking that away, too' 'watchface -> dev.apksim.watchface/.PlainFace shown' 'watchface remove' 'wait 1000' home 'wait 500' watchface
  expect 'the app again' 'launcher -> app' 'launcher apps' 'wait 500' 'tap-text Front' 'wait 1000' launcher
  expect 'a restart' 'watchface -> dev.apksim.watchface/.PlainFace not loaded' restart 'wait 1000' watchface
  expect 'home again' '-> ok' home
  looks restarted 004000 004000 left bottom
  expect 'taking it away' 'watchface -> no watch face' 'watchface remove' 'wait 500' watchface
  # The clock's black, where the face had its color.
  looks clock 000000 000000
  expect 'the clock again' 'text="Watch faces"' "$hold" 'wait 500' nodes
  expect 'the command' 'launcher -> face' 'watchface show PlainFace' 'wait 500' launcher
  looks shown 400000 400000 left bottom
  # A display that asks for something else makes the face again where it is, and when it is covered.
  expect 'burn-in' '-> ok' 'ambient on burnin'
  looks burnin 000000 FFFFFF left bottom
  expect 'the bar' '-> ok' 'ambient off' 'wait 500' 'tap 227 60'
  looks burnin-bar 400000 FF0000 left bottom
  # One that was not made again would still have its bar.
  expect 'burn-in no more' '-> ok' 'launcher apps' 'ambient on' 'launcher face'
  looks burnin-covered 000000 000000 left bottom
  expect 'and back' '-> ok' 'ambient off'
  looks after 400000 400000 left bottom
  # Taken away on another screen than the one it was picked on.
  expect 'the app list' 'launcher -> apps' 'lock' 'unlock' 'launcher apps' launcher
  expect 'taking it away there' 'launcher -> apps' 'watchface remove' 'wait 500' launcher
  expect 'the clock there too' 'launcher -> face' back 'wait 500' launcher
  looks clock-again 000000 000000
  expect 'and no face' 'watchface -> no watch face' watchface
  # An activity's face that is made again behind the watch's own screens is not the one that the commands are for.
  expect 'the face once more' '-> ok' 'watchface show PlainFace'
  expect 'one in an activity' 'FaceActivity=resumed' lock 'watchface show PlainFace' 'wait 1000' stack
  expect 'made again behind the app list' 'FaceActivity=stopped' home 'wait 500' 'launcher apps' 'fontscale 1.2' 'wait 1000' stack
  expect 'taking the picked one away' 'watchface -> no watch face' 'watchface remove' 'wait 500' watchface
  expect 'the clock once more' 'launcher -> face' 'launcher face' 'wait 500' launcher
  looks clock-behind 000000 000000
  expect 'the one in the activity' 'FaceActivity=stopped' stack
  # One without code, which the list of faces does not have: it stays the watch's behind the app list.
  expect 'a face without code' '-> ok dev.apksim.formatface' "watchface show $shots/format.apk"
  looks format 000040 00FFFF
  expect 'its name' 'watchface -> dev.apksim.formatface shown' 'launcher apps' 'wait 300' 'launcher face' watchface
  looks format-again 000040 00FFFF
  cp "$out/format.apk" "$out/format-first.apk"
  # Another build, shown over the lock screen, is the one that is installed: the watch's own face is of it too, also when it is made again.
  rebuild
  expect 'another build of it' '-> ok dev.apksim.formatface' lock "watchface show $shots/format.apk" unlock 'wait 1000'
  expect 'home' '-> ok' home
  looks format-rebuilt 000040 FF8000
  expect 'another font size' '-> ok' 'fontscale 1.1'
  looks format-remade 000040 FF8000
  # And the first build once more, which is another one again.
  expect 'the first build' '-> ok dev.apksim.formatface' lock "watchface show $shots/format-first.apk" unlock 'wait 1000'
  expect 'home with it' '-> ok' home
  looks format-first 000040 00FFFF
  drive quit >/dev/null
  echo "The fixture's watch face was picked on the watch, covered, and taken away"
  exit 0
fi
expect 'the faces in the manifest' 'dev.apksim.watchface/.PlainFace "' 'watchface list'
expect 'before any face' 'no watch face' watchface
expect 'a face the app lacks' 'error: no watch face NoSuchFace' 'watchface show NoSuchFace'
expect 'no face to style' 'error: no watch face is shown' 'watchface style'
expect 'no tile host' 'error: no tile host at ' 'watchface show PlainFace'
echo "not an APK" >"$out/tile-host.apk"
expect 'one that is no APK' '-> ok' 'watchface show PlainFace'
until_it 'what is wrong with it' '.PlainFace error: the tile host does not work' watchface
cp "$good" "$out/tile-host.apk"
expect 'a face by its simple name' 'ok dev.apksim.watchface/.PlainFace' 'watchface show PlainFace'
# Its first slot asks for a source of the app's own by default.
until_it 'the default complication' '.CountComplication SHORT_TEXT shown requests=1' watchface
expect 'an empty slot' 'slot 101 ' watchface
looks first 400000 400000 left bottom
expect 'the style' 'color=red*|green' 'watchface style'
expect 'a style it has not' 'error: ' 'watchface style color=blue'
expect 'another style' '-> ok' 'watchface style color=green'
looks green 004000 004000 left bottom
# A tap beside the complications is the face's.
expect 'a tap' '-> ok' 'tap 227 60'
looks bar 004000 00FF00 left bottom
expect 'a slot it has not' 'error: the watch face has no slot 7' 'watchface set 7 ClockComplication'
expect 'a type the slot does not take' 'error: ' 'watchface set 100 ClockComplication LONG_TEXT'
expect 'a source' '-> ok' 'watchface set 101 ClockComplication'
until_it 'its data' '.ClockComplication LONG_TEXT shown requests=1' watchface
# Two more taps leave the bar as it was. With each the face says that this source has news, by the older libraries' broadcast.
expect 'two taps' '-> ok' 'tap 227 60' 'wait 200' 'tap 227 60'
until_it 'asked again' '.ClockComplication LONG_TEXT shown requests=2' watchface
# The watch's own: one is the last slot's default.
until_it 'its unread notifications' 'notifications SHORT_TEXT shown text="0"' watchface
# A slot that the style has off has no source, and one that goes off is no longer asked for. What the user chooses for it is there when it is on.
ends() {  # ends WHAT TEXT: `watchface` ends in TEXT, a pattern, asked again as until_it does
  local got=
  for _ in $(seq 1 60); do
    got="$(drive watchface | tee -a "$out/control.log")"
    if [[ "$got" == *$2 ]]; then return; fi
    sleep 0.25
  done
  printf 'wear-watch-face-check: %s: no "%s" at the end of\n%s\n' "$1" "$2" "$got" >&2
  exit 1
}
ends 'a slot that begins off' '; slot 103 off SHORT_TEXT'
expect 'a style with other slots' '-> ok' 'watchface style slots=count'
until_it 'one off and one on' '; slot 102 off SHORT_TEXT; slot 103 [' watchface
ends 'the source of the one that is on' '; slot 103 *: dev.apksim.watchface/.CountComplication SHORT_TEXT shown requests=1 *'
expect 'a type it has not, for a slot that is off' 'battery has no SMALL_IMAGE' 'watchface set 102 battery SMALL_IMAGE'
expect 'a source for it' '-> ok' 'watchface set 102 battery'
expect 'still off' '; slot 102 off SHORT_TEXT; slot 103 [' watchface
expect 'the first style' '-> ok' 'watchface style slots=unread'
ends 'off again' '; slot 103 off SHORT_TEXT'
until_it 'what was chosen' 'battery SHORT_TEXT shown text="100"' watchface
# Its source's title has what the watch told it: two slots a(ctivated), one d(eactivated), and that one a(ctivated) again.
expect 'the other style again' '-> ok' 'watchface style slots=count'
until_it 'what its source was told' 'title="aada"' watchface
expect 'the first again' '-> ok' 'watchface style slots=unread'
ends 'off for good' '; slot 103 off SHORT_TEXT'
expect 'a type it has not' 'battery has no SMALL_IMAGE; it has RANGED_VALUE' 'watchface set 102 battery SMALL_IMAGE'
expect 'the battery' '-> ok' 'watchface set 102 battery'
until_it 'its level' 'battery SHORT_TEXT shown text="100"' watchface
expect 'the steps' '-> ok' 'watchface set 102 steps' 'sensor steps 1234'
until_it 'their number' 'steps SHORT_TEXT shown text="1234" title="Steps"' watchface
expect 'the heart rate' '-> ok' 'watchface set 102 heart-rate' 'sensor heart-rate off'
until_it 'no reading' 'heart-rate SHORT_TEXT shown text="--"' watchface
expect 'a reading' '-> ' 'sensor heart-rate 72'
until_it 'its beats' 'heart-rate SHORT_TEXT shown text="72" title="BPM"' watchface
for own in time date day-of-week day-and-date world-clock; do
  expect "the $own" '-> ok' "watchface set 102 $own"
  until_it "its text" "$own SHORT_TEXT shown text=" watchface
done
# The user's 12 or 24 hours, changed while the slot shows the time: 1:05PM, 13:05.
hours() { drive "tabshell full $(printf 'settings put system time_12_24 %s' "$1" | base64)"; }
expect 'the time' '-> ok' 'watchface set 102 time'
hours 24 >>"$out/control.log"
for n in $(seq 1 61); do
  drive watchface | tee -a "$out/control.log" | grep -Eq 'time SHORT_TEXT shown text="[0-9:]+"' && break
  [[ $n -le 60 ]] || { echo "wear-watch-face-check: the time did not follow a change to 24 hours" >&2; exit 1; }
  sleep 0.25
done
hours 12 >>"$out/control.log"
until_it 'the time in 12 hours' 'M" title=' watchface
looks both 004000 00FF00 left right bottom
# A tap on a complication is what its source asked for, here one more on its count, which it then tells the watch, and a notification.
expect 'a tap on it' '-> ok' 'watchface set 102 notifications' 'tap 150 340'
until_it 'one more' '.CountComplication SHORT_TEXT shown requests=1 answers=2 text="1"' watchface
until_it 'its notification' 'notifications SHORT_TEXT shown text="1"' watchface
expect 'ambient' '-> ok' 'ambient on'
looks ambient 000000 888888 left right bottom
# A touch wakes the watch, and is not the face's: the bar stays.
expect 'a touch' 'ambient -> ambient off' 'tap 227 60' 'wait 300' ambient
looks active 004000 00FF00 left right bottom
# Behind the home screen and shown again, it is as it was, but has been told that it was hidden: the bar is blue.
expect 'home, with the battery in a slot' 'settle -> settled' 'watchface set 102 battery' home settle
expect 'the face' '-> ok' 'watchface show PlainFace'
looks again 004000 0000FF left right bottom
# A new screen, as after a change of language: the user's choices are still there. The bar is the face's own and is gone.
expect 'made again, in a style of two settings' '-> ok' 'watchface style slots=count' recreate
until_it 'the slots of that style' 'slot 102 off SHORT_TEXT; slot 103 [' watchface
looks recreated 004000 004000 left right bottom
expect 'the first style' '-> ok' 'watchface style slots=unread'
until_it 'the battery again' 'slot 102 [182,395][272,440] SHORT_TEXT: battery SHORT_TEXT shown' watchface
# To its source each slot is the one it was: an id for each of the two it was in, and an end before each new beginning.
expect 'its source chosen again' '-> ok' 'watchface set 100 CountComplication'
until_it 'asked once' '.CountComplication SHORT_TEXT shown requests=1' watchface
slots 2 6
# A display that asks for something else of an ambient screen: the face draws the bar in white for it.
expect 'burn-in' '-> ok' 'ambient on burnin'
looks burnin 000000 FFFFFF left right bottom
expect 'and back' '-> ok' 'ambient off'
looks after 004000 004000 left right bottom
# A source that is replaced while it still has to answer: its late update is for its other slot, and not for the source that has its place.
expect 'one source in two slots' '-> ok' 'watchface set 101 CountComplication'
until_it 'shown in both' '; slot 101 [250,295][363,386] LONG_TEXT,SHORT_TEXT: dev.apksim.watchface/.CountComplication SHORT_TEXT shown' watchface
touch "$out/late"
expect 'one more, late' '-> ok' 'tap 150 340'
says 'CountComplication: asked, and is late'
expect 'another in one of them' '-> ok' 'watchface set 101 ClockComplication'
until_it 'its data' '.ClockComplication LONG_TEXT shown requests=1 answers=1 text="in ' watchface
rm "$out/late"
until_it 'the late update' '.CountComplication SHORT_TEXT shown requests=1 answers=2 text="2"' watchface
expect 'not in the other slot' '.ClockComplication LONG_TEXT shown requests=1 answers=1 text="in ' 'wait 500' watchface
expect 'an emptied slot' '-> ok' 'watchface set 101'
looks emptied 004000 004000 left bottom
# A command that is handled in the same turn as `remove`, before the face's activity is destroyed: both wait behind the screenshots.
# Seen with the first face that an instance takes away only. Should the style come first, on a busy machine, both are ok.
got="$(python3 - "$port" "$shots/taken.png" <<'PY'
import socket, sys, time
commands = ["shot " + sys.argv[2]] * 5 + ["watchface remove", "watchface style color=green"]
sent = [socket.create_connection(("127.0.0.1", int(sys.argv[1])), 30) for _ in commands]
time.sleep(0.2)
for s, command in zip(sent, commands):
    s.sendall((command + "\n").encode())
    time.sleep(0.002)
for s in sent: print(s.makefile().readline().strip())
PY
)"
[[ "$got" == *$'\nok\nerror: no watch face is shown'* || "$got" == *$'\nok\nok' ]] || { printf 'wear-watch-face-check: a style right after remove:\n%s\n' "$got" >&2; exit 1; }
expect 'taking it away' 'watchface -> no watch face' 'wait 500' watchface
# A face that tells of itself only once it was taken away: it is released all the same.
touch "$out/late"
expect 'one that is late' '-> ok' 'watchface show PlainFace'
says 'late face: made'
expect 'which nobody knows of yet' '.PlainFace loading' watchface
expect 'taking it away too soon' '-> ok' 'watchface remove' 'wait 500'
rm "$out/late"
says 'late face: released'
expect 'a new one' '-> ok' 'watchface show .PlainFace'
looks new 400000 400000 left bottom
# A face without code, in an APK of its own, and the app's again.
expect 'no such file' 'error: no file' 'watchface show no-such.apk'
expect 'an APK that is no such face' 'error: ' "watchface show $shots/tile-host.apk"
expect 'the face that was there' '.PlainFace shown' watchface
mkdir -p "$out/a folder"
cp "$out/format.apk" "$out/a folder/a face.apk"
expect 'a face without code' '-> ok dev.apksim.formatface' "watchface show $shots/a folder/a face.apk"
looks format 000040 00FFFF
expect 'its name' 'watchface -> dev.apksim.formatface shown' watchface
expect 'ambient' '-> ok' 'ambient on'
looks format-ambient 000000 00FFFF
expect 'active' '-> ok' 'ambient off' recreate
looks format-again 000040 00FFFF
# A recording that starts with this face, for a replay at the end.
expect 'a checkpoint' 'checkpoint #' 'rec on input' 'rec checkpoint now' 'wait 1200'
expect 'a recording' '-> saving' "rec save 1 $shots/face.apkrec"
until_it 'the recording' ' KB in ' 'rec status'
expect 'no more of it' '-> ' 'rec off'
rebuild
expect 'the same file, other contents' '-> ok dev.apksim.formatface' "watchface show $shots/format.apk"
looks format-rebuilt 000040 FF8000
expect 'the other face' '-> ok' 'watchface show .PlainFace'
looks last 400000 400000 left bottom
# One that the control service has no answer for is a wallpaper after 20 s. It hears of changes only, and that its surface has gone as another face takes its place.
expect 'a wallpaper' '-> ok' 'watchface show BareFace'
until_it 'no answer for it yet' '.BareFace loading' watchface
looks bare 0000FF 0000FF
expect 'hidden and back' '-> ok' home 'wait 500' 'watchface show BareFace' 'wait 16000'
until_it 'why it is no more than that' '.BareFace shown (its control service gave no face in 20 s)' watchface
expect 'its style' 'error: the watch face has no style: its control service gave no face in 20 s' 'watchface style'
expect 'another in its place' '-> ok' 'watchface show .PlainFace'
says 'BareFace: destroyed'
until_it 'which is as ever' '.PlainFace shown;' watchface
told="$(sed -n 's/^BareFace: //p' "$out/runtime.log" | paste -sd, -)"
[[ "$told" == "surface created,visible true,visible false,visible true,visible false,surface destroyed,destroyed" ]] ||
  { echo "wear-watch-face-check: BareFace was told: $told" >&2; exit 1; }
drive quit >/dev/null
# The replay has a data slot of its own, and the copy of the APK in the recorded one is gone since it was built again.
stop
start replay.log replay --out "$shots/replay" "${args[@]}" "$shots/face.apkrec"
until_it 'the face in a replay' 'watchface -> dev.apksim.formatface shown' watchface
looks replayed 000040 00FFFF
drive quit >/dev/null
echo "The fixture's watch face drew, took a style, taps and complications, went ambient and came back; so did one without code, also in a replay"
