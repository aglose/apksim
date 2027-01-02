#!/bin/bash
# `key BACK` (the control command: an unmodified KEYCODE_BACK key event) closes a place's page in the test app, which
# takes Back through predictive back (BackHandler). `adb keyevent 4` does not send this: AdbShell maps it to the `back`
# command, which the back-fixture check covers (scripts/back-fixture-check.sh; the dropdown, the keyboard and the
# callback paths). Measured on the test app: this check passes with the manifest's back flags and with them off
# (addBackInvoked disabled), so it does not test the flags; the manifest facts do (testapks/manifest-fixture).
#   scripts/key-back-check.sh APK [PORT]                                         the Mac (a built checkout)
#   APKSIM="docker run ... -p 127.0.0.1:PORT:PORT -v DIR:/work IMAGE" OUTDIR=DIR scripts/key-back-check.sh APK
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$1" PORT="${2:-7490}"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT"
drive() { python3 "$ROOT/scripts/drive.py" "$PORT" "$@"; }
cleanup() { drive quit >/dev/null 2>&1 || true; }
trap cleanup EXIT

LOG="$OUT/key-back.log"
if [[ -n "${APKSIM:-}" ]]; then
  cp "$APK" "$OUT/key-back.apk"
  # The container's control port is published, so it listens on all of its interfaces (as ci-smoke's start_session).
  $APKSIM --headless --control "$PORT" --control-bind 0.0.0.0 key-back.apk >"$LOG" 2>&1 &
else
  "$ROOT/apksim" --headless --control "$PORT" "$APK" >"$LOG" 2>&1 &
fi
for _ in $(seq 1 120); do drive nodes 2>/dev/null | grep -q 'Where to next' && break; sleep 0.5; done
drive nodes | grep -q 'Where to next' || { echo "the home screen did not come up" >&2; tail -20 "$LOG" >&2; exit 1; }

drive 'tap-text Open Item 1' 'wait 1200' >/dev/null
drive nodes | grep -q 'text="Lisbon"' || { echo "Open Item 1 did not open the place's page" >&2; exit 1; }
drive 'key BACK' 'wait 1200' >/dev/null
if drive nodes | grep -q 'text="Lisbon"'; then
  echo "key BACK did not close the place's page (the app's predictive-back callback did not see it)" >&2
  exit 1
fi
drive nodes | grep -q 'Where to next' || { echo "key BACK left neither the page nor the home screen" >&2; exit 1; }
echo "key BACK closes the place's page: ok"
