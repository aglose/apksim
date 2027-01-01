#!/bin/bash
# Back with an open dropdown in an app not opted in to platform back (testapks/back-fixture, targetSdk 28). The first
# Back closes the AutoCompleteTextView's dropdown in the field's onKeyPreIme and leaves the activity where it is; the
# second leaves it. Run for `back` (the Back command, which the window's BACK event sends) and for `key BACK` (an
# unmodified KEYCODE_BACK, as adb keyevent 4 sends it): both go through ViewRootImpl's key pipeline, where the
# pre-IME stage calls the focused view's onKeyPreIme. Before the fix the key reached ViewRootImpl's compatibility
# callback, which bypassed that stage, so the dropdown stayed open.
#   scripts/back-fixture-check.sh [PORT]                                          the Mac (a built checkout)
#   APKSIM="docker run ... -p 127.0.0.1:PORT:PORT -v DIR:/work IMAGE" OUTDIR=DIR scripts/back-fixture-check.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$ROOT/testapks/back-fixture/back-fixture.apk" PORT="${1:-7491}"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT"
drive() { python3 "$ROOT/scripts/drive.py" "$PORT" "$@"; }
fail=0

run_case() {  # COMMAND NAME
  local cmd="$1" name="$2" log="$OUT/$2.log" i
  cp "$APK" "$OUT/back-fixture.apk"
  if [[ -n "${APKSIM:-}" ]]; then
    # The container's control port is published, so it listens on all of its interfaces (as ci-smoke's start_session).
    APKSIM_LOGCAT=1 $APKSIM --headless --control "$PORT" --control-bind 0.0.0.0 back-fixture.apk >"$log" 2>&1 &
  else
    APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --control "$PORT" "$OUT/back-fixture.apk" >"$log" 2>&1 &
  fi
  for i in $(seq 1 120); do grep -q 'ready dropdown open=true' "$log" 2>/dev/null && break; sleep 0.5; done
  if ! grep -q 'ready dropdown open=true' "$log"; then
    echo "FAIL $name: the dropdown did not open" >&2; tail -20 "$log" >&2; fail=1
    drive quit >/dev/null 2>&1 || true; wait 2>/dev/null || true; return
  fi

  drive "$cmd" 'wait 1500' >/dev/null
  if ! grep -q 'pre-IME back used=true dropdown open after=false' "$log"; then
    echo "FAIL $name: $cmd did not reach the field's onKeyPreIme (or the dropdown stayed open)" >&2
    grep 'pre-IME\|onBackPressed\|destroyed' "$log" >&2 || echo "  (no pre-IME line at all)" >&2
    fail=1
  elif grep -q 'activity onBackPressed' "$log"; then
    echo "FAIL $name: $cmd left the activity while closing the dropdown" >&2; fail=1
  else
    echo "ok   $name: $cmd closed the dropdown and kept the activity"
  fi

  # The activity is a launcher's root: a Back that leaves it moves the task to the background (it is not destroyed).
  drive "$cmd" 'wait 1500' >/dev/null
  if [[ "$(grep -c 'activity onBackPressed' "$log")" == 1 ]]; then
    echo "ok   $name: a second $cmd reached the activity's onBackPressed"
  else
    echo "FAIL $name: a second $cmd did not reach the activity's onBackPressed" >&2; fail=1
  fi
  drive quit >/dev/null 2>&1 || true
  wait 2>/dev/null || true
}

# The soft keyboard up: Back puts it away first, as on a device, and the activity stays (both ways of sending Back).
keyboard_case() {  # COMMAND NAME
  local cmd="$1" name="$2" log="$OUT/$2.log" i shown
  cp "$APK" "$OUT/back-fixture.apk"
  if [[ -n "${APKSIM:-}" ]]; then
    APKSIM_LOGCAT=1 $APKSIM --headless --control "$PORT" --control-bind 0.0.0.0 back-fixture.apk >"$log" 2>&1 &
  else
    APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --control "$PORT" "$OUT/back-fixture.apk" >"$log" 2>&1 &
  fi
  for i in $(seq 1 120); do grep -q 'ready dropdown open=true' "$log" 2>/dev/null && break; sleep 0.5; done
  drive 'keyboard soft on' 'keyboard show' 'wait 800' >/dev/null
  shown=$(drive 'keyboard status')
  if [[ "$shown" != *showing* ]]; then
    echo "FAIL $name: the soft keyboard did not come up ($shown)" >&2; fail=1
  else
    drive "$cmd" 'wait 1200' >/dev/null
    if [[ "$(drive 'keyboard status')" == *hidden* && "$(grep -c 'activity onBackPressed' "$log")" == 0 ]]; then
      echo "ok   $name: $cmd put the soft keyboard away and kept the activity"
    else
      echo "FAIL $name: $cmd with the soft keyboard up: $(drive 'keyboard status'), activity onBackPressed x$(grep -c 'activity onBackPressed' "$log")" >&2; fail=1
    fi
  fi
  drive quit >/dev/null 2>&1 || true
  wait 2>/dev/null || true
}

# A back swipe's preview (`backgesture start`) in the opted-in Second activity: its onBackPressed override is not what
# Back runs there, so the preview answers the activity under it (target=activity), not the app. Cancelled, the preview
# leaves Second in place: a Back after it returns from Second (Second destroyed) without the override. Both lines are
# logged with Log.i, so the container needs APKSIM_LOGCAT=1 (the negative check would pass without the logs).
gesture_case() {
  local log="$OUT/gesture.log" i answer
  cp "$APK" "$OUT/back-fixture.apk"
  if [[ -n "${APKSIM:-}" ]]; then
    APKSIM_LOGCAT=1 $APKSIM --headless --control "$PORT" --control-bind 0.0.0.0 back-fixture.apk >"$log" 2>&1 &
  else
    APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --control "$PORT" "$OUT/back-fixture.apk" >"$log" 2>&1 &
  fi
  for i in $(seq 1 120); do grep -q 'ready dropdown open=true' "$log" 2>/dev/null && break; sleep 0.5; done
  drive 'tap-text Open second' 'wait 1500' >/dev/null
  answer=$(drive 'backgesture start 300 900 left')
  drive 'backgesture cancel' 'wait 800' >/dev/null
  if [[ "$answer" == *"target=activity"* ]]; then
    echo "ok   gesture: an opted-in activity's back preview answers the activity under it ($answer)"
  else
    echo "FAIL gesture: an opted-in activity's back preview: $answer (expected target=activity)" >&2; fail=1
  fi
  # After the cancelled preview, a Back returns from Second without its onBackPressed (the default callback does not call it).
  drive back 'wait 1500' >/dev/null
  if grep -q 'second onBackPressed' "$log"; then
    echo "FAIL gesture: Back after a cancelled preview called Second's onBackPressed" >&2; fail=1
  elif ! grep -q 'second destroyed' "$log"; then
    echo "FAIL gesture: Back after a cancelled preview did not return from Second" >&2; fail=1
  else
    echo "ok   gesture: Back after a cancelled preview returned from Second without its onBackPressed"
  fi
  drive quit >/dev/null 2>&1 || true
  wait 2>/dev/null || true
}

run_case back back
run_case 'key BACK' key-back
gesture_case
keyboard_case back keyboard-back
keyboard_case 'key BACK' keyboard-key-back
exit $fail
