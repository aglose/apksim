#!/bin/bash
# Health Services on a watch, against the local runtime or a Linux image, no companion or plugins.
# health-services-check.sh APK OUTPUT [IMAGE]             testapks/wearapp: what the client is told, call by call
# health-services-check.sh --samples DIR OUTPUT [IMAGE]   Google's sample apps, unmodified: DIR is a checkout of
#   https://github.com/android/health-samples with each sample under health-services/ built (./gradlew assembleDebug)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
samples=""
if [[ "$1" == --samples ]]; then samples="$2/health-services"; shift 2; else apk="$1"; shift; fi
out="$(mkdir -p "$1" && cd "$1" && pwd)"
image="${2:-}"
port="${HEALTH_PORT:-7551}"
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
fail() { echo "health-services-check: $*" >&2; exit 1; }

name="" pid=""
stop() {
  [[ -n "$name$pid" ]] || return 0
  APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" quit >/dev/null 2>&1 || true
  if [[ -n "$name" ]]; then
    docker logs "$name" >"$out/$app.log" 2>&1 || true
    docker rm -f "$name" >/dev/null || true
  else
    wait "$pid" || true
  fi
  name="" pid=""
}
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi; stop' EXIT

# launch NAME APK [OPTION...]: a fresh watch, once it answers.
launch() {
  app="$1"
  cp "$2" "$out/$app.apk"
  local args=(--headless --device watch --data-slots healthcheck --fresh --control "$port" "${@:3}")
  if [[ -n "$image" ]]; then
    name="apksim-health-$$"
    docker run -d --name "$name" --platform "linux/$(docker image inspect -f '{{.Architecture}}' "$image")" \
      -p "127.0.0.1:$port:$port" -v "$out:/work" "$image" "${args[@]}" --control-bind 0.0.0.0 "$app.apk" >/dev/null
  else
    "${APKSIM:-$root/apksim}" "${args[@]}" "$out/$app.apk" >"$out/$app.log" 2>&1 &
    pid=$!
  fi
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then return 0; fi
    sleep 0.25
  done
  fail "$app never answered on the control channel"
}
# shows TEXT...: each is on screen within ten seconds.
shows() {
  local t
  for t in "$@"; do
    drive "wait until textContains=$t present 10000" | grep -q -- '-> ok ' || { drive nodes; fail "$app does not show \"$t\""; }
    echo "$app: $t"
  done
}
# never TEXT: not on screen once the app is still.
never() {
  drive 'settle 10000 300' nodes >"$out/nodes.txt"
  if grep -Fq "$1" "$out/nodes.txt"; then fail "$app shows \"$1\""; fi
}

if [[ -n "$samples" ]]; then
  launch MeasureData "$samples/MeasureDataCompose/app/build/outputs/apk/debug/app-debug.apk" --permissions grant
  shows Start
  drive 'tap-text Start' 'sensor heart-rate 72'
  shows 72
  drive 'sensor heart-rate 131'
  shows 131
  drive 'sensor heart-rate off'
  shows --
  drive 'tap-text Stop'
  shows Start
  stop
  echo "health-services-check: Google's samples passed"
  exit 0
fi

# Two tests in one process, with the androidTest APK where it was built beside the APK.
tests="$(dirname "$apk")/../androidTest/debug/wearapp-debug-androidTest.apk"
if [[ -f "$tests" ]]; then
  cp "$apk" "$out/app.apk" && cp "$tests" "$out/tests.apk"
  if [[ -n "$image" ]]; then
    docker run --rm --platform "linux/$(docker image inspect -f '{{.Architecture}}' "$image")" -v "$out:/work" "$image" \
      --device watch --timeout 180 --instrument tests.apk app.apk >"$out/tests.log" 2>&1 || true
  else
    "${APKSIM:-$root/apksim}" --device watch --timeout 180 --instrument "$out/tests.apk" "$out/app.apk" >"$out/tests.log" 2>&1 || true
  fi
  grep '^OK (' "$out/tests.log" || { tail -60 "$out/tests.log" >&2; fail "HealthServicesTest failed"; }
elif [[ -n "${CI:-}" ]]; then
  fail "no androidTest APK at $tests"
fi

# MeasureClient
launch measure "$apk" --activity .MeasureActivity
shows 'can measure HeartRate' 'vo2max HealthServicesException VO2 Max cannot be measured'
drive 'tap-text Start'
shows 'registered SecurityException Missing permissions: android.permission.health.READ_HEART_RATE'
drive 'permission grant android.permission.health.READ_HEART_RATE' 'tap-text Start'
shows 'registered yes' 'availability HeartRate ACQUIRING'
drive 'sensor heart-rate 72'
shows 'availability HeartRate AVAILABLE' 'reading 1: 72.0 ACCURACY_HIGH'
drive 'sensor heart-rate off'
shows 'availability HeartRate ACQUIRING'
drive 'sensor heart-rate 80'
shows 'reading 2: 80.0'
drive 'tap-text Stop'
shows 'registered no'
drive 'sensor heart-rate 90'
never 'reading 3'
stop
echo "health-services-check: passed"
