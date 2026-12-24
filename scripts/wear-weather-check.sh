#!/bin/bash
# The weather a watch gives its watch faces, against the local runtime or a Linux image.
# wear-weather-check.sh APK OUTPUT [IMAGE]   APK is testapks/wearapp's, with its androidTest APK beside it
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
apk="$1"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
image="${3:-}"
port="${WEATHER_PORT:-7553}"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
fail() { echo "wear-weather-check: $*" >&2; exit 1; }
platform=()
if [[ -n "$image" ]]; then platform=(--platform "linux/$(docker image inspect -f '{{.Architecture}}' "$image")"); fi

cp "$apk" "$out/app.apk"

# Two tests in one process.
tests="$(dirname "$apk")/../androidTest/debug/wearapp-debug-androidTest.apk"
if [[ -f "$tests" ]]; then
  cp "$tests" "$out/tests.apk"
  run=(--device watch --timeout 180 --instrument)
  only=(-e class dev.apksim.wearapp.WeatherTest)
  if [[ -n "$image" ]]; then
    docker run --rm "${platform[@]}" -v "$out:/work" "$image" "${run[@]}" tests.apk "${only[@]}" app.apk >"$out/tests.log" 2>&1 || true
  else
    "${APKSIM:-$root/apksim}" "${run[@]}" "$out/tests.apk" "${only[@]}" "$out/app.apk" >"$out/tests.log" 2>&1 || true
  fi
  grep '^OK (2 tests)' "$out/tests.log" || { tail -60 "$out/tests.log" >&2; fail "WeatherTest failed"; }
elif [[ -n "${CI:-}" ]]; then
  fail "no androidTest APK at $tests"
fi

name="" pid=""
stop() {
  [[ -n "$name$pid" ]] || return 0
  APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" quit >/dev/null 2>&1 || true
  if [[ -n "$name" ]]; then
    docker logs "$name" >"$out/app.log" 2>&1 || true
    docker rm -f "$name" >/dev/null || true
  else
    wait "$pid" || true
  fi
  name="" pid=""
}
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi; stop' EXIT

# Ten minutes past noon: `hour 3` is the same day, and day.
args=(--headless --device watch --data-slots weathercheck --fresh --clock 2026-03-10T12:10:00Z --timezone UTC --control "$port"
  --activity .WeatherActivity)
if [[ -n "$image" ]]; then
  name="apksim-weather-$$"
  docker run -d --name "$name" "${platform[@]}" -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" \
    "${args[@]}" --control-bind 0.0.0.0 app.apk >/dev/null
else
  "${APKSIM:-$root/apksim}" "${args[@]}" "$out/app.apk" >"$out/app.log" 2>&1 &
  pid=$!
fi
for _ in $(seq 1 480); do
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then break; fi
  sleep 0.25
done
grep -q 'FATAL\|AndroidRuntime' "$out/app.log" 2>/dev/null && { tail -40 "$out/app.log" >&2; fail "the app crashed"; }

# shows TEXT...: each is on screen within ten seconds.
shows() {
  local t
  for t in "$@"; do
    drive "wait until textContains=$t present 10000" | grep -q -- '-> ok ' || { drive nodes; fail "the app does not show \"$t\""; }
    echo "$t"
  done
}
# refused COMMAND: answered with an error that `checked` marks, and nothing changed.
refused() {
  drive "checked $1" | grep -- '-> failed error: ' | grep -vq 'usage: checked' || fail "\"$1\" was not refused"
}

# A command's answer, checked: `watch` is one of these, though `netwatch` and its like are feeds.
says() {
  drive "$1" | grep -Fq -- "-> $2" || { drive "$1"; fail "\"$1\" does not answer \"$2\""; }
}
says 'checked watch weather' 'ok weather on now clear'
shows 'now 1 Clear 21C precip 10 uv 3' 'hour 3 1 Clear 21C' 'day 0 Clear, Clear at night, 24 to 16C precip 10' 'day 2 Clear' 'from apksim, by day' 'updates 0'
drive 'watch weather rain temp 8.4 precip 90 uv 1'
shows 'now 6 Rain 8C precip 90 uv 1' 'hour 3 6 Rain 8C' 'day 0 Rain, Rain at night, 11 to 3C precip 90' 'updates 1'
drive 'watch weather hour 3 heavy_snow temp -4' 'watch weather day 2 partly-cloudy night fog high 12 low 5 precip 0'
shows 'now 6 Rain 8C' 'hour 3 5 Heavy snow -4C precip 90 uv 1' 'day 2 Partly cloudy, Fog at night, 12 to 5C precip 0' 'updates 3'
drive 'watch weather unit f'
shows 'now 6 Rain 47F' 'hour 3 5 Heavy snow 25F' 'day 2 Partly cloudy, Fog at night, 54 to 41F' 'updates 4'
refused 'watch weather stormy'
refused 'watch weather temp warm'
refused 'watch weather high 30'
refused 'watch weather hour 24 rain'
refused 'watch weather precip 101'
drive 'watch weather unit f'  # as it was: nobody is told
shows 'updates 4'
drive 'watch weather off'
shows 'error 1 No weather (watch weather off)' 'updates 5'
drive 'watch weather reset'
shows 'now 1 Clear 21C precip 10 uv 3' 'updates 6'
drive 'watch weather day 0 high 10' 'watch weather day 2 low 30'  # the other follows
shows 'day 0 Clear, Clear at night, 10 to 10C' 'day 2 Clear, Clear at night, 30 to 30C' 'updates 8'
says 'checked watch' 'ok watch worn, heart-rate none, steps 0 of 10000, interactive'
drive 'sensor heart-rate 72' 'sensor steps 1200' 'watch step-goal 8000' 'ambient on'
says watch 'watch worn, heart-rate 72, steps 1200 of 8000, ambient'
drive 'ambient off' 'sensor worn no'
says watch 'watch not worn, heart-rate none, steps 1200 of 8000, interactive'
refused 'watch step-goal 0'
drive 'device phone'
refused watch
refused 'watch weather'
stop
echo "wear-weather-check: passed"
