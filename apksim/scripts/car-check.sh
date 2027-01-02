#!/bin/bash
# The car fixture's templates (testapks/composeapp/car), shown and used through the `car` command's host
# (docs/internals/car-apps.md), against the local runtime or a Linux image.   car-check.sh APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${CAR_PORT:-7571}"
cp "$1" "$out/app.apk"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-car-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    --headless --fresh --device auto --no-activity --control "$port" --control-bind 0.0.0.0 app.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  "${APKSIM:-$root/apksim}" --no-sandbox --headless --fresh --device auto --no-activity --control "$port" "$out/app.apk" >"$out/runtime.log" 2>&1 &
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
[[ -n "$answered" ]] || { echo "car-check: the app never answered on the control channel" >&2; exit 1; }

# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'car-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown TEXT: waits for it on the screen, and for the screen to be still.
shown() {
  local got
  got="$(drive "wait until text=$1 present 15000" 'settle 10000 300' | tee -a "$out/control.log")"
  grep -q '^wait until .* -> ok ' <<<"$got" || { printf 'car-check: no "%s" on the screen\n%s\n' "$1" "$got" >&2; drive car nodes >&2; exit 1; }
}

rm -f "$out/control.log"
expect 'before any screen' 'no car screen' 'logcat on' car
expect 'its service' 'car: dev.apksim.car/.FixtureCarService' 'car list'
expect 'a service it lacks' 'error: no car app Nothing' 'car show Nothing'
expect 'the start' ok 'car show'
shown 'Templates, lists of 6'
expect 'startCarApp to itself' tapped 'tap-text Again'
shown 'Opened with itself'

# The app's own map, on the host's surface: drawn, tapped, and dragged once it is in pan mode.
expect 'navigation' tapped 'tap-text Navigation'
shown 'Harbour Road'
expect 'the guidance' 'text="300 m"' nodes
expect 'a turn without a picture' 'text="Roundabout, exit 2"' nodes
expect 'and its lanes' 'text="Lanes: left, straight (take) or right"' nodes
expect 'the trip' '1 hr 15 min · 12.4 km · ' nodes
expect 'the map is the app'"'"'s' '"template":"NavigationTemplate","drawsMap":true' 'car info'
expect 'a tap on the map' ok 'tap 1300 900' 'swipe 1300 900 1100 900 300'
expect 'pan mode' tapped 'tap-text Pan'
shown 'Panning true'
expect 'a drag' ok 'swipe 1300 700 1100 700 300' 'settle 5000 300' "shot $shots/navigation.png"
expect 'the end of it' tapped 'tap-text Stop'
shown 'Templates, lists of 6'

expect 'a map beside a list' tapped 'tap-text Map and list'
shown 'Old harbour'
expect 'the host'"'"'s text for the spans' 'text="5.0 km away, 10 min"' nodes "shot $shots/map.png"
expect 'startCarApp to navigation' tapped 'tap-text Old harbour'
shown 'The car'"'"'s own app opens here.'
expect 'and back' ok back
shown Chargers
expect 'the title of the card' '"title":"Chargers"' 'car info'
expect 'pan mode, the list scrolled' tapped 'swipe 400 900 400 500 300' 'settle 5000 300' 'tap-text Pan'
shown 'Panning true'
expect 'the list where it was' tapped 'settle 5000 300' 'tap-text Charger 10'
expect 'and back up' ok 'swipe 400 400 400 1000 300'
shown 'Pan button gone'
expect 'the pan button taken away' tapped 'tap-text Pan button gone'
shown 'Panning false'
expect 'the pan button, off' tapped 'tap-text Pan button off' 'settle 5000 300'
shown Pan
expect 'a tap on it' tapped 'tap-text Pan'
expect 'which does nothing' 'absent 1000 -> ok' 'settle 5000 300' 'wait until text=Panning true absent 1000'
expect 'the pan button on again' tapped 'tap-text Pan button on' 'settle 5000 300' 'tap-text Pan'
shown 'Panning true'
expect 'further down again' ok 'swipe 400 900 400 500 300' 'settle 5000 300'
expect 'a pane in the place of the list' tapped 'tap-text Charger 11'
shown 'Detail 15'
expect 'at its top' tapped 'tap-text Detail 0'
expect 'back to the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'search' tapped 'tap-text Search'
shown 'Nothing found'
expect 'typing' ok 'tap-text Towns' 'type os'
shown Osaka
expect 'and more, in the same field' ok 'type l'
shown Oslo
expect 'enter' ok 'key ENTER'
shown 'Searched for osl'
expect 'back to the towns' ok 'key DEL'
shown Osaka
expect 'another search screen' tapped 'tap-text Osaka'
shown 'Nothing found'
expect 'its own empty field' ok 'tap-text Towns' 'type li'
shown Lisbon
expect 'a search in its place, with a text of its own' tapped 'tap-text Lisbon'
shown osl
shown Oslo
expect 'back to the first' ok 'car back'
shown Osaka
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'tabs' tapped 'tap-text Tabs'
shown 'What is near'
shown 'From the fixture'
expect 'the other tab' tapped 'tap-text Kept'
shown 'Two of them'
expect 'further down in it' ok 'swipe 900 900 900 400 300' 'settle 5000 300'
expect 'a tab as long' tapped 'tap-text Far'
shown 'Far place 23'
expect 'at its top' tapped 'tap-text Far place 0'
expect 'a search in a tab' tapped 'tap-text Find'
shown 'Nothing yet'
expect 'typing there' ok 'tap-text A place' 'type o'
shown 'Looking for o'
expect 'and more, in the same field' ok 'type s'
shown 'Looking for os'
expect 'enter there' ok 'key ENTER'
shown 'Found os'
expect 'the rest and the menu, all at once' ok 'type lo' 'key ENTER' 'car back'
shown 'Templates, lists of 6'

expect 'a code to type elsewhere' tapped 'tap-text Pair'
shown '48 151'
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'sign-in' tapped 'tap-text Sign in'
shown 'The code is 1234'
expect 'one digit' ok 'tap-text Code' 'type 1'
shown 'Four digits'
expect 'the others, in the same field' ok 'type 999'
shown 1999
expect 'a wrong code' ok 'key ENTER'
shown 'Not the code'
shown 1999
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'a choice' tapped 'tap-text Choice'
shown 'Chosen 0, started 1'
expect 'its rows'"'"' pictures' ok "shot $shots/choice.png"
expect 'another row' tapped 'tap-text Short'
shown 'Chosen 2, started 1'
expect 'a row that is off' tapped 'tap-text Closed'
expect 'the choice as it was' 'Chosen 2, started 1' 'settle 5000 300' nodes
expect 'the home screen, and the car again' ok home 'wait 500' resume
shown 'Chosen 2, started 2'
expect 'a long list' tapped 'tap-text Long'
shown 'Row 0 of 1'
expect 'further down' ok 'swipe 900 900 900 300 300' 'settle 5000 300'
expect 'a row there' tapped 'tap-text Row 15 of 1, pressed 0'
expect 'the list where it was' tapped 'settle 5000 300' 'tap-text Row 15 of 1, pressed 1'
expect 'another of the same title' tapped 'settle 5000 300' 'tap-text Row 14 of 1'
shown 'Row 0 of 2'
expect 'at its top' tapped 'tap-text Row 1 of 2, pressed 0'
expect 'the first list' ok 'settle 5000 300' 'car back'
shown 'Row 0 of 1'
expect 'at its top too' tapped 'tap-text Row 1 of 1, pressed 2'
expect 'the choice' ok 'car back'
shown 'Chosen 2, started 3'
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'an alert' tapped 'tap-text Alert'
shown Ask
expect 'asking' tapped 'tap-text Ask'
shown 'Traffic ahead'
expect 'the alert as status' 'alert "Traffic ahead"' car "shot $shots/alert.png"
expect 'its answer' tapped 'tap-text Take it'
shown Taken
expect 'asking twice, which is one alert' tapped 'tap-text Ask' 'settle 5000 300' 'tap-text Ask'
shown 'Traffic ahead'
expect 'another alert in its place' tapped 'tap-text Warn'
shown 'Road closed'
expect 'until its time runs out' 'absent 15000 -> ok' 'wait until text=Road closed absent 15000'
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'sections' tapped 'tap-text Sections'
shown Coffee
shown 'Nothing planned'
expect 'the menu' ok 'car back'
shown 'Templates, lists of 6'

expect 'a screen of it' tapped 'tap-text Search'
shown 'Nothing found'
expect 'the car shown again from the home screen' ok home 'car show'
shown 'Templates, lists of 6'  # a new session, not the old one's search

expect 'an alert once more' tapped 'tap-text Alert' 'settle 5000 300' 'tap-text Warn'
shown 'Road closed'
expect 'leaving the car, and the alert' ok 'car finish'
expect 'nothing is left' 'no car screen' 'wait 4500' car
expect 'again' ok 'car show'
shown 'Templates, lists of 6'
# A new process brings the car's screen back, with its service.
id="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
expect 'a phone'"'"'s width' ok 'device phone' 'settle 5000 300'
expect 'tabs there' tapped 'swipe 400 1500 400 700 300' 'settle 5000 300' 'tap-text Tabs'
shown 'What is near'
expect 'the second' tapped 'tap-text Kept'
shown 'Kept places'
expect 'the third' tapped 'tap-text Find'
shown 'Nothing yet'
expect 'a refresh of it, with the tabs at their start' ok 'swipe 200 230 700 230 300' 'settle 5000 300' 'tap-text A place' 'type o'
shown 'Looking for o'
expect 'the first, which is there still' ok 'settle 5000 300' 'tap 165 256'
shown 'What is near'
expect 'the last' tapped 'swipe 700 230 200 230 300' 'settle 5000 300' 'tap-text Far'
shown 'Far place 0'
expect 'the first again' tapped "shot $shots/tabs.png" 'swipe 200 230 700 230 300' 'settle 5000 300' 'tap-text Near'
shown 'What is near'
drive "kill-restore $id" >>"$out/control.log" 2>&1 || true
for _ in $(seq 1 240); do
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" 'kill-restore status' 2>/dev/null | grep -q "$id"; then break; fi
  sleep 0.25
done
expect 'the restored process' "$id" 'kill-restore status'
shown 'Templates, lists of 6'
expect 'its status' 'FixtureCarService ListTemplate "Templates, lists of 6"' car
# A screen that throws ends the app, as on a device; the host has said which call it was.
drive 'tap-text Broken' >>"$out/control.log" 2>&1 || true
for _ in $(seq 1 60); do
  [[ -z "${3:-}" ]] || docker logs "$name" >"$out/runtime.log" 2>&1 || true
  grep -q 'the app crashed' "$out/runtime.log" && break
  sleep 0.25
done
for line in 'navigation: surface 1920x1080 at 160 dpi' 'navigation: click' 'navigation: scroll' 'navigation: surface gone' 'tab search: oslo' \
    'car: getTemplate failed' 'java.lang.IllegalStateException: no template today'; do
  grep -Fq -- "$line" "$out/runtime.log" || { echo "car-check: not in the app's log: $line" >&2; exit 1; }
done
# Each alert ended once: by its button, by the next one, by its time; the last not at all, as its session was over.
ended="$(grep -oE '(Traffic ahead|Road closed): (cancelled 1|dismissed)' "$out/runtime.log" | tr '\n' ' ')"
[[ "$ended" == 'Traffic ahead: dismissed Traffic ahead: dismissed Road closed: cancelled 1 Road closed: dismissed ' ]] \
  || { echo "car-check: the alerts' ends: $ended" >&2; exit 1; }
# The app's map is on the screen: its ground, and its road at the middle of what the guidance leaves uncovered.
python3 - "$out/navigation.png" "$out/map.png" "$out/choice.png" <<'PY'
import struct, sys, zlib
def pixel(path, x, y):
  data = open(path, 'rb').read()
  width, height, depth, kind = struct.unpack('>IIBB', data[16:26])
  bytes_per = {2: 3, 6: 4}[kind]
  at, body = 8, b''
  while at < len(data):
    size, name = struct.unpack('>I4s', data[at:at + 8])
    if name == b'IDAT': body += data[at + 8:at + 8 + size]
    at += size + 12
  raw, stride, line = zlib.decompress(body), width * bytes_per, bytearray(width * bytes_per)
  for row in range(y + 1):
    start = row * (stride + 1)
    how, now = raw[start], bytearray(raw[start + 1:start + 1 + stride])
    for i in range(stride):
      left = now[i - bytes_per] if i >= bytes_per else 0
      up, corner = line[i], line[i - bytes_per] if i >= bytes_per else 0
      if how == 1: add = left
      elif how == 2: add = up
      elif how == 3: add = (left + up) // 2
      elif how == 4:
        p = left + up - corner
        add = min((abs(p - left), 0, left), (abs(p - up), 1, up), (abs(p - corner), 2, corner))[2]
      else: add = 0
      now[i] = (now[i] + add) & 255
    line = now
  return tuple(line[x * bytes_per:x * bytes_per + 3])
navigation, map, choice = sys.argv[1:]
for path, x, y, want, what in [(navigation, 1600, 200, (0x20, 0x40, 0x30), "the app's map"), (map, 1600, 200, (0x20, 0x40, 0x30), "the app's map"),
    (choice, 72, 128, (255, 0, 0), "a framework icon"), (choice, 72, 288, (0, 255, 0), "an icon's own tint"),
    (choice, 72, 205, (0x1E, 0x8E, 0x3E), "a resource's icon as the library's 1.0.0 sends it")]:
  got = pixel(path, x, y)
  if max(abs(a - b) for a, b in zip(got, want)) > 3: sys.exit(f'car-check: {what} is not in {path}: {got} at {x},{y}')
PY
echo "car-check: ok ($out/navigation.png)"
