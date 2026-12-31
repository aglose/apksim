#!/bin/bash
# The AI glasses fixture (testapks/composeapp/glasses): its phone screen and its screen on the glasses, through the
# `glasses` command (docs/internals/glasses.md), against the local runtime or a Linux image; then that screen alone on
# --device glasses.   glasses-check.sh APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
image="${3:-}"
port="${GLASSES_PORT:-7575}"
cp "$1" "$out/app.apk"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
name=apksim-glasses-$$
pid=
end() {
  if [[ -n "$image" ]]; then
    docker logs "$name" >"$log" 2>&1 || true
    docker rm -f "$name" >/dev/null 2>&1 || true
  elif [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" || true
    wait "$pid" 2>/dev/null || true
    # The app can hold the port for a moment after the launcher is gone, and the next launch needs it.
    for _ in {1..50}; do
      (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null || break
      sleep 0.1
    done
  fi
}
trap end EXIT

# launch LOG OPTS...: the fixture with OPTS, once it answers.
launch() {
  log="$out/$1"
  shift
  if [[ -n "$image" ]]; then
    docker run -d --name "$name" --platform "linux/$(docker image inspect -f '{{.Architecture}}' "$image")" \
      -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" --headless --fresh --control "$port" --control-bind 0.0.0.0 "$@" app.apk >/dev/null
    shots=/work
  else
    "${APKSIM:-$root/apksim}" --no-sandbox --headless --fresh --control "$port" "$@" "$out/app.apk" >"$log" 2>&1 &
    pid=$!
    shots=$out
  fi
  # Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then return; fi
    sleep 0.25
  done
  echo "glasses-check: the app never answered on the control channel" >&2
  exit 1
}
fail() { printf 'glasses-check: %s\n' "$1" >&2; exit 1; }
# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || fail "$what: no \"$text\" in
$got"
}
# shown TEXT [glasses]: waits for it on the phone's screen, or on the glasses'.
shown() {
  local got=
  for _ in $(seq 1 60); do
    got="$(drive "${2:+$2 }nodes" | tee -a "$out/control.log")"
    if grep -Fq -- "$1" <<<"$got"; then return; fi
    sleep 0.25
  done
  fail "no \"$1\" on the ${2:-phone}
$got"
}

rm -f "$out/control.log"
launch phone.log --glasses
expect 'the log' ok 'logcat on'
shown 'glasses connected: true'
shown 'battery: 80%'
expect 'nothing there yet' 'activities: none' glasses
expect 'the battery' ok 'glasses battery 35 charging'
shown 'battery: 35% charging'

# The app's screen on the glasses, at their size, beside the phone's.
expect 'the start' tapped 'tap-text Show on glasses'
shown 'start 1, 450x394, ' glasses
shown 'visuals on, camera 0, no touch' glasses
expect 'its stack' 'activities: ListActivity' glasses
expect 'the phone is still there' PhoneActivity activity
expect 'and is pressed meanwhile' tapped 'tap-text Phone presses: 0'
shown 'Phone presses: 1'
expect 'the camera button' '1 listener' 'glasses camera'
shown 'camera 1' glasses
expect 'the display off' ok 'glasses visuals off'
shown 'visuals off' glasses
expect 'and on' ok 'glasses visuals on'

# The touchpad: a swipe moves the focus down the list, a tap opens the item it is on, there and not on the phone.
expect 'a swipe' ok 'glasses swipe forward' 'wait 1500' "glasses shot $shots/list.png"
expect 'a tap' ok 'glasses tap'
shown 'Details of item' glasses
expect 'both screens' 'activities: DetailActivity, ListActivity' glasses
picked="$(drive 'glasses nodes' | grep -o 'Details of item [0-9]*' | grep -o '[0-9]*$')"
shown "picked on the glasses: Item $picked"
shown 'made 1, 450 on display of the glasses' glasses
shown '30 steps, 0 twice in a frame' glasses
expect 'made again' ok 'wait 1000' 'glasses key center'
shown 'made 2, 450 on display of the glasses' glasses
expect 'where it was' 'activities: DetailActivity, ListActivity' glasses
expect 'and the phone as it was' 'Phone presses: 1' nodes
expect 'a swipe, and back at once' ok 'glasses swipe forward' 'glasses back'
shown 'start 1' glasses
expect 'the list again' 'activities: ListActivity' glasses
expect 'the D-pad' ok 'glasses key down' 'wait 500' 'glasses key center'
shown 'Details of item' glasses

# Gone, and back: their screens end, and the app hears of both.
expect 'gone' ok 'glasses disconnect'
shown 'glasses connected: false'
shown 'ended on the glasses: 1'
expect 'no glasses' error: glasses
expect 'back again' 'ok, display' 'glasses connect'
shown 'glasses connected: true'
expect 'a start after that' tapped 'tap-text Show on glasses'
shown 'start 2, 450x394, ' glasses
expect 'the camera, heard once' 'ok, 1 listener' 'wait 500' 'glasses camera'
expect 'the battery again' ok 'glasses battery 60'
shown 'battery: 60%'
expect 'two swipes at once' ok 'wait 1000' 'glasses swipe forward' 'glasses swipe forward' 'wait 1500' 'glasses tap'
shown 'Details of item' glasses
expect 'a restart' ok restart
shown 'ended on the glasses: 0'
expect 'which ends them' 'activities: none' glasses
expect 'and once more' tapped 'tap-text Show on glasses'
shown 'visuals on' glasses
expect 'the process gone' ok process-death
expect 'their screens with it' 'activities: none' glasses
shown 'ended on the glasses: 1'  # told to the activity made again
end
if grep -q 'the app crashed' "$log"; then fail 'the app crashed'; fi
grep -q 'details: a stroke ended' "$log" || fail 'Back overtook the swipe before it'
# The list on black, as the glasses add light only: a corner without any, and the items lit.
python3 - "$root/scripts" "$out/list.png" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from png_pixels import read_png
w, h, px = read_png(sys.argv[2])
if (w, h) != (450, 394): sys.exit(f'glasses-check: the glasses are {w}x{h}, not 450x394')
at = lambda x, y: px(x, y)[:3]
if max(at(3, 390)) > 12: sys.exit(f'glasses-check: {at(3, 390)} in the corner, not black')
lit = sum(max(at(x, y)) > 40 for y in range(100, 390, 2) for x in range(0, w, 2))
if lit < 3000: sys.exit(f'glasses-check: the list is not drawn: {lit} lit pixels of {145 * 225} looked at')
PY

launch only.log --device glasses --activity dev.apksim.glassesfixture/.ListActivity
shown 'start 0, 450x394, not projected'
shown 'no touch'
expect 'the only screen' 'this device' glasses
# No `settle`: Glimmer's focused item goes on glowing.
expect 'a tap there' ok 'wait 1500' 'glasses swipe forward' 'wait 1500' 'glasses tap'
shown 'Details of item'
end
trap - EXIT
if grep -q 'the app crashed' "$log"; then fail 'the app crashed on --device glasses'; fi
echo "glasses-check: ok ($out/list.png)"
