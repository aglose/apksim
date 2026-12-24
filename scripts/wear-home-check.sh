#!/bin/bash
# The watch's own screens behind the Wear fixture (--launcher, docs/internals/wear-home.md), against the local runtime or a
# Linux image: wear-home-check.sh APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7551}"
cp "$1" "$out/wear.apk"
args=(--headless --device watch --launcher --activity .LifeActivity --clock 2030-03-04T09:41:00Z --timezone UTC --control "$port")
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

rm -f "$out/control.log"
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
# Each of the two comes back as it was, the one tapped, and not a second copy of it. The singleTask one gets the intent.
expect 'the first task' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Life test'
shown 'LifeActivity csrLpTEsrLpTEsrpTEsrLpTEsr'
expect 'the other task again' '-> tapped' 'launcher apps' 'settle 10000 300' 'tap-text Other task'
shown 'OtherActivity csrLpTIEsr'
expect 'finishing it' '-> tapped' 'tap-text Finish'
shown 'LifeActivity csrLpTEsrLpTEsrpTEsrLpTEsrLpTEsr'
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
# A phone has none of this: the app is in front again, and Home is the picture it is without the option.
expect 'another device' 'launcher -> error: no launcher' home 'settle 10000 300' 'device phone' 'settle 10000 300' launcher
expect 'the app on it' '=resumed' stack
drive quit >/dev/null
python3 - "$out/face.png" "$out/apps.png" <<'P'
import sys
for path in sys.argv[1:]:
    if open(path, 'rb').read(8) != b'\x89PNG\r\n\x1a\n': sys.exit(f'{path} is no PNG')
P
echo "The watch face and the list of apps showed, and the app stopped behind them and came back"
